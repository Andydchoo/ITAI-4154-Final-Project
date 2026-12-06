import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import JellyfinMusicCore

/// Counts server fetches and can fail or go offline.
final class FakeArtworkServer: Sendable {
    private let state = Mutex<(fetches: [String], offline: Bool, missing: Set<String>, delay: Duration)>(([], false, [], .zero))

    var fetches: [String] { state.withLock { $0.fetches } }
    func setOffline(_ offline: Bool) { state.withLock { $0.offline = offline } }
    func setMissing(_ itemID: String) { state.withLock { _ = $0.missing.insert(itemID) } }
    func setDelay(_ delay: Duration) { state.withLock { $0.delay = delay } }

    func fetch(_ request: ArtworkRequest) async throws -> Data? {
        let (offline, missing, delay) = state.withLock { state in
            state.fetches.append(request.cacheKey)
            return (state.offline, state.missing.contains(request.itemID), state.delay)
        }
        if delay > .zero { try await Task.sleep(for: delay) }
        if offline { throw URLError(.notConnectedToInternet) }
        if missing { return nil }
        return ArtworkFixtures.png(side: request.size.rawValue / 8, red: 200, green: 40, blue: 40)
    }
}

enum ArtworkFixtures {
    /// A PNG square of one color (or two halves, top and bottom).
    static func png(side: Int, red: UInt8, green: UInt8, blue: UInt8, bottom: (UInt8, UInt8, UInt8)? = nil) -> Data {
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            let color = (bottom != nil && y >= side / 2) ? bottom! : (red, green, blue)
            for x in 0..<side {
                let offset = (y * side + x) * 4
                pixels[offset] = color.0
                pixels[offset + 1] = color.1
                pixels[offset + 2] = color.2
            }
        }
        let image = pixels.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}

@Suite("Artwork disk cache and pipeline")
struct ArtworkPipelineTests {
    let server = FakeLibraryServer.hex("sv", 1)

    func request(_ n: Int, size: ArtworkRequest.Size = .row, tag: String = "t") -> ArtworkRequest {
        ArtworkRequest(serverID: server, itemID: FakeLibraryServer.hex("al", n), tag: tag, size: size)!
    }

    func bytes(_ count: Int) -> Data { Data(repeating: 7, count: count) }

    @Test func storesUnderTheRelativePathAndReadsBack() async throws {
        let directory = try TemporaryDirectory()
        let cache = ArtworkDiskCache(base: directory.url, limit: 10_000)
        let image = request(1)
        await cache.store(bytes(100), for: image)
        #expect(await cache.data(for: image) == bytes(100))
        #expect(FileManager.default.fileExists(atPath: directory.url.appending(path: image.relativePath).path()))
        #expect(await cache.usage() == 100)
        // A new instance (next launch) finds it by scanning the directory.
        let reopened = ArtworkDiskCache(base: directory.url, limit: 10_000)
        #expect(await reopened.usage() == 100)
        #expect(await reopened.data(for: image) == bytes(100))
    }

    @Test func leastRecentlyUsedGoesFirstAndTheBudgetHolds() async throws {
        let directory = try TemporaryDirectory()
        let clock = TestClock()
        let cache = ArtworkDiskCache(base: directory.url, limit: 1_000, now: { clock.now })
        for n in 1...4 {
            await cache.store(bytes(250), for: request(n))
            clock.advance(by: 10)
        }
        // Reading #1 makes it the most recently used.
        _ = await cache.data(for: request(1))
        clock.advance(by: 10)
        await cache.store(bytes(250), for: request(5))
        let usage = await cache.usage()
        #expect(usage <= 1_000)
        // Over budget: evicted down to 90 %, oldest first: #2 and #3 (#1 was read).
        #expect(await cache.data(for: request(2)) == nil)
        #expect(await cache.data(for: request(3)) == nil)
        #expect(await cache.data(for: request(1)) != nil)
        #expect(await cache.data(for: request(4)) != nil)
        #expect(await cache.data(for: request(5)) != nil)
    }

    @Test func theLastUseSurvivesARelaunch() async throws {
        let directory = try TemporaryDirectory()
        let clock = TestClock()
        let cache = ArtworkDiskCache(base: directory.url, limit: 10_000, now: { clock.now })
        await cache.store(bytes(400), for: request(1))
        clock.advance(by: 10)
        await cache.store(bytes(400), for: request(2))
        clock.advance(by: 2 * ArtworkDiskCache.touchInterval)
        _ = await cache.data(for: request(1))  // written to the file's modification date
        // Next launch with a smaller budget: #2 is the least recently used.
        let reopened = ArtworkDiskCache(base: directory.url, limit: 500, now: { clock.now })
        #expect(await reopened.usage() == 400)
        #expect(await reopened.data(for: request(1)) != nil)
        #expect(await reopened.data(for: request(2)) == nil)
    }

