import Foundation

/// The range fetcher's cache: one file with a random name (`<UUID>.rangecache`, nothing the
/// server sent) in the folder the caller gives. Bytes are written at their place in the song, so the parts that
/// haven't arrived stay holes and take no space. Which bytes are there is the fetcher's
/// `ByteRangeSet`; the file itself doesn't know.
///
/// Owned by one `RangeFetcher` and used only on its actor. Part of the playback engine proof
/// (Phase 33).
final class SparseCacheFile {
    static let fileExtension = "rangecache"

    let url: URL
    private var handle: FileHandle?

    /// Creates the folder if it is missing and an empty file in it. On iOS the file stays
    /// readable and writable with the screen locked (protection until the first unlock).
    init(in folder: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(UUID().uuidString).\(Self.fileExtension)", directoryHint: .notDirectory)
        #if os(iOS)
        let attributes: [FileAttributeKey: Any]? = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        let attributes: [FileAttributeKey: Any]? = nil
        #endif
        guard manager.createFile(atPath: url.path(percentEncoded: false), contents: nil, attributes: attributes) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            handle = try FileHandle(forUpdating: url)
        } catch {
            try? manager.removeItem(at: url)
            throw error
        }
        self.url = url
    }

    deinit {
        try? handle?.close()
    }

    func write(_ data: Data, at offset: Int64) throws {
        guard let handle else { throw CocoaError(.fileWriteUnknown) }
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: data)
    }

    /// The bytes of `range`; throws when the file has fewer (the caller asks only for cached ranges).
    func read(_ range: Range<Int64>) throws -> Data {
        let count = Int(range.upperBound - range.lowerBound)
        guard count > 0 else { return Data() }
        guard let handle else { throw CocoaError(.fileReadUnknown) }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    /// Closes and deletes the file. Nothing is kept.
    func remove() {
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: url)
    }

    /// Whether `name` is one this type gives: exactly `<UUID>.rangecache`.
    static func isCacheFileName(_ name: String) -> Bool {
        let suffix = "." + fileExtension
        guard name.hasSuffix(suffix) else { return false }
        let stem = String(name.dropLast(suffix.count))
        guard let uuid = UUID(uuidString: stem) else { return false }
        return uuid.uuidString == stem
    }

    /// Deletes the cache files in `folder`: regular files (not folders, not links) named exactly
    /// `<UUID>.rangecache`, so a wrong folder loses nothing else. A missing folder is already empty.
    static func removeAll(in folder: URL) throws {
        let manager = FileManager.default
        let path = folder.path(percentEncoded: false)
        guard manager.fileExists(atPath: path) else { return }
        for name in try manager.contentsOfDirectory(atPath: path) where isCacheFileName(name) {
            let file = folder.appending(path: name, directoryHint: .notDirectory)
            let type = try manager.attributesOfItem(atPath: file.path(percentEncoded: false))[.type] as? FileAttributeType
            guard type == .typeRegular else { continue }
            try manager.removeItem(at: file)
        }
    }
}
