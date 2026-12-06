import AudioToolbox
import CoreMedia
import Foundation
@testable import JellyfinMusicCore
import Testing

/// The output actor with a recording fake renderer whose clock moves only when a test moves it:
/// what was enqueued is read from the buffers' timestamps and samples, not from waiting. The
/// songs come from loopback servers (some paced, held, cutting or refusing). Every wait returns
/// at once when the output has failed and gives up after 5 s. One short smoke test makes a real
/// renderer, muted first.
@Suite("Engine output")
struct EngineOutputTests {
    static let second = EngineTime.ticksPerSecond
    static let cdTick: Int64 = 1_280
    static let highTick: Int64 = 588
    static let block: Int64 = 4_096 * cdTick

    static func output(
        _ probe: EngineRendererProbe, options: EngineOptions = EngineOptions(muted: true), log: EngineLogLines? = nil
    ) -> EngineOutput {
        EngineOutput(options: options, log: log?.sink) { EngineFakeRenderer(probe: probe) }
    }

    /// 60 frames of 4096 samples (5.6 s, about 1 MB): long enough for a paced server to matter.
    static func longFile() -> FLACTestFiles.File {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 60))
        options.isVariableBlockSize = false
        return FLACTestFiles.make(options)
    }

    static let slow = RangeTestServer.Pace(chunk: 4_096, interval: .milliseconds(10))

    /// Waits until `condition` holds (the output works asynchronously): false at once when the
    /// output has failed (the failure is recorded, so the test says why), or after `timeout`.
    static func waitUntil(
        _ events: EngineEventLog, timeout: Duration = .seconds(5), log: EngineLogLines? = nil, _ condition: () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if let failure = events.failure {
                Issue.record("the output failed: \(failure)\n\(log?.text ?? "")")
                return false
            }
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// Whether `fetcher` gets closed within 5 s (the output closes them from a task).
    static func closed(_ fetcher: RangeFetcher) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if await EngineTrackDriver.isClosed(fetcher) { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    static func start(_ events: EngineEventLog, _ reason: EngineOutput.Start.Reason, timeout: Duration = .seconds(5)) async -> EngineOutput.Start? {
        let event = await events.first(timeout: timeout) {
            if case .started(let start) = $0, start.reason == reason { return true }
            return false
        }
        if case .started(let start)? = event { return start }
        return nil
    }

    static func failure(_ events: EngineEventLog, timeout: Duration = .seconds(5)) async -> EngineFailure? {
        let event = await events.first(timeout: timeout) {
            if case .failed = $0 { return true }
            return false
        }
        if case .failed(let failure)? = event { return failure }
        return nil
    }

    /// Waits until the output's own state says so, for what the probe sees before the output.
    static func becomes(timeout: Duration = .seconds(5), _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    static func happened(_ events: EngineEventLog, _ match: @escaping (EngineOutput.Event) -> Bool) async -> Bool {
        await events.first(where: match) != nil
    }

    /// The values of the buffers' PCM, one per channel's sample.
    static func values(_ buffers: [EngineRendererProbe.Buffer]) -> [Int32] {
        buffers.flatMap { EngineValues.values($0.bytes, bytesPerValue: Int($0.bitsPerChannel) / 8) }
    }

    static func samples(_ buffers: [EngineRendererProbe.Buffer]) -> Int64 {
        Int64(buffers.reduce(0) { $0 + $1.frameCount })
    }

    static func areContiguous(_ buffers: [EngineRendererProbe.Buffer]) -> Bool {
        zip(buffers, buffers.dropFirst()).allSatisfy { $0.endTicks == $1.ticks }
    }

    static func noFlushAfterTheFirstBuffer(_ probe: EngineRendererProbe) -> Bool {
        let entries = probe.entries
        guard let first = entries.firstIndex(where: { if case .buffer = $0 { true } else { false } }) else { return false }
        return !entries[first...].contains(.flush)
    }

    // MARK: - Starts and seeks

    @Test func aLoadAndASeekStartTheClockAtTheAskedSampleWithItsSamplesEnqueued() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)

            await output.load(song)
            let load = try #require(await Self.start(events, .load))
            #expect(load.song == 1)
            #expect(load.askedSample == 0)
            #expect(load.resumedAtSample == 0)
            #expect(probe.buffersSinceFlush.first?.ticks == 0)
            #expect(probe.rate == 1)

            let target: Int64 = 50_000
            await output.seek(toSample: target)
            let seek = try #require(await Self.start(events, .seek))
            #expect(seek.askedSample == target)
            #expect(seek.resumedAtSample == target)
            #expect(probe.clock == target * Self.cdTick)
            let buffers = probe.buffersSinceFlush
            #expect(buffers.first?.ticks == target * Self.cdTick)
            #expect(Self.areContiguous(buffers))
            let enqueued = Self.samples(buffers)
            #expect(enqueued > 0)
            #expect(EngineValues.difference(Self.values(buffers), EngineValues.reference(fixture, target..<target + enqueued)) == nil)

            let snapshot = await output.snapshot()
            #expect(snapshot.state == .playing)
            #expect(snapshot.song == 1)
            #expect(snapshot.sample == target)
            #expect(snapshot.sampleRate == 44_100)

            await output.pause()
            #expect(probe.rate == 0)
            #expect(await output.snapshot().state == .paused)
            await output.play()
            #expect(probe.rate == 1)
            await output.stop()
            #expect(await output.snapshot().state == .idle)
        }
    }

    /// Phase 34: the player's start position is in seconds, known as a sample only once the
    /// header gives the rate. Nothing before it is enqueued: no sound from 0 first.
    @Test func aLoadInSecondsStartsAtItsSampleWithNothingEnqueuedBeforeIt() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            #expect(await output.seek(toSeconds: 1) == false, "nothing loaded")

            await output.load(song, fromSeconds: 1)
            let load = try #require(await Self.start(events, .load))
            #expect(load.askedSample == 44_100)
            #expect(load.resumedAtSample == 44_100)
            #expect(probe.clock == 44_100 * Self.cdTick)
            #expect(probe.buffers.first?.ticks == 44_100 * Self.cdTick, "the first buffer ever enqueued")
            #expect(probe.buffers.allSatisfy { $0.ticks >= 44_100 * Self.cdTick })
            let buffers = probe.buffersSinceFlush
            #expect(EngineValues.difference(Self.values(buffers), EngineValues.reference(fixture, 44_100..<44_100 + Self.samples(buffers))) == nil)

            #expect(await output.seek(toSeconds: 0.5))
            let seek = try #require(await Self.start(events, .seek))
            #expect(seek.askedSample == 22_050)
            #expect(probe.buffersSinceFlush.first?.ticks == 22_050 * Self.cdTick)
            await output.stop()
            #expect(await output.seek(toSeconds: 0.5) == false, "stopped")
        }
    }

    @Test func aSeekInSecondsWhileTheSongOpensAndOddSecondsLandOnTheirSamples() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            // Asked at once, while the header is still being read.
            await output.load(song, fromSeconds: .nan)
            #expect(await output.seek(toSeconds: 1.5))
            let seek = try #require(await Self.start(events, .seek))
            #expect(seek.askedSample == 66_150)
            #expect(seek.resumedAtSample == 66_150)
            #expect(probe.buffersSinceFlush.first?.ticks == 66_150 * Self.cdTick)
            await output.stop()
        }
        #expect(EngineOutput.sample(at: 1, rate: 44_100) == 44_100)
        #expect(EngineOutput.sample(at: 0.5, rate: 96_000) == 48_000)
        #expect(EngineOutput.sample(at: -1, rate: 44_100) == 0)
        #expect(EngineOutput.sample(at: .infinity, rate: 44_100) == 0)
        #expect(EngineOutput.sample(at: 1e15, rate: 44_100) == EngineOutput.farthestSample)
    }

    @Test func aSeekWhileTheSongOpensLandsOnTheAskedSample() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(fixture.data) { $0.hold() }
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            let target: Int64 = 50_000
            await output.seek(toSample: target)
            server.release()

            let start = try #require(await Self.start(events, .seek))
            #expect(start.askedSample == target)
            #expect(start.resumedAtSample == target)
            #expect(events.starts.count == 1)
            let buffers = probe.buffersSinceFlush
            #expect(buffers.first?.ticks == target * Self.cdTick)
            let enqueued = Self.samples(buffers)
            #expect(EngineValues.difference(Self.values(buffers), EngineValues.reference(fixture, target..<target + enqueued)) == nil)
            await output.stop()
        }
    }

    @Test func aReadFromBeforeASeekIsDropped() async throws {
        let file = Self.longFile()
        try await EngineTestRig.withRig { rig in
            // Paced, so that reads are under way when the seek comes.
            let (song, _) = try await rig.song(file.data) { $0.setPace(Self.slow) }
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load))

            let target: Int64 = 100_000
            await output.seek(toSample: target)
            let seek = try #require(await Self.start(events, .seek))
            #expect(seek.resumedAtSample == target)
            #expect(await Self.waitUntil(events) { Self.samples(probe.buffersSinceFlush) >= 22_050 })
            let buffers = probe.buffersSinceFlush
            #expect(buffers.first?.ticks == target * Self.cdTick)
            #expect(Self.areContiguous(buffers))
            #expect(EngineValues.difference(Self.values(buffers), EngineValues.written(target..<target + Self.samples(buffers))) == nil)
            #expect(events.failure == nil)
            await output.stop()
        }
    }

    // MARK: - The feed and the renderer

    @Test func theFeedStaysWithinTwoSecondsOfTheClock() async throws {
        let file = Self.longFile()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data)
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load))

            #expect(await Self.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > 2 * Self.second - Self.block })
            probe.setClock(Self.second)
            await output.lookAgain()
            #expect(await Self.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > 3 * Self.second - Self.block })
            for buffer in probe.buffers {
                let ahead = (buffer.endTicks ?? .max) - max(buffer.clockAtEnqueue, 0)
                #expect(ahead <= 2 * Self.second, "buffer at \(buffer.ticks)")
            }
            #expect(Self.areContiguous(probe.buffersSinceFlush))
            await output.stop()
        }
    }

    @Test func theRenderersCallbackKeepsTheFeedGoing() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            // The fake takes 1 s ahead of its clock, then says it isn't ready.
            let probe = EngineRendererProbe(capacity: Self.second)
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load))
            #expect(await Self.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) >= Self.second })
            #expect((probe.buffers.last?.endTicks ?? 0) < Self.second + Self.block)

            // Moving the clock makes room: the fake runs the output's block on its queue, and
            // the feed goes on without a look from the test.
            let calls = probe.callbacksRun
            probe.setClock(Self.second / 2)
            #expect(await Self.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) >= 3 * Self.second / 2 })
            #expect(probe.callbacksRun > calls)
            // Every callback ran on the output's queue: none took the `Task` way round.
            #expect(output.callbacksThatHopped == 0)
            #expect(Self.areContiguous(probe.buffersSinceFlush))
            await output.stop()
        }
    }

    // MARK: - Stalls and network errors

    @Test func aSlowServerStallsTheClockAndItResumesWhenTheBytesArrive() async throws {
        let file = Self.longFile()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            // 100 kB/s, slower than the song (about 176 kB/s): only the end of the pace resumes it.
            let (song, server) = try await rig.song(file.data, log: log) {
                $0.setPace(RangeTestServer.Pace(chunk: 1_024, interval: .milliseconds(10)))
            }
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load), "\(log.text)")

            // The clock at the end of what is enqueued while the next bytes are slow to come.
            // Timed from before the stall can begin: the stall's own time starts when the output
            // decides it, which the event reaches the test only later (under load, by 90 ms).
            let stalledAt = ContinuousClock.now
            probe.setClock(probe.buffers.last?.endTicks ?? 0)
            await output.lookAgain()
            #expect(await Self.happened(events) { if case .stalled(song: 1, sample: _) = $0 { true } else { false } }, "\(log.text)")
            #expect(await output.snapshot().state == .waiting, "\(log.text)")
            #expect(probe.rate == 0, "\(log.text)")

            // Paused for a while during the stall: that time isn't stall time.
            await output.pause()
            try await Task.sleep(for: .milliseconds(300))
            await output.play()
            server.setPace(nil)
            let resumed = await events.first { if case .resumed = $0 { true } else { false } }
            let elapsed = (ContinuousClock.now - stalledAt).timeInterval
            guard case .resumed(let resumedSong, _, let seconds, _)? = resumed else {
                Issue.record("no resume\n\(log.text)")
                return
            }
            #expect(resumedSong == 1, "\(log.text)")
            #expect(seconds > 0, "\(log.text)")
            #expect(seconds < elapsed - 0.25, "\(seconds) s stalled, \(elapsed) s elapsed\n\(log.text)")
            #expect(await output.snapshot().state == .playing, "\(log.text)")
            #expect(probe.rate == 1, "\(log.text)")
            await output.stop()
        }
    }

    @Test func aCutDuringPlaybackIsAWaitWhileTheFetcherRetries() async throws {
        let file = Self.longFile()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            // Every answer breaks off after 250 kB (1.42 s of this file's 176 kB/s); the fetcher
            // retries 100 ms later from there. Paced at 200 kB/s, slower than the feed can take
            // bytes, so the feed reads right behind the request and a read is waiting when the
            // cut comes: the read fails, the output waits, the fetcher's retry fires and the read
            // is made again. (With a fast server the fill runs ahead of the feed, no read waits
            // at the cut, and the feed's next read starts a request at once, which cancels the
            // pending retry: playback goes on, but neither path is exercised.) The start, 0.5 s
            // or about 90 kB, comes before the cut. (At 150 kB the margin was too thin under load: a
            // reset connection loses the bytes in flight, and the client once saw the cut at 98,304,
            // before the start; Phase 34.)
            let (song, server) = try await rig.song(file.data, retries: true, log: log) {
                $0.setPace(RangeTestServer.Pace(chunk: 2_048, interval: .milliseconds(10)))
                $0.answerAll(.cut(afterBodyBytes: 250_000))
            }
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load), "\(log.text)")

            // The fill is on from the open's start, so the first request reads on past the open's
            // 64 KiB and its cut lands at byte 250,000, about 1.42 s of audio; the retry's request
            // from there is cut at 500,000 (2.84 s). 1.6 s (about byte 282,000) is past the first
            // cut and under the 2 s ahead of the standing clock.
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) >= 8 * Self.second / 5 }, "\(log.text)")
            #expect(events.failure == nil, "\(log.text)")
            let started = log.index(of: "engine started song")
            let cut = log.index(of: " failed at ")
            #expect((started ?? .max) < (cut ?? -1), "no cut after the start\n\(log.text)")
            #expect(log.index(of: "failed with network") != nil, "no read met the cut\n\(log.text)")
            // The read waited for the first byte it lacked or the retry's time, not the next
            // poll: it is made again no sooner than the retry delay (100 ms, less the few
            // milliseconds between the fetcher's failure and the output's line about it).
            let failedAt = log.time(of: "failed with network")
            let againAt = log.time(of: "reading again")
            #expect(againAt != nil, "\(log.text)")
            if let failedAt, let againAt {
                #expect(againAt - failedAt >= .milliseconds(90), "read again after \(againAt - failedAt)\n\(log.text)")
            }
            #expect(await song.fetcher.retryHistory.count >= 1, "\(log.text)")
            #expect(server.requests.count >= 2, "\(log.text)")
            let buffers = probe.buffersSinceFlush
            #expect(Self.areContiguous(buffers))
            #expect(EngineValues.difference(Self.values(buffers), EngineValues.written(0..<Self.samples(buffers))) == nil)
            await output.stop()
        }
    }

    @Test func aFetcherClosedByItselfIsAFailureNotASilentStop() async throws {
        let file = Self.longFile()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data) { $0.setPace(Self.slow) }
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load))
            await song.fetcher.close()
            probe.setClock(Self.second)
            await output.lookAgain()
            #expect(await Self.failure(events) == .cancelled)
            #expect(await output.snapshot().state == .failed(.cancelled))
            await output.stop()
        }
    }

    // MARK: - Two songs

    @Test func theNextSongFollowsOnTheTickAfterTheLastSampleWithoutAFlush() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let probe = EngineRendererProbe()
            // Room for both songs, so all of them is enqueued with the clock standing at 0.
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))

            let join = first.totalSamples * Self.cdTick
            let end = join + second.totalSamples * Self.highTick
            #expect(await Self.waitUntil(events) { probe.buffers.last?.endTicks == end })
            #expect(Self.noFlushAfterTheFirstBuffer(probe))
            #expect(events.openedSongs == [1, 2])

            let buffers = probe.buffers
            #expect(Self.areContiguous(buffers))
            let cd = buffers.filter { $0.sampleRate == 44_100 }
            let high = buffers.filter { $0.sampleRate == 96_000 }
            #expect(cd.count + high.count == buffers.count)
            #expect(cd.last?.endTicks == join)
            #expect(high.first?.ticks == join)
            #expect(cd.allSatisfy { $0.bitsPerChannel == 16 })
            #expect(high.allSatisfy { $0.bitsPerChannel == 32 })
            #expect(EngineValues.difference(Self.values(cd), EngineValues.reference(first, 0..<first.totalSamples)) == nil)
            #expect(EngineValues.difference(Self.values(high), EngineValues.reference(second, 0..<second.totalSamples)) == nil)

            // Before the join the state names the first song and the next one.
            probe.setClock(join - Self.cdTick)
            await output.lookAgain()
            var snapshot = await output.snapshot()
            #expect(snapshot.song == 1)
            #expect(snapshot.sample == first.totalSamples - 1)
            #expect(snapshot.nextSong == 2)

            // Then the second song; the first one's fetcher is closed once the clock passed it.
            probe.setClock(join + 10 * Self.highTick)
            await output.lookAgain()
            snapshot = await output.snapshot()
            #expect(snapshot.song == 2)
            #expect(snapshot.sample == 10)
            #expect(snapshot.sampleRate == 96_000)
            #expect(snapshot.nextSong == nil)
            #expect(await Self.happened(events) { if case .songChanged(song: 2, joinTick: .some(join)) = $0 { true } else { false } })
            #expect(await Self.closed(songA.fetcher))

            // The end, reported once: looked at twice more, then a seek, whose start comes after
            // any second report in the event stream.
            probe.setClock(end)
            await output.lookAgain()
            await output.lookAgain()
            #expect(await Self.happened(events) { $0 == .ended(song: 2) })
            #expect(await output.snapshot().state == .ended)
            #expect(probe.rate == 0)
            await output.seek(toSample: 0)
            _ = try #require(await Self.start(events, .seek))
            #expect(events.all.filter { $0 == .ended(song: 2) }.count == 1)
            await output.stop()
        }
    }

    /// Phase 34: the player's next item can change after the output joined the old one in its
    /// feed. `replaceNext` flushes only from the join tick: the current song's tail stays.
    @Test func aNextSongReplacedAfterItsJoinIsFlushedFromTheJoinOnly() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let (songC, _) = try await rig.song(first.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join + second.totalSamples * Self.highTick })

            probe.setClock(Self.second / 2)
            let flushes = probe.flushCount
            #expect(await output.replaceNext(songB, after: 1), "the same song changes nothing")
            #expect(await output.replaceNext(songC, after: 2) == false, "the clock isn't in song 2")
            #expect(probe.partialFlushes.isEmpty)

            #expect(await output.replaceNext(songC, after: 1))
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == 2 * join })
            let enqueued = probe.enqueued
            #expect(probe.flushCount == flushes, "no whole flush")
            #expect(probe.partialFlushes == [join])
            #expect(enqueued.first?.ticks == 0, "the first song's audio stayed")
            #expect(Self.areContiguous(enqueued))
            let expected = EngineValues.reference(first, 0..<first.totalSamples) + EngineValues.reference(first, 0..<first.totalSamples)
            #expect(EngineValues.difference(Self.values(enqueued), expected) == nil)
            #expect(probe.clock == Self.second / 2)
            #expect(probe.rate == 1)
            #expect(await output.snapshot().nextSong == 3)
            #expect(await Self.closed(songB.fetcher))
            #expect(!events.all.contains { if case .stalled = $0 { true } else { false } })

            // None: C, joined in turn, is taken out of the feed too, and A ends the timeline.
            #expect(await output.replaceNext(nil, after: 1))
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join && probe.partialFlushes.count == 2 })
            // The probe takes the buffers before it answers: the output forgets C a moment later.
            #expect(await Self.becomes { await output.snapshot().nextSong == nil })
            #expect(await Self.closed(songC.fetcher))
            probe.setClock(join)
            await output.lookAgain()
            #expect(await Self.happened(events) { $0 == .ended(song: 1) })
            await output.stop()
        }
    }

    /// The renderer can refuse a flush from a time (too close to the playhead): then everything
    /// is flushed and enqueued again from the clock, and the new song still follows.
    @Test func aRefusedFlushFromTheJoinFallsBackToEnqueuingAgainFromTheClock() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let (songC, _) = try await rig.song(first.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join + second.totalSamples * Self.highTick })
            probe.setClock(Self.second / 2)
            probe.setRefusesPartialFlush(true)
            let flushes = probe.flushCount
            #expect(await output.replaceNext(songC, after: 1))
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == 2 * join })
            let enqueued = probe.enqueued
            #expect(probe.flushCount == flushes + 1)
            #expect(enqueued.first?.ticks == 22_050 * Self.cdTick, "again from the clock")
            let expected = EngineValues.reference(first, 22_050..<first.totalSamples) + EngineValues.reference(first, 0..<first.totalSamples)
            #expect(EngineValues.difference(Self.values(enqueued), expected) == nil)
            #expect(probe.clock == Self.second / 2)
            #expect(probe.rate == 1)
            #expect(await Self.closed(songB.fetcher))
            await output.stop()
        }
    }

    enum Overtaker: String, CaseIterable, Sendable { case automaticFlush, seek }

    /// A flush from the join that hasn't been answered yet, overtaken by a whole flush (the
    /// renderer's own, or a seek in the current song): the new song still follows, not the old.
    @Test(arguments: Overtaker.allCases)
    func aReplacementWhoseFlushIsOvertakenStillFollows(_ overtaker: Overtaker) async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let (songC, _) = try await rig.song(first.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join + second.totalSamples * Self.highTick })
            probe.setClock(Self.second / 2)
            probe.setWithholdsPartialFlushAnswers(true)
            #expect(await output.replaceNext(songC, after: 1))
            #expect(probe.partialFlushes == [join])

            let from: Int64
            switch overtaker {
            case .automaticFlush:
                probe.flushAutomatically(at: nil)
                from = 22_050
            case .seek:
                await output.seek(toSample: 10_000)
                _ = try #require(await Self.start(events, .seek))
                from = 10_000
            }
            #expect(await Self.waitUntil(events) { probe.enqueued.first?.ticks == from * Self.cdTick && probe.enqueued.last?.endTicks == 2 * join })
            let enqueued = probe.enqueued
            let expected = EngineValues.reference(first, from..<first.totalSamples) + EngineValues.reference(first, 0..<first.totalSamples)
            #expect(EngineValues.difference(Self.values(enqueued), expected) == nil, "A, then C: not B")
            #expect(await output.snapshot().nextSong == 3)
            #expect(await Self.closed(songB.fetcher))

            // The renderer's late answer is stale: nothing changes.
            let flushes = probe.flushCount
            probe.answerWithheld()
            await output.lookAgain()
            #expect(probe.flushCount == flushes)
            #expect(probe.enqueued.count == enqueued.count)
            #expect(await output.snapshot().nextSong == 3)
            await output.stop()
            #expect(await Self.closed(songC.fetcher))
        }
    }

    /// The renderer doesn't answer the flush from the join: after a second the output stops
    /// waiting for it and enqueues again from the clock, as when it refuses; C follows.
    @Test func aFlushFromTheJoinNeverAnsweredFallsBackAfterItsDeadline() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let (songC, _) = try await rig.song(first.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join + second.totalSamples * Self.highTick })
            probe.setClock(Self.second / 2)
            probe.setWithholdsPartialFlushAnswers(true)
            let flushes = probe.flushCount
            let asked = ContinuousClock.now
            #expect(await output.replaceNext(songC, after: 1))
            #expect(await Self.waitUntil(events) { probe.flushCount == flushes + 1 && probe.enqueued.last?.endTicks == 2 * join })
            #expect(ContinuousClock.now - asked >= EngineOutput.partialFlushDeadline)
            let enqueued = probe.enqueued
            #expect(enqueued.first?.ticks == 22_050 * Self.cdTick, "again from the clock")
            let expected = EngineValues.reference(first, 22_050..<first.totalSamples) + EngineValues.reference(first, 0..<first.totalSamples)
            #expect(EngineValues.difference(Self.values(enqueued), expected) == nil)
            #expect(probe.clock == Self.second / 2)
            #expect(probe.rate == 1)
            #expect(await output.snapshot().nextSong == 3)
            #expect(await Self.closed(songB.fetcher))

            probe.answerWithheld()
            await output.lookAgain()
            #expect(probe.flushCount == flushes + 1, "the late answer changes nothing")
            #expect(await output.snapshot().nextSong == 3)
            await output.stop()
        }
    }

    @Test func aNextSongReplacedWhilePausedFollowsAndThePauseStays() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let (songC, _) = try await rig.song(first.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join + second.totalSamples * Self.highTick })
            probe.setClock(Self.second)
            await output.pause()
            #expect(await output.replaceNext(songC, after: 1))
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == 2 * join })
            #expect(probe.partialFlushes == [join])
            #expect(probe.rate == 0)
            #expect(await output.snapshot().state == .paused)
            #expect(probe.enqueued.allSatisfy { $0.sampleRate == 44_100 })
            await output.play()
            #expect(probe.rate == 1)
            await output.stop()
        }
    }

    @Test func aNextSongReplacedWhileTheCurrentOneStallsFollowsIt() async throws {
        let file = Self.longFile()
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        let third = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            // 100 kB/s, slower than the song.
            let (songA, serverA) = try await rig.song(file.data, tag: 1) {
                $0.setPace(RangeTestServer.Pace(chunk: 1_024, interval: .milliseconds(10)))
            }
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let (songC, _) = try await rig.song(third.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            probe.setClock(probe.enqueued.last?.endTicks ?? 0)
            await output.lookAgain()
            #expect(await Self.happened(events) { if case .stalled(song: 1, sample: _) = $0 { true } else { false } })

            #expect(await output.replaceNext(songC, after: 1))
            #expect(await Self.closed(songB.fetcher))
            serverA.setPace(nil)
            let join = Int64(file.totalSamples) * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join + third.totalSamples * Self.cdTick })
            #expect(await Self.happened(events) { if case .resumed(song: 1, sample: _, stalledSeconds: _, margin: _) = $0 { true } else { false } })
            #expect(probe.enqueued.allSatisfy { $0.sampleRate == 44_100 }, "nothing of song 2")
            #expect(Self.areContiguous(probe.enqueued))
            await output.stop()
        }
    }

    @Test func aNextSongReplacedWhileASeeksStartWaitsFollowsTheSeek() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let (songC, _) = try await rig.song(first.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join + second.totalSamples * Self.highTick })

            // Paused, so the seek's start waits for Play.
            await output.pause()
            await output.seek(toSample: 10_000)
            #expect(await output.snapshot().state == .paused)
            #expect(await output.replaceNext(songC, after: 1))
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == 2 * join })
            let enqueued = probe.enqueued
            #expect(enqueued.first?.ticks == 10_000 * Self.cdTick)
            let expected = EngineValues.reference(first, 10_000..<first.totalSamples) + EngineValues.reference(first, 0..<first.totalSamples)
            #expect(EngineValues.difference(Self.values(enqueued), expected) == nil)
            await output.play()
            let seek = try #require(await Self.start(events, .seek))
            #expect(seek.askedSample == 10_000)
            #expect(await output.snapshot().nextSong == 3)
            await output.stop()
        }
    }

    @Test func aSeekInSecondsForASongNoLongerAtTheClockIsRefused() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.enqueued.last?.endTicks == join + second.totalSamples * Self.highTick })
            probe.setClock(join + 100 * Self.highTick)
            let flushes = probe.flushCount
            #expect(await output.seek(toSeconds: 0.5, inSong: 1) == false)
            #expect(probe.flushCount == flushes)
            #expect(await output.seek(toSeconds: 0.5, inSong: 2))
            let seek = try #require(await Self.start(events, .seek))
            #expect(seek.song == 2 && seek.askedSample == 48_000)
            await output.stop()
        }
    }

    @Test func aSeekInsideTheSecondSongLandsOnItsSample() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > join })
            probe.setClock(join + 100 * Self.highTick)
            await output.lookAgain()
            #expect(await Self.happened(events) { if case .songChanged(song: 2, joinTick: .some(join)) = $0 { true } else { false } })

            let target: Int64 = 10_000
            await output.seek(toSample: target)
            let seek = try #require(await Self.start(events, .seek))
            #expect(seek.song == 2)
            #expect(seek.resumedAtSample == target)
            #expect(probe.clock == join + target * Self.highTick)
            let buffers = probe.buffersSinceFlush
            #expect(buffers.first?.ticks == join + target * Self.highTick)
            #expect(buffers.allSatisfy { $0.sampleRate == 96_000 })
            #expect(EngineValues.difference(Self.values(buffers), EngineValues.reference(second, target..<target + Self.samples(buffers))) == nil)
            #expect(await output.snapshot().song == 2)
            await output.stop()
        }
    }

    @Test func aNextSongGivenLaterFollowsTheSame() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            // The first song is all enqueued and nothing follows yet.
            #expect(await Self.waitUntil(events) { probe.buffers.last?.endTicks == join })

            await output.setNext(songB)
            #expect(await output.snapshot().nextSong == 2)
            let end = join + second.totalSamples * Self.highTick
            #expect(await Self.waitUntil(events) { probe.buffers.last?.endTicks == end })
            #expect(Self.noFlushAfterTheFirstBuffer(probe))
            #expect(Self.areContiguous(probe.buffers))
            let high = probe.buffers.filter { $0.sampleRate == 96_000 }
            #expect(high.first?.ticks == join)
            #expect(EngineValues.difference(Self.values(high), EngineValues.reference(second, 0..<second.totalSamples)) == nil)
            await output.stop()
        }
    }

    /// The second song's buffers: from the join on, contiguous, its samples from 0.
    static func expectFollowsOn(_ probe: EngineRendererProbe, join: Int64, log: EngineLogLines) {
        #expect(Self.noFlushAfterTheFirstBuffer(probe), "\(log.text)")
        let buffers = probe.buffers
        #expect(Self.areContiguous(buffers), "\(log.text)")
        let after = buffers.filter { $0.ticks >= join }
        #expect(after.first?.ticks == join, "\(log.text)")
        #expect(EngineValues.difference(Self.values(after), EngineValues.written(0..<Self.samples(after))) == nil)
    }

    @Test func aNextSongThatOpensLateHoldsTheStallUntilItJoins() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = Self.longFile()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1, log: log)
            let (songB, serverB) = try await rig.song(second.data, tag: 2, log: log) { $0.hold() }
            let probe = EngineRendererProbe()
            // The default options: 2 s ahead, so the second song (5.6 s) doesn't fit at once.
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) > 2 * Self.second - 2 * Self.block })

            // The clock is seen running inside the enqueued audio first, as a real one is
            // (`clockNow()` sets aside a first read past it), then 100 samples before the end of
            // the first song, the second one still opening.
            probe.setClock(Self.cdTick)
            await output.lookAgain()
            probe.setClock(join - 100 * Self.cdTick)
            await output.lookAgain()
            #expect(await Self.happened(events) { if case .stalled(song: 1, sample: _) = $0 { true } else { false } }, "\(log.text)")
            // The clock was moved past what was enqueued, so the stall may come while the last
            // frames are still being read (seen under load): the first song's end is enqueued soon.
            #expect(await Self.waitUntil(events, log: log) { probe.buffers.last?.endTicks == join }, "\(log.text)")
            // All of the first song has arrived, and still no resume.
            await output.lookAgain()
            #expect(!events.all.contains { if case .resumed = $0 { true } else { false } }, "\(log.text)")
            #expect(await output.snapshot().state == .waiting)

            serverB.release()
            #expect(await Self.happened(events) { if case .resumed = $0 { true } else { false } }, "\(log.text)")
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) >= join + 3 * Self.second / 2 }, "\(log.text)")
            Self.expectFollowsOn(probe, join: join, log: log)
            await output.stop()
        }
    }

    @Test func aNextSongWhoseAudioComesLateAfterTheJoinResumesWithoutASeek() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        // The second song at 192 kHz (768 kB/s, 4.3 s): its open reads the first 64 kB, which
        // is under 0.09 s of its audio, and small paced chunks while it opens keep the fetcher
        // from caching more (it stops a request once the read is served, a chunk later at
        // most). So after the join the feed soon waits for the server, within 0.25 s of the
        // clock standing 0.1 s before the first song's end.
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 200))
        options.isVariableBlockSize = false
        options.sampleRate = 192_000
        let second = FLACTestFiles.make(options)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1, log: log)
            let (songB, serverB) = try await rig.song(second.data, tag: 2, log: log) {
                $0.setPace(RangeTestServer.Pace(chunk: 4_096, interval: .milliseconds(5)))
            }
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            #expect(await Self.waitUntil(events, log: log) { events.openedSongs.contains(2) }, "\(log.text)")
            let join = first.totalSamples * Self.cdTick

            // The second song is open; from here its server holds every answer, then sends at
            // full speed once it lets them go.
            serverB.hold()
            serverB.setPace(nil)
            let requestsBefore = serverB.requests.count
            // 0.1 s before the end of the first song: the feed enqueues the rest of it, joins
            // the second one, enqueues what its open cached and waits for the server, so the
            // clock stalls in the first song.
            probe.setClock(join - 4_410 * Self.cdTick)
            await output.lookAgain()
            #expect(await Self.happened(events) { if case .stalled(song: 1, sample: _) = $0 { true } else { false } }, "\(log.text)")
            let enqueued = probe.buffers.last?.endTicks ?? 0
            #expect(enqueued >= join && enqueued < join + Self.second / 10, "\(log.text)")
            #expect(await output.snapshot().nextSong == 2)
            await output.lookAgain()
            #expect(!events.all.contains { if case .resumed = $0 { true } else { false } }, "\(log.text)")

            serverB.release()
            #expect(await Self.happened(events) { if case .resumed = $0 { true } else { false } }, "\(log.text)")
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) >= join + 3 * Self.second / 2 }, "\(log.text)")
            #expect(!events.starts.contains { $0.reason == .seek })
            Self.expectFollowsOn(probe, join: join, log: log)
            // One request fills the song from where its open stopped (200 frames), not one per
            // frame; a second at most, should the open's last chunk leave a hole.
            let requests = serverB.requests.count - requestsBefore
            #expect(requests >= 1 && requests <= 2, "\(requests) requests\n\(log.text)")
            await output.stop()
        }
    }

    @Test func aNextSongThatFailsToOpenLetsTheCurrentOnePlayToItsEnd() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2) { $0.answerAll(.notFound) }
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            #expect(await Self.happened(events) { $0 == .nextFailed(song: 2, failure: .playback(.server)) })
            #expect(await Self.closed(songB.fetcher))

            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { probe.buffers.last?.endTicks == join })
            probe.setClock(join - Self.cdTick)
            await output.lookAgain()
            let before = await output.snapshot()
            #expect(before.state == .playing)
            #expect(before.nextSong == nil)

            // The end, as if nothing followed: `nextFailed` was the failure's only report.
            probe.setClock(join)
            await output.lookAgain()
            #expect(await Self.happened(events) { $0 == .ended(song: 1) })
            #expect(await output.snapshot().state == .ended)
            #expect(events.failure == nil)
            #expect(probe.rate == 0)
            await output.stop()
        }
    }

    @Test func aSongGivenAfterTheJoinIsDroppedWithAnEventWhenASeekGoesBack() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let (songC, _) = try await rig.song(first.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))
            let join = first.totalSamples * Self.cdTick
            #expect(await Self.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > join })

            // The third song is given while the second is on the timeline; a seek in the first
            // makes the second the one to follow again, and the third is let go, said so.
            await output.setNext(songC)
            await output.seek(toSample: 1_000)
            #expect(await Self.happened(events) { $0 == .nextDropped(song: 3) })
            #expect(await Self.closed(songC.fetcher))
            _ = try #require(await Self.start(events, .seek))
            #expect(await output.snapshot().nextSong == 2)
            #expect(!(await EngineTrackDriver.isClosed(songB.fetcher)))
            await output.stop()
        }
    }

    @Test func theSameFetcherGivenTwiceIsRefused() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song, next: song)
            #expect(await Self.happened(events) { $0 == .nextFailed(song: 1, failure: .fetcherInUse) })
            // The song itself plays.
            _ = try #require(await Self.start(events, .load))
            await output.stop()
        }
    }

    // MARK: - Fetchers

    @Test func theFetchersOfSongsLetGoAreClosed() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(fixture.data, tag: 1)
            let (songB, _) = try await rig.song(fixture.data, tag: 2)
            let (songC, _) = try await rig.song(fixture.data, tag: 3)
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load))

            // A new load lets the song and the one after it go.
            await output.load(songC)
            #expect(await Self.waitUntil(events) { events.starts.count == 2 })
            #expect(await Self.closed(songA.fetcher))
            #expect(await Self.closed(songB.fetcher))
            #expect(!(await EngineTrackDriver.isClosed(songC.fetcher)))

            await output.stop()
            #expect(await Self.closed(songC.fetcher))
        }
    }

    // MARK: - Automatic flushes

    @Test func anAutomaticFlushEnqueuesAgainFromTheClockWithoutMovingIt() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Self.start(events, .load))
            #expect(await Self.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > Self.second })

            let clock = Self.second / 2
            probe.setClock(clock)
            // The fake's own flush and the output's flush before it enqueues again: the buffers
            // after the second are all from the refill (one in between could be from before it).
            let flushes = probe.flushCount
            let ratesBefore = probe.rates.count
            probe.flushAutomatically(at: Self.second)
            let event = await events.first {
                if case .flushedAutomatically = $0 { return true }
                return false
            }
            #expect(event == .flushedAutomatically(song: 1, sample: 22_050))
            #expect(await Self.waitUntil(events) { probe.flushCount >= flushes + 2 && !probe.buffersSinceFlush.isEmpty })
            let buffers = probe.buffersSinceFlush
            #expect(buffers.first?.ticks == 22_050 * Self.cdTick)
            #expect(EngineValues.difference(Self.values(buffers), EngineValues.reference(fixture, 22_050..<22_050 + Self.samples(buffers))) == nil)
            // The clock was left as it was.
            #expect(probe.clock == clock)
            #expect(probe.rate == 1)
            #expect(await output.snapshot().state == .playing)
            // A refill, not a stall: the clock was never stopped, nor a stall or resume reported.
            #expect(!probe.rates.dropFirst(ratesBefore).contains(0))
            #expect(!events.all.contains { if case .stalled = $0 { true } else { false } })
            #expect(!events.all.contains { if case .resumed = $0 { true } else { false } })

            // A notification from before a newer seek of the output's own is dropped.
            let stamp = output.flushStamp
            await output.seek(toSample: 60_000)
            _ = try #require(await Self.start(events, .seek))
            let flushesBefore = probe.flushCount
            await output.flushedAutomatically(at: nil, stamp: stamp, from: 1)
            #expect(await Self.happened(events) { $0 == .flushedAutomatically(song: nil, sample: nil) })
            #expect(probe.flushCount == flushesBefore)
            await output.stop()
        }
    }

    // MARK: - Failures

    @Test func aRefusedSessionEndsInAFailedState() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await Self.expectFailure(fixture.data, .playback(.sessionExpired)) {
            $0.requireAuthorization("MediaBrowser Token=\"another\"")
        }
    }

    @Test func aCutEarlyInASongWithoutRetriesEndsInAFailedState() async throws {
        // The rig's fetcher doesn't retry unless asked (and an opening is never retried): the
        // first read that meets the cut fails the song. Paced, so that a read is waiting when the
        // cut comes (20,000 bytes are 0.11 s of this file, before any start). Until Phase 35
        // (increment 3) the open's 64 KiB read was that read; now the open waits only for the
        // 624-byte header, and from a fast server the whole 20,000 bytes arrive before the feed's
        // first read: no read meets the cut, and each later read of bytes not there starts a
        // request of its own (the fetcher's rule), so the song played through in 4 requests.
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await Self.expectFailure(fixture.data, .playback(.network)) {
            $0.setPace(Self.slow)
            $0.answerAll(.cut(afterBodyBytes: 20_000))
        }
    }

    @Test func aFileThatIsNotFLACEndsInAFailedState() async throws {
        let blob = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        try await Self.expectFailure(blob, .reader(.notFLAC))
    }

    @Test func aDamagedFrameMidSongEndsInAFailedState() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        let damaged = fixture.frames[8]
        var data = fixture.data
        data[damaged.offset + damaged.length / 2] ^= 0x5A
        try await Self.expectFailure(data, .reader(.badFrame(offset: Int64(damaged.offset))))
    }

    /// Loads `file` and expects the output to fail with `expected`: an event, the state, the
    /// clock stopped, the fetcher closed, and no crash or hang (the fetcher's timeouts are short).
    static func expectFailure(_ file: Data, _ expected: EngineFailure, configure: (RangeTestServer) -> Void = { _ in }) async throws {
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file, configure: configure)
            let probe = EngineRendererProbe()
            let output = Self.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            #expect(await Self.failure(events) == expected)
            #expect(await output.snapshot().state == .failed(expected))
            #expect(probe.rate == 0)
            await output.stop()
            #expect(await Self.closed(song.fetcher))
        }
    }

    // MARK: - Sample buffers and the real renderer

    @Test func aSampleBufferCarriesItsTimeSamplesAndFormat() throws {
        let description = AudioStreamBasicDescription(
            mSampleRate: 96_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
        )
        let format = try EngineSampleBuffers.format(description, layout: .unknown)
        let pcm = Data((0..<800).map { UInt8(truncatingIfNeeded: $0) })
        let buffer = try EngineSampleBuffers.buffer(pcm, frameCount: 100, format: format, at: 987_654_321)
        let probe = EngineRendererProbe()
        EngineFakeRenderer(probe: probe).enqueue(buffer)
        let recorded = try #require(probe.buffers.first)
        #expect(recorded.ticks == 987_654_321)
        #expect(recorded.frameCount == 100)
        #expect(recorded.bytes == pcm)
        #expect(recorded.sampleRate == 96_000)
        #expect(recorded.bitsPerChannel == 32)
        #expect(recorded.channels == 2)
        #expect(recorded.endTicks == 987_654_321 + 100 * Self.highTick)

        // More than two channels: no layout, still a format.
        var six = description
        six.mChannelsPerFrame = 6
        six.mBytesPerFrame = 24
        six.mBytesPerPacket = 24
        let surround = try EngineSampleBuffers.format(six, layout: .unknown)
        #expect(CMAudioFormatDescriptionGetStreamBasicDescription(surround)?.pointee.mChannelsPerFrame == 6)
    }

    /// The one test with Apple's renderer: muted before it is added to the synchronizer or given
    /// anything; one buffer of silence and a flush, no clock started, nothing waited for.
    @Test func theRealRendererIsMutedBeforeItGetsABuffer() throws {
        let renderer = EngineSampleBufferRenderer(muted: true)
        #expect(renderer.isMuted)
        #expect(renderer.volume == 0)
        try #require(renderer.isMuted && renderer.volume == 0)
        let description = AudioStreamBasicDescription(
            mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0
        )
        let format = try EngineSampleBuffers.format(description, layout: .unknown)
        let buffer = try EngineSampleBuffers.buffer(Data(count: 4_410 * 4), frameCount: 4_410, format: format, at: 0)
        renderer.enqueue(buffer)
        renderer.flush()
        #expect(renderer.isMuted)
    }
}
