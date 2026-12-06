import Foundation
@testable import JellyfinMusicCore
import Testing

/// `EngineOutput.recover()`: a new renderer from the output's factory, enqueued again from the
/// clock from the cached bytes, and nothing from the old one counts afterwards. Also what the
/// snapshot says of the renderer, and a renderer lost with the media services (-11819), which
/// waits for a rebuild instead of failing. Fake renderers (each with its own probe and clock that moves
/// only when the test moves it) and loopback servers with generated or reference files.
@Suite("Engine output recovery")
struct EngineOutputRecoveryTests {
    static let second = EngineOutputTests.second
    static let cdTick = EngineOutputTests.cdTick

    static func output(_ factory: EngineRendererFactory, log: EngineLogLines? = nil) -> EngineOutput {
        EngineOutput(options: EngineOptions(muted: true), log: log?.sink) { factory.make() }
    }

    /// Next to nothing arrives (a byte every 20 ms): a start can't come before the test looks.
    static let frozen = RangeTestServer.Pace(chunk: 1, interval: .milliseconds(20))

    static func isRebuildNeeded(_ event: EngineOutput.Event) -> Bool {
        if case .rendererNeedsRebuild = event { true } else { false }
    }

    static func recovered(_ events: EngineEventLog) async -> (song: Int, sample: Int64)? {
        let event = await events.first { if case .recovered = $0 { true } else { false } }
        if case .recovered(let song, let sample)? = event { return (song, sample) }
        return nil
    }

