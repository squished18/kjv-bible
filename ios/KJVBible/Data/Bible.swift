import Foundation

/// The 66 books of the KJV protocanon, in canonical order. Index 0 = Genesis.
let bookNames = [
    "Genesis", "Exodus", "Leviticus", "Numbers", "Deuteronomy", "Joshua", "Judges", "Ruth",
    "1 Samuel", "2 Samuel", "1 Kings", "2 Kings", "1 Chronicles", "2 Chronicles", "Ezra",
    "Nehemiah", "Esther", "Job", "Psalms", "Proverbs", "Ecclesiastes", "Song of Solomon",
    "Isaiah", "Jeremiah", "Lamentations", "Ezekiel", "Daniel", "Hosea", "Joel", "Amos",
    "Obadiah", "Jonah", "Micah", "Nahum", "Habakkuk", "Zephaniah", "Haggai", "Zechariah",
    "Malachi",
    "Matthew", "Mark", "Luke", "John", "Acts", "Romans", "1 Corinthians", "2 Corinthians",
    "Galatians", "Ephesians", "Philippians", "Colossians", "1 Thessalonians",
    "2 Thessalonians", "1 Timothy", "2 Timothy", "Titus", "Philemon", "Hebrews", "James",
    "1 Peter", "2 Peter", "1 John", "2 John", "3 John", "Jude", "Revelation",
]

let oldTestamentCount = 39

struct Book: Identifiable {
    let index: Int
    let name: String
    /// chapters[c - 1][v - 1] is the raw text of verse c:v, with [italic] markers.
    let chapters: [[String]]
    var id: Int { index }
    var isOldTestament: Bool { index < oldTestamentCount }
}

/// A chapter of the Bible; [book] is 0-based, [chapter] 1-based.
struct ChapterID: Hashable {
    let book: Int
    let chapter: Int
}

/// A position in the text. [verse] is 1-based; 0 means "top of chapter".
struct VerseRef: Hashable, Identifiable {
    let book: Int
    let chapter: Int
    var verse: Int = 0

    var id: String { key }
    var chapterID: ChapterID { ChapterID(book: book, chapter: chapter) }

    /// Stable key used for persisting bookmarks (same format as the Android app).
    var key: String { "\(book).\(chapter).\(verse)" }

    init(book: Int, chapter: Int, verse: Int = 0) {
        self.book = book
        self.chapter = chapter
        self.verse = verse
    }

    init?(key: String) {
        let p = key.split(separator: ".").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        self.init(book: p[0], chapter: p[1], verse: p[2])
    }

    static func < (a: VerseRef, b: VerseRef) -> Bool {
        (a.book, a.chapter, a.verse) < (b.book, b.chapter, b.verse)
    }
}

struct SearchHit: Identifiable {
    let ref: VerseRef
    let text: String
    var id: String { ref.key }
}

/// The source text marks words supplied by the translators with [brackets] (printed Bibles show
/// them in italics). This removes the markers.
func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
}

final class Bible {
    let books: [Book]
    /// Every chapter of the Bible flattened, for paging.
    let chapterIndex: [ChapterID]
    private let pageOf: [ChapterID: Int]

    init(books: [Book]) {
        self.books = books
        chapterIndex = books.flatMap { b in (1...max(1, b.chapters.count)).map { ChapterID(book: b.index, chapter: $0) } }
        var pages = [ChapterID: Int]()
        for (i, c) in chapterIndex.enumerated() { pages[c] = i }
        pageOf = pages
        searchIndex = Self.makeSearchIndex(books)
    }

    func page(_ c: ChapterID) -> Int { pageOf[c] ?? 0 }

    func verses(_ book: Int, _ chapter: Int) -> [String] {
        guard books.indices.contains(book), books[book].chapters.indices.contains(chapter - 1) else { return [] }
        return books[book].chapters[chapter - 1]
    }

    /// Raw verse text, including [italic] markers.
    func verseText(_ ref: VerseRef) -> String? {
        let vs = verses(ref.book, ref.chapter)
        return vs.indices.contains(ref.verse - 1) ? vs[ref.verse - 1] : nil
    }

    /// Verse text without markers, for search results, copying and sharing.
    func plainText(_ ref: VerseRef) -> String? { verseText(ref).map(plain) }

    func label(_ ref: VerseRef) -> String {
        let name = books.indices.contains(ref.book) ? books[ref.book].name : "?"
        return ref.verse > 0 ? "\(name) \(ref.chapter):\(ref.verse)" : "\(name) \(ref.chapter)"
    }

    func label(_ c: ChapterID) -> String { label(VerseRef(book: c.book, chapter: c.chapter)) }

