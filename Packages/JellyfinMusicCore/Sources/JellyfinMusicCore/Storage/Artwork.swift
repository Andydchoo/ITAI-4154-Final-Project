import CryptoKit
import Foundation

/// The artwork thumbnail cache contract. `ArtworkPipeline` and `ArtworkDiskCache` build the
/// loader, the memory cache and the LRU disk cache on top of it.
///
/// - Identity: server + item + image tag + size. The tag changes when the image changes, so
///   a new tag is a new cache entry and stale files simply age out.
/// - Location: `<Caches>/JellyfinMusic/Artwork/<server>/<item>-<tag hash>-<pixels>.jpg`,
///   stored and passed around only as `relativePath` (relative to the named base
///   `ArtworkCache.base`). Every component comes from validated IDs or a hash, never from
///   server-provided names. Disposable thumbnails live in Caches (the OS may purge them);
///   artwork of pinned downloads is stored with the pinned data.
/// - Request: `GET /Items/{itemID}/Images/Primary?tag=…&maxWidth=…&maxHeight=…&quality=90`
///   (path and keys from the official SDK's generated `GetItemImage`), sent through the
///   connection's verified alias like every other request.
public struct ArtworkRequest: Hashable, Sendable {
    /// Fixed pixel sizes, so the same artwork isn't cached at many slightly different sizes.
    public enum Size: Int, Sendable, CaseIterable {
        case row = 144
        case tile = 360
        case header = 720
    }

    public let serverID: String
    public let itemID: String
    public let tag: String
    public let size: Size

    /// Nil when the item has no artwork tag or its ID isn't a valid Jellyfin ID.
    public init?(serverID: String, itemID: String, tag: String?, size: Size) {
        guard let tag, !tag.isEmpty, JellyfinID.isValid(itemID) else { return nil }
        self.serverID = JellyfinID.normalize(serverID)
        self.itemID = itemID.lowercased()
        self.tag = tag
        self.size = size
    }

    /// Key for the in-memory cache; includes the server, so two servers never share entries.
    public var cacheKey: String { "\(serverID)/\(itemID)/\(tagHash)/\(size.rawValue)" }

    /// File path relative to `ArtworkCache.base`.
    public var relativePath: String {
        "Artwork/\(JellyfinID.pathComponent(serverID))/\(JellyfinID.pathComponent(itemID))-\(tagHash)-\(size.rawValue).jpg"
    }

    /// The image URL on a verified alias of the server.
    public func url(on alias: URL) -> URL {
        alias.appending(path: "Items/\(itemID)/Images/Primary").appending(queryItems: [
            URLQueryItem(name: "tag", value: tag),
            URLQueryItem(name: "maxWidth", value: String(size.rawValue)),
            URLQueryItem(name: "maxHeight", value: String(size.rawValue)),
            URLQueryItem(name: "quality", value: "90"),
        ])
    }

    private var tagHash: String {
        SHA256.hash(data: Data(tag.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

public enum ArtworkCache {
    /// The named base directory artwork paths are relative to: `<Caches>/JellyfinMusic`.
    public static func base() throws -> URL {
        try AppDirectories.caches()
    }

    /// Resolves a stored relative path; nil if it would leave the base directory.
    public static func resolve(_ relativePath: String, in base: URL) -> URL? {
        AppDirectories.resolve(relativePath, in: base)
    }
}
