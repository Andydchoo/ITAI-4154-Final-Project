import Foundation
import ImageIO
import os

/// Where the artwork of an item comes from, in order:
/// 1. the artwork stored with a pinned download (works offline, never evicted),
/// 2. the disk cache (works offline until evicted or purged by iOS),
/// 3. the server, through the current account's verified connection; the result is cached.
///
/// Concurrent requests for the same image share one load. Failures aren't remembered: a
/// later request (e.g. after the connection came back) tries the server again. Only bytes
/// ImageIO recognizes as an image are cached.
public actor ArtworkPipeline {
    /// Fetches the image from the server; nil when the server has none.
    public typealias Fetch = @Sendable (ArtworkRequest) async throws -> Data?
    /// A pinned download's artwork file for the request's item, if any.
    public typealias PinnedFile = @Sendable (ArtworkRequest) async -> URL?

    public let cache: ArtworkDiskCache
    private let fetch: Fetch
    private let pinned: PinnedFile
    private var inFlight: [String: Task<Data?, Never>] = [:]
    private static let logger = Logger.finMusic("artwork")

    public init(cache: ArtworkDiskCache, pinned: @escaping PinnedFile, fetch: @escaping Fetch) {
        self.cache = cache
        self.pinned = pinned
        self.fetch = fetch
    }

    public func data(for request: ArtworkRequest) async -> Data? {
        let key = request.cacheKey
        if let running = inFlight[key] {
            return await running.value
        }
        let task = Task { await self.load(request) }
        inFlight[key] = task
        let data = await task.value
        inFlight[key] = nil
        return data
    }

    private func load(_ request: ArtworkRequest) async -> Data? {
        if let url = await pinned(request),
           let data = try? await Self.read(url), Self.isImage(data) {
            return data
        }
        if let data = await cache.data(for: request) {
            return data
        }
        do {
            guard let data = try await fetch(request), Self.isImage(data) else { return nil }
            await cache.store(data, for: request)
            return data
        } catch {
            Self.logger.debug("Artwork fetch failed: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
    }

    @concurrent
    private static func read(_ url: URL) async throws -> Data {
        try Data(contentsOf: url)
    }

    /// Whether ImageIO recognizes the bytes as an image (an HTML error page isn't one).
    static func isImage(_ data: Data) -> Bool {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetType(source) != nil && CGImageSourceGetCount(source) > 0
    }
}

extension ArtworkRequest.Size {
    /// The smallest cached size that covers `points` at the screen's `scale`, so a 48 pt row
    /// at 3× gets 144 px and a 170 pt tile gets 720 px. Larger than every size: `.header`.
    public static func fitting(points: Double, scale: Double) -> Self {
        let pixels = points * scale
        return allCases.first { Double($0.rawValue) >= pixels.rounded(.down) } ?? .header
    }
}

/// The artwork of an item as the UI asks for it: the item whose image it is and its tag.
/// Songs use their album's image (`AlbumPrimaryImageTag`), or their own without an album.
public struct ArtworkItem: Hashable, Sendable {
    public let itemID: String
    public let tag: String?

    public init(itemID: String, tag: String?) {
        self.itemID = itemID
        self.tag = tag
    }

    public func request(serverID: String, size: ArtworkRequest.Size) -> ArtworkRequest? {
        ArtworkRequest(serverID: serverID, itemID: itemID, tag: tag, size: size)
    }
}

extension Track {
    public var artwork: ArtworkItem { ArtworkItem(itemID: albumID ?? id, tag: imageTag) }
}

extension Album {
    public var artwork: ArtworkItem { ArtworkItem(itemID: id, tag: imageTag) }
}

extension Artist {
    public var artwork: ArtworkItem { ArtworkItem(itemID: id, tag: imageTag) }
}

extension Playlist {
    public var artwork: ArtworkItem { ArtworkItem(itemID: id, tag: imageTag) }
}
