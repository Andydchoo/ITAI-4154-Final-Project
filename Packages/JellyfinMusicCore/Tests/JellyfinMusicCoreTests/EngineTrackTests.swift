import Foundation
@testable import JellyfinMusicCore
import Testing

/// The track pipeline (fetch, read, decode) through a loopback server per test: a seek's first
/// PCM is the asked sample and the 2 s after it are the generated samples, for every kind of
/// file the reader knows; the failures end as an `EngineFailure`, never in a trap or a hang.
/// Decoding only; nothing is played.
@Suite("Engine track")
struct EngineTrackTests {
    /// The samples a seek to each target is checked from: the first sample, frame edges on both
    /// sides, inside a frame, the middle, the last frame's first sample and the last sample.
    static func targets(frames: [FLACFixture.Frame], total: Int64) -> [Int64] {
        let second = frames[1].firstSample
        let middleFrame = frames[frames.count / 2]
        let candidates: [Int64] = [
            0, second - 1, second, second + 1, middleFrame.firstSample, middleFrame.firstSample + 7, total / 2,
            frames[frames.count - 1].firstSample, frames[frames.count - 1].firstSample - 1, total - 1,
        ]
        return Array(Set(candidates.filter { $0 >= 0 && $0 < total })).sorted()
    }

    /// Seeks to every target and compares what comes out with `expected`.
    static func checkSeeks(_ file: Data, frames: [FLACFixture.Frame], total: Int64, sampleRate: Int, expected: (Range<Int64>) -> [Int32]) async throws {
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file)
            let track = try await EngineTrackDriver.open(song)
            #expect(track.totalSamples == total)
            for target in targets(frames: frames, total: total) {
                let count = min(Int64(2 * sampleRate), total - target)
                let decoded = try await EngineTrackDriver.decode(track, from: target, count: count)
                #expect(decoded.first == target, "seek to \(target)")
                let difference = EngineValues.difference(decoded.values, expected(target..<target + count))
                #expect(difference == nil, "seek to \(target): \(difference ?? "")")
            }
        }
    }

    @Test(arguments: FLACFixture.allNames)
    func aSeekInAReferenceFileStartsAtTheAskedSampleAndTheNextTwoSecondsAreRight(name: String) async throws {
        let fixture = try FLACFixture.shared(name)
        try await Self.checkSeeks(fixture.data, frames: fixture.frames, total: fixture.totalSamples, sampleRate: fixture.sampleRate) {
            EngineValues.reference(fixture, $0)
        }
    }

    /// The writer's varying sizes, 16 to 4608 samples (every fifth one 16 to 256): a smallest
    /// block under the 192 that Apple's converter takes, which the decoder tells it as 192
    /// (`FLACDecoder.converterBlockSizes`).
    static let varyingBlockSizes = FLACTestFiles.varyingBlockSizes(count: 80)

    /// Fixed frames of 4096 (the last 1000) under a STREAMINFO of 16 to 65535: the reader numbers
    /// them by the first frame's block size, and the decoder is told 192 to 32768.
    @Test func aSeekInAFixedStreamWhoseStreamInfoGivesBoundsLandsOnTheAskedSample() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.placeholderName)
        try await Self.checkSeeks(fixture.data, frames: fixture.frames, total: fixture.totalSamples, sampleRate: fixture.sampleRate) {
            EngineValues.reference(fixture, $0)
        }
    }

    @Test func aSeekInAFileOfVaryingBlockSizesLandsOnTheAskedSample() async throws {
        let file = FLACTestFiles.make(.init(blockSizes: Self.varyingBlockSizes))
        try await Self.checkSeeks(file.data, frames: file.frames, total: file.totalSamples, sampleRate: 44_100) {
            EngineValues.written($0)
        }
    }

    @Test func aSeekPastALargePictureAndAnID3TagLandsOnTheAskedSample() async throws {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 30) + [1_234])
        options.isVariableBlockSize = false
        options.pictureLength = 3_000_000
        options.id3BodyLength = 2_000
        let file = FLACTestFiles.make(options)
        #expect(file.audioStart > 3_000_000)
        try await Self.checkSeeks(file.data, frames: file.frames, total: file.totalSamples, sampleRate: 44_100) {
            EngineValues.written($0)
        }
    }

    @Test func thePictureIsNotFetchedForAStart() async throws {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 30))
        options.isVariableBlockSize = false
        options.pictureLength = 3_000_000
        let file = FLACTestFiles.make(options)
        let picture = try #require(file.pictureBody)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data)
            let track = try await EngineTrackDriver.open(song)
            let decoded = try await EngineTrackDriver.decode(track, from: 0, count: 44_100)
            #expect(decoded.first == 0)
            #expect(EngineValues.difference(decoded.values, EngineValues.written(0..<44_100)) == nil)
            // What arrived: the start of the file and the audio, not the middle of the picture.
            let cached = await song.fetcher.snapshot.cachedRanges
            let middle = Int64(picture.lowerBound + picture.count / 2)
            #expect(!cached.contains { $0.contains(middle) })
        }
    }

    @Test func aSeekPastTheEndOfASongWithoutATotalEndsItCleanly() async throws {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 20) + [1_000])
        options.isVariableBlockSize = false
        options.writesTotalSamples = false
        let file = FLACTestFiles.make(options)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data)
            let track = try await EngineTrackDriver.open(song)
            #expect(track.totalSamples == 0)
            let past = try await EngineTrackDriver.decode(track, from: file.totalSamples + 10_000, count: 4_096)
            #expect(past.first == nil)
            #expect(past.values.isEmpty)
            // The same track still seeks inside the song afterwards.
            let inside = try await EngineTrackDriver.decode(track, from: 50_000, count: 4_096)
            #expect(inside.first == 50_000)
            #expect(EngineValues.difference(inside.values, EngineValues.written(50_000..<54_096)) == nil)
        }
    }

    @Test func secondsArrivedAreCountedInBytesPastTheNextByte() throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        let layout = try #require(FLACReaderDriver.walk(fixture.data).layout)
        let perSecond = layout.averageBytesPerSecond
        #expect(abs(perSecond - Double(Int64(fixture.data.count) - layout.audioStart) / 2) < 1)
        let start = layout.audioStart
        #expect(layout.secondsArrived(after: start, cached: []) == 0)
        #expect(abs(layout.secondsArrived(after: start, cached: [0..<start + Int64(perSecond / 2)]) - 0.5) < 0.001)
        #expect(layout.secondsArrived(after: start + 10, cached: [0..<start]) == 0)
        #expect(layout.secondsArrived(after: start, cached: [0..<layout.fileLength]) == .infinity)
    }

    /// A read at or past the source's end brings nothing. `EngineTrack.fetch` hands that over with
    /// the snapshot (before Phase 35's increment 6 it threw FLAC's word for every reader), and for a
    /// FLAC song handing it over is `.reader(.truncated)` as before: the FLAC reader has no check
    /// of its own for bytes that never come.
    @Test func nothingWhereAFLACSongNeedsBytesIsTruncated() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "whole.flac")
            try fixture.data.write(to: url)
            let source = try LocalFileSource(url: url)
            let layout = try await FLACTrackReader.readLayout(from: source, readAhead: 0)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .flac), layout: layout)
            let length = Int64(fixture.data.count)
            let fetched = try await EngineTrack.fetch(length..<length + 4_096, from: source)
            #expect(fetched.bytes.isEmpty)
            #expect(fetched.snapshot.totalLength == length)
            var failure: EngineFailure?
            do {
                try track.supply(fetched)
            } catch {
                failure = EngineFailure(error)
            }
            #expect(failure == .reader(.truncated))
            // Bytes that are there are handed over as before.
            let audio = try await EngineTrack.fetch(layout.audioStart..<layout.audioStart + 4_096, from: source)
            #expect(!audio.bytes.isEmpty)
            try track.supply(audio)
            await source.close()
        }
    }

    /// The decoded PCM carries the frame it came from (the reader's: its own first sample, its
    /// bytes) and the samples dropped from it, which the output reports where a start landed.
    @Test func thePCMSaysWhichFrameItCameFromAndWhatWasDropped() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let track = try await EngineTrackDriver.open(song)
            track.start(at: 50_000)
            var chunks: [EnginePCM] = []
            while chunks.count < 2 {
                switch track.next() {
                case .pcm(let pcm):
                    chunks.append(pcm)
                case .needs(let range):
                    let fetched = try await EngineTrack.fetch(range, from: track.song.fetcher)
                    try track.supply(fetched)
                case .end, .failed:
                    Issue.record("no PCM after the seek")
                    return
                }
            }
            // 12 × 4096 = 49,152: the landing frame, 848 of its samples dropped.
            #expect(chunks[0].frame == fixture.frames[12].readerFrame)
            #expect(chunks[0].dropped == 848)
            #expect(chunks[0].firstSample == 50_000)
            #expect(chunks[0].frameCount == 4_096 - 848)
            #expect(chunks[1].frame == fixture.frames[13].readerFrame)
            #expect(chunks[1].dropped == 0)
            #expect(chunks[1].firstSample == chunks[1].frame.firstSample)
        }
    }

    // MARK: - Failures

    /// How opening `song` failed; nil when it opened.
    static func openingFailure(_ song: EngineSong) async -> EngineFailure? {
        do {
            _ = try await EngineTrackDriver.open(song)
            return nil
        } catch {
            return EngineFailure(error)
        }
    }

    @Test func aRefusedSessionIsAFailureNotACrash() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data) { $0.requireAuthorization("MediaBrowser Token=\"another\"") }
            #expect(await Self.openingFailure(song) == .playback(.sessionExpired))
        }
    }

    @Test func aFileThatIsNotFLACIsAFailure() async throws {
        let blob = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(blob)
            #expect(await Self.openingFailure(song) == .reader(.notFLAC))
        }
    }

    @Test func aDamagedFrameMidSongIsAnErrorTheCallerSees() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        let damaged = fixture.frames[8]
        var data = fixture.data
        data[damaged.offset + damaged.length / 2] ^= 0x5A
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(data)
            let track = try await EngineTrackDriver.open(song)
            var failure: EngineFailure?
            do {
                _ = try await EngineTrackDriver.decode(track, from: fixture.frames[3].firstSample, count: 2 * 44_100)
            } catch {
                failure = EngineFailure(error)
            }
            #expect(failure == .reader(.badFrame(offset: Int64(damaged.offset))))
        }
    }

    /// A frame over the 32768 samples Apple's converter decodes (iOS 18.5 gives none of it) is
    /// refused by the decoder; the track ends with that error, not with a gap or a hang.
    @Test func aFrameTooLargeForTheConverterIsAnErrorTheCallerSees() async throws {
        let file = FLACTestFiles.make(.init(blockSizes: Array(repeating: 4_096, count: 3) + [40_000] + Array(repeating: 4_096, count: 3) + [1_000]))
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data)
            let track = try await EngineTrackDriver.open(song)
            var failure: EngineFailure?
            do {
                _ = try await EngineTrackDriver.decode(track, from: 0, count: file.totalSamples)
            } catch {
                failure = EngineFailure(error)
            }
            #expect(failure == .decoder(.frameTooLarge(samples: 40_000, limit: 32_768)))
        }
    }
}
