import Foundation

/// Reads and writes the widget snapshot and its artwork thumbnail in one folder of the App
/// Group container: `<container>/Library/Application Support/Widget/WidgetSnapshot.json` and
/// `Artwork-<16 hex>.jpg`. Under `Library` because `devicectl` only reads `Library`,
/// `Documents` and `tmp` of a container, which lets the file be checked on an iPhone.
/// File names are fixed or come from a hash, never from server text. Writes are atomic (a
/// widget never reads half a file) with `completeUntilFirstUserAuthentication`, so a widget
/// can read them while the iPhone is locked, but not before its first unlock after a restart.
public struct WidgetSnapshotStore: Sendable {
    public static let fileName = "WidgetSnapshot.json"
    public static let folderName = "Widget"
    /// The folder inside the App Group container.
    public static let containerPath = "Library/Application Support/" + folderName

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The folder in the App Group container; nil without the App Group entitlement.
    public init?(container: URL?) {
        guard let container else { return nil }
        self.init(directory: container.appending(path: Self.containerPath, directoryHint: .isDirectory))
    }

    public enum ReadResult: Equatable, Sendable {
        case snapshot(WidgetSnapshot)
        /// The app hasn't written one (yet), or no App Group.
        case missing
        /// It exists but can't be read: before the first unlock (data protection), or damaged.
        case unreadable
        /// Written by another schema version.
        case incompatible(version: Int)
    }

    private var snapshotURL: URL { directory.appending(path: Self.fileName) }

    public func read() -> ReadResult {
        let data: Data
        do {
            data = try Data(contentsOf: snapshotURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .missing
        } catch {
            return .unreadable
        }
        struct Header: Decodable { let schemaVersion: Int }
        guard let header = try? Self.decoder.decode(Header.self, from: data) else { return .unreadable }
        guard header.schemaVersion == WidgetSnapshot.currentSchemaVersion else {
            return .incompatible(version: header.schemaVersion)
        }
        guard let snapshot = try? Self.decoder.decode(WidgetSnapshot.self, from: data) else { return .unreadable }
        return .snapshot(snapshot)
    }

    /// Writes the thumbnail (if given and not there yet), then the snapshot, then removes
    /// thumbnails it no longer names. A widget reading between the steps sees the old
    /// snapshot with its old thumbnail, or the new one with the new. The folder is excluded
    /// from backups: it only mirrors what the app is playing.
    public func write(_ snapshot: WidgetSnapshot, artwork: Data? = nil) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let name = snapshot.nowPlaying?.artwork
        if let name {
            guard Self.isArtworkName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
            if let artwork, !FileManager.default.fileExists(atPath: directory.appending(path: name).path) {
                try Self.writeAtomically(artwork, to: directory.appending(path: name))
            }
        }
        try Self.writeAtomically(try Self.encoder.encode(snapshot), to: snapshotURL)
        removeArtwork(except: name)
    }

    /// The thumbnail's location, or nil for a name that isn't one of ours.
    public func artworkURL(_ name: String?) -> URL? {
        guard let name, Self.isArtworkName(name) else { return nil }
        return directory.appending(path: name)
    }

    public func hasArtwork(_ name: String) -> Bool {
        artworkURL(name).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// Deletes the snapshot and every thumbnail.
    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// `Artwork-` + 16 lowercase hex + `.jpg`: nothing else is read or written as artwork.
    public static func isArtworkName(_ name: String) -> Bool {
        guard name.hasPrefix("Artwork-"), name.hasSuffix(".jpg") else { return false }
        let hex = name.dropFirst("Artwork-".count).dropLast(".jpg".count)
        return hex.count == 16 && hex.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    private func removeArtwork(except keep: String?) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where Self.isArtworkName(name) && name != keep {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    private static func writeAtomically(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
