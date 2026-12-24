import Foundation

enum ThemeMode: String, CaseIterable, Identifiable {
    case system = "SYSTEM", light = "LIGHT", sepia = "SEPIA", dark = "DARK"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .sepia: "Sepia"
        case .dark: "Dark"
        }
    }
}

/// Reading position, settings and bookmarks, kept in UserDefaults (same keys as Android's prefs).
struct Prefs {
    private let d = UserDefaults.standard

    var lastPosition: ChapterID {
        get {
            // integer(forKey:) also reads numbers given as text, as launch arguments are.
            ChapterID(book: d.object(forKey: "last_book") == nil ? 0 : d.integer(forKey: "last_book"),
                      chapter: d.object(forKey: "last_chapter") == nil ? 1 : max(1, d.integer(forKey: "last_chapter")))
        }
        nonmutating set {
            d.set(newValue.book, forKey: "last_book")
            d.set(newValue.chapter, forKey: "last_chapter")
        }
    }

    var fontSize: Double {
        get { d.object(forKey: "font_size") == nil ? 19 : d.double(forKey: "font_size") }
        nonmutating set { d.set(newValue, forKey: "font_size") }
    }

    var themeMode: ThemeMode {
        get { ThemeMode(rawValue: d.string(forKey: "theme") ?? "") ?? .system }
        nonmutating set { d.set(newValue.rawValue, forKey: "theme") }
    }

    var voice: Voice {
        get { Voice(rawValue: d.string(forKey: "voice") ?? "") ?? .bella }
        nonmutating set { d.set(newValue.rawValue, forKey: "voice") }
    }

    var bookmarks: Set<VerseRef> {
        get { Set((d.stringArray(forKey: "bookmarks") ?? []).compactMap { VerseRef(key: $0) }) }
        nonmutating set { d.set(newValue.map(\.key), forKey: "bookmarks") }
    }
}
