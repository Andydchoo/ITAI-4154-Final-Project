import Foundation

/// One library database: a writer for sync and a reader for the UI, on separate connections.
public final class LibraryStore: Sendable {
    public let scope: LibraryScope
    public let writer: LibraryWriter
    public let reader: LibraryReader
    /// The database file (resolved at runtime; never stored).
    let url: URL

    private init(scope: LibraryScope, url: URL, writer: LibraryWriter, reader: LibraryReader) {
        self.scope = scope
        self.url = url
        self.writer = writer
        self.reader = reader
    }

    /// Opens (creating or migrating) the database of `scope`. The database caches server
    /// data, but it also holds downloads, listening history and unsent edits, so it is deleted
    /// and rebuilt empty only when it is unusable: a corrupt file, or one written by a newer
    /// app version. Any other failure (a locked file, an I/O error, no space) propagates and
    /// leaves the file alone.
    public static func open(_ scope: LibraryScope, in location: LibraryLocation) throws -> LibraryStore {
        try location.prepare(for: scope)
        let url = location.databaseURL(for: scope)
        let writer: LibraryWriter
        do {
            writer = try LibraryWriter(url: url)
        } catch let error where shouldRebuild(after: error) {
            LibraryLocation.deleteDatabase(at: url)
            writer = try LibraryWriter(url: url)
        }
        return LibraryStore(scope: scope, url: url, writer: writer, reader: try LibraryReader(url: url))
    }

    /// Only an unusable file is rebuilt; every other error keeps the data on disk.
    static func shouldRebuild(after error: any Error) -> Bool {
        if let schema = error as? LibrarySchema.Error, case .newerVersion = schema { return true }
        return (error as? SQLiteError)?.isCorruptDatabase ?? false
    }
}
