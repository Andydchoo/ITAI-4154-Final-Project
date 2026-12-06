import Foundation

/// What survives a relaunch: the queue (with each song's metadata, including its
/// normalization gain, so it works offline) and the position in the current song.
/// Never holds a URL or a token.
public struct PlaybackSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var queue: PlaybackQueue
    /// Seconds into the current song.
    public var position: Double
    public var savedAt: Date

    public init(queue: PlaybackQueue, position: Double, savedAt: Date = .now) {
        version = Self.currentVersion
        self.queue = queue
        self.position = position.isFinite ? max(position, 0) : 0
        self.savedAt = savedAt
    }
}

/// Saves and restores the playback snapshot of each account, at
/// `<base>/<server>/<user>.json` with `<base>` = `<Application Support>/JellyfinMusic/Playback`
/// resolved at runtime. Path components come only from normalized IDs (or their SHA-256),
/// like the library store.
///
/// An actor because it owns the files: writes happen in call order, off the main actor, so
/// an older snapshot can never overwrite a newer one.
public actor PlaybackStateStore {
    public nonisolated let baseDirectory: URL

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    public static func applicationSupport() throws -> PlaybackStateStore {
        PlaybackStateStore(baseDirectory: try AppDirectories.applicationSupport().appending(path: "Playback", directoryHint: .isDirectory))
    }

    public nonisolated func fileURL(for scope: LibraryScope) -> URL {
        baseDirectory
            .appending(path: JellyfinID.pathComponent(scope.serverID), directoryHint: .isDirectory)
            .appending(path: JellyfinID.pathComponent(scope.userID) + ".json")
    }

    /// Nil when nothing was saved, or the file is unreadable or from a newer app version
    /// (playback then starts empty; the library is unaffected).
    public func load(_ scope: LibraryScope) -> PlaybackSnapshot? {
        guard let data = try? Data(contentsOf: fileURL(for: scope)),
              let snapshot = try? JSONDecoder().decode(PlaybackSnapshot.self, from: data),
              snapshot.version <= PlaybackSnapshot.currentVersion
        else { return nil }
        return snapshot.queue.isEmpty ? nil : snapshot
    }

    /// Writes atomically with `completeUntilFirstUserAuthentication`, so a locked phone can
    /// still save while playing in the background. The folder is excluded from backups
    /// the queue only names songs of the library database, which isn't backed up.
    public func save(_ snapshot: PlaybackSnapshot, for scope: LibraryScope) throws {
        let url = fileURL(for: scope)
        guard !snapshot.queue.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? AppDirectories.excludeFromBackup(baseDirectory)
        try AppDirectories.writeProtected(JSONEncoder().encode(snapshot), to: url)
    }

    /// Deletes the snapshots of all accounts of a removed server.
    public func deleteData(serverID: String) {
        let directory = baseDirectory.appending(path: JellyfinID.pathComponent(JellyfinID.normalize(serverID)), directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
    }
}
