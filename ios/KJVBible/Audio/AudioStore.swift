import CryptoKit
import Foundation

/// One zip's entry in the release's manifest.json (see tools/audio_manifest.py).
struct ManifestEntry: Decodable {
    let version: Int
    let sha256: String
    let size: Int64?
}

/// Chapter recordings, downloaded one book at a time as `<voice>_<BB>.zip` (BB = 01..66). Each zip
/// holds `CCC.mp3` per chapter and `timings.tsv` with `chapter<TAB>verse<TAB>start_ms` lines.
/// Books are unpacked to `Application Support/audio/<voice>/<BB>/`, with `version.txt` recording
/// the manifest version that was downloaded. Same layout and rules as the Android app.
final class AudioStore {
    private let root: URL
    private let fm = FileManager.default
    private var timingCache = [String: [Int: [Int]]]()
    private let lock = NSLock()

    init() {
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("audio", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Keep the audio out of iCloud backups: it can always be downloaded again.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var r = root
        try? r.setResourceValues(values)
    }

    private func bookDir(_ voice: Voice, _ book: Int) -> URL {
        root.appendingPathComponent(voice.rawValue).appendingPathComponent(String(format: "%02d", book + 1))
    }

    func zipName(_ voice: Voice, _ book: Int) -> String { "\(voice.rawValue)_\(String(format: "%02d", book + 1)).zip" }

    /// timings.tsv is moved into place last, so its presence means the book is complete.
    func isDownloaded(_ voice: Voice, _ book: Int) -> Bool {
        fm.fileExists(atPath: bookDir(voice, book).appendingPathComponent("timings.tsv").path)
    }

    func chapterFile(_ voice: Voice, _ book: Int, _ chapter: Int) -> URL {
        bookDir(voice, book).appendingPathComponent(String(format: "%03d.mp3", chapter))
    }

    /// The manifest version of a downloaded book (1 if it has no version file).
    func installedVersion(_ voice: Voice, _ book: Int) -> Int {
        let url = bookDir(voice, book).appendingPathComponent("version.txt")
        return (try? String(contentsOf: url, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
    }

    /// Verse start times in ms for each chapter of `book`; index 0 is verse 1.
    func timings(_ voice: Voice, _ book: Int) -> [Int: [Int]] {
        let key = "\(voice.rawValue)/\(book)"
        lock.lock(); defer { lock.unlock() }
        if let cached = timingCache[key] { return cached }
        let url = bookDir(voice, book).appendingPathComponent("timings.tsv")
        var out = [Int: [Int]]()
        for line in ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline) {
            let p = line.split(separator: "\t").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard p.count == 3, p[1] >= 1 else { continue }
            var arr = out[p[0]] ?? []
            while arr.count < p[1] { arr.append(0) }
            arr[p[1] - 1] = p[2]
            out[p[0]] = arr
        }
        timingCache[key] = out
        return out
    }

    /// The release's list of zips and their current versions, or nil when it can't be fetched
    /// (no connection, or a release without one). Short timeouts: this runs before playback starts.
    func fetchManifest() async -> [String: ManifestEntry]? {
        struct Manifest: Decodable { let files: [String: ManifestEntry] }
        var request = URLRequest(url: audioBaseURL.appendingPathComponent("manifest.json"))
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONDecoder().decode(Manifest.self, from: data))?.files
    }

    /// Downloads and unpacks one book, reporting progress from 0 to 1. Cancellable. When `expected`
    /// is known, the zip must match its checksum. A book already on the device is only replaced once
    /// the new copy has arrived complete, so a failed update leaves the old copy playable.
    func download(_ voice: Voice, _ book: Int, expected: ManifestEntry?,
                  progress: @escaping @Sendable (Double) -> Void) async throws {
        let zip = try await Downloader.fetch(audioBaseURL.appendingPathComponent(zipName(voice, book)),
                                             expectedSize: expected?.size, progress: progress)
        defer { try? fm.removeItem(at: zip) }
        try Task.checkCancellation()

        if let expected {
            let hex = try sha256(of: zip)
            guard hex.caseInsensitiveCompare(expected.sha256) == .orderedSame else {
                throw StoredZip.Error(message: "the download was damaged (checksum mismatch)")
            }
        }

        let target = bookDir(voice, book)
        let tmp = target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + ".part")
        try? fm.removeItem(at: tmp)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        do {
            var gotTimings = false
            try StoredZip.extract(zip) { name, bytes in
                // Only the expected flat names, so nothing can be written outside the book folder.
                guard name.range(of: #"^(\d{3}\.mp3|timings\.tsv)$"#, options: .regularExpression) != nil else { return }
                let out = name == "timings.tsv" ? "timings.tsv.new" : name
                try bytes.write(to: tmp.appendingPathComponent(out))
                if name == "timings.tsv" { gotTimings = true }
            }
            guard gotTimings else { throw StoredZip.Error(message: "the download had no verse timings") }
            try "\(expected?.version ?? 1)\n".write(to: tmp.appendingPathComponent("version.txt"), atomically: true, encoding: .utf8)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: tmp, to: target)
            try fm.moveItem(at: target.appendingPathComponent("timings.tsv.new"), to: target.appendingPathComponent("timings.tsv"))
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        lock.withLock { timingCache["\(voice.rawValue)/\(book)"] = nil }
    }

    private func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func downloadedBytes() -> Int64 {
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    func deleteAll() {
        for item in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: item)
        }
        lock.lock(); timingCache.removeAll(); lock.unlock()
    }
}

/// A file download with progress, as async/await. The finished file is moved to a temporary
/// location the caller owns.
private final class Downloader: NSObject, URLSessionDownloadDelegate {
    private var continuation: CheckedContinuation<URL, Error>?
    private let progress: @Sendable (Double) -> Void
    private let expectedSize: Int64?
    private var lastPercent = -1

    private init(expectedSize: Int64?, progress: @escaping @Sendable (Double) -> Void) {
        self.expectedSize = expectedSize
        self.progress = progress
    }

    static func fetch(_ url: URL, expectedSize: Int64?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let d = Downloader(expectedSize: expectedSize, progress: progress)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: config, delegate: d, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                d.continuation = c
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (expectedSize ?? 0)
        guard total > 0 else { return }
        let pct = Int(min(100, totalBytesWritten * 100 / total))
        if pct != lastPercent {
            lastPercent = pct
            progress(Double(pct) / 100)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(StoredZip.Error(message: "server replied \(http.statusCode)")))
            return
        }
        // The system deletes `location` when this returns, so move it first.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            finish(.success(keep))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        guard let c = continuation else { return }
        continuation = nil
        c.resume(with: result)
    }
}
