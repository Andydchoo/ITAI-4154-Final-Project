import Foundation
import os

/// The disposable artwork cache: `<Caches>/JellyfinMusic/Artwork/…` (paths from
/// `ArtworkRequest.relativePath`), least recently used first out when it grows past its
/// budget (500 MB by default, `DownloadSettings.artworkCacheLimit`).
///
/// - Only artwork lives here. Artwork of pinned downloads is stored with the pinned data
///   (`Pinned/<server>/<user>/Artwork/…`) and never passes through this cache, so
///   eviction can't touch it.
/// - The index (path → size, last use) is rebuilt from the directory on first use; the last
///   use is the file's modification date, refreshed at most once per `touchInterval`, so
///   scrolling doesn't turn every read into a write.
/// - iOS may purge Caches at any time; a file that vanished is simply a miss.
public actor ArtworkDiskCache {
    public static let directoryName = "Artwork"
    /// Over the budget, files are removed until the cache is back under this share of it,
    /// so a full cache doesn't evict on every new image.
    static let evictionTarget = 0.9
    static let touchInterval: TimeInterval = 3_600

    struct Entry {
        var bytes: Int64
        var lastUsed: Date
    }

    private let base: URL
    private let now: @Sendable () -> Date
    public private(set) var limit: Int64
    /// Relative path → entry; nil until the directory was scanned.
    private var entries: [String: Entry]?
    private var total: Int64 = 0
    private static let logger = Logger.finMusic("artwork")

    /// `base` is the named base the relative paths start from (`ArtworkCache.base()`).
    public init(base: URL, limit: Int64, now: @escaping @Sendable () -> Date = { Date() }) {
        self.base = base
        self.limit = max(limit, 0)
        self.now = now
    }

    /// Bytes stored.
    public func usage() -> Int64 {
        loadIndex()
        return total
    }

    public func data(for request: ArtworkRequest) -> Data? {
        loadIndex()
        let path = request.relativePath
        guard var entry = entries?[path], let url = ArtworkCache.resolve(path, in: base) else { return nil }
        guard let data = try? Data(contentsOf: url) else {
            forget(path)
            return nil
        }
        let date = now()
        if date.timeIntervalSince(entry.lastUsed) >= Self.touchInterval {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
        }
        entry.lastUsed = date
        entries?[path] = entry
        return data
    }

    /// Stores the image and evicts the least recently used ones if the budget is exceeded.
    /// An image larger than the whole budget isn't stored.
    public func store(_ data: Data, for request: ArtworkRequest) {
        loadIndex()
        let path = request.relativePath
        guard Int64(data.count) <= limit, let url = ArtworkCache.resolve(path, in: base) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AppDirectories.writeProtected(data, to: url)
        } catch {
            Self.logger.error("Artwork cache write failed: \(String(describing: error), privacy: .private)")
            return
        }
        // The file's date is the last use the next launch's index starts from.
        let date = now()
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
        forget(path)
        entries?[path] = Entry(bytes: Int64(data.count), lastUsed: date)
        total += Int64(data.count)
        evictIfNeeded(keeping: path)
    }

    /// A new budget applies at once.
    public func setLimit(_ newLimit: Int64) {
        limit = max(newLimit, 0)
        loadIndex()
        evictIfNeeded(keeping: nil)
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: base.appending(path: Self.directoryName, directoryHint: .isDirectory))
        entries = [:]
        total = 0
    }

    /// Removes one server's artwork (the server was removed from the app).
    public func deleteData(forServer serverID: String) {
        loadIndex()
        let prefix = "\(Self.directoryName)/\(JellyfinID.pathComponent(JellyfinID.normalize(serverID)))/"
        for path in (entries ?? [:]).keys where path.hasPrefix(prefix) {
            delete(path)
        }
        try? FileManager.default.removeItem(at: base.appending(path: prefix, directoryHint: .isDirectory))
    }

    // MARK: - Index

    private func loadIndex() {
        guard entries == nil else { return }
        var found: [String: Entry] = [:]
        var sum: Int64 = 0
        let root = base.appending(path: Self.directoryName, directoryHint: .isDirectory)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let basePath = base.standardizedFileURL.path(percentEncoded: false)
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) {
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                let path = url.standardizedFileURL.path(percentEncoded: false)
                guard path.hasPrefix(basePath) else { continue }
                let relative = String(path.dropFirst(basePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                guard ArtworkCache.resolve(relative, in: base) != nil else { continue }
                let bytes = Int64(values.fileSize ?? 0)
                found[relative] = Entry(bytes: bytes, lastUsed: values.contentModificationDate ?? .distantPast)
                sum += bytes
            }
        }
        entries = found
        total = sum
        evictIfNeeded(keeping: nil)
    }

    private func evictIfNeeded(keeping kept: String?) {
        guard total > limit, let entries else { return }
        let target = Int64(Double(limit) * Self.evictionTarget)
        // Oldest first; ties by path so the order is deterministic.
        let order = entries.filter { $0.key != kept }.sorted {
            $0.value.lastUsed != $1.value.lastUsed ? $0.value.lastUsed < $1.value.lastUsed : $0.key < $1.key
        }
        for (path, _) in order {
            guard total > target else { break }
            delete(path)
        }
        if total > limit, let kept {
            delete(kept)
        }
    }

    private func delete(_ path: String) {
        if let url = ArtworkCache.resolve(path, in: base) {
            try? FileManager.default.removeItem(at: url)
        }
        forget(path)
    }

    private func forget(_ path: String) {
        if let entry = entries?.removeValue(forKey: path) {
            total -= entry.bytes
        }
    }
}