    @Test func aSmallerBudgetEvictsAtOnceAndZeroEmptiesTheCache() async throws {
        let directory = try TemporaryDirectory()
        let cache = ArtworkDiskCache(base: directory.url, limit: 10_000)
        for n in 1...10 { await cache.store(bytes(500), for: request(n)) }
        #expect(await cache.usage() == 5_000)
        await cache.setLimit(2_000)
        #expect(await cache.usage() <= 2_000)
        await cache.setLimit(0)
        #expect(await cache.usage() == 0)
        await cache.store(bytes(1), for: request(1))
        #expect(await cache.data(for: request(1)) == nil, "nothing fits a zero budget")
    }

    @Test func aPurgedFileIsAMissNotAnError() async throws {
        let directory = try TemporaryDirectory()
        let cache = ArtworkDiskCache(base: directory.url, limit: 10_000)
        await cache.store(bytes(100), for: request(1))
        try FileManager.default.removeItem(at: directory.url.appending(path: "Artwork"))
        #expect(await cache.data(for: request(1)) == nil)
        #expect(await cache.usage() == 0)
    }

    @Test func evictionNeverLeavesTheCacheDirectory() async throws {
        let directory = try TemporaryDirectory()
        // Pinned artwork and a stray file next to the cache stay, whatever the budget.
        let pinned = directory.url.appending(path: "Pinned/a/b/Artwork/x.jpg")
        try FileManager.default.createDirectory(at: pinned.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes(5_000).write(to: pinned)
        let stray = directory.url.appending(path: "other.bin")
        try bytes(5_000).write(to: stray)
        let cache = ArtworkDiskCache(base: directory.url, limit: 1_000)
        for n in 1...5 { await cache.store(bytes(400), for: request(n)) }
        await cache.setLimit(0)
        await cache.removeAll()
        #expect(FileManager.default.fileExists(atPath: pinned.path()))
        #expect(FileManager.default.fileExists(atPath: stray.path()))
    }

    @Test func removingAServerDeletesOnlyItsArtwork() async throws {
        let directory = try TemporaryDirectory()
        let cache = ArtworkDiskCache(base: directory.url, limit: 10_000)
        let other = ArtworkRequest(serverID: FakeLibraryServer.hex("sv", 2), itemID: FakeLibraryServer.hex("al", 1), tag: "t", size: .row)!
        await cache.store(bytes(100), for: request(1))
        await cache.store(bytes(100), for: other)
        await cache.deleteData(forServer: server)
        #expect(await cache.data(for: request(1)) == nil)
        #expect(await cache.data(for: other) != nil)
        #expect(await cache.usage() == 100)
    }

    // MARK: - Pipeline

    func pipeline(_ base: URL, server: FakeArtworkServer, pinned: URL? = nil,
                  limit: Int64 = 1_000_000) -> ArtworkPipeline {
        ArtworkPipeline(
            cache: ArtworkDiskCache(base: base, limit: limit),
            pinned: { _ in pinned },
            fetch: { try await server.fetch($0) }
        )
    }

    @Test func fetchedOnceThenServedFromDiskEvenOffline() async throws {
        let directory = try TemporaryDirectory()
        let fake = FakeArtworkServer()
        let artwork = pipeline(directory.url, server: fake)
        let first = await artwork.data(for: request(1))
        #expect(first != nil)
        fake.setOffline(true)
        #expect(await artwork.data(for: request(1)) == first)
        #expect(fake.fetches.count == 1)
        // A different size is a different image: offline and not cached → nothing.
        #expect(await artwork.data(for: request(1, size: .header)) == nil)
    }

    @Test func pinnedArtworkComesFirstAndNeedsNoServer() async throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appending(path: "Pinned/x/y/Artwork/album.jpg")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pinnedBytes = ArtworkFixtures.png(side: 4, red: 1, green: 2, blue: 3)
        try pinnedBytes.write(to: file)
        let fake = FakeArtworkServer()
        fake.setOffline(true)
        let artwork = pipeline(directory.url, server: fake, pinned: file)
        #expect(await artwork.data(for: request(1)) == pinnedBytes)
        #expect(fake.fetches.isEmpty)
        #expect(await artwork.cache.usage() == 0, "pinned artwork isn't copied into the disposable cache")
    }

    @Test func concurrentRequestsShareOneFetch() async throws {
        let directory = try TemporaryDirectory()
        let fake = FakeArtworkServer()
        fake.setDelay(.milliseconds(50))
        let artwork = pipeline(directory.url, server: fake)
        let results = await withTaskGroup(of: Data?.self) { group in
            for _ in 0..<8 { group.addTask { await artwork.data(for: request(1)) } }
            return await group.reduce(into: [Data?]()) { $0.append($1) }
        }
        #expect(results.allSatisfy { $0 != nil })
        #expect(fake.fetches.count == 1)
    }

