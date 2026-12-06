import Foundation
@testable import JellyfinMusicCore
import Testing

/// The audio session as a test holds it: every activation waits until the test answers.
@MainActor
final class SessionGate {
    private(set) var asked = 0
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    func activate() async -> Bool {
        asked += 1
        return await withCheckedContinuation { waiting.append($0) }
    }

    func answer(_ active: Bool) {
        let answers = waiting
        waiting = []
        for answer in answers { answer.resume(returning: active) }
    }
}

/// Phase 34 increment 3b: the volume after an item was given, `rebuild()`, a renderer lost with
/// the media services, the stuck-clock watchdog and the wait for the audio session. In the
/// suite of `OwnPlayerEngineTests` (one test at a time, on the main actor).
extension OwnPlayerEngineTests {
    static let second = EngineOutputTests.second

    // MARK: - setVolume

    /// Heard at once: what was enqueued is flushed and the song enqueued again from the clock at
    /// the new level (Phase 35, iPhone run 2). Another id: nothing.
    @Test func aVolumeChangeOnTheCurrentItemIsEnqueuedAgainFromTheClockAndAnUnknownIDNothing() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let h = Self.harness(rig, options: EngineOptions(muted: true, maximumAhead: 0.5))
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })

            h.engine.setVolume(0.5, forItem: UUID())
            await h.engine.commandsDone()
            let first = h.probe.buffersSinceFlush.last?.endTicks ?? 0
            h.probe.setClock(Self.second / 4)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { (h.probe.buffersSinceFlush.last?.endTicks ?? 0) > first })
            // The unknown id changed nothing: every buffer so far is the decoder's.
            let earlier = h.probe.buffersSinceFlush
            #expect(!earlier.isEmpty)
            for buffer in earlier {
                let from = buffer.ticks / Self.cdTick
                #expect(EngineOutputTests.values([buffer]) == EngineValues.reference(cd, from..<from + Int64(buffer.frameCount)))
            }

            let flushes = h.probe.flushCount
            h.engine.setVolume(0.5, forItem: a.id)
            await h.engine.commandsDone()
            #expect(h.engine.song(for: a.id)?.volume == 0.5, "kept with the item")
            #expect(h.probe.flushCount == flushes + 1, "what was enqueued at the old level is flushed")
            #expect(await Self.waitUntil { !h.probe.buffersSinceFlush.isEmpty })

            // Enqueued again from the clock (a quarter second in), every buffer halved.
            let all = h.probe.buffersSinceFlush
            #expect(EngineOutputTests.areContiguous(all))
            #expect(all.first?.ticks == 11_025 * Self.cdTick)
            for buffer in all {
                let from = buffer.ticks / Self.cdTick
                let halved = EngineVolumeTests.half(EngineValues.reference(cd, from..<from + Int64(buffer.frameCount)))
                #expect(EngineOutputTests.values([buffer]) == halved)
            }
            h.engine.setItems([])
        }
    }

    @Test func aVolumeChangeOnTheNextItemBeforeItsJoinScalesItFromItsFirstSample() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let h = Self.harness(rig, options: EngineOptions(muted: true, maximumAhead: 0.5))
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            #expect(h.probe.buffersSinceFlush.allSatisfy { $0.sampleRate == 44_100 }, "B isn't joined yet")

            h.engine.setVolume(0.5, forItem: b.id)
            await h.engine.commandsDone()
            #expect(h.engine.song(for: b.id)?.volume == 0.5)
            let join = cd.totalSamples * Self.cdTick
            // Seen running inside the enqueued audio first, as a real clock is (`clockNow()`).
            h.probe.setClock(Self.cdTick)
            await h.engine.output?.lookAgain()
            h.probe.setClock(join - Self.second / 4)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { (h.probe.buffersSinceFlush.last?.endTicks ?? 0) > join + Self.second / 8 })
            let buffers = h.probe.buffersSinceFlush
            let cdBuffers = buffers.filter { $0.sampleRate == 44_100 }
            let highBuffers = buffers.filter { $0.sampleRate == 96_000 }
            #expect(highBuffers.first?.ticks == join)
            #expect(EngineValues.difference(EngineOutputTests.values(cdBuffers), EngineValues.reference(cd, 0..<cd.totalSamples)) == nil)
            let expected = EngineVolumeTests.half(EngineValues.reference(high, 0..<EngineOutputTests.samples(highBuffers)))
            #expect(EngineValues.difference(EngineOutputTests.values(highBuffers), expected) == nil)
            h.engine.setItems([])
        }
    }

    // MARK: - rebuild()

    @Test func aRebuildStopsTheOldOutputClosesItsFetchersSaysNothingAndTheNextItemsPlay() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let join = cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == join + high.totalSamples * Self.highTick })
            let fetchers = try [#require(h.engine.song(for: a.id)), #require(h.engine.song(for: b.id))].map(\.fetcher)
            let old = try #require(h.engine.output)
            let oldProbe = h.probe
            let said = h.recorder.events.count

            h.engine.rebuild()
            #expect(h.recorder.events.count == said, "nothing said inside the call")
            #expect(h.engine.output !== old)
            #expect(h.factory.count == 2, "a new output with a renderer of its own")
            await h.engine.commandsDone()
            #expect(await old.snapshot().state == .idle)
            for fetcher in fetchers { #expect(await EngineOutputTests.closed(fetcher)) }
            let folder = rig.folder.appending(path: "own", directoryHint: .isDirectory)
            let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            #expect(left.isEmpty, "the cache files are deleted")

            // The old renderer's clock in B: nothing reaches the coordinator from the old output.
            oldProbe.setClock(join + 9_600 * Self.highTick)
            await old.lookAgain()
            await h.engine.commandsDone()
            #expect(h.recorder.events.count == said)

            // The engine wants to play no more (the coordinator paused); the next items play.
            let c = Self.spec(try await rig.source(cd.data, tag: 3).source)
            h.engine.setItems([c])
            #expect(await h.snapshot()?.state == .paused)
            h.engine.play()
            #expect(await Self.waitUntil { h.probe.rate == 1 })
            h.probe.setClock(11_025 * Self.cdTick)
            #expect(await Self.waitUntil { h.recorder.times(of: c.id).contains(0.25) })
            h.engine.setItems([])
        }
    }

    @Test func aRebuildWhileCommandsAreInFlightDropsWhatTheyWouldHaveSaid() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })

            // A seek under way: it returns false, and its wait and its start are dropped.
            let seek = Task { await h.engine.seek(to: 1.0) }
            for _ in 0..<3 { await Task.yield() }
            let said = h.recorder.events.count
            h.engine.rebuild()
            #expect(await seek.value == false)
            await h.engine.commandsDone()
            #expect(h.recorder.events.count == said)

            // A load just sent: its opening and start never reach the coordinator.
            let b = Self.spec(try await rig.source(cd.data, tag: 2).source)
            h.engine.play()
            h.engine.setItems([b])
            let before = h.recorder.events.count
            h.engine.rebuild()
            await h.engine.commandsDone()
            let probes = h.factory.probes
            #expect(probes.count == 3)
            #expect(h.recorder.events.dropFirst(before).isEmpty)

            let c = Self.spec(try await rig.source(cd.data, tag: 3).source)
            h.engine.play()
            h.engine.setItems([c])
            #expect(await Self.waitUntil { h.recorder.events.contains(.state(.playing)) && h.probe.rate == 1 })
            h.engine.setItems([])
        }
    }

    /// A next item the output refused (its clock had gone on into the joined song) is owned by
    /// no one: the next load closes its fetcher with the other items it drops.
    @Test func aLoadClosesTheFetcherOfANextItemTheOutputRefused() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let c = Self.spec(try await rig.source(cd.data, tag: 3).source)
            let d = Self.spec(try await rig.source(cd.data, tag: 4).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a, b])
            let join = cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == join + high.totalSamples * Self.highTick })
            h.probe.setClock(join + 9_600 * Self.highTick)
            h.engine.setItems([a, c])
            let refused = try #require(h.engine.song(for: c.id)).fetcher
            await h.engine.commandsDone()
            h.engine.setItems([d])
            await h.engine.commandsDone()
            #expect(await EngineOutputTests.closed(refused))
            h.engine.setItems([])
        }
    }

    // MARK: - A renderer lost with the media services

    static let lostCode = -11_819

    @Test func aRendererLostOnceIsRecoveredAndPlaysOnFromTheClock() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let old = h.probe
            old.setClock(Self.second / 2)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains(0.5) })
            let playing = h.recorder.events.count

            old.setStatus(.failed, failureCode: Self.lostCode)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.factory.count == 2 })
            let fresh = h.factory.probes[1]
            #expect(await Self.waitUntil { fresh.rate == 1 })
            #expect(fresh.buffersSinceFlush.first?.ticks == 22_050 * Self.cdTick, "from the clock")
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: playing) != nil })
            fresh.setClock(33_075 * Self.cdTick)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id, after: playing).contains(0.75) })
            #expect(h.recorder.failures.isEmpty)
            #expect(h.recorder.states.last == .playing)
            h.engine.setItems([])
        }
    }

    @Test func aRendererLostAgainBeforeAudioPlayedOnTheNewOneFailsTheItemOnce() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            h.probe.setClock(Self.second / 2)
            h.probe.setStatus(.failed, failureCode: Self.lostCode)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.factory.count == 2 })
            let fresh = h.factory.probes[1]
            #expect(await Self.waitUntil { fresh.rate == 1 })

            // Lost again with its clock where the recovery put it: no second rebuild, one failure.
            fresh.setStatus(.failed, failureCode: Self.lostCode)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            await h.engine.commandsDone()
            #expect(h.recorder.failures == [.failed(a.id, .other)])
            #expect(h.engine.song(for: a.id) == nil, "the engine is empty")
            #expect(h.factory.count == 3, "a new output for what comes next, no third rebuild of the old")
            let b = Self.spec(try await rig.source(cd.data, tag: 2).source)
            h.engine.setItems([b])
            h.engine.play()
            #expect(await Self.waitUntil { h.probe.rate == 1 })
            h.engine.setItems([])
        }
    }

    // MARK: - The stuck-clock watchdog

    static let stuckLimit = Duration.milliseconds(300)

    @Test func aClockThatDoesntMoveAfterAStartIsRecoveredOnceAndMovesAfter() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let h = Self.harness(rig, stuckClockLimit: Self.stuckLimit)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let started = h.recorder.events.count
            // The fake's clock stands at 0.
            #expect(await Self.waitUntil { h.factory.count == 2 })
            let fresh = h.factory.probes[1]
            // The recovery's start has reached the engine (it arms the watchdog) and a poll has
            // looked at the standing clock since (its time): then the clock moves.
            #expect(await Self.waitUntil { fresh.rate == 1 && h.recorder.index(of: .state(.playing), after: started) != nil })
            let armed = h.recorder.events.count
            #expect(await Self.waitUntil { !h.recorder.times(of: a.id, after: armed).isEmpty })
            fresh.setClock(11_025 * Self.cdTick)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains(0.25) })
            // Once: more than twice the limit of polls later, no other renderer.
            let polls = h.recorder.times(of: a.id).count
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).count >= polls + 15 })
            #expect(h.factory.count == 2)
            #expect(h.recorder.failures.isEmpty)
            h.engine.setItems([])
        }
    }

    /// The user's answer: still stuck after its one recovery, the song fails once (`.other`).
    /// Another entry plays as ever after it.
    @Test func aClockStillStuckAfterItsRecoveryFailsTheItemOnce() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let h = Self.harness(rig, stuckClockLimit: Self.stuckLimit)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            await h.engine.commandsDone()
            #expect(h.recorder.failures == [.failed(a.id, .other)])
            #expect(h.factory.count == 3, "one recovery, then a new output for what comes next")
            #expect(h.engine.song(for: a.id) == nil, "the engine is empty")

            let b = Self.spec(try await rig.source(cd.data, tag: 2).source)
            let said = h.recorder.events.count
            h.engine.setItems([b])
            h.engine.play()
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: said) != nil }, "another entry isn't marked")
            h.engine.setItems([])
        }
    }

    /// The coordinator's retry of that entry (a new item id) says `.waiting`, not `.playing`,
    /// while its clock doesn't move: `.playing` would reset the coordinator's attempts. Once
    /// the clock moves, it plays.
    @Test func aRetryOfTheStuckEntryIsntPlayingUntilItsClockMoves() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let source = try await rig.source(cd.data, tag: 1).source
            let a = Self.spec(source)
            let h = Self.harness(rig, stuckClockLimit: .milliseconds(500))
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            let failed = h.recorder.events.count

            let retry = PlayerItemSpec(entryID: a.entryID, source: source, volume: 1)
            h.engine.setItems([retry])
            h.engine.play()
            #expect(await Self.waitUntil { h.probe.rate == 1 && h.recorder.states.last == .waiting })
            await h.engine.commandsDone()
            #expect(h.recorder.index(of: .state(.playing), after: failed) == nil)
            // A poll has seen the clock standing (its time, 0): then it moves.
            #expect(await Self.waitUntil { h.recorder.times(of: retry.id).contains(0) })
            h.probe.setClock(11_025 * Self.cdTick)
            #expect(await Self.waitUntil { h.recorder.states.last == .playing })
            #expect(await Self.waitUntil { h.recorder.times(of: retry.id).contains(0.25) })
            #expect(h.recorder.failures.count == 1)
            h.engine.setItems([])
        }
    }

    /// Through the real coordinator: a renderer whose clock never moves fails the song a bounded
    /// number of times, then the coordinator gives up (its attempts weren't reset by a retry).
    @Test func theCoordinatorGivesUpOnASongWhoseClockNeverMoves() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            let first = try await rig.source(cd.data, tag: 1).source
            let sources = LoopbackSources(urls: [tracks[0].id: first.url])
            let h = Self.harness(rig, stuckClockLimit: .milliseconds(200))
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let policy = RecoveryPolicy(delays: [.milliseconds(1), .milliseconds(1)], stallTimeout: .seconds(60))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store, policy: policy)
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            let deadline = ContinuousClock.now + .seconds(15)
            while ContinuousClock.now < deadline {
                if case .failed = coordinator.status { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            #expect(coordinator.status == .failed(.other))
            // Three loads (the first and two retries): each a renderer, a recovery's, and the
            // new output's after the failure.
            #expect(h.factory.count == 7)
            #expect(!coordinator.wantsToPlay)
        }
    }

    /// A clock that moves (a step every poll or so, for longer than the limit) is never recovered.
    /// The limit is 2 s here, so that the main actor moving the fake clock under load can't
    /// look like a stuck one.
    @Test func aClockThatMovesIsNeverRecovered() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let limit = Duration.seconds(2)
            let h = Self.harness(rig, stuckClockLimit: limit)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let until = ContinuousClock.now + limit + .milliseconds(500)
            var sample: Int64 = 0
            // 10 ms of song a step: the song lasts 2 s, enough for 200 steps.
            while ContinuousClock.now < until, sample + 441 < cd.totalSamples {
                sample += 441
                h.probe.setClock(sample * Self.cdTick)
                let seconds = Double(sample) / 44_100
                #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains(seconds) })
            }
            #expect(ContinuousClock.now >= until, "it moved for longer than the limit")
            #expect(h.factory.count == 1)
            #expect(h.recorder.failures.isEmpty)
            h.engine.setItems([])
        }
    }

    @Test func aPauseInTheSecondAfterAStartIsntStuckAndThePlayAfterArmsItAgain() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let h = Self.harness(rig, stuckClockLimit: Self.stuckLimit)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            h.engine.pause()
            await h.engine.commandsDone()
            // Nothing to wait on while paused: the watchdog's limit, twice over.
            try await Task.sleep(for: Self.stuckLimit * 2)
            #expect(h.factory.count == 1)
            h.engine.play()
            #expect(await Self.waitUntil { h.factory.count == 2 }, "the Play is a start: stuck, it is recovered")
            h.engine.setItems([])
        }
    }

    @Test func aStallInTheSecondAfterAStartIsntStuck() async throws {
        let file = await Task.detached { EngineOutputTests.longFile() }.value
        try await EngineTestRig.withMainRig { rig in
            let (source, server) = try await rig.source(file.data)
            server.setPace(RangeTestServer.Pace(chunk: 1_024, interval: .milliseconds(10)))
            let h = Self.harness(rig, stuckClockLimit: Self.stuckLimit)
            let a = Self.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let playing = try #require(h.recorder.index(of: .state(.playing)))
            h.probe.setClock(h.probe.buffers.last?.endTicks ?? 0)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.waiting), after: playing) != nil })
            // The stall holds the clock (the bytes come slower than the song): twice the limit.
            try await Task.sleep(for: Self.stuckLimit * 2)
            #expect(h.factory.count == 1)
            #expect(h.recorder.states.last == .waiting)
            h.engine.setItems([])
        }
    }

    // MARK: - The audio session

    @Test func aSlowSessionActivationHoldsTheStartAndTheTimesBeginAfterIt() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let gate = SessionGate()
            let h = Self.harness(rig, activateSession: { await gate.activate() })
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { gate.asked == 1 && h.recorder.states.contains(.waiting) })
            // The bytes come and are enqueued; the clock doesn't run.
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == cd.totalSamples * Self.cdTick })
            await h.engine.commandsDone()
            #expect(!h.probe.rates.contains(1))
            #expect(!h.recorder.states.contains(.playing))
            #expect(h.recorder.times(of: a.id).isEmpty)

            gate.answer(true)
            #expect(await Self.waitUntil { h.recorder.states.last == .playing && h.probe.rate == 1 })
            h.probe.setClock(11_025 * Self.cdTick)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains(0.25) })
            #expect(gate.asked == 1, "asked once")
            h.engine.setItems([])
        }
    }

    /// An end or `setItems([])` ends the engine's wish to play, as a pause does: the next Play
    /// (which the coordinator says after it opens a window to play) asks for the session again.
    @Test func anEndOrAnEmptyingAsksForTheSessionAgainAtTheNextPlay() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let gate = SessionGate()
            let h = Self.harness(rig, activateSession: { await gate.activate() })
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { gate.asked == 1 })
            gate.answer(true)
            #expect(await Self.waitUntil { h.probe.rate == 1 })

            // The queue ends: the clock at the song's end.
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == cd.totalSamples * Self.cdTick })
            h.probe.setClock(cd.totalSamples * Self.cdTick)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [nil] })
            let b = Self.spec(try await rig.source(cd.data, tag: 2).source)
            h.engine.setItems([b])
            h.engine.play()
            #expect(await Self.waitUntil { gate.asked == 2 })
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == cd.totalSamples * Self.cdTick })
            #expect(h.probe.rate == 0, "held until the session answers")
            gate.answer(true)
            #expect(await Self.waitUntil { h.probe.rate == 1 })

            // Emptied without a pause, then opened again with a Play.
            h.engine.setItems([])
            let c = Self.spec(try await rig.source(cd.data, tag: 3).source)
            h.engine.setItems([c])
            h.engine.play()
            #expect(await Self.waitUntil { gate.asked == 3 })
            gate.answer(true)
            #expect(await Self.waitUntil { h.probe.rate == 1 })
            h.engine.setItems([])
        }
    }

    @Test func aPauseDuringTheSessionWaitWinsAndTheNextPlayAsksAgain() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let gate = SessionGate()
            let h = Self.harness(rig, activateSession: { await gate.activate() })
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { gate.asked == 1 })
            h.engine.pause()
            gate.answer(true)
            await h.engine.commandsDone()
            await h.engine.commandsDone()
            #expect(await h.snapshot()?.state == .paused)
            #expect(!h.probe.rates.contains(1))
            #expect(!h.recorder.states.contains(.playing))

            // An activation that fails: logged, and the music plays anyway.
            h.engine.play()
            #expect(await Self.waitUntil { gate.asked == 2 })
            #expect(!h.probe.rates.contains(1))
            gate.answer(false)
            #expect(await Self.waitUntil { h.recorder.states.last == .playing && h.probe.rate == 1 })
            h.engine.setItems([])
        }
    }
}