    /// Lower-cased plain text of every verse, built once at load (off the main thread) so searches
    /// can run on any thread.
    private let searchIndex: [(VerseRef, String)]

    private static func makeSearchIndex(_ books: [Book]) -> [(VerseRef, String)] {
        var out = [(VerseRef, String)]()
        out.reserveCapacity(31_102)
        for b in books {
            for (ci, ch) in b.chapters.enumerated() {
                for (vi, text) in ch.enumerated() {
                    out.append((VerseRef(book: b.index, chapter: ci + 1, verse: vi + 1), plain(text).lowercased()))
                }
            }
        }
        return out
    }

    private static let referencePattern = try! NSRegularExpression(
        pattern: #"^\s*(\d?\s*[a-zA-Z][a-zA-Z .]*?)\s*(\d+)(?:\s*[:.]\s*(\d+))?\s*$"#)

    private static let aliases: [String: Int] = [
        "jdg": 6, "jg": 6, "ss": 21, "song": 21, "sos": 21, "canticles": 21,
        "ps": 18, "psa": 18, "psalm": 18, "pr": 19, "prov": 19, "qoh": 20,
        "ezk": 25, "jn": 42, "jhn": 42, "mk": 40, "mrk": 40, "lk": 41,
        "phm": 56, "phlm": 56, "php": 49, "phil": 49, "jas": 58, "rev": 65,
    ]

    /// Tries to read `query` as a reference such as "john 3:16", "1 cor 13", "ps 23".
    /// Returns nil when it does not look like one.
    func parseReference(_ query: String) -> VerseRef? {
        let ns = query as NSString
        guard let m = Self.referencePattern.firstMatch(in: query, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        func group(_ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        let bookPart = (group(1) ?? "").replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ".", with: "").lowercased()
        guard !bookPart.isEmpty else { return nil }
        let book = books.first { $0.name.replacingOccurrences(of: " ", with: "").lowercased().hasPrefix(bookPart) }
            ?? Self.aliases[bookPart].map { books[$0] }
        guard let book, let chapter = group(2).flatMap({ Int($0) }),
              (1...book.chapters.count).contains(chapter) else { return nil }
        let verse = group(3).flatMap { Int($0) } ?? 0
        guard verse <= book.chapters[chapter - 1].count else { return nil }
        return VerseRef(book: book.index, chapter: chapter, verse: verse)
    }

    /// Case-insensitive search for all words in `query`. Results are in canonical order.
    func search(_ query: String, limit: Int = 1000) -> [SearchHit] {
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return [] }
        var hits = [SearchHit]()
        for (ref, lower) in searchIndex where words.allSatisfy({ lower.contains($0) }) {
            hits.append(SearchHit(ref: ref, text: plainText(ref) ?? ""))
            if hits.count >= limit { break }
        }
        return hits
    }

    /// Parses the bundled TSV: one verse per line, `book<TAB>chapter<TAB>verse<TAB>text`, where
    /// book is 1..66. Lines must be in canonical order.
    static func parse(_ text: String) -> Bible {
        var chapters = Array(repeating: [[String]](), count: bookNames.count)
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let b = Int(parts[0]), let c = Int(parts[1]),
                  (1...bookNames.count).contains(b), c >= 1 else { continue }
            while chapters[b - 1].count < c { chapters[b - 1].append([]) }
            chapters[b - 1][c - 1].append(String(parts[3]).trimmingCharacters(in: .newlines))
        }
        return Bible(books: bookNames.enumerated().map { Book(index: $0, name: $1, chapters: chapters[$0]) })
    }

    static func loadBundled() throws -> Bible {
        guard let url = Bundle.main.url(forResource: "kjv", withExtension: "tsv") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return parse(try String(contentsOf: url, encoding: .utf8))
    }
}

/// "1 In the beginning… 2 And the earth…\n— Genesis 1:1-2 (KJV)"
func formatPassage(_ bible: Bible, _ refs: [VerseRef]) -> String {
    guard let first = refs.first else { return "" }
    let body = refs.count == 1 ? (bible.plainText(first) ?? "")
        : refs.map { "\($0.verse) \(bible.plainText($0) ?? "")" }.joined(separator: " ")
    let nums = refs.map(\.verse)
    let contiguous = zip(nums, nums.dropFirst()).allSatisfy { $1 == $0 + 1 }
    let verses = nums.count == 1 ? "\(nums[0])"
        : contiguous ? "\(nums.first!)-\(nums.last!)" : nums.map(String.init).joined(separator: ",")
    return "\(body)\n— \(bible.books[first.book].name) \(first.chapter):\(verses) (KJV)"
}
