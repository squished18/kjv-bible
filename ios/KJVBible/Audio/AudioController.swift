import AVFoundation
import MediaPlayer
import Observation

/// A book being fetched; `updating` when it replaces an older copy already on the device.
struct DownloadState: Equatable {
    let voice: Voice
    let book: Int
    var progress: Double
    let updating: Bool
}

/// Downloads books on demand, plays chapter recordings with AVQueuePlayer (in the background, with
/// lock-screen controls), and tracks which verse is being read from the verse timings.
@Observable
@MainActor
final class AudioController {
    let store = AudioStore()

    /// The verse being read aloud, or nil when nothing is loaded.
    private(set) var nowPlaying: VerseRef?
    private(set) var nowPlayingVoice: Voice?
    private(set) var isPlaying = false
    private(set) var download: DownloadState?
    private(set) var error: String?
    private(set) var downloadedBytes: Int64 = 0

    /// Called when playback moves to another chapter, so the reader can follow along.
    @ObservationIgnored var onChapterChange: ((_ from: VerseRef?, _ to: VerseRef) -> Void)?

    @ObservationIgnored private let bible: () -> Bible?
    @ObservationIgnored private let player = AVQueuePlayer()
    /// The chapters queued in the player, in order, and the item playing each.
    @ObservationIgnored private var queue: [(item: AVPlayerItem, chapter: ChapterID, voice: Voice)] = []
    @ObservationIgnored private var playTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    init(bible: @escaping () -> Bible?) {
        self.bible = bible
        player.actionAtItemEnd = .advance
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateNowPlaying() }
        }
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            Task { @MainActor in
                self?.isPlaying = playing
                self?.updateNowPlaying()
            }
        })
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.itemEnded(item) }
        }
        setUpRemoteCommands()
        refreshDownloadedBytes()
    }

    /// Plays from `ref` to the end of its book (then carries on into the next). First checks the
    /// release's manifest: a book not on the device is downloaded, and one with newer audio
    /// available is updated. Without a connection, a book already on the device plays as it is.
    func playFrom(_ ref: VerseRef, voice: Voice) {
        playTask?.cancel()
        error = nil
        playTask = Task { [weak self] in
            guard let self, let b = self.bible() else { return }
            let book = ref.book
            let have = store.isDownloaded(voice, book)
            let latest = await store.fetchManifest()?[store.zipName(voice, book)]
            if Task.isCancelled { return }
            let outdated = have && latest.map { $0.version > self.store.installedVersion(voice, book) } == true
            if !have || outdated {
                download = DownloadState(voice: voice, book: book, progress: 0, updating: have)
                do {
                    try await store.download(voice, book, expected: latest) { p in
                        Task { @MainActor in
                            if self.download != nil { self.download?.progress = p }
                        }
                    }
                } catch is CancellationError {
                    download = nil
                    return
                } catch {
                    download = nil
                    if Task.isCancelled { return }
                    // An update that fails just means playing the copy already on the device.
                    if !have {
                        self.error = "Couldn't download \(b.books[book].name): \(error.localizedDescription)"
                        return
                    }
                }
                download = nil
                refreshDownloadedBytes()
            }
            if Task.isCancelled { return }
            let timings = store.timings(voice, book)
            let chapters = Array(ref.chapter...b.books[book].chapters.count)
            queue = chapters.map { c in
                let asset = AVURLAsset(url: self.store.chapterFile(voice, book, c),
                                       options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                return (AVPlayerItem(asset: asset), ChapterID(book: book, chapter: c), voice)
            }
            player.removeAllItems()
            for entry in queue { player.insert(entry.item, after: nil) }
            // Verse 1 starts at 0 so the chapter announcement is heard too.
            let startMs = ref.verse <= 1 ? 0 : (timings[ref.chapter].flatMap { $0.indices.contains(ref.verse - 1) ? $0[ref.verse - 1] : nil } ?? 0)
            _ = await player.seek(to: CMTime(value: CMTimeValue(startMs), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
            if Task.isCancelled { return }
            activateSession()
            player.play()
            updateNowPlaying()
        }
    }

    func togglePause() {
        if player.timeControlStatus == .paused {
            activateSession()
            player.play()
        } else {
            player.pause()
        }
    }

    func stop() {
        playTask?.cancel()
        download = nil
        error = nil
        player.pause()
        player.removeAllItems()
        queue = []
        nowPlaying = nil
        nowPlayingVoice = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func clearError() { error = nil }

    func deleteAll() {
        stop()
        let store = store
        Task.detached {
            store.deleteAll()
            await MainActor.run { self.refreshDownloadedBytes() }
        }
    }

    private func refreshDownloadedBytes() {
        let store = store
        Task.detached {
            let bytes = store.downloadedBytes()
            await MainActor.run { self.downloadedBytes = bytes }
        }
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
    }

    /// At the end of the last queued chapter, carry on into the next book.
    private func itemEnded(_ item: AVPlayerItem?) {
        guard let item, let last = queue.last, last.item === item, let b = bible() else { return }
        if last.chapter.book + 1 < b.books.count {
            playFrom(VerseRef(book: last.chapter.book + 1, chapter: 1, verse: 1), voice: last.voice)
        } else {
            stop()
        }
    }

    private func updateNowPlaying() {
        guard let item = player.currentItem, let entry = queue.first(where: { $0.item === item }) else {
            // Nothing queued any more (and nothing on its way): clear the player bar.
            if player.items().isEmpty && download == nil && nowPlaying != nil {
                nowPlaying = nil
                nowPlayingVoice = nil
            }
            return
        }
        let pos = Int(max(0, item.currentTime().seconds) * 1000)
        let starts = store.timings(entry.voice, entry.chapter.book)[entry.chapter.chapter] ?? []
        var verse = 1
        for (i, s) in starts.enumerated() { if s <= pos { verse = i + 1 } else { break } }
        let ref = VerseRef(book: entry.chapter.book, chapter: entry.chapter.chapter, verse: verse)
        let previous = nowPlaying
        if ref != previous {
            nowPlaying = ref
            if previous?.chapterID != ref.chapterID { onChapterChange?(previous, ref) }
        }
        nowPlayingVoice = entry.voice
        publishNowPlayingInfo(entry: entry, item: item)
    }

    // MARK: Lock screen and Control Center

    private func publishNowPlayingInfo(entry: (item: AVPlayerItem, chapter: ChapterID, voice: Voice), item: AVPlayerItem) {
        guard let b = bible() else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: b.label(entry.chapter),
            MPMediaItemPropertyArtist: "King James Version · \(entry.voice.label)",
            MPMediaItemPropertyAlbumTitle: b.books[entry.chapter.book].name,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, item.currentTime().seconds),
            MPNowPlayingInfoPropertyPlaybackRate: player.timeControlStatus == .paused ? 0.0 : 1.0,
        ]
        let duration = item.duration.seconds
        if duration.isFinite { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setUpRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.queue.isEmpty else { return .noActionableNowPlayingItem }
                self.activateSession(); self.player.play(); return .success
            }
        }
        c.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePause() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.advanceToNextItem() }
            return .success
        }
        c.previousTrackCommand.isEnabled = false
    }
}
