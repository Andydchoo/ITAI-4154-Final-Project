import Foundation
@testable import JellyfinMusicCore
import Testing

/// Phase 34, the first iPhone run with the switch on: after `setRate(_:time:)` the real
/// synchronizer read an earlier, farther time for a while (the farthest the clock had reached
/// before). Every start back in time then stalled 60 ms in at that old sample, and after a pause
/// with AirPods the stall and the resume took turns for three minutes. The fake reads such a
/// time from its next rate change to running until the test moves its clock
/// (`EngineRendererProbe.setStaleRead`); the output sets the read aside (`clockNow()`).
extension EngineOutputTests {
    /// A seek back to 0 after the clock ran: the read says 5 s, past the enqueued audio, while
    /// the bytes stop at about 3.4 s. Believed, the ceiling let the feed run on to the missing
    /// bytes and the stall rule stopped the clock at sample 220500.
    @Test func aStartWhoseClockReadsAnOldFartherTimeNeitherStallsNorPassesTheCeiling() async throws {
        let file = await Task.detached { Self.longFile() }.value
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data, tag: 1, log: log) {
                $0.answerAll(.stallAfter(bodyBytes: file.data.count * 6 / 10))
            }
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            // Up to the ceiling first, so that moving the clock doesn't stall it for real.
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) > 2 * Self.second - 2 * Self.block })
            probe.setClock(Self.second / 2)
            await output.lookAgain()

            let stale = 5 * Self.second
            probe.setStaleRead(stale)
            let before = events.all.count
            await output.seek(toSample: 0)
            _ = try #require(await Self.start(events, .seek), "\(log.text)")
            #expect(await Self.becomes { await output.snapshot().clockReadsSetAside > 0 }, "\(log.text)")
            // Nothing to wait on: a stall would come within the first pumps. Twice the watch's
            // longest wait.
            try await Task.sleep(for: .seconds(1))
            await output.lookAgain()
            let stalled = events.all.dropFirst(before).contains { if case .stalled = $0 { true } else { false } }
            #expect(!stalled, "\(log.text)")
            let snapshot = await output.snapshot()
            #expect(snapshot.state == .playing)
            #expect(snapshot.sample == 0, "counted where the clock was set")
            #expect(snapshot.lastSetAsideRead == stale)
            #expect(snapshot.lastSetAsideCountedAt == 0)
            let farthest = probe.buffersSinceFlush.last?.endTicks ?? 0
            #expect(farthest <= 2 * Self.second + Self.block, "the ceiling counts from the tick set")

            // The audio comes out: the clock reads inside the enqueued audio and is believed.
            probe.setClock(Self.second / 10)
            await output.lookAgain()
            let moving = await output.snapshot()
            #expect(moving.sample == 4_410)
            let asideBefore = moving.clockReadsSetAside
            probe.setClock(Self.second / 5)
            await output.lookAgain()
            #expect(await output.snapshot().clockReadsSetAside == asideBefore)
            #expect(log.index(of: "believed") != nil, "\(log.text)")
            let check = await output.snapshot()
            #expect(check.clockChecksEnded >= 2, "the load's start and the seek's")
            #expect((check.lastCheckSetAside ?? 0) > 0)
            await output.stop()
        }
    }

    /// A Play after a pause, the whole song cached: the read says 100 s. Believed, the feed
    /// enqueued the rest of the song at once and the end rule ended it there; with bytes still
    /// being read, the stall and the resume took turns (a complete song resumes at once).
    @Test func aPlayWhoseClockReadsAnOldFartherTimeNeitherStallsNorEnds() async throws {
        let file = await Task.detached { Self.longFile() }.value
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data, tag: 1, log: log)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            try await song.fetcher.waitUntilComplete()
            // The 2 s ahead enqueued first: moving the clock to 1 s with less than the stall
            // point past it would be a true stall (seen under load), not the case tested here.
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) > 2 * Self.second - 2 * Self.block })
            probe.setClock(Self.second)
            await output.lookAgain()
            await output.pause()

            probe.setStaleRead(100 * Self.second)
            await output.play()
            #expect(await Self.becomes { await output.snapshot().clockReadsSetAside > 0 }, "\(log.text)")
            try await Task.sleep(for: .seconds(1))
            await output.lookAgain()
            let wrong = events.all.contains {
                switch $0 {
                case .stalled, .ended: true
                default: false
                }
            }
            #expect(!wrong, "\(log.text)")
            let snapshot = await output.snapshot()
            #expect(snapshot.state == .playing)
            #expect(snapshot.sample == 44_100, "counted where the clock stood")
            let farthest = probe.buffersSinceFlush.last?.endTicks ?? 0
            #expect(farthest <= 3 * Self.second + Self.block, "the ceiling counts from where it stood")
            await output.stop()
        }
    }
}

extension EngineOutputTests {
    /// The review's MUST FIX: the old time read while the clock stands (B: resumes came at the
    /// stale sample). The Play starts from where the output stopped the clock, with that time
    /// given again, not from the read.
    @Test func aPlayWhileTheStandingClockReadsAnOldTimeStartsFromWhereItStopped() async throws {
        let file = await Task.detached { Self.longFile() }.value
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data, tag: 1, log: log)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            try await song.fetcher.waitUntilComplete()
            probe.setClock(Self.second)
            await output.lookAgain()
            await output.pause()

