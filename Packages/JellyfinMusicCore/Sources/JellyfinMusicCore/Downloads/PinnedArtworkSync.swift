import Foundation

/// The album artwork of pinned songs, stored next to them (720 px) so it shows offline:
/// which covers are missing, the request for one, and the commit of a fetched file (status →
/// move → protect → row). Artwork no pinned song needs anymore is deleted.
///
/// Not `Sendable`: it works on the download manager's database connection, inside the
/// manager's actor. Every step is synchronous; the manager runs the transfers between them.
struct PinnedArtworkSync {
    /// A cover to fetch: the transfer and where its file goes.
    struct Fetch {
        let itemID: String
        let key: String
        let request: URLRequest
        let relativePath: String
        let destination: URL
    }

    let db: DownloadDatabase
    let location: DownloadLocation
    let scope: LibraryScope

    /// Deletes the artwork no pinned song needs anymore and lists the covers that are needed
    /// but not stored, in a stable order.
    func removeUnneeded() throws -> (removed: Bool, missing: [(itemID: String, tag: String)]) {
        let needed = try db.artworkOfPinnedSongs()
        let stored = try db.artworkRows()
        let unneeded = stored.filter { needed[$0.itemID] == nil }
        for row in unneeded {
            if let url = location.resolve(row.relativePath), DownloadLocation.partition(of: row.relativePath) == .pinned {
                try? FileManager.default.removeItem(at: url)
            }
        }
        try db.deleteArtworkRows(unneeded.map(\.itemID))
        let have = Set(stored.map(\.itemID))
        let missing = needed.sorted(by: { $0.key < $1.key }).filter { !have.contains($0.key) }.map { (itemID: $0.key, tag: $0.value) }
        return (!unneeded.isEmpty, missing)
    }

    /// The transfer for one missing cover; nil when the source has no request for it.
    func fetch(_ item: (itemID: String, tag: String), from source: any DownloadSource) throws -> Fetch? {
        guard let request = try source.artworkRequest(itemID: item.itemID, tag: item.tag),
              let relative = DownloadLocation.artworkPath(scope: scope, itemID: item.itemID), let final = location.resolve(relative)
        else { return nil }
        let key = DownloadKey.artworkPrefix(scope) + JellyfinID.pathComponent(JellyfinID.normalize(item.itemID))
        return Fetch(itemID: item.itemID, key: key, request: request, relativePath: relative, destination: final)
    }

    /// Keeps a fetched cover: only a 200 answer with content, for a cover still needed. The
    /// file is moved into place and protected, then recorded. False when it was discarded.
    func store(_ response: DownloadedResponse, for fetch: Fetch) throws -> Bool {
        guard response.status == 200, DownloadLocation.size(of: response.file) > 0,
              try db.artworkOfPinnedSongs()[fetch.itemID] != nil
        else {
            discard(response)
            return false
        }
        let final = fetch.destination
        try FileManager.default.createDirectory(at: final.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: final)
        try FileManager.default.moveItem(at: response.file, to: final)
        try DownloadLocation.protect(final)
        try db.setArtwork(itemID: fetch.itemID, relativePath: fetch.relativePath, bytes: DownloadLocation.size(of: final))
        return true
    }

    /// Deletes a fetched file that isn't kept.
    func discard(_ response: DownloadedResponse) {
        try? FileManager.default.removeItem(at: response.file)
    }
}
