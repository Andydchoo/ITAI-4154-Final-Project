import Foundation
import Testing
@testable import JellyfinMusicCore

/// The coordinator's two changes for converted songs of Phase 35, increment 6b, with the fake
/// engine: a reopen in a song's last 10 s starts the conversion 10 s before the end and the item
/// at the position in it (only for an engine that can), and a dead transfer is continued from
/// where what arrived ends (only for an engine that says where).
@MainActor
@Suite("Playback coordinator with converted songs", .serialized)
struct PlaybackCoordinatorConvertedTests {
    typealias F = PlaybackFixtures

    /// A converted song (its container isn't played directly) of 180 s and one after it, playing.
    private func playing(_ configure: (FakePlayerEngine) -> Void = { _ in }) async -> CoordinatorHarness {
        let h = CoordinatorHarness()
        configure(h.engine)
        await h.activate()
        h.coordinator.play([F.track(1, container: "ogg"), F.track(2, container: "ogg")])
        await h.eventually("opened") { !h.engine.items.isEmpty }
        h.engine.report(.playing)
        return h
    }

    // MARK: - A reopen in the last seconds

    @Test func anEngineThatCantStartInsideAStreamGetsTheSameCallsAsBefore() async {
        let h = await playing()
        h.coordinator.seek(to: 175)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 175))
        #expect(h.engine.items[0].startPosition == 0)
        #expect(h.engine.startInsideAsked.count == 1, "asked, and told no")
        h.engine.time(2)
        #expect(h.coordinator.elapsed == 177)
    }

    @Test func aReopenInTheLastTenSecondsStartsTheConversionTenSecondsBeforeTheEnd() async {
        let h = await playing { $0.startsInside = true }
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 0), "the first open at 0 is as before")
        #expect(h.engine.items[0].startPosition == 0)
        #expect(h.engine.startInsideAsked.isEmpty, "not in the last seconds: not asked")

        h.coordinator.seek(to: 169)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 169), "outside the last 10 s: as before")
        #expect(h.engine.items[0].startPosition == 0)

        h.coordinator.seek(to: 175)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 170))
        #expect(h.engine.items[0].startPosition == 5)
        #expect(h.coordinator.elapsed == 175)
        // The engine's times are the stream's: from the conversion's start.
        h.engine.time(5.5)
        #expect(h.coordinator.elapsed == 175.5)
        #expect(h.coordinator.progress.duration == 180)

        // A failure's reopen goes on where it was, the same way.
        h.engine.time(7)
        h.engine.fail()
        await h.eventually("opened again") { !h.engine.items.isEmpty }
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 170))
        #expect(h.engine.items[0].startPosition == 7)
        #expect(h.coordinator.elapsed == 177)

        // A seek to the very end: the stream's last frames.
        h.coordinator.seek(to: 180)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 170))
        #expect(h.engine.items[0].startPosition == 10)
    }

    @Test func aResumeInTheLastSecondsStartsInsideTheStreamToo() async {
        let h = await playing { $0.startsInside = true }
        h.coordinator.seek(to: 176)
        h.engine.time(6.5)
        h.coordinator.pause()
        // A failure while paused: the next Play opens the song again where it was.
        h.engine.fail()
        await h.eventually("paused without a retry") { h.coordinator.status == .paused && h.engine.items.isEmpty }
        h.coordinator.play()
        await h.eventually("opened again") { !h.engine.items.isEmpty }
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 170))
        #expect(h.engine.items[0].startPosition == 6.5)
        #expect(h.coordinator.elapsed == 176.5)
    }

    // MARK: - A continuation

    @Test func anEngineWithoutAContinuationIsAskedNothingMore() async {
        let h = await playing()
        h.engine.time(30)
        h.coordinator.pause()
        h.coordinator.play()
        h.coordinator.appBecameActive()
        #expect(h.engine.continuedWith.isEmpty)
    }

    @Test func playAfterALostTransferContinuesItFromWhereWhatArrivedEnds() async {
        let h = await playing()
        let item = h.engine.items[0].id
        h.engine.time(30)
        h.coordinator.pause()
        h.engine.continuation = 61.25
        let calls = h.engine.setItemsCalls
        h.coordinator.play()
        #expect(h.engine.continuedDeliveries == [.transcode(startSeconds: 61.25)])
        #expect(h.engine.continuedWith.first?.trackID == F.track(1).id)
        #expect(h.engine.isPlaying, "plays at once from what arrived")
        #expect(h.engine.setItemsCalls == calls && h.engine.items[0].id == item, "the same item: nothing opened again")
        #expect(h.coordinator.elapsed == 30)
        // The same point again (the continuation hasn't joined yet): not asked twice.
        h.coordinator.pause()
        h.coordinator.play()
        h.coordinator.appBecameActive()
        #expect(h.engine.continuedWith.count == 1)
        // Further in (the continuation brought some and failed): asked again from there.
        h.engine.continuation = 90
        h.coordinator.play()
        #expect(h.engine.continuedDeliveries == [.transcode(startSeconds: 61.25), .transcode(startSeconds: 90)])
    }

    @Test func theContinuationAddsTheConversionsStart() async {
        let h = await playing()
        h.coordinator.seek(to: 95)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 95))
        h.engine.continuation = 30
        h.coordinator.appBecameActive()
        #expect(h.engine.continuedDeliveries == [.transcode(startSeconds: 125)], "the app came forward: asked then too")
    }

    @Test func aTransferFoundLostAfterTheAppCameForwardIsContinuedThen() async {
        let h = await playing()
        h.coordinator.pause()
        h.coordinator.play()
        #expect(h.engine.continuedWith.isEmpty, "alive at Play")
        h.engine.continuation = 40
        h.engine.loseTransfer()
        #expect(h.engine.continuedDeliveries == [.transcode(startSeconds: 40)])
    }

    @Test func noContinuationFromTheSongsLastTenSeconds() async {
        let h = await playing()
        h.coordinator.seek(to: 150)
        h.engine.continuation = 20
        h.coordinator.play()
        #expect(h.engine.continuedWith.isEmpty, "170 is in the last 10 s of 180")
        h.engine.continuation = 19.5
        h.coordinator.play()
        #expect(h.engine.continuedDeliveries == [.transcode(startSeconds: 169.5)])
    }

    /// Converted sources at the quality's bit rate, as the stream client makes them.
    struct QualityClient: StreamClient {
        var serverID: String? { "server" }
        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
            try source(for: track, startAt: seconds, forceTranscode: forceTranscode, quality: .original)
        }
        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool, quality: AudioQuality) throws -> StreamSource {
            StreamSource(trackID: track.id, url: URL(string: "https://music.example.com/Audio/\(track.id)/stream.aac")!,
                         delivery: .transcode(startSeconds: seconds), bitRate: quality.transcodeBitRate ?? 256_000)
        }
    }

    @MainActor
    final class QualitySources: PlaybackSourceProvider {
        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient { QualityClient() }
    }

    /// The continuation's source has to be the first's kind and bit rate: after a change of the
    /// quality none is asked, and since nothing was asked the same start can be asked once the
    /// source is like the first again.
    @Test func noContinuationWhenTheClientWouldGiveAnotherBitRate() async {
        let engine = FakePlayerEngine()
        let directory = FileManager.default.temporaryDirectory.appending(path: "CoordinatorTests-\(UUID().uuidString)")
        let coordinator = PlaybackCoordinator(engine: engine, sources: QualitySources(), store: PlaybackStateStore(baseDirectory: directory))
        await coordinator.activate(scope: CoordinatorHarness.scope)
        coordinator.play([F.track(1)])
        for _ in 0..<400 where engine.items.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(engine.items.first?.source.bitRate == 256_000)
        engine.continuation = 30
        coordinator.streamQuality = .aac128
        coordinator.play()
        #expect(engine.continuedWith.isEmpty, "128 kbit/s against the first's 256")
        coordinator.streamQuality = .original
        coordinator.play()
        #expect(engine.continuedBitRates == [256_000])
    }

    @Test func noContinuationWithoutTheLibrarysLength() async {
        let h = CoordinatorHarness()
        await h.activate()
        let song = F.track(1, container: "ogg")
        let unknown = Track(id: song.id, title: song.title, artistName: song.artistName, albumID: song.albumID, albumTitle: song.albumTitle,
                            trackNumber: 1, discNumber: 1, duration: nil, imageTag: nil, container: "ogg")
        h.coordinator.play([unknown])
        await h.eventually("opened") { !h.engine.items.isEmpty }
        h.engine.continuation = 20
        h.coordinator.play()
        #expect(h.engine.continuedWith.isEmpty)
    }
}