            probe.setStaleRead(100 * Self.second, now: true)
            #expect(await output.snapshot().sample == 44_100, "paused, counted where it stopped")
            let before = events.all.count
            await output.play()
            try await Task.sleep(for: .seconds(1))
            await output.lookAgain()
            let wrong = events.all.dropFirst(before).contains {
                switch $0 {
                case .stalled, .ended: true
                default: false
                }
            }
            #expect(!wrong, "\(log.text)")
            #expect(probe.clock == Self.second, "the time given again with the rate")
            let snapshot = await output.snapshot()
            #expect(snapshot.state == .playing)
            #expect(snapshot.sample == 44_100)
            probe.setClock(Self.second + Self.second / 10)
            await output.lookAgain()
            #expect(await output.snapshot().sample == 48_510)
            await output.stop()
        }
    }

    /// SHOULD FIX 1: a seek back of 1 s, the old read 1.5 s ahead of the seek, inside the
    /// enqueued audio. Bounded by the end of the enqueued audio alone, it was believed and the
    /// time jumped ahead; bounded by the time since the start, it is set aside.
    @Test func aSeekBackWhoseOldReadLiesInsideTheEnqueuedAudioIsSetAside() async throws {
        let file = await Task.detached { Self.longFile() }.value
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data, tag: 1, log: log)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            try await song.fetcher.waitUntilComplete()
            probe.setClock(Self.second)
            await output.lookAgain()
            probe.setClock(2 * Self.second)
            await output.lookAgain()

            let stale = 5 * Self.second / 2
            probe.setStaleRead(stale)
            await output.seek(toSample: 44_100)
            _ = try #require(await Self.start(events, .seek), "\(log.text)")
            // Up to the ceiling, so that the old read lies inside the enqueued audio.
            #expect(await Self.waitUntil(events, log: log) { (probe.buffersSinceFlush.last?.endTicks ?? 0) > 3 * Self.second - Self.block })
            await output.lookAgain()
            let snapshot = await output.snapshot()
            #expect(snapshot.sample == 44_100, "\(log.text)")
            #expect(snapshot.lastSetAsideRead == stale)
            #expect(snapshot.clockReadsSetAside > 0)
            await output.stop()
        }
    }

    /// The iPhone experiment: a seek sets the clock's time as soon as the song is placed, while
    /// the clock stands and the bytes are fetched, not only with the start's rate.
    @Test func aSeekSetsTheClocksTimeWhileItStandsBeforeTheStart() async throws {
        let file = await Task.detached { Self.longFile() }.value
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data, tag: 1, log: log) {
                $0.answerAll(.stallAfter(bodyBytes: file.data.count * 6 / 10))
            }
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            probe.setClock(Self.second / 2)
            await output.lookAgain()
            let target = file.totalSamples * 9 / 10
            await output.seek(toSample: target)
            #expect(probe.rate == 0)
            #expect(probe.clock == target * Self.cdTick, "\(log.text)")
            let started = events.all.contains { if case .started(let start) = $0 { start.reason == .seek } else { false } }
            #expect(!started, "its bytes haven't come")
            await output.stop()
        }
    }
}

extension OwnPlayerEngineTests {
    /// The same old time read after a Play, for good: the clock counts as standing, so the
    /// watchdog makes a new renderer (a new synchronizer, which the iPhone run never saw read an
    /// old time), and the song plays on from where it stood. No stall and resume in turns, no
    /// time from the old read, no end. The event log says it, and has the fetcher's requests.
    @Test func aClockThatKeepsReadingAnOldTimeAfterAPlayIsRecoveredInsteadOfStalling() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let h = Self.harness(rig, stuckClockLimit: Self.stuckLimit)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let first = h.probe
            first.setClock(Self.second / 2)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains(0.5) })
            h.engine.pause()
            await h.engine.commandsDone()

            first.setStaleRead(100 * Self.second)
            let played = h.recorder.events.count
            h.engine.play()
            try #require(await Self.waitUntil { h.factory.count == 2 }, "recovered by the watchdog")
            let fresh = h.factory.probes[1]
            #expect(await Self.waitUntil { fresh.rate == 1 })
            #expect(fresh.clock == Self.second / 2, "the new clock starts where the old one stood")
            fresh.setClock(Self.second * 3 / 4)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id, after: played).contains(0.75) })
            let times = h.recorder.times(of: a.id, after: played)
            let farthest = times.max() ?? 0
            #expect(farthest <= 0.75, "\(times)")
            let after = Array(h.recorder.events.dropFirst(played))
            let waits = after.filter { $0 == .state(.waiting) }.count
            #expect(waits <= 1, "\(after)")
            let ended = after.contains(.advanced(to: nil))
            #expect(!ended)
            #expect(h.recorder.failures.isEmpty)
            let lines = try Self.logLines(log)
            let tag = PlaybackEventLog.tag(a.id)
            let setAside = lines.contains { $0.contains("clock read tick \(100 * Self.second) set aside, counted at tick \(Self.second / 2)") }
            #expect(setAside, "\(lines)")
            let start = lines.contains { $0.contains("own engine: item \(tag) fetch #1 start 0 to end") }
            let firstByte = lines.contains { $0.contains("item \(tag) fetch #1 first byte after ") && $0.hasSuffix(" ms at 0") }
            #expect(start && firstByte, "\(lines)")
            let believed = lines.contains { $0.contains("own engine: clock believed after ") && $0.hasSuffix(" reads set aside") }
            #expect(believed, "\(lines)")
            h.engine.setItems([])
        }
    }
}
