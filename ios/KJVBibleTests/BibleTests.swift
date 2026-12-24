import XCTest
@testable import KJVBible

/// The same checks as the Android app's BibleTest, against the bundled text.
final class BibleTests: XCTestCase {
    static var bible: Bible!

    override class func setUp() {
        super.setUp()
        bible = try! Bible.loadBundled()
    }

    private var bible: Bible { Self.bible }

    func testHasAllBooksChaptersAndVerses() {
        XCTAssertEqual(bible.books.count, 66)
        XCTAssertEqual(bible.chapterIndex.count, 1189)
        XCTAssertEqual(bible.books.reduce(0) { $0 + $1.chapters.reduce(0) { $0 + $1.count } }, 31102)
        XCTAssertEqual(bible.books[18].chapters.count, 150)  // Psalms
        XCTAssertEqual(bible.verses(18, 119).count, 176)     // Psalm 119
    }

    func testFirstAndLastVerses() {
        XCTAssertEqual(bible.verseText(VerseRef(book: 0, chapter: 1, verse: 1)),
                       "In the beginning God created the heaven and the earth.")
        XCTAssertEqual(bible.plainText(VerseRef(book: 65, chapter: 22, verse: 21)),
                       "The grace of our Lord Jesus Christ be with you all. Amen.")
    }

    func testItalicMarkersAreStrippedInPlainText() {
        let ref = VerseRef(book: 61, chapter: 2, verse: 23)
        XCTAssertTrue(bible.verseText(ref)!.contains("[[but]"))
        XCTAssertFalse(bible.plainText(ref)!.contains("["))
    }

    func testParsesReferences() {
        XCTAssertEqual(bible.parseReference("John 3:16"), VerseRef(book: 42, chapter: 3, verse: 16))
        XCTAssertEqual(bible.parseReference("jn 3.16"), VerseRef(book: 42, chapter: 3, verse: 16))
        XCTAssertEqual(bible.parseReference("1 cor 13"), VerseRef(book: 45, chapter: 13, verse: 0))
        XCTAssertEqual(bible.parseReference("ps 23"), VerseRef(book: 18, chapter: 23, verse: 0))
        XCTAssertEqual(bible.parseReference("1 John 4:8"), VerseRef(book: 61, chapter: 4, verse: 8))
        XCTAssertEqual(bible.parseReference("song 2:1"), VerseRef(book: 21, chapter: 2, verse: 1))
        XCTAssertEqual(bible.parseReference("phil 4:13"), VerseRef(book: 49, chapter: 4, verse: 13))
        XCTAssertEqual(bible.parseReference("philemon 1"), VerseRef(book: 56, chapter: 1, verse: 0))
        XCTAssertNil(bible.parseReference("love one another"))
        XCTAssertNil(bible.parseReference("John 30"))
        XCTAssertNil(bible.parseReference("John 3:99"))
    }

    func testSearchFindsAllWordsIgnoringCaseAndMarkers() {
        let hits = bible.search("God so loved")
        XCTAssertTrue(hits.contains { $0.ref == VerseRef(book: 42, chapter: 3, verse: 16) })
        for h in hits {
            for w in ["god", "so", "loved"] { XCTAssertTrue(h.text.lowercased().contains(w)) }
        }
        // "was upon" spans an italic marker in Genesis 1:2 ("darkness [was] upon").
        XCTAssertTrue(bible.search("darkness was upon").contains { $0.ref == VerseRef(book: 0, chapter: 1, verse: 2) })
        XCTAssertTrue(bible.search("zzzqqq").isEmpty)
    }

    func testPagesRoundTrip() {
        for (page, c) in bible.chapterIndex.enumerated() { XCTAssertEqual(bible.page(c), page) }
    }

    func testItalicsDropBrackets() {
        let s = withItalics("darkness [was] upon", size: 17)
        XCTAssertEqual(String(s.characters), "darkness was upon")
    }

    func testStoredZipReadsAudioZip() throws {
        // A tiny stored zip made the way tools/package_audio.py makes them.
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("test-\(UUID().uuidString).zip")
        try Self.storedZip(["001.mp3": Data([1, 2, 3]), "timings.tsv": Data("1\t1\t0\n".utf8)]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var got = [String: Data]()
        try StoredZip.extract(url) { got[$0] = $1 }
        XCTAssertEqual(got["001.mp3"], Data([1, 2, 3]))
        XCTAssertEqual(got["timings.tsv"].map { String(decoding: $0, as: UTF8.self) }, "1\t1\t0\n")
    }

    /// Builds a minimal stored (uncompressed) zip: local headers and data, then a central directory.
    static func storedZip(_ files: [String: Data]) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16((v >> 16) & 0xFFFF) }
        var out = Data(), central = Data()
        for (name, data) in files.sorted(by: { $0.key < $1.key }) {
            let offset = out.count
            let n = Array(name.utf8)
            out += le32(0x0403_4B50) + le16(10) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
                + le32(data.count) + le32(data.count) + le16(n.count) + le16(0) + n
            out += data
            central += le32(0x0201_4B50) + le16(20) + le16(10) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
                + le32(data.count) + le32(data.count) + le16(n.count) + le16(0) + le16(0) + le16(0) + le16(0)
                + le32(0) + le32(offset) + n
        }
        return out + central
    }
}