    @Test func aRecoveryWhilePlayingStartsANewRendererFromTheClocksSample() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) > Self.second })

            // The old clock at half a second (22,050).
            old.setClock(Self.second / 2)
            await output.recover()
            #expect(factory.count == 2)
            let recovered = try #require(await Self.recovered(events))
            #expect(recovered.song == 1)
            #expect(recovered.sample == 22_050)
            let start = try #require(await EngineOutputTests.start(events, .recovery))
            #expect(start.askedSample == 22_050)
            #expect(start.resumedAtSample == 22_050)

            let fresh = factory.probes[1]
            let buffers = fresh.buffersSinceFlush
            #expect(buffers.first?.ticks == 22_050 * Self.cdTick)
            #expect(EngineOutputTests.areContiguous(buffers))
            #expect(EngineValues.difference(EngineOutputTests.values(buffers), EngineValues.reference(fixture, 22_050..<22_050 + EngineOutputTests.samples(buffers))) == nil)
            // The clock started on the new renderer, at the sample; the old one stopped, was
            // flushed and let go, and got nothing after.
            #expect(fresh.rate == 1)
            #expect(fresh.clock == 22_050 * Self.cdTick)
            #expect(old.rate == 0)
            #expect(old.isTornDown)
            #expect(old.entries.last == .flush)
            let snapshot = await output.snapshot()
            #expect(snapshot.renderersMade == 2)
            #expect(snapshot.state == .playing)
            #expect(snapshot.sample == 22_050)
            #expect(output.callbacksThatHopped == 0)
            await output.stop()
        }
    }

    @Test func aRecoveryWhilePausedStaysPausedAndPlayStartsIt() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) > Self.second })
            old.setClock(Self.second / 2)
            await output.pause()

            await output.recover()
            let recovered = try #require(await Self.recovered(events))
            #expect(recovered.sample == 22_050)
            let fresh = factory.probes[1]
            // Refilled while paused, the clock not started.
            #expect(await EngineOutputTests.waitUntil(events) { !fresh.buffersSinceFlush.isEmpty })
            #expect(await output.snapshot().state == .paused)
            #expect(!fresh.rates.contains(1))
            #expect(!events.starts.contains { $0.reason == .recovery })

            // The start's time counts from the Play, not across the pause.
            try await Task.sleep(for: .milliseconds(400))
            await output.play()
            let start = try #require(await EngineOutputTests.start(events, .recovery))
            #expect(start.askedSample == 22_050)
            #expect(start.seconds < 0.2)
            #expect(fresh.rate == 1)
            #expect(fresh.clock == 22_050 * Self.cdTick)
            #expect(fresh.buffersSinceFlush.first?.ticks == 22_050 * Self.cdTick)
            await output.stop()
        }
    }

    @Test func aLateCallbackOrFlushFromTheOldRendererChangesNothing() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            // 1 s ahead of their clock, then not ready: the output arms each renderer's callback.
            let factory = EngineRendererFactory(capacity: Self.second)
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) >= Self.second })
            old.setClock(Self.second / 2)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) >= 3 * Self.second / 2 })

            await output.recover()
            _ = try #require(await EngineOutputTests.start(events, .recovery))
            let fresh = factory.probes[1]
            // The new renderer is fed to its 1 s, from the clock at 0.5 s.
            #expect(await EngineOutputTests.waitUntil(events) { (fresh.buffers.last?.endTicks ?? 0) >= 3 * Self.second / 2 })
            try await Task.sleep(for: .milliseconds(50))
            let freshEntries = fresh.entries.count
            let freshRates = fresh.rates
            let oldBuffers = old.buffers.count
            let eventCount = events.all.count
            let ignored = output.ignoredFromReplacedRenderers
            let callbacks = old.callbacksRun

            // The old renderer posts a flush and runs its "ready" block once more.
            old.flushAutomatically(at: Self.second)
            old.runLastCallback()
            #expect(await EngineOutputTests.waitUntil(events) { output.ignoredFromReplacedRenderers >= ignored + 2 })
            #expect(old.callbacksRun > callbacks)
            await output.lookAgain()
            #expect(fresh.entries.count == freshEntries)
            #expect(fresh.rates == freshRates)
            #expect(old.buffers.count == oldBuffers)
            #expect(events.all.count == eventCount)
            #expect(!events.all.contains { if case .flushedAutomatically = $0 { true } else { false } })
            #expect(await output.snapshot().state == .playing)
            #expect(output.callbacksThatHopped == 0)
            await output.stop()
        }
    }

    @Test func aRecoveryDuringAStallStartsFromTheClockOnceTheBytesArrive() async throws {
        let file = EngineOutputTests.longFile()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            // 100 kB/s, slower than the song: the clock at the end of what is enqueued stalls.
            let (song, server) = try await rig.song(file.data, log: log) {
                $0.setPace(RangeTestServer.Pace(chunk: 1_024, interval: .milliseconds(10)))
            }
            let factory = EngineRendererFactory()
            let output = Self.output(factory, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            let old = try #require(factory.probes.first)
            old.setClock(old.buffers.last?.endTicks ?? 0)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { if case .stalled = $0 { true } else { false } }, "\(log.text)")
            // Frozen before the recovery, so its start can't come before the state is looked at.
            server.setPace(Self.frozen)

            await output.recover()
            let recovered = try #require(await Self.recovered(events), "\(log.text)")
            #expect(recovered.sample > 0)
            #expect(await output.snapshot().state == .waiting, "\(log.text)")
            server.setPace(nil)
            let start = try #require(await EngineOutputTests.start(events, .recovery), "\(log.text)")
            #expect(start.askedSample == recovered.sample)
            #expect(start.resumedAtSample == recovered.sample)
            // A start of the new clock, not the stall's resume.
            #expect(!events.all.contains { if case .resumed = $0 { true } else { false } }, "\(log.text)")
            let fresh = factory.probes[1]
            let buffers = fresh.buffersSinceFlush
            #expect(buffers.first?.ticks == recovered.sample * Self.cdTick)
            #expect(EngineValues.difference(EngineOutputTests.values(buffers), EngineValues.written(recovered.sample..<recovered.sample + EngineOutputTests.samples(buffers))) == nil)
            #expect(fresh.rate == 1)
            #expect(await output.snapshot().state == .playing)
            await output.stop()
        }
    }

    @Test func aRecoveryWhileStoppedOpeningOrFailedDoesNothing() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(fixture.data) { $0.hold() }
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)

            await output.recover()
            #expect(factory.count == 1)
            await output.load(song)
            await output.recover()
            #expect(factory.count == 1)
            server.release()
            _ = try #require(await EngineOutputTests.start(events, .load))
            await output.stop()
            await output.recover()
            #expect(factory.count == 1)
            #expect(await output.snapshot().renderersMade == 1)
            #expect(!events.all.contains { if case .recovered = $0 { true } else { false } })
        }
    }

    @Test func theSnapshotSaysTheRenderersStatusCodeAndRate() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            let before = await output.snapshot()
            #expect(before.rendererStatus == .unknown)
            #expect(before.clockRate == 0)
            #expect(before.renderersMade == 1)

            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let probe = try #require(factory.probes.first)
            var snapshot = await output.snapshot()
            #expect(snapshot.rendererStatus == .rendering)
            #expect(snapshot.rendererErrorCode == nil)
            #expect(snapshot.clockRate == 1)
            await output.pause()
            #expect(await output.snapshot().clockRate == 0)

            probe.setStatus(.failed, failureCode: -11_800)
            snapshot = await output.snapshot()
            #expect(snapshot.rendererStatus == .failed)
            #expect(snapshot.rendererErrorCode == -11_800)
            // The output fails with it at its next look, and a failed output doesn't recover.
            await output.lookAgain()
            #expect(await EngineOutputTests.failure(events) == .renderer(code: -11_800))
            #expect(!events.all.contains { Self.isRebuildNeeded($0) })
            await output.recover()
            #expect(factory.count == 1)
            await output.stop()
        }
    }

    @Test func theNewRenderersOwnFlushIsHandled() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) > Self.second })
            old.setClock(Self.second / 2)
            await output.recover()
            _ = try #require(await EngineOutputTests.start(events, .recovery))
            let fresh = factory.probes[1]
            #expect(await EngineOutputTests.waitUntil(events) { (fresh.buffersSinceFlush.last?.endTicks ?? 0) > Self.second })

            // The new renderer's notification reaches the output: a refill from its clock.
            fresh.setClock(Self.second)
            fresh.flushAutomatically(at: nil)
            let event = await events.first { if case .flushedAutomatically = $0 { true } else { false } }
            #expect(event == .flushedAutomatically(song: 1, sample: 44_100))
            #expect(await EngineOutputTests.waitUntil(events) { fresh.buffersSinceFlush.first?.ticks == Self.second })
            let refilled = fresh.buffersSinceFlush
            #expect(EngineOutputTests.areContiguous(refilled))
            #expect(EngineValues.difference(EngineOutputTests.values(refilled), EngineValues.reference(fixture, 44_100..<44_100 + EngineOutputTests.samples(refilled))) == nil)
            // The running clock goes on: no new start, still playing on the new renderer.
            #expect(!events.starts.contains { $0.reason == .refill })
            #expect(await output.snapshot().state == .playing)
            #expect(fresh.rate == 1)
            await output.stop()
        }
    }

    @Test func aRecoveryWhileASeeksStartWaitsIsThatSeeksStartOnTheNewRenderer() async throws {
        let file = EngineOutputTests.longFile()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(file.data, log: log) { $0.setPace(EngineOutputTests.slow) }
            let factory = EngineRendererFactory()
            let output = Self.output(factory, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            let old = try #require(factory.probes.first)
            // Frozen: the seek's bytes (near the end of the file) can't arrive yet.
            server.setPace(Self.frozen)
            await output.seek(toSample: 200_000)
            #expect(await output.snapshot().state == .waiting, "\(log.text)")

            await output.recover()
            let recovered = try #require(await Self.recovered(events), "\(log.text)")
            #expect(recovered.sample == 200_000)
            server.setPace(nil)
            let start = try #require(await EngineOutputTests.start(events, .seek), "\(log.text)")
            #expect(start.askedSample == 200_000)
            #expect(start.resumedAtSample == 200_000)
            // Its first buffer is the new renderer's, and the old one never got it.
            let fresh = factory.probes[1]
            let first = try #require(start.firstBufferTick)
            #expect(fresh.buffersSinceFlush.first?.ticks == first)
            #expect(!old.buffers.contains { $0.ticks == first })
            #expect(fresh.rate == 1, "rates \(fresh.rates)\n\(log.text)")
            #expect(fresh.clock == 200_000 * Self.cdTick)
            #expect(!events.starts.contains { $0.reason == .recovery })
            await output.stop()
        }
    }

    @Test func aRecoveryAfterTheEndDoesNothing() async throws {
        // 5 frames (0.46 s): fed whole at once.
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 5))
        options.isVariableBlockSize = false
        let file = FLACTestFiles.make(options)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let probe = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) >= 5 * 4_096 * Self.cdTick })
            probe.setClock(5 * 4_096 * Self.cdTick)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { if case .ended = $0 { true } else { false } })
            #expect(await output.snapshot().state == .ended)

            #expect(await output.recover() == false)
            #expect(factory.count == 1)
            #expect(!events.all.contains { if case .recovered = $0 { true } else { false } })
            await output.stop()
        }
    }

    @Test func anOldClockReadingZeroRecoversWhereTheClockWasLastSeen() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) > Self.second })
            // Seen at half a second while it runs, then (as after a media services reset) 0.
            old.setClock(Self.second / 2)
            await output.lookAgain()
            old.setClock(0)

            await output.recover()
            let recovered = try #require(await Self.recovered(events))
            #expect(recovered.sample == 22_050)
            let start = try #require(await EngineOutputTests.start(events, .recovery))
            #expect(start.askedSample == 22_050)
            let fresh = factory.probes[1]
            #expect(fresh.clock == 22_050 * Self.cdTick)
            #expect(fresh.buffersSinceFlush.first?.ticks == 22_050 * Self.cdTick)
            // Both are logged: what the old clock read and the last seen.
            #expect(log.index(of: "clock read 0, last seen running \(22_050 * Self.cdTick)") != nil, "\(log.text)")
            await output.stop()
        }
    }

    @Test func aRefillMadeWhilePausedCountsFromThePlay() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            #expect(await EngineOutputTests.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > Self.second })
            probe.setClock(Self.second / 2)
            await output.pause()
            probe.flushAutomatically(at: nil)
            #expect(await EngineOutputTests.happened(events) { $0 == .flushedAutomatically(song: 1, sample: 22_050) })
            #expect(await EngineOutputTests.waitUntil(events) { !probe.buffersSinceFlush.isEmpty })

            try await Task.sleep(for: .milliseconds(400))
            await output.play()
            let start = try #require(await EngineOutputTests.start(events, .refill))
            #expect(start.askedSample == 22_050)
            #expect(start.seconds < 0.2)
            await output.stop()
        }
    }

    @Test func aRendererLostWithTheMediaServicesWaitsForARebuildWhilePlaying() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) > Self.second })
            old.setClock(Self.second / 2)

            old.setStatus(.failed, failureCode: -11_819)
            await output.lookAgain()
            let lost = await events.first { Self.isRebuildNeeded($0) }
            #expect(lost == .rendererNeedsRebuild(code: -11_819))
            #expect(events.failure == nil)
            #expect(old.rates.last == 0)
            #expect(await output.snapshot().state == .waiting)
            // Said once; Play and more looks change nothing.
            await output.play()
            await output.lookAgain()
            let said = events.all.filter { Self.isRebuildNeeded($0) }.count
            #expect(said == 1)
            #expect(old.rates.last == 0)

            await output.recover()
            let start = try #require(await EngineOutputTests.start(events, .recovery))
            #expect(start.askedSample == 22_050)
            #expect(factory.count == 2)
            let fresh = factory.probes[1]
            #expect(fresh.rate == 1)
            #expect(fresh.clock == 22_050 * Self.cdTick)
            #expect(await output.snapshot().state == .playing)
            #expect(events.failure == nil)
            await output.stop()
        }
    }

    @Test func aRendererLostWhilePausedStaysPausedUntilTheRebuild() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) > Self.second })
            old.setClock(Self.second / 2)
            await output.pause()

            old.setStatus(.failed, failureCode: -11_819)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { Self.isRebuildNeeded($0) })
            #expect(events.failure == nil)
            #expect(await output.snapshot().state == .paused)

            // The rebuild while paused stays paused; Play starts the new renderer.
            await output.recover()
            _ = try #require(await Self.recovered(events))
            #expect(await output.snapshot().state == .paused)
            #expect(!factory.probes[1].rates.contains(1))
            await output.play()
            let start = try #require(await EngineOutputTests.start(events, .recovery))
            #expect(start.askedSample == 22_050)
            #expect(factory.probes[1].rate == 1)
            #expect(old.rates.last == 0)
            await output.stop()
        }
    }

    @Test func aSeekWhileTheRendererIsLostWaitsAndIsThatSeeksStartAfterTheRebuild() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await EngineOutputTests.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) > Self.second })
            old.setStatus(.failed, failureCode: -11_819)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { Self.isRebuildNeeded($0) })
            let ratesAtLoss = old.rates.count

            // The seek waits with the clock stopped, and nothing is said again.
            await output.seek(toSample: 50_000)
            #expect(await output.snapshot().state == .waiting)
            #expect(!old.rates.dropFirst(ratesAtLoss).contains(1))
            #expect(old.rate == 0)
            await output.lookAgain()
            let said = events.all.filter { Self.isRebuildNeeded($0) }.count
            #expect(said == 1)
            #expect(!events.starts.contains { $0.reason == .seek })

            await output.recover()
            let start = try #require(await EngineOutputTests.start(events, .seek))
            #expect(start.askedSample == 50_000)
            #expect(start.resumedAtSample == 50_000)
            let fresh = factory.probes[1]
            #expect(fresh.buffersSinceFlush.first?.ticks == start.firstBufferTick)
            #expect(fresh.rate == 1)
            #expect(fresh.clock == 50_000 * Self.cdTick)
            #expect(!events.starts.contains { $0.reason == .recovery })
            #expect(events.failure == nil)
            await output.stop()
        }
    }

    @Test func aLoadAfterAStopWhileTheRendererIsLostSaysSoAgain() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(fixture.data, tag: 1)
            let (songB, _) = try await rig.song(fixture.data, tag: 2)
            let factory = EngineRendererFactory()
            let output = Self.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(songA)
            _ = try #require(await EngineOutputTests.start(events, .load))
            let old = try #require(factory.probes.first)
            old.setStatus(.failed, failureCode: -11_819)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { Self.isRebuildNeeded($0) })

            // Stopped and loaded again on the same lost renderer: the loss is said again.
            await output.stop()
            await output.load(songB)
            #expect(await EngineOutputTests.waitUntil(events) { events.all.filter { Self.isRebuildNeeded($0) }.count == 2 })
            #expect(events.openedSongs.contains(2))
            #expect(await output.snapshot().state == .waiting)
            #expect(events.failure == nil)
            #expect(factory.count == 1)

            // The rebuild plays it: the load's start, on the new renderer.
            await output.recover()
            let second = await events.first {
                if case .started(let start) = $0, start.song == 2 { return true }
                return false
            }
            guard case .started(let start)? = second else {
                Issue.record("song 2 didn't start")
                return
            }
            #expect(start.reason == .load)
            #expect(factory.probes[1].rate == 1)
            await output.stop()
        }
    }
}
