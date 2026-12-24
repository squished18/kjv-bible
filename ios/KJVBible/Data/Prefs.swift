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
            ChapterID(book: d.object(forKey: "last_book") as? Int ?? 0,
                      chapter: d.object(forKey: "last_chapter") as? Int ?? 1)
        }
        nonmutating set {
            d.set(newValue.book, forKey: "last_book")
            d.set(newValue.chapter, forKey: "last_chapter")
        }
    }

    var fontSize: Double {
        get { d.object(forKey: "font_size") as? Double ?? 19 }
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
