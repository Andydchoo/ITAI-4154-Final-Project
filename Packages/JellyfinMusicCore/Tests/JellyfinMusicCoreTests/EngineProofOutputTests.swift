import Foundation
@testable import JellyfinMusicCore
import Testing

/// The facts the output adds to `EngineOutput.Start` for the proof screen: where a start landed,
/// from the reader's landing frame and the first buffer rather than from the asked sample. Uses
/// the output tests' rig (a recording fake renderer, a loopback server); no sound, no waiting in
/// real time beyond the events. The reference CD file has fixed frames of 4096 samples.
@Suite("Engine proof output facts")
struct EngineProofOutputTests {
    /// The frame of `fixture` that holds `sample`, and its bytes in the file.
    static func frame(of fixture: FLACFixture, holding sample: Int64) throws -> (frame: FLACFixture.Frame, bytes: Range<Int64>) {
        let frame = try #require(fixture.frames.last { $0.firstSample <= sample })
        return (frame, Int64(frame.offset)..<Int64(frame.offset + frame.length))
    }

    @Test func aLoadAndASeekSayWhereTheyLandedByTheReadersFrame() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe)
            let events = EngineEventLog.collecting(output)

            await output.load(song)
            let load = try #require(await EngineOutputTests.start(events, .load))
            let first = try Self.frame(of: fixture, holding: 0)
            #expect(load.askedTick == 0)
            #expect(load.firstBufferTick == 0)
            #expect(load.landingFirstSample == 0)
            #expect(load.samplesDropped == 0)
            #expect(load.landingFrameBytes == first.bytes)
            #expect(load.landingFrameBytes?.lowerBound == Int64(fixture.audioStart))
            #expect(load.firstBufferEndSample == Int64(first.frame.blockSize))

            let target: Int64 = 50_000
            await output.seek(toSample: target)
            let seek = try #require(await EngineOutputTests.start(events, .seek))
            let landing = try Self.frame(of: fixture, holding: target)
            #expect(seek.askedSample == target)
            #expect(seek.askedTick == target * EngineOutputTests.cdTick)
            // By construction the first buffer sits where the asked sample belongs.
            #expect(seek.firstBufferTick == seek.askedTick)
            #expect(seek.firstBufferTick == probe.buffersSinceFlush.first?.ticks)
            // The landing frame, from its header: 12 × 4096 = 49,152, so 848 samples dropped.
            #expect(seek.landingFirstSample == 49_152)
            #expect(seek.samplesDropped == 848)
            #expect(landing.frame.firstSample == 49_152)
            #expect(seek.landingFrameBytes == landing.bytes)
            #expect(seek.firstBufferEndSample == Int64(49_152 + 4_096))
            #expect((seek.firstBufferEndSample ?? 0) * EngineOutputTests.cdTick == probe.buffersSinceFlush.first?.endTicks)
            await output.stop()
        }
    }

    /// A start into the last samples of a song whose next song is given: the feed reaches the
    /// end, the next song joins and is fed, and only then does the clock start. The facts are
    /// still the asked song's (its tick, its landing frame, its fetcher), not the joined one's.
    @Test func aStartNearTheEndAfterTheNextSongJoinedReportsTheAskedSong() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2)
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe)
            let events = EngineEventLog.collecting(output)

            let asked = first.totalSamples - 1_000
            await output.load(songA, from: asked, next: songB)
            let start = try #require(await EngineOutputTests.start(events, .load))
            // The case this is about: the next song had opened (and joined) before the start.
            let all = events.all
            let openedSecond = all.firstIndex { if case .opened(2, _, _, _, _, _, _, _, _) = $0 { true } else { false } }
            let started = all.firstIndex { if case .started = $0 { true } else { false } }
            #expect(openedSecond != nil && started != nil && openedSecond! < started!, "the next song didn't open before the start")

            let landing = try Self.frame(of: first, holding: asked)
            #expect(start.song == 1)
            #expect(start.askedSample == asked)
            #expect(start.resumedAtSample == asked)
            #expect(start.askedTick == asked * EngineOutputTests.cdTick)
            #expect(start.firstBufferTick == asked * EngineOutputTests.cdTick)
            #expect(start.landingFirstSample == landing.frame.firstSample)
            #expect(start.samplesDropped == asked - landing.frame.firstSample)
            #expect(start.landingFrameBytes == landing.bytes)
            // The first song's fetcher: it has delivered the landing frame at least.
            #expect(start.bytesReceived >= landing.bytes.upperBound - landing.bytes.lowerBound)
            await output.stop()
        }
    }

    /// An automatic flush while paused becomes a start of its own (a refill) when playing again:
    /// it lands on the sample at the clock, with the frame that holds it.
    @Test func aRefillStartSaysWhereItLanded() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load))
            #expect(await EngineOutputTests.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > EngineOutputTests.second })

            // The clock at 22,050 (half a second), paused, then the renderer flushes by itself.
            probe.setClock(EngineOutputTests.second / 2)
            await output.pause()
            probe.flushAutomatically(at: EngineOutputTests.second)
            #expect(await EngineOutputTests.happened(events) { $0 == .flushedAutomatically(song: 1, sample: 22_050) })
            await output.play()
            let refill = try #require(await EngineOutputTests.start(events, .refill))

            let landing = try Self.frame(of: fixture, holding: 22_050)
            #expect(refill.askedSample == 22_050)
            #expect(refill.resumedAtSample == 22_050)
            #expect(refill.askedTick == 22_050 * EngineOutputTests.cdTick)
            #expect(refill.firstBufferTick == refill.askedTick)
            // 5 × 4096 = 20,480: 1,570 samples dropped.
            #expect(refill.landingFirstSample == 20_480)
            #expect(refill.samplesDropped == 1_570)
            #expect(refill.landingFrameBytes == landing.bytes)
            await output.stop()
        }
    }
}
