import AVFoundation
import Foundation
@testable import JellyfinMusicCore
import Testing

/// The Apple-parser reader of MP3 and ADTS AAC (Phase 35, increment 5) on generated files
/// (`scripts/make_mp3_fixtures.py`), every sample compared with Apple's own read of the same file
/// (`AVAudioFile`, the current engine's decoder): exact totals from the file's tag (decision C),
/// exact seeks (decision B: counted frames, a CBR file's arithmetic), an ID3 tag skipped without
/// its picture being read, `iTunSMPB`, damage as a failure.
@Suite("Apple-parser track reader")
struct EngineAudioStreamReaderTests {
    static func written(_ fixture: AudioStreamFixture, in folder: URL) throws -> URL {
        let url = folder.appending(path: "\(fixture.name).\(fixture.fileExtension)")
        try fixture.data.write(to: url)
        return url
    }

    /// HE-AAC's decoders (v1 and v2) aren't bit-exact after a seek (their SBR part): a few LSB,
    /// measured ±2–10.
    static func tolerance(_ fixture: AudioStreamFixture) -> Int32 { fixture.name.hasPrefix("adts-he") ? 32 : 0 }

    @Test(arguments: AudioStreamFixture.allNames)
    func everyFileDecodesToApplesSamplesWithItsExactTotal(_ name: String) async throws {
        let fixture = try AudioStreamFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try Self.written(fixture, in: folder)
            let apple = try AudioStreamTestFiles.appleRead(url)
            let decoded = try await AudioStreamTestFiles.decode(url, kind: fixture.kind)
            let total = fixture.listing.totalSamples
            #expect(decoded.track.totalSamples == total, "the total is known at the open of a download")
            #expect(decoded.layout.priming == Int64(fixture.listing.priming))
            #expect(decoded.layout.audioStart == Int64(fixture.listing.audioStart))
            #expect(decoded.layout.frames.endIndex == fixture.listing.frames)
            #expect(decoded.layout.frames.isEnded)
            #expect(decoded.track.sampleRate == fixture.listing.sampleRate)
            #expect(decoded.track.bitsPerChannel == 16)
            #expect(decoded.first == 0)
            #expect(Int64(decoded.values.count) == total * 2)
            if name == AudioStreamFixture.cbr {
                // Apple's count is a frame long for LAME 4.0's CBR file; its read gives the 912
                // samples of padding at the end. The first 366,000 are the same.
                #expect(apple.frames == 367_152)
                #expect(fixture.listing.appleValidFrames == Int64(367_152))
                #expect(EngineValues.difference(decoded.values, Array(apple.values.prefix(Int(total) * 2))) == nil)
            } else {
                #expect(apple.frames == total)
                #expect(EngineValues.difference(decoded.values, apple.values) == nil)
            }
        }
    }

    /// Seeks in a download (every frame counted at the open): the first PCM begins at the asked
    /// sample, and the samples are those of a decode from the start.
    @Test(arguments: AudioStreamFixture.allNames)
    func aSeekLandsOnTheAskedSampleWithTheSamplesOfADecodeFromTheStart(_ name: String) async throws {
        let fixture = try AudioStreamFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try Self.written(fixture, in: folder)
            let whole = try await AudioStreamTestFiles.decode(url, kind: fixture.kind).values
            let total = fixture.listing.totalSamples
            for target in [Int64(1), 1_151, 1_152, 30_001, total / 2 + 7, total - 1_000] {
                let decoded = try await AudioStreamTestFiles.decode(url, kind: fixture.kind, from: target, count: 3_000)
                #expect(decoded.first == target, "\(name) at \(target)")
                let expected = AudioStreamTestFiles.slice(whole, target..<min(total, target + 3_000))
                let largest = try #require(AudioStreamTestFiles.largestDifference(decoded.values, expected), "\(name) at \(target)")
                #expect(largest <= Self.tolerance(fixture), "\(name) at \(target): \(largest)")
            }
            let past = try await AudioStreamTestFiles.decode(url, kind: fixture.kind, from: total, count: 10)
            #expect(past.first == nil && past.values.isEmpty, "a sample at the total is the end")
        }
    }

    /// A CBR file whose frames haven't been counted (a stream): a far seek reads a few bytes at the
    /// computed byte, never the bytes before it, and lands exactly.
    @Test func aCBRSeekPastTheCountedFramesFindsItsFrameByArithmetic() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.cbr)
        try await TemporaryFolder.with { folder in
            let url = try Self.written(fixture, in: folder)
            let whole = try await AudioStreamTestFiles.decode(url, kind: .mp3).values
            for target: Int64 in [200_000, 365_000] {
                let source = try ArrivingByteSource(url)
                let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: .mp3, readAhead: 0)
                #expect(layout.frames.endIndex == 0, "nothing counted at the open of a stream")
                #expect(layout.averageFrameBytes != nil)
                let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .mp3), header: layout)
                let before = await source.reads.count
                let (first, values) = try await EngineTrackDriver.decode(track, from: target, count: 1_000)
                #expect(first == target)
                #expect(EngineValues.difference(values, AudioStreamTestFiles.slice(whole, target..<target + 1_000)) == nil)
                let reads = await source.reads.dropFirst(before)
                // Ten frames of pre-roll before the target's (418 bytes each).
                let landing = Int64(417) + (target + 576 + 529) / 1_152 * 418 - 11 * 418
                #expect(reads.allSatisfy { $0.lowerBound >= landing - 4_000 }, "\(reads) from \(landing)")
                await source.close()
            }
        }
    }

    /// A VBR file whose frames haven't been counted: a far seek counts them from the audio's start
    /// (decision B), lands exactly, and a later seek within the counted part reads no byte before
    /// its packets.
    @Test func aVBRSeekPastTheCountedFramesCountsThemAndLandsExactly() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        try await TemporaryFolder.with { folder in
            let url = try Self.written(fixture, in: folder)
            let whole = try await AudioStreamTestFiles.decode(url, kind: .mp3).values
            let source = try ArrivingByteSource(url)
            let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: .mp3, readAhead: 0)
            #expect(layout.averageFrameBytes == nil, "a Xing tag: no arithmetic")
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .mp3), header: layout)
            let far: Int64 = 400_000
            #expect(track.secondsArrived(in: source.snapshot) > 0)
            let (first, values) = try await EngineTrackDriver.decode(track, from: far, count: 2_000)
            #expect(first == far)
            #expect(EngineValues.difference(values, AudioStreamTestFiles.slice(whole, far..<far + 2_000)) == nil)
            let afterFar = await source.reads
            #expect(afterFar.contains { $0.lowerBound <= Int64(fixture.listing.audioStart) }, "counted from the audio's start: \(afterFar)")

            let back: Int64 = 150_000
            let (backFirst, backValues) = try await EngineTrackDriver.decode(track, from: back, count: 2_000)
            #expect(backFirst == back)
            #expect(EngineValues.difference(backValues, AudioStreamTestFiles.slice(whole, back..<back + 2_000)) == nil)
            let laterReads = await source.reads.dropFirst(afterFar.count)
            #expect(laterReads.allSatisfy { $0.lowerBound > 30_000 }, "no count again: \(Array(laterReads))")
            await source.close()
        }
    }

    /// While a seek counts towards its frame, nothing counts as arrived (the contract's 0).
    @Test func secondsArrivedIsZeroWhileASeekCountsItsWay() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        try await TemporaryFolder.with { folder in
            let url = try Self.written(fixture, in: folder)
            let source = try ArrivingByteSource(url)
            let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: .mp3, readAhead: 0)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .mp3), header: layout)
            track.start(at: 400_000)
            guard case .needs = track.next() else {
                Issue.record("the seek should ask for bytes to count")
                return
            }
            #expect(track.secondsArrived(in: source.snapshot) == 0)
            await source.close()
        }
    }

    /// An ID3 tag with a large picture before the audio: skipped by its size, the picture never read
    /// through; Apple reads the same samples.
    @Test func anID3TagWithALargePictureIsSkippedWithoutReadingThePicture() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        let title = AudioStreamTestFiles.text("Tone")
        let picture = AudioStreamTestFiles.picture(400_000)
        let tag = AudioStreamTestFiles.id3([("TIT2", title), ("APIC", picture), ("TPE1", AudioStreamTestFiles.text("Generator"))])
        // The picture's body: after the tag's head, the title frame and the picture's frame head.
        let pictureBody = Int64(10 + 10 + title.count + 10)..<Int64(10 + 10 + title.count + 10 + picture.count)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "tagged.mp3")
            try (tag + fixture.data).write(to: url)
            for readAhead in [0, FLACHeaderWalk.defaultReadAhead] {
                let source = CountingByteSource(try LocalFileSource(url: url))
                let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: .mp3, readAhead: readAhead)
                #expect(layout.audioStart == Int64(tag.count + fixture.listing.audioStart))
                #expect(layout.totalSamples == fixture.listing.totalSamples)
                let reads = await source.reads
                // The first read (64 KiB from byte 0) holds the picture's first bytes; no read starts
                // past it inside the picture. (The frames are counted at the open of a download, so
                // the audio is read too.)
                let inPicture = reads.filter { $0.lowerBound > 65_536 && $0.lowerBound < pictureBody.upperBound }
                #expect(inPicture.isEmpty, "readAhead \(readAhead): \(reads)")
                let bytesInPicture = reads.reduce(Int64(0)) { $0 + max(0, min($1.upperBound, pictureBody.upperBound) - max($1.lowerBound, pictureBody.lowerBound)) }
                #expect(bytesInPicture <= 65_536, "\(bytesInPicture) of the picture's \(picture.count) bytes read")
                await source.close()
            }
            let apple = try PCMTestFiles.appleRead(url, bits: 16)
            let decoded = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil)
        }
    }

    /// iTunes' `iTunSMPB` in an ID3 `COMM` frame after a picture, on a file without a LAME tag:
    /// its priming and total, as Apple's file reading takes them.
    @Test func anITunSMPBCommentGivesThePrimingAndTotalOfAFileWithoutALAMETag() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        let samples = 132_300
        let padding = fixture.listing.frames * 1_152 - 576 - samples
        let tag = AudioStreamTestFiles.id3([
            ("APIC", AudioStreamTestFiles.picture(150_000)),
            ("COMM", AudioStreamTestFiles.iTunSMPB(priming: 576, padding: padding, samples: samples)),
        ])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "itunes.mp3")
            try (tag + fixture.data).write(to: url)
            let apple = try PCMTestFiles.appleRead(url, bits: 16)
            #expect(apple.frames == Int64(samples), "Apple takes the comment's total")
            let decoded = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            #expect(decoded.layout.priming == 576)
            #expect(decoded.track.totalSamples == Int64(samples))
            #expect(EngineValues.difference(decoded.values, apple.values) == nil)
        }
    }

    /// A broken frame header mid-file: the samples before it play, then the reader fails with the
    /// reader-neutral damage, never a skip or garbage.
    @Test(arguments: [AudioStreamFixture.vbr, AudioStreamFixture.adtsLC])
    func aBrokenFrameHeaderFailsAfterTheSamplesBeforeIt(_ name: String) async throws {
        let fixture = try AudioStreamFixture.load(name)
        try await TemporaryFolder.with { folder in
            let good = try Self.written(fixture, in: folder)
            let whole = try await AudioStreamTestFiles.decode(good, kind: fixture.kind).values
            let offsets = try Self.frameOffsets(fixture)
            var data = fixture.data
            let broken = offsets[100]
            for i in 0..<4 { data[broken + i] = 0x11 }
            let url = folder.appending(path: "broken.\(fixture.fileExtension)")
            try data.write(to: url)
            let source = try LocalFileSource(url: url)
            let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: fixture.kind, readAhead: 0)
            #expect(layout.frames.isDamaged)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: fixture.kind), header: layout)
            var values: [Int32] = []
            var failure: EngineFailure?
            track.start(at: 0)
            loop: while true {
                switch track.next() {
                case .pcm(let pcm): values += EngineValues.values(pcm.bytes, bytesPerValue: 2)
                case .needs(let range):
                    let fetched = try await EngineTrack.fetch(range, from: source)
                    try track.supply(fetched)
                case .end: break loop
                case .failed(let found):
                    failure = found
                    break loop
                }
            }
            await source.close()
            #expect(failure == .unreadable(fixture.kind, .damagedAudio))
            #expect(!values.isEmpty)
            #expect(EngineValues.difference(values, Array(whole.prefix(values.count))) == nil, "only good samples before it")
        }
    }

    /// An ADTS frame whose body is noise (its header intact): Apple's decoder gives no samples for
    /// it with noErr; the reader fails instead of playing on short.
    @Test func anADTSFrameOfNoiseFailsAsDamage() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.adtsLC)
        try await TemporaryFolder.with { folder in
            let offsets = try Self.frameOffsets(fixture)
            var data = fixture.data
            var state: UInt32 = 99
            for i in (offsets[60] + 7)..<offsets[61] {
                state = state &* 1_103_515_245 &+ 12_345
                data[i] = UInt8(truncatingIfNeeded: state >> 16)
            }
            let url = folder.appending(path: "noise.aac")
            try data.write(to: url)
            await #expect(throws: EngineFailure.unreadable(.adts, .damagedAudio)) {
                _ = try await AudioStreamTestFiles.decode(url, kind: .adts)
            }
        }
    }

    /// A download cut in the middle of a frame, short of what its LAME tag counts: the frames
    /// before the cut play and the song ends there (the user's ruling "End where the audio ends"),
    /// the total corrected at the open, said in the open's note.
    @Test func aFileCutShortOfItsTagEndsWhereItsFramesEnd() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        try await TemporaryFolder.with { folder in
            let whole = try await AudioStreamTestFiles.decode(try Self.written(fixture, in: folder), kind: .mp3).values
            let offsets = try Self.frameOffsets(fixture)
            let url = folder.appending(path: "cut.mp3")
            try fixture.data.prefix(offsets[200] + 100).write(to: url)
            let decoded = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            let total = Int64(200 * 1_152 - 576)
            #expect(decoded.track.totalSamples == total)
            #expect(decoded.layout.note == "mp3 frames end at frame 200 before the tag's 384: total \(total) instead of 441000")
            #expect(Int64(decoded.values.count) == total * 2)
            // The last frame's samples come from the end-of-stream call instead of the next frame's
            // overlap: all before it are the same.
            let same = Int(total - 1_152) * 2
            #expect(EngineValues.difference(Array(decoded.values.prefix(same)), Array(whole.prefix(same))) == nil)
        }
    }

    /// The ruling's case: a Xing count larger than the frames (by 1 and by 5), as a download and as
    /// a stream: every sample of the frames plays (the padding too: its place is unknown) and the
    /// song ends there, with no failure; a seek past that end is the end.
    @Test(arguments: [1, 5])
    func aXingCountLargerThanTheFramesEndsWhereTheFramesEnd(_ extra: Int) async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        try await TemporaryFolder.with { folder in
            let whole = try await AudioStreamTestFiles.decode(try Self.written(fixture, in: folder), kind: .mp3).values
            let url = folder.appending(path: "count.mp3")
            try AudioStreamTestFiles.xingFrames(fixture.data, 384 + extra).write(to: url)
            let corrected = Int64(384 * 1_152 - 576)
            let download = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            #expect(download.track.totalSamples == corrected, "corrected at the open")
            #expect(download.layout.note?.contains("mp3 frames end at frame 384 before the tag's \(384 + extra)") == true, "\(download.layout.note ?? "none")")
            #expect(Int64(download.values.count) == corrected * 2)
            #expect(EngineValues.difference(Array(download.values.prefix(whole.count)), whole) == nil)

            let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3)
            #expect(stream.layout.totalSamples == Int64((384 + extra) * 1_152 - 576 - 792), "the tag's at the open of a stream")
            #expect(stream.track.totalSamples == corrected, "corrected at the end")
            #expect(stream.values == download.values)
            let past = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3, from: corrected + 300, count: 100)
            #expect(past.first == nil && past.values.isEmpty)
            #expect(past.track.totalSamples == corrected)
        }
    }

    /// A seek into the last samples of a file comes from the decoder's held-back samples (the
    /// end-of-stream call) when the padding is under the decoder's 529: every one of the last
    /// samples gives exactly the samples left, the padding below and above 529.
    @Test(arguments: [100, 792])
    func everySeekIntoTheLastSamplesGivesExactlyTheSamplesLeft(_ padding: Int) async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "pad.mp3")
            try AudioStreamTestFiles.lamePadding(fixture.data, padding).write(to: url)
            let decoded = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            let total = Int64(384 * 1_152 - 576 - padding)
            #expect(decoded.track.totalSamples == total)
            let backs = Array(stride(from: Int64(1), through: 640, by: 7)) + [50, 300, 428, 429, 528, 529, 530]
            for back in backs {
                let tail = try await AudioStreamTestFiles.decode(url, kind: .mp3, from: total - back, count: 10_000)
                #expect(tail.first == total - back, "\(back) from the end")
                #expect(EngineValues.difference(tail.values, AudioStreamTestFiles.slice(decoded.values, total - back..<total)) == nil, "\(back) from the end")
            }
        }
    }

    /// A stream without a total (no tag, ADTS): a seek past its end, before the end is known,
    /// ends with the total its frames give, not the asked sample; one just before it gives the
    /// samples left.
    @Test(arguments: [AudioStreamFixture.noTag, AudioStreamFixture.adtsLC])
    func aStreamSeekPastAnUnknownEndLearnsTheRightTotal(_ name: String) async throws {
        let fixture = try AudioStreamFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try Self.written(fixture, in: folder)
            let total = fixture.listing.totalSamples
            for target in [total, total + 5_000, total + 1_500] {
                let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: fixture.kind, from: target, count: 3_000)
                #expect(stream.layout.totalSamples == 0)
                #expect(stream.first == nil, "\(name) at \(target)")
                #expect(stream.track.totalSamples == total, "\(name) at \(target)")
            }
            let near = try await AudioStreamTestFiles.decodeAsStream(url, kind: fixture.kind, from: total - 10, count: 3_000)
            #expect(near.first == total - 10)
            #expect(near.values.count == 20)
            #expect(near.track.totalSamples == total)
        }
    }

    /// A CBR stream cut 2 bytes before the computed byte of frame 200: the arithmetic for a seek
    /// there finds no room and counts instead, and the seek, past the cut, is the end.
    @Test func aCBRSeekWhoseComputedByteLiesPastTheFilesEndCountsInstead() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.cbr)
        let average = 144_000.0 * 128 / 44_100
        let estimate = 417 + Int((200 * average).rounded(.down))
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "cut.mp3")
            try fixture.data.prefix(estimate - 2).write(to: url)
            let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3, from: Int64(210 * 1_152 - 1_105), count: 100)
            #expect(stream.layout.averageFrameBytes != nil)
            #expect(stream.first == nil)
            #expect(stream.track.totalSamples == Int64(199 * 1_152 - 576), "the frames before the cut")
        }
    }

    /// `iTunSMPB` numbers no song can have are ignored (the full length plays), never a trap: in the
    /// open, in a start at the farthest sample, in a start as a stream.
    @Test(arguments: [" 00000000 00000240 00000000 7FFFFFFFFFFFFFFF", " 00000000 7FFFFFFF 00000000 0000000000020000",
                      " 00000000 00000240 7FFFFFFF 0000000000020000", " 00000000 00000240 00000000 0000000000000000"])
    func anITunSMPBOfImpossibleNumbersIsIgnored(_ words: String) async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        let body = Data([0x00]) + Data("eng".utf8) + Data("iTunSMPB".utf8) + Data([0x00]) + Data(words.utf8)
        let tag = AudioStreamTestFiles.id3([("COMM", body)])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "smpb.mp3")
            try (tag + fixture.data).write(to: url)
            let decoded = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            #expect(decoded.layout.priming == 0)
            #expect(decoded.track.totalSamples == fixture.listing.totalSamples)
            #expect(Int64(decoded.values.count) == fixture.listing.totalSamples * 2)
            let far = try await AudioStreamTestFiles.decode(url, kind: .mp3, from: EngineOutput.farthestSample, count: 10)
            #expect(far.first == nil)
            let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3, from: Int64.max, count: 10)
            #expect(stream.first == nil)
        }
    }

    /// An `iTunSMPB` that could be a song's but counts more samples than the frames give (no Xing
    /// count to check it against): its priming holds, the total is the frames' (the ruling).
    @Test func anITunSMPBLongerThanTheFramesEndsWhereTheyEnd() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        let tag = AudioStreamTestFiles.id3([("COMM", AudioStreamTestFiles.iTunSMPB(priming: 576, padding: 0, samples: 0xFF_FFFF))])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "long.mp3")
            try (tag + fixture.data).write(to: url)
            let corrected = Int64(fixture.listing.frames * 1_152 - 576)
            let decoded = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            #expect(decoded.layout.priming == 576)
            #expect(decoded.track.totalSamples == corrected)
            #expect(decoded.layout.note == "mp3 frames end at frame \(fixture.listing.frames): total \(corrected) instead of 16777215")
            let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3)
            #expect(stream.track.totalSamples == corrected)
            #expect(stream.values == decoded.values)
        }
    }

    /// Zero bytes after the frames are the end only when they run to the file's end, or to
    /// trailers that do (an ID3v1 tag); zeros followed by frames again are damage (never a skip of
    /// the rest): the samples before them play, then the reader fails. As a download and as a
    /// stream (whose reader asks for the bytes to the end to tell).
    @Test(arguments: ["zeros then frames", "zeros to the end", "zeros then ID3v1"])
    func zerosAfterTheFramesEndTheSongOnlyWhenNothingButTrailersFollow(_ kind: String) async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        let offsets = try Self.frameOffsets(fixture)
        let zeros = Data(count: 3_000)
        let data: Data = switch kind {
        case "zeros then frames": fixture.data.prefix(offsets[60]) + zeros + fixture.data.dropFirst(offsets[60])
        case "zeros to the end": fixture.data + zeros
        default: fixture.data + zeros + Data("TAG".utf8) + Data(repeating: 0x20, count: 125)
        }
        try await TemporaryFolder.with { folder in
            let whole = try await AudioStreamTestFiles.decode(try Self.written(fixture, in: folder), kind: .mp3).values
            let url = folder.appending(path: "zeros.mp3")
            try data.write(to: url)
            if kind == "zeros then frames" {
                for stream in [false, true] {
                    let source: any EngineByteSource = stream ? try ArrivingByteSource(url) : try LocalFileSource(url: url)
                    let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: .mp3, readAhead: 0)
                    let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .mp3), header: layout)
                    var values: [Int32] = []
                    var failure: EngineFailure?
                    track.start(at: 0)
                    loop: while true {
                        switch track.next() {
                        case .pcm(let pcm): values += EngineValues.values(pcm.bytes, bytesPerValue: 2)
                        case .needs(let range):
                            let fetched = try await EngineTrack.fetch(range, from: source)
                            try track.supply(fetched)
                        case .end: break loop
                        case .failed(let found):
                            failure = found
                            break loop
                        }
                    }
                    await source.close()
                    #expect(failure == .unreadable(.mp3, .damagedAudio), "stream \(stream)")
                    #expect(!values.isEmpty)
                    #expect(values.count < 60 * 1_152 * 2)
                    #expect(EngineValues.difference(values, Array(whole.prefix(values.count))) == nil, "only good samples, stream \(stream)")
                }
            } else {
                let download = try await AudioStreamTestFiles.decode(url, kind: .mp3)
                #expect(download.track.totalSamples == fixture.listing.totalSamples)
                #expect(download.values == whole)
                let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3)
                #expect(stream.track.totalSamples == fixture.listing.totalSamples)
                #expect(stream.values == whole)
            }
        }
    }

    /// Tags at a file's end, found backwards from it: the frames run to their start, and the song
    /// ends there with every sample (`EngineAudioTail`). As a download, and as a paced stream that
    /// never fetches a tag's body (its bytes counted): the end comes after a few small reads at the
    /// file's end. Zeros then frames again are damage.
    struct Tail: CustomTestStringConvertible, Sendable {
        let name: String
        let suffix: @Sendable () -> Data
        /// The bytes of the suffix that must not be fetched (a body), from the suffix's start.
        let body: Range<Int>?
        var testDescription: String { name }
    }

    static let tails: [Tail] = [
        Tail(name: "APE footer only", suffix: { AudioStreamTestFiles.ape(AudioStreamTestFiles.letters(1_000_000), header: false) }, body: 50_000..<950_000),
        Tail(name: "APE footer only, then ID3v1", suffix: {
            AudioStreamTestFiles.ape(AudioStreamTestFiles.letters(1_000_000), header: false) + AudioStreamTestFiles.id3v1()
        }, body: 50_000..<950_000),
        Tail(name: "APEv1, then ID3v1", suffix: {
            AudioStreamTestFiles.ape(AudioStreamTestFiles.letters(1_000), header: false, version: 1_000) + AudioStreamTestFiles.id3v1()
        }, body: nil),
        Tail(name: "APE with a header, then ID3v1", suffix: {
            AudioStreamTestFiles.ape(AudioStreamTestFiles.letters(1_000_000), header: true) + AudioStreamTestFiles.id3v1()
        }, body: 50_000..<950_000),
        Tail(name: "Lyrics3 v1, then ID3v1", suffix: { AudioStreamTestFiles.lyrics3v1(AudioStreamTestFiles.letters(5_000)) + AudioStreamTestFiles.id3v1() }, body: nil),
        Tail(name: "Lyrics3 v2, then ID3v1", suffix: { AudioStreamTestFiles.lyrics3v2(AudioStreamTestFiles.letters(900_000)) + AudioStreamTestFiles.id3v1() }, body: 50_000..<850_000),
        Tail(name: "TAG+ and TAG", suffix: { AudioStreamTestFiles.id3v1Extended() + AudioStreamTestFiles.id3v1() }, body: nil),
        Tail(name: "an appended ID3v2 tag of 5 MB", suffix: {
            AudioStreamTestFiles.id3([("APIC", AudioStreamTestFiles.picture(5_000_000))])
        }, body: 50_000..<4_950_000),
        Tail(name: "zeros to the end", suffix: { Data(count: 3_000) }, body: nil),
        Tail(name: "zeros, then ID3v1", suffix: { Data(count: 3_000) + AudioStreamTestFiles.id3v1() }, body: nil),
    ]

    @Test(arguments: tails)
    func tagsAtTheEndAreFoundBackwardsAndNeverReadThrough(_ tail: Tail) async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        let suffix = tail.suffix()
        let data = fixture.data + suffix
        try await TemporaryFolder.with { folder in
            let whole = try await AudioStreamTestFiles.decode(try Self.written(fixture, in: folder), kind: .mp3).values
            let url = folder.appending(path: "tagged.mp3")
            try data.write(to: url)
            let download = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            // The tail walk finds every tag but an appended ID3v2 one without a footer (and the
            // zeros before an ID3v1 tag, padding): the frame run finds those at their place.
            let tagsStart = Int64(fixture.data.count + (tail.name.hasPrefix("zeros") ? suffix.count - (tail.name.contains("ID3v1") ? 128 : 0) : 0))
            #expect(download.layout.audioEnd == (tail.name.contains("ID3v2") ? Int64(data.count) : tagsStart), "\(String(describing: download.layout.audioEnd))")
            #expect(download.track.totalSamples == fixture.listing.totalSamples)
            #expect(download.values == whole)
        }
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (song, _) = try await rig.song(data, tag: 1, reader: .mp3, log: log) {
                $0.setPace(RangeTestServer.Pace(chunk: 16_384, interval: .milliseconds(5)))
            }
            // (If a request fails here, the rig records the fetcher's lines with the thrown error.)
            let layout = try await EngineAudioStreamReader.readLayout(from: song.source, kind: .mp3, readAhead: 0)
            #expect(layout.audioEnd == nil, "a stream finds its tags when its frames get there")
            let track = try EngineTrack(song: song, header: layout)
            let (_, values) = try await EngineTrackDriver.decode(track, from: 0, count: .max)
            #expect(track.totalSamples == fixture.listing.totalSamples)
            #expect(values.count == fixture.listing.totalSamples * 2)
            if let body = tail.body {
                let cached = await song.source.snapshot.cachedRanges
                let bodyBytes = Int64(fixture.data.count + body.lowerBound)..<Int64(fixture.data.count + body.upperBound)
                let fetched = cached.reduce(Int64(0)) { $0 + max(0, min($1.upperBound, bodyBytes.upperBound) - max($1.lowerBound, bodyBytes.lowerBound)) }
                #expect(fetched < 300_000, "\(fetched) bytes of the tag's body fetched: \(cached)")
            }
        }
    }

    /// An APE footer whose size disagrees with the frames (it would end the audio inside them, at
    /// the audio's start, or anywhere a frame isn't): its size is ignored, its own 32 bytes still
    /// end the audio, and every sample plays with the exact total, never a smaller one, as a
    /// download and as a stream; the log says so once.
    @Test(arguments: [("no tag, size into the frames", AudioStreamFixture.noTag, 40_032, false),
                      ("no tag, header flag, size into the frames", AudioStreamFixture.noTag, 40_032, true),
                      ("no tag, size to the audio's start", AudioStreamFixture.noTag, 48_483 + 32, false),
                      ("no tag, size past the file's start", AudioStreamFixture.noTag, 0x7FFF_FFFF, false),
                      ("VBR, size into the frames", AudioStreamFixture.vbr, 40_032, false),
                      ("VBR, header flag, size into the frames", AudioStreamFixture.vbr, 40_032, true)])
    func anAPEFooterWhoseSizeDisagreesWithTheFramesIsIgnored(_ name: String, _ fixtureName: String, _ size: Int, _ header: Bool) async throws {
        let fixture = try AudioStreamFixture.load(fixtureName)
        let footer = Data("APETAGEX".utf8) + AudioStreamTestFiles.little32(2_000) + AudioStreamTestFiles.little32(size)
            + AudioStreamTestFiles.little32(1) + AudioStreamTestFiles.little32(header ? 1 << 31 : 0) + Data(count: 8)
        try await TemporaryFolder.with { folder in
            let whole = try await AudioStreamTestFiles.decode(try Self.written(fixture, in: folder), kind: .mp3).values
            let url = folder.appending(path: "ape.mp3")
            try (fixture.data + footer).write(to: url)
            let download = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            #expect(download.track.totalSamples == fixture.listing.totalSamples, "\(name)")
            #expect(download.values == whole, "\(name)")
            let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3)
            #expect(stream.track.totalSamples == fixture.listing.totalSamples, "\(name)")
            #expect(stream.values == whole, "\(name)")
        }
    }

    /// A footer-only APE tag whose size lands exactly on a frame's start (the reviewer's frames 60,
    /// 100 and 115): a frame of the stream starts at that end, so the size is wrong; every sample
    /// plays with the exact total, as a download and as a stream.
    @Test(arguments: [60, 100, 115])
    func anAPESizeThatLandsOnAFramesStartIsIgnored(_ frame: Int) async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        let offsets = try Self.frameOffsets(fixture)
        let size = fixture.data.count + 32 - offsets[frame]
        try await TemporaryFolder.with { folder in
            let whole = try await AudioStreamTestFiles.decode(try Self.written(fixture, in: folder), kind: .mp3).values
            for header in [false, true] {
                let footer = Data("APETAGEX".utf8) + AudioStreamTestFiles.little32(2_000) + AudioStreamTestFiles.little32(header ? size - 32 : size)
                    + AudioStreamTestFiles.little32(1) + AudioStreamTestFiles.little32(header ? 1 << 31 : 0) + Data(count: 8)
                let url = folder.appending(path: "aligned.mp3")
                try (fixture.data + footer).write(to: url)
                let download = try await AudioStreamTestFiles.decode(url, kind: .mp3)
                #expect(download.track.totalSamples == fixture.listing.totalSamples, "frame \(frame) header \(header)")
                #expect(download.values == whole, "frame \(frame) header \(header)")
                #expect(download.layout.note == "tags at the end disagree with the frames: ignored", "\(download.layout.note ?? "none")")
                let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3)
                #expect(stream.track.totalSamples == fixture.listing.totalSamples, "frame \(frame) header \(header)")
                #expect(stream.values == whole, "frame \(frame) header \(header)")
            }
        }
    }

    /// A Lyrics3 v2 size or an ID3v2 footer's size whose mark isn't where it says (and an ID3v2
    /// header whose size doesn't reach the end): the tag isn't
    /// trusted, the bytes after the frames are unknown, and the reader fails after only good samples
    /// (never a shorter song).
    @Test(arguments: ["lyrics", "id3"])
    func aTagWhoseMarkIsMissingIsNotTrusted(_ kind: String) async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        var suffix = Data()
        if kind == "lyrics" {
            suffix.append(Data("LYRICSBEGINxx".utf8))
            suffix.append(Data("030000LYRICS200".utf8))
        } else {
            // The header's size (99) doesn't reach the end, the footer's (30) doesn't reach the header.
            let head: [UInt8] = [4, 0, 0x10, 0, 0, 0, 99]
            let foot: [UInt8] = [4, 0, 0x10, 0, 0, 0, 30]
            suffix.append(Data("ID3".utf8))
            suffix.append(contentsOf: head)
            suffix.append(Data(count: 20))
            suffix.append(Data("3DI".utf8))
            suffix.append(contentsOf: foot)
        }
        try await TemporaryFolder.with { folder in
            let whole = try await AudioStreamTestFiles.decode(try Self.written(fixture, in: folder), kind: .mp3).values
            let url = folder.appending(path: "bogus.mp3")
            try (fixture.data + suffix).write(to: url)
            for stream in [false, true] {
                let source: any EngineByteSource = stream ? try ArrivingByteSource(url) : try LocalFileSource(url: url)
                let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: .mp3, readAhead: 0)
                let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .mp3), header: layout)
                var values: [Int32] = []
                var failure: EngineFailure?
                track.start(at: 0)
                loop: while true {
                    switch track.next() {
                    case .pcm(let pcm): values += EngineValues.values(pcm.bytes, bytesPerValue: 2)
                    case .needs(let range):
                        let fetched = try await EngineTrack.fetch(range, from: source)
                        try track.supply(fetched)
                    case .end: break loop
                    case .failed(let found):
                        failure = found
                        break loop
                    }
                }
                await source.close()
                #expect(failure == .unreadable(.mp3, .damagedAudio), "\(kind) stream \(stream)")
                #expect(track.totalSamples == 0 || track.totalSamples == fixture.listing.totalSamples, "never shorter: \(track.totalSamples)")
                #expect(EngineValues.difference(values, Array(whole.prefix(values.count))) == nil)
            }
        }
    }

    /// Zeros then frames again after the audio: damage, as a paced stream too.
    @Test func zerosThenFramesAreDamageOverAStream() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        let offsets = try Self.frameOffsets(fixture)
        let data = fixture.data.prefix(offsets[60]) + Data(count: 3_000) + fixture.data.dropFirst(offsets[60])
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(data, tag: 1, reader: .mp3) {
                $0.setPace(RangeTestServer.Pace(chunk: 16_384, interval: .milliseconds(5)))
            }
            let layout = try await EngineAudioStreamReader.readLayout(from: song.source, kind: .mp3, readAhead: 0)
            let track = try EngineTrack(song: song, header: layout)
            await #expect(throws: EngineFailure.unreadable(.mp3, .damagedAudio)) {
                _ = try await EngineTrackDriver.decode(track, from: 0, count: .max)
            }
        }
    }

    /// A hostile tail: `LYRICSBEGIN` and 4 MB of letters (no `LYRICS200`, no `LYRICSEND`): not a
    /// tag (damage), found at once, never scanned byte by byte.
    @Test(arguments: [false, true])
    func aLyricsMarkWithoutItsEndIsDamageFoundAtOnce(_ withEnd: Bool) async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        var suffix = Data("LYRICSBEGIN".utf8) + AudioStreamTestFiles.letters(4_000_000)
        if withEnd { suffix += Data("LYRICSEND".utf8) }
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "hostile.mp3")
            try (fixture.data + suffix).write(to: url)
            for stream in [false, true] {
                await #expect(throws: EngineFailure.unreadable(.mp3, .damagedAudio)) {
                    if stream {
                        _ = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3)
                    } else {
                        _ = try await AudioStreamTestFiles.decode(url, kind: .mp3)
                    }
                }
            }
        }
    }

    /// A file cut inside its last frame's header (3 bytes of a header left): the end, not damage.
    @Test func aFileEndingInsideAHeaderEndsThere() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "cut.mp3")
            try (fixture.data + Data([0xFF, 0xFB, 0x90])).write(to: url)
            let decoded = try await AudioStreamTestFiles.decode(url, kind: .mp3)
            #expect(decoded.track.totalSamples == fixture.listing.totalSamples)
            let stream = try await AudioStreamTestFiles.decodeAsStream(url, kind: .mp3)
            #expect(stream.track.totalSamples == fixture.listing.totalSamples)
            #expect(stream.values == decoded.values)
        }
    }

    /// A long download's open counts only its first 32 MiB of frames (an audiobook isn't read
    /// before its first sound); a seek near its end counts the rest over local bytes and learns the
    /// exact total there. The file (about 33 MiB, frames of the no-tag tone again and again) is
    /// made in the test.
    @Test func aLongDownloadsOpenCountsOnlyItsFirst32MiBOfFrames() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "long.mp3")
            let copies = Int(EngineAudioStreamReader.openCount) / fixture.data.count + 20
            var long = Data(capacity: copies * fixture.data.count)
            for _ in 0..<copies { long.append(fixture.data) }
            try long.write(to: url)
            long = Data()
            let source = CountingByteSource(try LocalFileSource(url: url))
            let started = ContinuousClock.now
            let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: .mp3, readAhead: 0)
            let seconds = (ContinuousClock.now - started).timeInterval
            let read = await source.bytesRead
            #expect(read <= EngineAudioStreamReader.openCount + 2 * EngineTrack.chunkLimit, "\(read) bytes read at the open in \(seconds) s")
            #expect(layout.totalSamples == 0)
            #expect(!layout.frames.isEnded)
            #expect(layout.frames.endIndex > 600 * fixture.listing.frames)
            await source.close()
            let total = Int64(copies * fixture.listing.frames * 1_152)
            let tail = try await AudioStreamTestFiles.decode(url, kind: .mp3, from: total - 1_000, count: 5_000)
            #expect(tail.first == total - 1_000)
            #expect(tail.values.count == 2_000)
            #expect(tail.track.totalSamples == total)
        }
    }

    /// The open logs Apple's packet table when it differs from the tag (decision C's cross-check).
    @Test func theOpenNotesApplesCountWhenItDiffersFromTheTag() async throws {
        let cbr = try AudioStreamFixture.load(AudioStreamFixture.cbr)
        let vbr = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        try await TemporaryFolder.with { folder in
            let cbrLayout = try await AudioStreamTestFiles.decode(try Self.written(cbr, in: folder), kind: .mp3, count: 1).layout
            #expect(cbrLayout.note == "mp3 total 366000 priming 576 from the file's tag; Apple's packet table 367152 priming 576")
            let vbrLayout = try await AudioStreamTestFiles.decode(try Self.written(vbr, in: folder), kind: .mp3, count: 1).layout
            #expect(vbrLayout.note == nil)
        }
    }

    @Test func theReaderKindsByContainerAndExtension() {
        #expect(EngineReaderKind.forContainer("mp3") == .mp3)
        #expect(EngineReaderKind.forContainer("MP3") == .mp3)
        #expect(EngineReaderKind.forContainer("aac") == .adts)
        #expect(EngineReaderKind.forContainer("ogg") == nil)
        #expect(EngineReaderKind.forLocalFile(URL(filePath: "/a/b.mp3")) == .mp3)
        #expect(EngineReaderKind.forLocalFile(URL(filePath: "/a/b.aac")) == .adts)
        #expect(EngineReaderKind.forLocalFile(URL(filePath: "/a/b.ogg")) == nil)
    }

    // MARK: - Helpers

    /// Every frame's offset, by the headers (the same rule as the script's).
    static func frameOffsets(_ fixture: AudioStreamFixture) throws -> [Int] {
        var offsets: [Int] = []
        var at = fixture.listing.audioStart
        try fixture.data.withUnsafeBytes { raw in
            while at < raw.count {
                let format: EngineFrameHeader.Format = fixture.kind == .mp3 ? .mp3 : .adts
                let fields = try #require(EngineFrameHeader.parse(format, raw, at: at))
                offsets.append(at)
                at += fields.length
            }
        }
        return offsets
    }
}
