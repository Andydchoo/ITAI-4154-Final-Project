import CoreMedia
import Foundation
import Synchronization
@testable import JellyfinMusicCore
import Testing

extension ConvertedSongSuites {
/// A converted song whose transfer was cut, in the output (Phase 35, increment 6, the review's
/// first finding): the feed stops where the bytes end, the clock plays what is enqueued, and the
/// output fails only then; at once when too little arrived for a start. Pause, seek and stop
/// meanwhile; the next song isn't joined; a next song cut after its open doesn't fail the current
/// one. The fake renderer's clock moves only when a test moves it.
@Suite("Engine output playing out a cut converted song", .serialized)
struct EngineConvertedPlayOutTests {
    static let cdTick = EngineOutputTests.cdTick
    static let wait: Duration = .seconds(20)

    /// A converted song held at `cut` until the fetcher has every byte before it.
    struct CutSong {
        let song: EngineSong
        let fetcher: ProgressiveFetcher
        let server: RangeTestServer
        let cut: Int

        /// Closes the connection at the cut (the fetcher has the bytes: it calls the song cut).
        func cutNow(_ log: EngineLogLines) async {
            #expect(await ProgressiveFetcherTests.has(fetcher, cut), "\(log.text)")
            server.endHangs(cutting: true)
        }
    }

    static func cutSong(_ rig: EngineTestRig, _ stream: ConvertedTestStream, tag: Int = 1, atFrame frame: Int, log: EngineLogLines) async throws -> CutSong {
        let cut = stream.edges[frame] + 30
        let made = try await rig.convertedSong(stream.data, tag: tag, log: log) { $0.interrupt(atFileByte: cut, .hang) }
        return CutSong(song: made.song, fetcher: made.fetcher, server: made.server, cut: cut)
    }

    static func playsOut(_ events: EngineEventLog, _ log: EngineLogLines, count: Int = 1) async -> Bool {
        await EngineOutputTests.waitUntil(events, timeout: wait) {
            log.all.filter { $0.contains("for good: what is enqueued plays first") }.count >= count
        }
    }

    static func hasFailed(_ events: EngineEventLog) -> Bool { events.all.contains { if case .failed = $0 { true } else { false } } }

