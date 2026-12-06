import JellyfinMusicCore
import os
import SwiftUI
import UIKit

/// Artwork for every screen and the Lock Screen: decoded, downsampled images in memory over
/// the package's `ArtworkPipeline` (pinned artwork → 500 MB disk cache in Caches → server).
/// Decoding runs off the main thread; at most `memoryLimit` bytes of bitmaps stay in memory.
@MainActor
final class ArtworkStore {
    struct Decoded: Sendable {
        let image: UIImage
        let palette: ArtworkPalette?
    }

    static let memoryLimit = 64 * 1_024 * 1_024

    private let coordinator: PlaybackCoordinator
    private let memory = NSCache<NSString, Box>()
    private var pipeline: ArtworkPipeline!
    let cache: ArtworkDiskCache
    /// Pinned artwork of the signed-in account (set once downloads exist).
    var pinnedArtwork: (@MainActor (_ itemID: String, _ scope: LibraryScope) -> URL?)?

    private final class Box {
        let decoded: Decoded
        init(_ decoded: Decoded) { self.decoded = decoded }
    }

    init(coordinator: PlaybackCoordinator, cacheBase: URL, limit: Int64) {
        self.coordinator = coordinator
        cache = ArtworkDiskCache(base: cacheBase, limit: limit)
        memory.totalCostLimit = Self.memoryLimit
        pipeline = ArtworkPipeline(
            cache: cache,
            pinned: { [weak self] request in await self?.pinnedURL(request) },
            fetch: { [coordinator] request in try await coordinator.fetchArtwork(request) }
        )
    }

    /// See `PlaybackCoordinator.connectionRevision`; views ask again when it changes.
    var connectionRevision: Int { coordinator.connectionRevision }

    /// The server whose artwork is shown (the signed-in account's).
    var serverID: String? { coordinator.scope?.serverID }

    func cached(_ item: ArtworkItem, size: ArtworkRequest.Size) -> Decoded? {
        guard let serverID, let request = item.request(serverID: serverID, size: size) else { return nil }
        return memory.object(forKey: request.cacheKey as NSString)?.decoded
    }

    /// The image (and, with `palette`, its colors), or nil if the item has none or it can't
    /// be loaded now (offline and not cached).
    func image(for item: ArtworkItem, size: ArtworkRequest.Size, palette: Bool = false) async -> Decoded? {
        guard let serverID, let request = item.request(serverID: serverID, size: size) else { return nil }
        let key = request.cacheKey as NSString
        if let hit = memory.object(forKey: key)?.decoded, !palette || hit.palette != nil { return hit }
        let signpost = Signposts.poi.beginInterval("Artwork")
        defer { Signposts.poi.endInterval("Artwork", signpost) }
        guard let data = await pipeline.data(for: request),
              let decoded = await Self.decode(data, maxPixelSize: size.rawValue, palette: palette)
        else { return nil }
        let cost = Int(decoded.image.size.width * decoded.image.size.height * decoded.image.scale * decoded.image.scale * 4)
        memory.setObject(Box(decoded), forKey: key, cost: cost)
        return decoded
    }

    /// For the Lock Screen and Now Playing.
    func image(for track: Track, size: ArtworkRequest.Size) async -> UIImage? {
        await image(for: track.artwork, size: size)?.image
    }

    /// The undecoded image bytes (for the widget's thumbnail), nil if unavailable now.
    func data(for track: Track, size: ArtworkRequest.Size) async -> Data? {
        guard let serverID, let request = track.artwork.request(serverID: serverID, size: size) else { return nil }
        return await pipeline.data(for: request)
    }

    func setLimit(_ limit: Int64) {
        Task { await cache.setLimit(limit) }
    }

    func removeAll() async {
        memory.removeAllObjects()
        await cache.removeAll()
    }

    func deleteData(forServer serverID: String) async {
        memory.removeAllObjects()
        await cache.deleteData(forServer: serverID)
    }

    private func pinnedURL(_ request: ArtworkRequest) -> URL? {
        guard let scope = coordinator.scope, request.serverID == JellyfinID.normalize(scope.serverID) else { return nil }
        return pinnedArtwork?(request.itemID, scope)
    }

    @concurrent
    nonisolated private static func decode(_ data: Data, maxPixelSize: Int, palette: Bool) async -> Decoded? {
        let signpost = Signposts.poi.beginInterval("Artwork decode")
        defer { Signposts.poi.endInterval("Artwork decode", signpost) }
        guard let cgImage = ArtworkDecoder.image(from: data, maxPixelSize: maxPixelSize) else { return nil }
        return Decoded(image: UIImage(cgImage: cgImage), palette: palette ? ArtworkPalette.extract(from: cgImage) : nil)
    }
}
