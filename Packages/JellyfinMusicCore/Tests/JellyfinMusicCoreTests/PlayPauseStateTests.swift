import Foundation
import Testing
@testable import JellyfinMusicCore

/// The real coordinator with the real `OwnPlayerEngine` on the fake renderer, from loopback
/// servers with generated audio: the play/pause button (`wantsToPlay`) must match whether the
/// renderer really plays (its rate) after every command, after a pause the system asks for (an
/// interruption, a lost route) and when a song ends by itself (Phase 07 round 2, R2-2: the button
/// showed Play while music played). Rewritten at Phase 36's increment 6 for the own engine: the
/// renderer's clock moves only when a test moves it, so nothing here depends on the Mac's load.
@MainActor
@Suite("Play/pause state with the own engine", .serialized)
struct PlayPauseStateTests {
    typealias T = OwnPlayerEngineTests

    /// Whether the renderer plays (its rate is 1; 0 while paused or stopped).
    static func plays(_ h: T.Harness) -> Bool { h.probe.rate == 1 }

    static func describe(_ c: PlaybackCoordinator, _ h: T.Harness) -> String {
        "wantsToPlay=\(c.wantsToPlay) status=\(c.status) renderer rate=\(h.probe.rate) song=\(c.current?.track.title ?? "-")"
    }

    /// Lets the engine settle, then checks the button against the renderer.
    static func check(_ step: String, _ c: PlaybackCoordinator, _ h: T.Harness, wantsToPlay expected: Bool,
                      sourceLocation: SourceLocation = #_sourceLocation) async {
        let settled = await T.waitUntil(timeout: .seconds(20)) {
            Self.plays(h) == expected && c.wantsToPlay == expected && (!expected || c.status == .playing)
        }
        #expect(settled, "\(step): \(Self.describe(c, h))", sourceLocation: sourceLocation)
        #expect(c.wantsToPlay == expected, "\(step): button", sourceLocation: sourceLocation)
        let rendererPlays = Self.plays(h)
        #expect(rendererPlays == expected, "\(step): renderer", sourceLocation: sourceLocation)
        if expected {
            #expect(c.status == .playing, "\(step): status", sourceLocation: sourceLocation)
        }
    }

    /// `songs` streamed FLAC originals (the 2 s CD fixture each, its own server), the engine and
    /// the coordinator.
    static func originals(_ rig: EngineTestRig, songs: Int = 4) async throws -> (PlaybackCoordinator, T.Harness, [Track]) {
        let cd = try await T.cd
        let tracks = PlaybackFixtures.tracks(songs)
        var urls: [String: URL] = [:]
        for (index, track) in tracks.enumerated() {
            urls[track.id] = try await rig.source(cd.data, tag: index + 1).source.url
        }
        let h = T.harness(rig)
        let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
        let coordinator = PlaybackCoordinator(engine: h.engine, sources: T.LoopbackSources(urls: urls), store: store)
        await coordinator.activate(scope: CoordinatorHarness.scope)
        return (coordinator, h, tracks)
    }

    @Test func commandsKeepTheButtonAndThePlayerInStep() async throws {
        try await EngineTestRig.withMainRig { rig in
            let (c, h, tracks) = try await Self.originals(rig)
            c.play(tracks)
            await Self.check("play", c, h, wantsToPlay: true)
            c.next()
            await Self.check("next while playing", c, h, wantsToPlay: true)
            c.jump(to: try #require(c.queue.upNext.last).id)
            await Self.check("jump to Up Next", c, h, wantsToPlay: true)
            c.seek(to: 1)
            await Self.check("seek", c, h, wantsToPlay: true)
            c.previous()
            await Self.check("previous", c, h, wantsToPlay: true)
            c.previous()
            await Self.check("previous again", c, h, wantsToPlay: true)
            c.pause()
            await Self.check("pause", c, h, wantsToPlay: false)
            c.next()
            await Self.check("next while paused", c, h, wantsToPlay: false)
            c.play()
            await Self.check("play again", c, h, wantsToPlay: true)
            c.togglePlayPause()
            await Self.check("toggle → pause", c, h, wantsToPlay: false)
            c.togglePlayPause()
            await Self.check("toggle → play", c, h, wantsToPlay: true)
            c.pause()
            h.engine.setItems([])
        }
    }

    /// The own engine never pauses by itself: iOS's pauses reach the coordinator (an interruption,
    /// a lost route), and the button and the renderer follow them.
    @Test func aPauseTheSystemAsksForShowsPlayAndStopsTheRenderer() async throws {
        try await EngineTestRig.withMainRig { rig in
            let (c, h, tracks) = try await Self.originals(rig)
            c.play(tracks)
            await Self.check("play", c, h, wantsToPlay: true)
            c.interruptionBegan()
            await Self.check("an interruption (a call)", c, h, wantsToPlay: false)
            c.interruptionEnded(shouldResume: true)
            await Self.check("its end, with the system's hint to resume", c, h, wantsToPlay: true)
            // Right after a song change, before the engine said it plays again.
            c.next()
            c.outputRouteLost()
            await Self.check("headphones unplugged right after next", c, h, wantsToPlay: false)
            c.togglePlayPause()
            await Self.check("toggle after that", c, h, wantsToPlay: true)
            c.pause()
            h.engine.setItems([])
        }
    }

    @Test func aSongEndingByItselfKeepsPlaying() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let (c, h, tracks) = try await Self.originals(rig, songs: 3)
            c.play(tracks)
            await Self.check("play", c, h, wantsToPlay: true)
            for (song, title) in [(1, "Song 2"), (2, "Song 3")] {
                // The next song is enqueued behind the current one; the clock moves into it.
                let end = Int64(song) * cd.totalSamples * T.cdTick
                let enqueued = await T.waitUntil(timeout: .seconds(20)) { (h.probe.buffers.last?.endTicks ?? 0) > end }
                #expect(enqueued, "song \(song + 1) enqueued")
                h.probe.setClock(end + 4_410 * T.cdTick)
                await h.engine.output?.lookAgain()
                let moved = await T.waitUntil(timeout: .seconds(20)) { c.current?.track.title == title }
                #expect(moved, "\(Self.describe(c, h))")
                await Self.check("natural advance to \(title)", c, h, wantsToPlay: true)
            }
            c.pause()
            h.engine.setItems([])
        }
    }

    @Test func seekingAConvertedSongKeepsPlayingAndAPausedOneStaysPaused() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream(repeats: 4)
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            var urls: [String: URL] = [:]
            for (index, track) in tracks.enumerated() {
                urls[track.id] = try await rig.convertedSource(stream.data, tag: index + 1).source.url
            }
            let h = T.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let c = PlaybackCoordinator(engine: h.engine, sources: OwnPlayerEngineConvertedTests.ConvertedSources(urls: urls), store: store)
            await c.activate(scope: CoordinatorHarness.scope)
            c.play(tracks)
            await Self.check("play", c, h, wantsToPlay: true)
            c.seek(to: 3)
            await Self.check("seek in a converted song", c, h, wantsToPlay: true)
            c.pause()
            c.seek(to: 1)
            await Self.check("seek in a converted song while paused", c, h, wantsToPlay: false)
            #expect(c.elapsed == 1)
            c.play()
            await Self.check("play after that", c, h, wantsToPlay: true)
            c.pause()
            h.engine.setItems([])
        }
    }
}