    /// Pause and Play, a seek inside what arrived, no join into the next song; then the clock
    /// reaches the end of what is enqueued and the song fails, never ends.
    @Test func whatArrivedPlaysThroughPauseAndASeekAndTheNextSongIsNotJoined() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let half = stream.frames / 2
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let cut = try await Self.cutSong(rig, stream, atFrame: half, log: log)
            let tone = try rig.writeFile(try AudioStreamFixture.tone("tone-vbr-0"), name: "tone.mp3")
            let next = EngineSong(tag: 2, source: try LocalFileSource(url: tone), reader: .mp3)
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(cut.song, next: next)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: Self.wait), "\(log.text)")
            await cut.cutNow(log)
            #expect(await Self.playsOut(events, log), "\(log.text)")
            let whole = Int64(half) * 1_024
            #expect(EngineOutputTests.samples(probe.buffers) >= whole - 2 * 1_024, "every whole frame but the last is enqueued")

            await output.pause()
            await output.lookAgain()
            await output.play()
            await output.lookAgain()
            #expect(!Self.hasFailed(events), "\(log.text)")
            #expect(await output.snapshot().state == .playing)

            // A seek inside what arrived: in place, from the bytes kept; the feed meets the end again.
            let target: Int64 = 30_000
            await output.seek(toSample: target)
            let sought = await events.first(timeout: Self.wait) { if case .started(let start) = $0 { start.reason == .seek } else { false } }
            #expect(sought != nil, "\(log.text)")
            #expect(probe.buffersSinceFlush.first?.ticks == target * Self.cdTick)
            #expect(await Self.playsOut(events, log, count: 2), "\(log.text)")
            #expect(!Self.hasFailed(events), "\(log.text)")
            #expect(cut.server.requests.count == 1)

            // The clock at the end of what is enqueued: the failure, not an end, and no next song.
            let end = try #require(probe.buffers.last?.endTicks)
            #expect(end <= whole * Self.cdTick)
            probe.setClock(end)
            await output.lookAgain()
            #expect(await EngineOutputTests.failure(events, timeout: Self.wait) == .playback(.network), "\(log.text)")
            #expect(!events.all.contains { if case .ended = $0 { true } else { false } })
            #expect(!events.all.contains { if case .songChanged = $0 { true } else { false } })
            #expect(!log.all.contains { $0.contains("follows song") }, "the next song isn't joined onto a cut one")
            #expect(cut.server.requests.count == 1)
            await output.stop()
        }
    }

    /// A seek past what a cut transfer brought has nothing to start with: the failure at once (the
    /// coordinator opens the song again there).
    @Test func aSeekPastWhatACutTransferBroughtFailsAtOnce() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let half = stream.frames / 2
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let cut = try await Self.cutSong(rig, stream, atFrame: half, log: log)
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(cut.song)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: Self.wait), "\(log.text)")
            await cut.cutNow(log)
            #expect(await Self.playsOut(events, log), "\(log.text)")
            await output.seek(toSample: Int64(half) * 1_024 + 60_000)
            #expect(await EngineOutputTests.failure(events, timeout: Self.wait) == .playback(.network), "\(log.text)")
            #expect(!events.starts.contains { $0.reason == .seek }, "no start was said for it")
            await output.stop()
        }
    }

    /// Too little for a start (0.2 s of audio, under the start threshold): the failure at once,
    /// and no start is ever said, so a player that counts its attempts from each start gives up.
    @Test func aTransferCutBeforeEnoughForAStartFailsWithoutSayingAStart() async throws {
        let stream = try ConvertedTestStream.make()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let cut = try await Self.cutSong(rig, stream, atFrame: 8, log: log)
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(cut.song)
            await cut.cutNow(log)
            #expect(await EngineOutputTests.failure(events, timeout: Self.wait) == .playback(.network), "\(log.text)")
            #expect(events.starts.isEmpty, "\(events.starts)")
            #expect(probe.rate == 0)
            await output.stop()
        }
    }

    /// A stop while the song plays out says nothing more.
    @Test func aStopWhileACutSongPlaysOutIsJustAStop() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let cut = try await Self.cutSong(rig, stream, atFrame: stream.frames / 2, log: log)
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(cut.song)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: Self.wait), "\(log.text)")
            await cut.cutNow(log)
            #expect(await Self.playsOut(events, log), "\(log.text)")
            await output.stop()
            await output.lookAgain()
            try await Task.sleep(for: .milliseconds(100))
            #expect(!Self.hasFailed(events))
            #expect(await output.snapshot().state == .idle)
            #expect(cut.server.requests.count == 1)
        }
    }

    /// The next song is a converted one whose transfer is cut after its open and its join: the
    /// current song plays on to its end untouched; the clock goes into the next one, plays what
    /// arrived of it, and only then the output fails, as the next song's failure.
    @Test func aNextSongCutAfterItsJoinFailsOnlyOnceTheClockHasPlayedWhatArrivedOfIt() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let tone = try rig.writeFile(try AudioStreamFixture.tone("tone-vbr-0"), name: "tone.mp3")
            let current = EngineSong(tag: 1, source: try LocalFileSource(url: tone), reader: .mp3)
            // Held just past the 64 KiB its open reads (about 4.3 s of audio), then cut there.
            let frame = try #require(stream.edges.firstIndex { $0 > 70_000 })
            let next = try await Self.cutSong(rig, stream, tag: 2, atFrame: frame, log: log)
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(current, next: next.song)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: Self.wait), "\(log.text)")
            #expect(await EngineOutputTests.waitUntil(events, timeout: Self.wait) { log.all.contains { $0.contains("song 2 follows song 1") } }, "\(log.text)")
            await next.cutNow(log)
            #expect(await Self.playsOut(events, log), "\(log.text)")
            let join: Int64 = 88_200 * Self.cdTick
            // The clock in the current song: nothing has failed.
            probe.setClock(44_100 * Self.cdTick)
            await output.lookAgain()
            try await Task.sleep(for: .milliseconds(100))
            #expect(!Self.hasFailed(events), "\(log.text)")
            #expect(!events.all.contains { if case .songChanged = $0 { true } else { false } })
            // Into the next song: the move is said, still no failure.
            probe.setClock(join + 22_050 * Self.cdTick)
            await output.lookAgain()
            let changed = await events.first(timeout: Self.wait) { if case .songChanged(song: 2, joinTick: _) = $0 { true } else { false } }
            #expect(changed != nil, "\(log.text)")
            #expect(!Self.hasFailed(events), "\(log.text)")
            // The end of what arrived of it: the failure.
            let end = try #require(probe.buffers.last?.endTicks)
            #expect(end > join)
            probe.setClock(end)
            await output.lookAgain()
            #expect(await EngineOutputTests.failure(events, timeout: Self.wait) == .playback(.network), "\(log.text)")
            let all = events.all
            let moved = try #require(all.firstIndex { if case .songChanged = $0 { true } else { false } })
            let failed = try #require(all.firstIndex { if case .failed = $0 { true } else { false } })
            #expect(moved < failed, "the failure is the next song's: the move to it was said first")
            #expect(!all.contains { if case .ended = $0 { true } else { false } })
            await output.stop()
        }
    }

    /// The next song's transfer is cut before its open has what it needs: the next song fails
    /// ahead (`nextFailed`), and the current one plays to its end, which is the end.
    @Test func aNextSongCutBeforeItsOpenFailsAheadAndTheCurrentOnePlaysToItsEnd() async throws {
        let stream = try ConvertedTestStream.make()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let tone = try rig.writeFile(try AudioStreamFixture.tone("tone-vbr-0"), name: "tone.mp3")
            let current = EngineSong(tag: 1, source: try LocalFileSource(url: tone), reader: .mp3)
            let (next, _, _) = try await rig.convertedSong(stream.data, tag: 2, log: log) { $0.interrupt(atFileByte: 2_000, .breakOff) }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(current, next: next)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: Self.wait), "\(log.text)")
            let ahead = await events.first(timeout: Self.wait) { if case .nextFailed(song: 2, failure: _) = $0 { true } else { false } }
            #expect(ahead == .nextFailed(song: 2, failure: .playback(.network)), "\(log.text)")
            #expect(!Self.hasFailed(events))
            let end: Int64 = 88_200 * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: Self.wait) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            probe.setClock(end)
            await output.lookAgain()
            let ended = await events.first(timeout: Self.wait) { $0 == .ended(song: 1) }
            #expect(ended != nil, "\(log.text)")
            #expect(!Self.hasFailed(events))
            await output.stop()
        }
    }

    /// Seeks in place near, at and past the end of a song that has arrived whole: the last samples
    /// from the sample asked (at and past the end: the last one), then the song's real end.
    @Test func seeksNearAtAndPastTheEndOfAWholeSongPlayItsLastSamplesAndEnd() async throws {
        let stream = try ConvertedTestStream.make()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, fetcher, server) = try await rig.convertedSong(stream.data, log: log)
            #expect(try await ProgressiveFetcherTests.readAll(fetcher) == stream.data)
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: Self.wait), "\(log.text)")
            let total = stream.samples
            for (index, target) in [total - 5_000, total - 1, total, total + 50_000].enumerated() {
                await output.seek(toSample: target)
                let landed = min(target, total - 1)
                #expect(await EngineOutputTests.waitUntil(events, timeout: Self.wait) {
                    events.starts.filter { $0.reason == .seek }.count == index + 1
                }, "seek to \(target): \(log.text)")
                #expect(events.starts.last?.resumedAtSample == landed, "seek to \(target)")
                #expect(await EngineOutputTests.waitUntil(events, timeout: Self.wait) {
                    EngineOutputTests.samples(probe.buffersSinceFlush) == total - landed
                }, "seek to \(target): \(EngineOutputTests.samples(probe.buffersSinceFlush)) samples")
            }
            probe.setClock(total * Self.cdTick)
            await output.lookAgain()
            let ended = await events.first(timeout: Self.wait) { $0 == .ended(song: 1) }
            #expect(ended != nil, "\(log.text)")
            #expect(!Self.hasFailed(events))
            #expect(server.requests.count == 1)
            await output.stop()
        }
    }

    /// The review of increment 6a: the clock crosses the end of what is enqueued between two reads
    /// of one pump while a cut song plays out (a clock that moves on with every read, from a few
    /// ticks before the end). The song fails, never ends: `pump` reads the clock once for the
    /// play-out check and the planner.
    @Test(arguments: [1, 2, 3, 4, 5, 6])
    func aClockCrossingTheEndBetweenTwoReadsStillFailsTheCutSong(_ before: Int) async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let cut = try await Self.cutSong(rig, stream, atFrame: stream.frames / 2, log: log)
            let probe = EngineRendererProbe()
            let step = ClockStep()
            let output = EngineOutput(options: EngineOptions(muted: true, maximumAhead: 10), log: log.sink) {
                SteppingRenderer(probe: probe, step: step)
            }
            let events = EngineEventLog.collecting(output)
            await output.load(cut.song)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: Self.wait), "\(log.text)")
            await cut.cutNow(log)
            #expect(await Self.playsOut(events, log), "\(log.text)")
            let end = probe.buffers.last?.endTicks ?? 0
            // The clock is believed in the middle first.
            probe.setClock(end / 2)
            await output.lookAgain()
            // Then it stands `before` ticks before the end and moves one tick with every read.
            probe.setClock(end - Int64(before))
            step.ticks.withLock { $0 = 1 }
            await output.lookAgain()
            try await Task.sleep(for: .milliseconds(300))
            step.ticks.withLock { $0 = 0 }
            await output.lookAgain()
            let failure = await EngineOutputTests.failure(events, timeout: Self.wait)
            let ended = events.all.contains { if case .ended = $0 { true } else { false } }
            #expect(failure == .playback(.network), "\(log.text)")
            #expect(!ended, "\(log.text)")
            await output.stop()
        }
    }

    /// How far `SteppingRenderer`'s clock moves with each read (0: it stands).
    final class ClockStep: Sendable {
        let ticks = Mutex<Int64>(0)
    }

    /// The fake renderer whose clock moves on by `step` ticks with every read (a clock that runs,
    /// as the real one does between two reads in one pump).
    final class SteppingRenderer: EngineRendering {
        let probe: EngineRendererProbe
        let inner: EngineFakeRenderer
        let step: ClockStep

        init(probe: EngineRendererProbe, step: ClockStep) {
            self.probe = probe
            self.step = step
            inner = EngineFakeRenderer(probe: probe)
        }

        var isMuted: Bool { true }
        var volume: Float { 0 }
        var isReadyForMoreMediaData: Bool { inner.isReadyForMoreMediaData }
        var failureCode: Int? { inner.failureCode }
        var status: EngineRendererStatus { inner.status }
        var rate: Float { inner.rate }
        func enqueue(_ buffer: CMSampleBuffer) { inner.enqueue(buffer) }
        func flush() { inner.flush() }
        func flush(fromTicks ticks: Int64, completion: @escaping @Sendable (Bool) -> Void) { inner.flush(fromTicks: ticks, completion: completion) }
        func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) { inner.requestMediaDataWhenReady(on: queue, using: block) }
        func stopRequestingMediaData() { inner.stopRequestingMediaData() }
        var clockTicks: Int64 {
            let now = inner.clockTicks
            let by = step.ticks.withLock { $0 }
            if by > 0 { probe.setClock(now + by) }
            return now
        }
        var hostTicks: Int64 { inner.hostTicks }
        func setRate(_ rate: Float, atTicks ticks: Int64?) { inner.setRate(rate, atTicks: ticks) }
        func observe(flushedAutomatically: @escaping @Sendable (Int64?) -> Void, outputConfigurationChanged: @escaping @Sendable () -> Void) {
            inner.observe(flushedAutomatically: flushedAutomatically, outputConfigurationChanged: outputConfigurationChanged)
        }
        func tearDown() { inner.tearDown() }
    }
}
}
