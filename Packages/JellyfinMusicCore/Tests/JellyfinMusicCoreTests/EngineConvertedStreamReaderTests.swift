import Foundation
@testable import JellyfinMusicCore
import Testing

extension ConvertedSongSuites {
/// The ADTS reader on a source that doesn't know its length (Phase 35, increment 6: a converted
/// song as it arrives, `GrowingByteSource`): opened and decoded while the bytes come, the length
/// learnt when the transfer ends, seeks inside what has arrived, a cut.
@Suite("ADTS reader on a converted stream")
struct EngineConvertedStreamReaderTests {
    /// The fixture's bytes, its frames' starts (and its end), and its samples as a download decodes them.
    struct Stream {
        let data: Data
        let edges: [Int]
        let whole: [Int32]
        var frames: Int { edges.count - 1 }
    }

    static func stream(_ name: String = AudioStreamFixture.adtsLC) async throws -> Stream {
        let fixture = try AudioStreamFixture.load(name)
        let run = try EngineFrameRunTests.fixture()
        var whole: [Int32] = []
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "whole.aac")
            try fixture.data.write(to: url)
            whole = try await AudioStreamTestFiles.decode(url, kind: .adts).values
        }
        return Stream(data: fixture.data, edges: run.edges, whole: whole)
    }

    static func open(_ source: GrowingByteSource, filling: Bool = true) async throws -> EngineTrack {
        let header = try await EngineReaderKind.adts.open(source, filling: filling)
        return try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .adts), header: header)
    }

    /// `piece` more bytes every 2 ms until all are there, then the end.
    static func feed(_ source: GrowingByteSource, piece: Int) -> Task<Void, Never> {
        Task {
            while await source.arrivedBytes < source.data.count {
                await source.arrive(piece)
                try? await Task.sleep(for: .milliseconds(2))
            }
            await source.finish()
        }
    }

    @Test func aStreamOfUnknownLengthIsDecodedWhileItArrivesAndEndsWhereItsBytesEnd() async throws {
        let stream = try await Self.stream()
        // Its first 6,000 bytes are there at the open; the rest comes only after it (so the open
        // is certain to come before the transfer's end, whatever the load).
        let source = GrowingByteSource(stream.data, arrived: 6_000)
        let track = try await Self.open(source)
        #expect(track.trackFormat.fileLength == nil, "opened before the length was known")
        #expect(track.totalSamples == 0)
        let feeder = Self.feed(source, piece: 512)
        let decoded = try await EngineTrackDriver.decode(track, from: 0, count: .max)
        await feeder.value
        #expect(decoded.first == 0)
        #expect(EngineValues.difference(decoded.values, stream.whole) == nil)
        #expect(track.totalSamples == Int64(stream.frames) * 1_024, "the total is every frame's samples, known at the end")
        #expect(track.trackFormat.fileLength == Int64(stream.data.count), "the length was learnt with the last fetch")
        // Once ended, a start past the end is the end at once, and a seek back plays.
        let past = try await EngineTrackDriver.decode(track, from: Int64(stream.frames) * 1_024 + 10, count: 10)
        #expect(past.values.isEmpty)
        let back = try await EngineTrackDriver.decode(track, from: 4_096, count: 2_048)
        #expect(back.first == 4_096)
        #expect(EngineValues.difference(back.values, AudioStreamTestFiles.slice(stream.whole, 4_096..<6_144)) == nil)
    }

    /// A quiet song of a second or two has fewer bytes than the open's read of the audio's start
    /// (4,096). The transfer ends while the open reads: the read that asks past what has arrived
    /// is the one the source's end cuts short, and the walk learns the length from it (the source
    /// ends the moment it is asked, so the order is certain).
    @Test(arguments: [true, false])
    func aStreamShorterThanTheOpensReadsThatEndsDuringItsOpenOpensAndPlays(_ filling: Bool) async throws {
        let stream = try await Self.stream()
        let frames = 20
        let short = stream.data.prefix(stream.edges[frames])
        try #require(short.count < Int(EngineAudioStreamReader.neededAudioRead))
        let source = GrowingByteSource(Data(short), arrived: 600, endsWhenAskedPast: true)
        #expect(await source.snapshot.totalLength == nil)
        let track = try await Self.open(source, filling: filling)
        #expect(await source.snapshot.isComplete, "the open's read ended it")
        try await Self.expectTheShortSong(track, frames: frames, of: stream)
    }

    /// The same song arrived whole before its open: the length is known at the first read.
    @Test(arguments: [true, false])
    func aStreamShorterThanTheOpensReadsThatArrivedBeforeItsOpenOpensAndPlays(_ filling: Bool) async throws {
        let stream = try await Self.stream()
        let frames = 20
        let source = GrowingByteSource(Data(stream.data.prefix(stream.edges[frames])))
        await source.finish()
        let track = try await Self.open(source, filling: filling)
        #expect(track.totalSamples == Int64(frames) * 1_024, "counted at the open, as a download's")
        try await Self.expectTheShortSong(track, frames: frames, of: stream)
    }

    static func expectTheShortSong(_ track: EngineTrack, frames: Int, of stream: Stream) async throws {
        let decoded = try await EngineTrackDriver.decode(track, from: 0, count: .max)
        #expect(Int64(decoded.values.count) == Int64(frames) * 1_024 * 2)
        #expect(track.totalSamples == Int64(frames) * 1_024)
        // The last frame's samples differ from a decode of the whole file (its overlap with the
        // next frame is missing: increment 5's finding); every one before them is the same.
        let same = Int64(frames - 1) * 1_024
        #expect(EngineValues.difference(AudioStreamTestFiles.slice(decoded.values, 0..<same), AudioStreamTestFiles.slice(stream.whole, 0..<same)) == nil)
    }

    /// Only a source that checks its own end is read without a length (the review's second
    /// finding): one that merely doesn't know it isn't opened, for MP3 and for ADTS.
    @Test(arguments: [AudioStreamFixture.adtsLC, AudioStreamFixture.cbr])
    func aSourceThatMerelyDoesNotKnowItsLengthIsNotOpened(_ name: String) async throws {
        let fixture = try AudioStreamFixture.load(name)
        let unchecked = GrowingByteSource(fixture.data, arrived: fixture.data.count, isProgressive: false)
        await #expect(throws: EngineFailure.unknownLength) {
            _ = try await fixture.kind.open(unchecked, filling: true)
        }
        // (A source that says its end is its own to check opens: the converted song's.)
        if fixture.kind == .adts {
            let checked = GrowingByteSource(fixture.data, arrived: fixture.data.count)
            _ = try await fixture.kind.open(checked, filling: true)
        }
    }

    /// A streamed MP3 or ADTS original that the server answers with 200 and no length, still
    /// arriving when it is opened (the server holds the body at its middle, so the order is
    /// certain): the range fetcher doesn't know the file's length, and would take an error-free end
    /// of that body, also an early one, for it; so the song must not open (`.unknownLength`, as
    /// before increment 6). (A body of that kind that has already ended when the song opens has a
    /// length for the fetcher, and opens: the range fetcher's rule, as before the increment.)
    @Test(arguments: [AudioStreamFixture.adtsLC, AudioStreamFixture.cbr])
    func aStreamedOriginalAnsweredWithoutALengthFailsItsOpenAsUnknownLength(_ name: String) async throws {
        let fixture = try AudioStreamFixture.load(name)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data, tag: 1, reader: fixture.kind) {
                $0.answerAll(.progressive)
                $0.interrupt(atFileByte: fixture.data.count / 2, .hang)
            }
            await #expect(throws: EngineFailure.unknownLength) {
                _ = try await fixture.kind.open(song.source, filling: true)
            }
            let (again, _) = try await rig.song(fixture.data, tag: 2, reader: fixture.kind) {
                $0.answerAll(.progressive)
                $0.interrupt(atFileByte: fixture.data.count / 2, .hang)
            }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(again)
            #expect(await EngineOutputTests.failure(events, timeout: .seconds(20)) == .unknownLength)
            #expect(probe.buffers.isEmpty)
            // (The player says `.server` for it: `OwnPlayerEngineTests.engineFailuresMapToTheCoordinatorsOnPurpose`.)
            await output.stop()
        }
    }

    /// Every byte arrived, the transfer not ended: seeks are counted from the frames' headers and
    /// land on the sample asked.
    @Test func seeksInsideWhatHasArrivedLandOnTheSampleAsked() async throws {
        let stream = try await Self.stream()
        let source = GrowingByteSource(stream.data, arrived: stream.data.count)
        let track = try await Self.open(source)
        let total = Int64(stream.frames) * 1_024
        for target in [Int64(44_100), 2_048, 100_000, total / 2 + 7, total - 3_000, 5_000] {
            let decoded = try await EngineTrackDriver.decode(track, from: target, count: 2_048)
            #expect(decoded.first == target)
            let end = min(total, target + 2_048)
            #expect(EngineValues.difference(decoded.values, AudioStreamTestFiles.slice(stream.whole, target..<end)) == nil, "at \(target)")
        }
        #expect(track.trackFormat.fileLength == nil, "the transfer hasn't ended")
        await source.finish()
    }

    /// Half of the song arrived, then the transfer was cut: what arrived plays, also after a seek
    /// into it; where it ends the source's failure comes through, never an end.
    @Test func aCutSourcePlaysWhatArrivedThenFailsWithTheSourcesFailure() async throws {
        let stream = try await Self.stream()
        let half = stream.frames / 2
        // 30 bytes into frame `half`: the frames before it are whole.
        let source = GrowingByteSource(stream.data, arrived: stream.edges[half] + 30)
        let track = try await Self.open(source)
        await source.fail(.network)
        let inside = try await EngineTrackDriver.decode(track, from: 8_192, count: 2_048)
        #expect(inside.first == 8_192)
        #expect(EngineValues.difference(inside.values, AudioStreamTestFiles.slice(stream.whole, 8_192..<10_240)) == nil)
        await #expect(throws: PlaybackFailure.network) {
            _ = try await EngineTrackDriver.decode(track, from: Int64(half + 20) * 1_024, count: 2_048)
        }
        // From the start into the cut: PCM up to (at most) the last whole frame, then the failure.
        track.start(at: 0)
        var samples: Int64 = 0
        var failure: (any Error)?
        var ended = false
        loop: while true {
            switch track.next() {
            case .pcm(let pcm): samples += Int64(pcm.frameCount)
            case .needs(let range):
                do {
                    try track.supply(try await EngineTrack.fetch(range, from: source))
                } catch {
                    failure = error
                    break loop
                }
            case .end:
                ended = true
                break loop
            case .failed(let found):
                failure = found
                break loop
            }
        }
        #expect(!ended, "a cut is never an end")
        #expect(failure as? PlaybackFailure == .network)
        #expect(samples <= Int64(half) * 1_024)
        #expect(samples >= Int64(half - 2) * 1_024, "what arrived was played: \(samples)")
    }

    /// Bytes that aren't a frame where one has to be: damage, never a wait for tags at an end that
    /// isn't known.
    @Test func damageInAStreamOfUnknownLengthFailsIt() async throws {
        let stream = try await Self.stream()
        let half = stream.frames / 2
        var bytes = stream.data
        for index in stream.edges[half]..<stream.edges[half] + 4 { bytes[index] = 0 }
        let source = GrowingByteSource(bytes, arrived: bytes.count)
        let track = try await Self.open(source)
        await #expect(throws: EngineFailure.unreadable(.adts, .damagedAudio)) {
            _ = try await EngineTrackDriver.decode(track, from: 0, count: .max)
        }
    }

    /// A song that starts with silence (40 frames of 13 bytes, then the music): while only the
    /// silence has been counted, its average is the silence's and the seconds arrived are
    /// overstated (the documented limit of the estimate); once the count has moved into the music
    /// they are near the truth.
    @Test func theSecondsArrivedOfAStreamThatStartsWithSilence() async throws {
        let stream = try await Self.stream()
        let small = stream.data.subdata(in: stream.edges[0]..<stream.edges[1])
        try #require(small.count < 20, "the fixture's first frame is Apple's 13-byte one")
        var data = Data()
        for _ in 0..<40 { data.append(small) }
        data.append(stream.data.suffix(from: stream.edges[1]))
        let frames = 40 + stream.frames - 1
        let source = GrowingByteSource(data, arrived: data.count)
        let track = try await Self.open(source)
        let snapshot = await source.snapshot
        let real = Double(frames) * 1_024 / 44_100
        // The first packets decoded: the frames counted so far are the silent ones and what the
        // first fetch brought with them (all of this small file), so the average is the file's.
        _ = try await EngineTrackDriver.decode(track, from: 0, count: 1_024)
        let counted = track.secondsArrived(in: snapshot)
        #expect(counted < real * 1.2 && counted > real * 0.5, "\(counted) s for \(real)")
        // With only the silence handed over, the estimate is the silence's: far too many seconds.
        let quiet = GrowingByteSource(data, arrived: small.count * 40)
        let early = try EngineTrack(song: EngineSong(tag: 2, source: quiet, reader: .adts),
                                    header: try await EngineAudioStreamReader.readLayout(from: GrowingByteSource(data, arrived: data.count), kind: .adts, readAhead: 0))
        let onlySilence = try await EngineTrack.fetch(0..<Int64(small.count * 40), from: quiet)
        try early.supply(onlySilence)
        early.start(at: 0)
        _ = early.next()
        let overstated = early.secondsArrived(in: snapshot)
        #expect(overstated > real * 4, "by the silent frames alone: \(overstated) s for \(real)")
    }

    /// The fixture's first frame is far smaller than its average (Apple's encoder's first packet):
    /// by it alone, ten times the seconds would seem to have arrived. Once some frames are counted
    /// their average is taken.
    @Test func theSecondsArrivedGoByTheFramesAverageOnceSomeAreCounted() async throws {
        let stream = try await Self.stream()
        let firstFrame = stream.edges[1] - stream.edges[0]
        let average = Double(stream.data.count) / Double(stream.frames)
        try #require(Double(firstFrame) * 4 < average, "the first frame is small: \(firstFrame) against \(average)")
        let source = GrowingByteSource(stream.data, arrived: stream.data.count)
        let track = try await Self.open(source)
        let snapshot = await source.snapshot
        let real = Double(stream.frames) * 1_024 / 44_100
        let before = track.secondsArrived(in: snapshot)
        #expect(before > real * 4, "by the first frame alone: \(before) s for \(real)")
        // A few packets decoded: the bytes handed over are counted.
        _ = try await EngineTrackDriver.decode(track, from: 0, count: 1_024)
        let after = track.secondsArrived(in: snapshot)
        #expect(after < real * 1.15 && after > real * 0.5, "by the frames' average: \(after) s for \(real)")
        // (That every byte has arrived is the snapshot's `isComplete`, which the output reads by
        // itself; the reader learns the length only with a fetch.)
        await source.finish()
    }
}
}
