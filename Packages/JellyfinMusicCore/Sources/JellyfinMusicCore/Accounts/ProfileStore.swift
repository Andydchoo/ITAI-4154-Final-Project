import Foundation
import Synchronization

/// Persists the `ServerRegistry` (no secrets).
public protocol ProfileStore: Sendable {
    /// Nil when nothing was ever saved, e.g. on a fresh install.
    func load() throws -> ServerRegistry?
    func save(_ registry: ServerRegistry) throws
}

/// JSON file at `<Application Support>/JellyfinMusic/servers.json`. The location is
/// resolved at runtime, never stored.
public struct FileProfileStore: ProfileStore {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func applicationSupport() throws -> FileProfileStore {
        FileProfileStore(fileURL: try AppDirectories.applicationSupport().appending(path: "servers.json"))
    }

    public func load() throws -> ServerRegistry? {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return nil }
        return try JSONDecoder().decode(ServerRegistry.self, from: Data(contentsOf: fileURL))
    }

    public func save(_ registry: ServerRegistry) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(registry).write(
            to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }
}

/// In-memory store for tests and previews.
public final class InMemoryProfileStore: ProfileStore {
    private let registry: Mutex<ServerRegistry?>

    public init(_ registry: ServerRegistry? = nil) {
        self.registry = Mutex(registry)
    }

    public func load() throws -> ServerRegistry? {
        registry.withLock { $0 }
    }

    public func save(_ registry: ServerRegistry) throws {
        self.registry.withLock { $0 = registry }
    }
}
