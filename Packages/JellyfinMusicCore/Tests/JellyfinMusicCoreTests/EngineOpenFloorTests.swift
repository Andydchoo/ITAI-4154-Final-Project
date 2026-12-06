import Foundation
@testable import JellyfinMusicCore
import Testing

/// The 64 KiB floor on the first sound is gone (Phase 35, increment 3): the open of the song the
/// output loads asks only for the bytes its header needs while the running request reads on, so a
/// start waits for the header and the planner's half second of audio, not for the file's first
/// 64 KiB in full. Until then `EngineTrack.readLayout` read `0..<64 KiB` first and the fetcher
/// returns a read only once all of it is cached. A next song opened ahead (its fill held) still
/// reads its header with one generous request.
///
/// Each server sends a body only up to a byte well under 64 KiB and then nothing (a hang): the old
/// open never came back from there (the read waited, the idle timeout failed it), so what holds
/// here holds at any slowness, and the waits are generous.
@Suite("Engine open floor")
struct EngineOpenFloorTests {
    /// 300 frames of 4096 samples, the first 290 silent (a few bytes each), then 10 verbatim:
    /// about 170 kB for 27.9 s, so half a second of it is about 3 kB on average and a start fits
    /// in far less than 64 KiB.
    static func quietFile() -> FLACTestFiles.File {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 300))
        options.isVariableBlockSize = false
        options.silentFrames = Set(0..<290)
        return FLACTestFiles.make(options)
    }

    /// Where the bodies stop: past the header and the silent frames' bytes, with room for the
    /// frame reader's look-ahead (up to the largest frame, about 16 kB), and under 64 KiB.
    static let hang = 40_000

    @Test func theLoadedSongOpensBeforeTheFirst64KiBHaveArrived() async throws {
        let file = EngineOutputTests.longFile()
        let hang = file.audioStart + 2_000
        try #require(hang < FLACHeaderWalk.defaultReadAhead)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(file.data, log: log) {
                $0.setPace(EngineOutputTests.slow)
                $0.interrupt(atFileByte: hang, .hang)
            }
            let output = EngineOutputTests.output(EngineRendererProbe(), log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { events.openedSongs == [1] }, "\(log.text)")
            let snapshot = await song.fetcher.snapshot
            #expect(snapshot.bytesReceived <= Int64(hang), "\(log.text)")
            #expect(snapshot.requestCount == 1, "\(log.text)")
            #expect(server.requests.count == 1, "\(log.text)")
            await output.stop()
        }
    }

    @Test func aStartNeedsTheHeaderAndHalfASecondNotTheFirst64KiB() async throws {
        let file = Self.quietFile()
        try #require(file.data.count > FLACHeaderWalk.defaultReadAhead)
        try #require(Self.hang < FLACHeaderWalk.defaultReadAhead)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(file.data, log: log) {
                $0.setPace(EngineOutputTests.slow)
                $0.interrupt(atFileByte: Self.hang, .hang)
            }
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            let start = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            #expect(start.resumedAtSample == 0)
            #expect(start.requests == 1, "\(log.text)")
            #expect(start.bytesReceived <= Int64(Self.hang), "\(log.text)")
            #expect(server.requests.count == 1, "\(log.text)")
            #expect(probe.buffersSinceFlush.first?.ticks == 0)
            await output.stop()
        }
    }

    /// 10 frames of 4096 samples (0.93 s): all of it is enqueued at once (2 s ahead at most).
    static func shortFile() -> FLACTestFiles.File {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 10))
        options.isVariableBlockSize = false
        return FLACTestFiles.make(options)
    }

    /// The feed waits for the next song when it opens (a short song, loaded paused so that
    /// nothing opens it earlier): its fill is on from its open, so one request reads its header
    /// and goes on into its first frames. Held, its open's request ended after 64 KiB and the
    /// join's first read started a second one.
    @Test func aNextSongTheFeedWaitsForOpensAndJoinsWithOneRequest() async throws {
        let first = Self.shortFile()
        let second = EngineOutputTests.longFile()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1, log: log)
            let (songB, serverB) = try await rig.song(second.data, tag: 2, log: log) { $0.setPace(EngineOutputTests.slow) }
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe, options: EngineOutputTests.safeOptions(ahead: 30, nearEnd: 30), log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB, playing: false)
            let join = first.totalSamples * EngineOutputTests.cdTick
            // Its first frames, from the join on, past the 64 KiB a held open read.
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) {
                (probe.buffers.last?.endTicks ?? 0) >= join + EngineOutputTests.second / 2
            }, "\(log.text)")
            #expect(await output.snapshot().lastNextOpen == .feedReachedEnd, "\(log.text)")
            #expect(probe.buffers.first { $0.ticks >= join }?.ticks == join, "joined on the next tick")
            #expect(serverB.requests.count == 1, "\(log.text)")
            #expect(await songB.fetcher.snapshot.requestCount == 1, "\(log.text)")
            await output.stop()
        }
    }

    /// The same for a next song given once the current one is all enqueued (`setNext` late).
    @Test func aNextSongGivenAfterTheFeedEndedOpensAndJoinsWithOneRequest() async throws {
        let first = Self.shortFile()
        let second = EngineOutputTests.longFile()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1, log: log)
            let (songB, serverB) = try await rig.song(second.data, tag: 2, log: log) { $0.setPace(EngineOutputTests.slow) }
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe, options: EngineOutputTests.safeOptions(ahead: 30, nearEnd: 30), log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songA)
            let join = first.totalSamples * EngineOutputTests.cdTick
            #expect(await EngineOutputTests.waitUntil(events, log: log) { probe.buffers.last?.endTicks == join }, "\(log.text)")
            await output.setNext(songB)
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) {
                (probe.buffers.last?.endTicks ?? 0) >= join + EngineOutputTests.second / 2
            }, "\(log.text)")
            #expect(await output.snapshot().lastNextOpen == .feedReachedEnd, "\(log.text)")
            #expect(probe.buffers.first { $0.ticks >= join }?.ticks == join, "joined on the next tick")
            #expect(serverB.requests.count == 1, "\(log.text)")
            await output.stop()
        }
    }

    /// The open's two ways, straight: with the fill on it waits only for the header (one request,
    /// fewer bytes than 64 KiB); with it held it asks for 64 KiB at once, so that the request,
    /// which ends as soon as no read waits, serves the whole header by itself.
    @Test func theOpenAsksForWhatItNeedsWhileFillingAnd64KiBWhileHeld() async throws {
        let file = EngineOutputTests.longFile()
        try await EngineTestRig.withRig { rig in
            let (filling, fillingServer) = try await rig.song(file.data, tag: 1) {
                $0.setPace(EngineOutputTests.slow)
                $0.interrupt(atFileByte: file.audioStart + 2_000, .hang)
            }
            await filling.fetcher.setFilling(true)
            let opened = try await EngineReaderKind.flac.open(filling.source, filling: true)
            let layout = try #require(opened as? FLACLayout)
            #expect(layout.audioStart == Int64(file.audioStart))
            #expect(await filling.fetcher.snapshot.bytesReceived <= Int64(file.audioStart + 2_000))
            #expect(fillingServer.requests.count == 1)

            let (held, heldServer) = try await rig.song(file.data, tag: 2) { $0.setPace(EngineOutputTests.slow) }
            let heldLayout = try #require(try await EngineReaderKind.flac.open(held.source, filling: false) as? FLACLayout)
            #expect(heldLayout == layout)
            let snapshot = await held.fetcher.snapshot
            #expect(snapshot.cachedRanges.first?.lowerBound == 0)
            #expect((snapshot.cachedRanges.first?.upperBound ?? 0) >= Int64(FLACHeaderWalk.defaultReadAhead))
            #expect(snapshot.requestCount == 1)
            #expect(heldServer.requests.count == 1)
        }
    }
}
