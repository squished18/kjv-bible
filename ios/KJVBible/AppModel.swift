import Observation
import SwiftUI

enum Route: Hashable {
    case books
    case chapters(book: Int)
    case verses(book: Int, chapter: Int)
    case search
    case bookmarks
}

/// App state shared by every screen (the counterpart of Android's AppViewModel).
@Observable
@MainActor
final class AppModel {
    @ObservationIgnored private let prefs = Prefs()

    private(set) var bible: Bible?
    private(set) var loadError: String?

    /// Screens pushed over the reader.
    var path: [Route] = []

    /// Chapter currently shown in the reader.
    private(set) var position: ChapterID
    /// A verse the reader should scroll to and briefly highlight, then clear.
    private(set) var jumpTarget: VerseRef?

    private(set) var fontSize: Double
    private(set) var themeMode: ThemeMode
    private(set) var bookmarks: Set<VerseRef>
    private(set) var voice: Voice

    var searchQuery = "" { didSet { scheduleSearch() } }
    private(set) var searchResults: [SearchHit] = []
    private(set) var searching = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    @ObservationIgnored private(set) var audio: AudioController!

    init() {
        position = prefs.lastPosition
        fontSize = prefs.fontSize
        themeMode = prefs.themeMode
        bookmarks = prefs.bookmarks
        voice = prefs.voice
        audio = AudioController { [weak self] in self?.bible }
        // When playback moves on to the next chapter, turn the page too if the reader was on the
        // chapter being played.
        audio.onChapterChange = { [weak self] from, to in
            guard let self, let from, self.position == from.chapterID else { return }
            self.position = to.chapterID
            self.prefs.lastPosition = to.chapterID
        }
        Task {
            do {
                bible = try await Task.detached(priority: .userInitiated) { try Bible.loadBundled() }.value
            } catch {
                loadError = error.localizedDescription
            }
        }
    }

    /// Called by the pager when the user swipes to another chapter.
    func onChapterShown(_ c: ChapterID) {
        guard c != position else { return }
        position = c
        prefs.lastPosition = c
    }

    func goTo(_ ref: VerseRef) {
        position = ref.chapterID
        prefs.lastPosition = position
        jumpTarget = ref
        path = []
    }

    func consumeJump() { jumpTarget = nil }

    func updateFontSize(_ size: Double) {
        fontSize = size
        prefs.fontSize = size
    }

    func updateTheme(_ mode: ThemeMode) {
        themeMode = mode
        prefs.themeMode = mode
    }

    func updateVoice(_ v: Voice) {
        guard v != voice else { return }
        voice = v
        prefs.voice = v
        // Switch voices in place if something is playing.
        if let at = audio.nowPlaying, audio.isPlaying { audio.playFrom(at, voice: v) }
    }

    func playFrom(_ ref: VerseRef) { audio.playFrom(ref, voice: voice) }

    func toggleBookmarks(_ refs: [VerseRef]) {
        let allMarked = refs.allSatisfy { bookmarks.contains($0) }
        if allMarked { bookmarks.subtract(refs) } else { bookmarks.formUnion(refs) }
        prefs.bookmarks = bookmarks
    }

    func removeBookmark(_ ref: VerseRef) {
        bookmarks.remove(ref)
        prefs.bookmarks = bookmarks
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let q = searchQuery
        guard let b = bible, q.trimmingCharacters(in: .whitespaces).count >= 2 else {
            searchResults = []
            searching = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))  // debounce typing
            if Task.isCancelled { return }
            searching = true
            let hits = await Task.detached(priority: .userInitiated) { b.search(q) }.value
            if Task.isCancelled { return }
            searchResults = hits
            searching = false
        }
    }
}