    @Test func failuresAndMissingImagesAreNotRememberedOrCached() async throws {
        let directory = try TemporaryDirectory()
        let fake = FakeArtworkServer()
        fake.setOffline(true)
        let artwork = pipeline(directory.url, server: fake)
        #expect(await artwork.data(for: request(1)) == nil)
        fake.setOffline(false)
        #expect(await artwork.data(for: request(1)) != nil, "asked again once the server is back")
        fake.setMissing(FakeLibraryServer.hex("al", 2))
        #expect(await artwork.data(for: request(2)) == nil)
        #expect(await artwork.cache.usage() > 0)
        #expect(fake.fetches.count == 3)
    }

    @Test func bytesThatAreNotAnImageAreNotCached() async throws {
        let directory = try TemporaryDirectory()
        let artwork = ArtworkPipeline(cache: ArtworkDiskCache(base: directory.url, limit: 1_000_000),
                                      pinned: { _ in nil }, fetch: { _ in Data("<html>error</html>".utf8) })
        #expect(await artwork.data(for: request(1)) == nil)
        #expect(await artwork.cache.usage() == 0)
    }

    @Test func noTagMeansNoRequestAtAll() {
        #expect(ArtworkItem(itemID: FakeLibraryServer.hex("al", 1), tag: nil).request(serverID: server, size: .row) == nil)
        let track = Track(id: FakeLibraryServer.hex("tr", 1), title: "t", artistName: "a", albumID: FakeLibraryServer.hex("al", 9),
                          albumTitle: nil, trackNumber: nil, discNumber: nil, duration: nil, imageTag: "x")
        #expect(track.artwork.itemID == FakeLibraryServer.hex("al", 9), "a song shows its album's artwork")
    }

    @Test func sizesAreChosenFromPointsAndScale() {
        #expect(ArtworkRequest.Size.fitting(points: 48, scale: 3) == .row)
        #expect(ArtworkRequest.Size.fitting(points: 40, scale: 2) == .row)
        #expect(ArtworkRequest.Size.fitting(points: 110, scale: 3) == .tile)
        #expect(ArtworkRequest.Size.fitting(points: 170, scale: 3) == .header)
        #expect(ArtworkRequest.Size.fitting(points: 400, scale: 3) == .header)
    }

    // MARK: - Decoding and palette

    @Test func decodingDownsamplesToTheRequestedSize() throws {
        let data = ArtworkFixtures.png(side: 600, red: 10, green: 20, blue: 30)
        let image = try #require(ArtworkDecoder.image(from: data, maxPixelSize: 144))
        #expect(max(image.width, image.height) == 144)
        #expect(ArtworkDecoder.image(from: Data("nope".utf8), maxPixelSize: 144) == nil)
    }

    @Test func paletteFindsTheDominantColorAndKeepsWhiteTextReadable() throws {
        let red = try #require(ArtworkDecoder.image(from: ArtworkFixtures.png(side: 64, red: 220, green: 30, blue: 30), maxPixelSize: 64))
        let palette = ArtworkPalette.extract(from: red)
        #expect(palette.dominant.red > 0.8 && palette.dominant.green < 0.2)
        #expect(palette.backgroundTop.contrast(with: .white) >= ArtworkPalette.minimumTextContrast)
        #expect(palette.backgroundBottom.contrast(with: .white) >= ArtworkPalette.minimumTextContrast)

        let twoTone = try #require(ArtworkDecoder.image(
            from: ArtworkFixtures.png(side: 64, red: 30, green: 60, blue: 220, bottom: (240, 200, 20)), maxPixelSize: 64))
        let both = ArtworkPalette.extract(from: twoTone)
        #expect(both.dominant.distance(to: both.accent) > 0.25, "two different colors")
        let colors = [both.dominant, both.accent]
        #expect(colors.contains { $0.blue > 0.7 } && colors.contains { $0.red > 0.8 && $0.green > 0.6 })
    }

    @Test func everyColorGetsAReadableBackground() {
        var generator = SeededGenerator(seed: 7)
        for _ in 0..<500 {
            let color = RGBColor(red: .random(in: 0...1, using: &generator), green: .random(in: 0...1, using: &generator),
                                 blue: .random(in: 0...1, using: &generator))
            let palette = ArtworkPalette(dominant: color, accent: color)
            #expect(palette.backgroundTop.contrast(with: .white) >= ArtworkPalette.backgroundContrast)
            #expect(palette.backgroundBottom.contrast(with: .white) >= ArtworkPalette.backgroundContrast)
            // Secondary text: 55 % white over the background still reaches AA.
            let secondary = RGBColor.white.mixed(with: palette.backgroundTop, 1 - ArtworkPalette.secondaryTextOpacity)
            #expect(secondary.contrast(with: palette.backgroundTop) >= ArtworkPalette.minimumTextContrast)
        }
        // White and black covers, and an empty (transparent) image.
        #expect(ArtworkPalette.extract(rgba: [UInt8](repeating: 255, count: 64 * 4), width: 8, height: 8)
            .backgroundTop.contrast(with: .white) >= ArtworkPalette.minimumTextContrast)
        #expect(ArtworkPalette.extract(rgba: [UInt8](repeating: 0, count: 64 * 4), width: 8, height: 8) == .neutral)
    }
}
