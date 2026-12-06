import CryptoKit
import Foundation

/// Whose library a store holds: one Jellyfin server and one account on it. Every local
/// metadata record belongs to exactly one scope; scopes never share a database.
public struct LibraryScope: Hashable, Sendable {
    public let serverID: String
    public let userID: String

    public init(serverID: String, userID: String) {
        self.serverID = JellyfinID.normalize(serverID)
        self.userID = JellyfinID.normalize(userID)
    }

    /// The fixture library used by previews and UI tests.
    public static let sample = LibraryScope(serverID: "sample", userID: "sample")
}

/// Where library databases live: `<base>/<server>/<user>.sqlite`, with `<base>` resolved at
/// runtime (never stored). Path components come only from normalized IDs; anything that
/// isn't plain hex is replaced by its SHA-256, so server strings can't shape a path.
public struct LibraryLocation: Sendable {
    public let baseDirectory: URL

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    /// `<Application Support>/JellyfinMusic/Library`.
    public static func applicationSupport() throws -> LibraryLocation {
        LibraryLocation(baseDirectory: try AppDirectories.applicationSupport().appending(path: "Library", directoryHint: .isDirectory))
    }

    public func databaseURL(for scope: LibraryScope) -> URL {
        serverDirectory(scope.serverID).appending(path: JellyfinID.pathComponent(scope.userID) + ".sqlite")
    }

    func serverDirectory(_ serverID: String) -> URL {
        baseDirectory.appending(path: JellyfinID.pathComponent(JellyfinID.normalize(serverID)), directoryHint: .isDirectory)
    }

    /// Creates the directories for `scope`. Metadata can always be synced again, so it is
    /// excluded from backups. Files keep the iOS default protection
    /// (`completeUntilFirstUserAuthentication`), so a locked phone can still read them.
    func prepare(for scope: LibraryScope) throws {
        let directory = serverDirectory(scope.serverID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try AppDirectories.excludeFromBackup(baseDirectory)
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path
        )
        #endif
    }

    /// Deletes every account's library of one server (used when the server is removed).
    public func deleteData(serverID: String) throws {
        let directory = serverDirectory(serverID)
        if FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// Deletes one database and its WAL side files.
    static func deleteDatabase(at url: URL) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(filePath: url.path(percentEncoded: false) + suffix))
        }
    }

}
