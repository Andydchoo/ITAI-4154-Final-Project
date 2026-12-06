import AudioToolbox
import Foundation
@testable import JellyfinMusicCore
import Testing

/// `FLACDecoder` against the generated files: every decoded sample is compared with what the
/// generator's whole-number signals say it has to be. Decoding only; nothing is played.
@Suite("FLAC decoder")
struct FLACDecoderTests {
    /// The reference encoder's files and the script's files of odd block sizes, but not the one
    /// with frames over 32768 samples, which are refused (see `refusesFramesOverTheConvertersLimit`).
    static let everyName = FLACFixture.allNames + FLACFixture.smallBlockNames.filter { $0 != FLACFixture.largeBlocksName }

    /// A file, its stream info and a decoder of its own for one test.
    private struct Subject {
        let fixture: FLACFixture
        let info: FLACStreamInfo
        let decoder: FLACDecoder
        /// Bytes of one channel's sample in the output.
        let bytesPerValue: Int

        init(_ name: String) throws {
            let fixture = try FLACFixture.load(name)
            let info = try #require(FLACStreamInfo(block: fixture.streamInfoBlock))
            self.fixture = fixture
            self.info = info
            decoder = try FLACDecoder(info: info)
            bytesPerValue = fixture.bitsPerSample > 16 ? 4 : 2
        }

        /// What the decoder has to give for `frame`: the file's own numbers, moved to the high
        /// bits of the output's (a 24 bit sample in 32 bits is `sample << 8`).
        func expected(_ frame: FLACFixture.Frame) -> [Int32] {
            let shift = Int32(bytesPerValue * 8 - fixture.bitsPerSample)
            return fixture.interleaved(frame.firstSample..<frame.firstSample + Int64(frame.blockSize)).map { $0 << shift }
        }

        /// Decodes frame `index` and says where it differs from the generator's signal; nil
        /// when every sample is right.
        func difference(decoding index: Int) throws -> String? {
            let frame = fixture.frames[index]
            let pcm = try decoder.decode(fixture.bytes(of: frame), blockSize: frame.blockSize)
            return FLACDecoderTests.difference(FLACDecoderTests.values(pcm, bytesPerValue: bytesPerValue), expected(frame))
        }
    }

    /// The decoded bytes as numbers, one per channel's sample, as the decoder left them.
    private static func values(_ pcm: Data, bytesPerValue: Int) -> [Int32] {
        pcm.withUnsafeBytes { raw in
            (0..<raw.count / bytesPerValue).map { index -> Int32 in
                if bytesPerValue == 2 {
                    return Int32(raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
                }
                return raw.loadUnaligned(fromByteOffset: index * 4, as: Int32.self)
            }
        }
    }

    /// Where the two first differ, in words (short, so a failure doesn't print thousands of
    /// numbers); nil when they are the same.
    private static func difference(_ decoded: [Int32], _ expected: [Int32]) -> String? {
        guard decoded.count == expected.count else { return "\(decoded.count) values, expected \(expected.count)" }
        guard let index = decoded.indices.first(where: { decoded[$0] != expected[$0] }) else { return nil }
        return "value \(index) is \(decoded[index]), expected \(expected[index])"
    }

    @Test(arguments: Self.everyName)
    func decodesEverySampleOfTheGeneratedFiles(name: String) throws {
        let subject = try Subject(name)
        let fixture = subject.fixture
        #expect(subject.decoder.bytesPerFrame == subject.bytesPerValue * fixture.channels)
        #expect(subject.decoder.bitsPerChannel == subject.bytesPerValue * 8)
        let format = subject.decoder.outputFormat
        #expect(format.mFormatID == kAudioFormatLinearPCM)
        #expect(format.mFormatFlags == kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked)
        #expect(format.mSampleRate == Double(fixture.sampleRate))
        #expect(format.mChannelsPerFrame == UInt32(fixture.channels))
        #expect(format.mBytesPerFrame == UInt32(subject.bytesPerValue * fixture.channels))

        var samples: Int64 = 0
        for index in fixture.frames.indices {
            let difference = try subject.difference(decoding: index)
            try #require(difference == nil, "frame \(index) of \(fixture.frames.count)")
            samples += Int64(fixture.frames[index].blockSize)
        }
        #expect(samples == fixture.totalSamples)
    }

    /// The reader hands over frames as slices of a bigger buffer, which don't start at index 0.
    @Test(arguments: Self.everyName)
    func decodesFramesThatAreSlicesOfTheFile(name: String) throws {
        let subject = try Subject(name)
        let fixture = subject.fixture
        let data = Data(repeating: 0xFF, count: 7) + fixture.data
        for index in [0, 1, fixture.frames.count - 1] {
            let frame = fixture.frames[index]
            let start = 7 + Int(frame.offset)
            let slice = data[start..<start + frame.length]
            #expect(slice.startIndex == start)
            subject.decoder.reset()
            let pcm = try subject.decoder.decode(slice, blockSize: frame.blockSize)
            let difference = Self.difference(Self.values(pcm, bytesPerValue: subject.bytesPerValue), subject.expected(frame))
            #expect(difference == nil, "frame \(index)")
        }
    }

    /// A seek: after `reset()` the next frame given is not the one that followed.
    @Test(arguments: Self.everyName)
    func decodesFromTheMiddleAfterAReset(name: String) throws {
        let subject = try Subject(name)
        let fixture = subject.fixture
        let count = fixture.frames.count
        let middle = count / 2
        try #require(count >= 4)
        // This one decodes into memory of the test's own, as a buffer filled in place would be.
        var storage = [UInt8](repeating: 0xAA, count: subject.info.maxBlockSize * subject.decoder.bytesPerFrame)
        // The start, forward into the middle, then back to the second frame (three frames each,
        // fewer at the end of a short file).
        for start in [0, middle, 1] {
            subject.decoder.reset()
            for index in start..<min(start + 3, count) {
                let frame = fixture.frames[index]
                let written = try storage.withUnsafeMutableBytes {
                    try subject.decoder.decode(fixture.bytes(of: frame), blockSize: frame.blockSize, into: $0)
                }
                #expect(written == frame.blockSize * subject.decoder.bytesPerFrame)
                let decoded = Self.values(Data(storage[..<written]), bytesPerValue: subject.bytesPerValue)
                let difference = Self.difference(decoded, subject.expected(frame))
                try #require(difference == nil, "frame \(index) after a reset before frame \(start)")
            }
        }
    }

    @Test(arguments: Self.everyName)
    func decodesTheLastShorterFrameOnItsOwn(name: String) throws {
        let subject = try Subject(name)
        let last = subject.fixture.frames.count - 1
        #expect(subject.fixture.frames[last].blockSize < subject.info.maxBlockSize)
        #expect(try subject.difference(decoding: last) == nil)
        // And a whole frame after it, as when a song is played again from its start.
        subject.decoder.reset()
        #expect(try subject.difference(decoding: 0) == nil)
    }

    @Test func aFrameThatHoldsAnotherNumberOfSamplesThanSaidIsAnError() throws {
        let subject = try Subject(FLACFixture.lpcName)
        let fixture = subject.fixture
        let first = fixture.frames[0]
        // It holds one more than said: without the check, that sample would stay in the
        // converter and shift everything after it.
        #expect(throws: FLACDecoderError.wrongLength(expected: first.blockSize - 1, decoded: first.blockSize)) {
            try subject.decoder.decode(fixture.bytes(of: first), blockSize: first.blockSize - 1)
        }
        #expect(try subject.difference(decoding: 1) == nil)
        // It holds fewer than said.
        let last = try #require(fixture.frames.last)
        try #require(last.blockSize < subject.info.maxBlockSize)
        #expect(throws: FLACDecoderError.wrongLength(expected: subject.info.maxBlockSize, decoded: last.blockSize)) {
            try subject.decoder.decode(fixture.bytes(of: last), blockSize: subject.info.maxBlockSize)
        }
        #expect(try subject.difference(decoding: 2) == nil)
    }

    /// Damage must be an error and never a crash, and must not spoil what comes after it.
    /// Whether Apple's decoder notices every kind is not known before this runs: where one
    /// decodes without an error, the failure says what came out instead.
    @Test(arguments: FLACFixture.allNames)
    func damagedFramesAreErrorsAndTheNextGoodFrameDecodes(name: String) throws {
        let subject = try Subject(name)
        let fixture = subject.fixture
        let frame = fixture.frames[3]
        let good = fixture.bytes(of: frame)

        // One flipped byte: a frame's CRC-16 can't miss that.
        var oneByteFlipped = good
        oneByteFlipped[good.count / 2] ^= 0xFF
        var noSyncCode = good
        noSyncCode[0] = 0
        noSyncCode[1] = 0
        // Pseudo-random bytes with the high bit clear: no sync code (0xFF 0xF8) can be in them.
        var state: UInt32 = 12345
        var noise = Data(capacity: good.count)
        for _ in 0..<good.count {
            state = state &* 1_664_525 &+ 1_013_904_223
            noise.append(UInt8(truncatingIfNeeded: state >> 24) & 0x7F)
        }
        let damaged: [(String, Data)] = [
            ("one flipped byte", oneByteFlipped),
            ("no sync code", noSyncCode),
            ("the first half only", good.prefix(good.count / 2)),
            ("noise", noise),
        ]

        for (label, bytes) in damaged {
            do {
                let pcm = try subject.decoder.decode(bytes, blockSize: frame.blockSize)
                let decoded = Self.values(pcm, bytesPerValue: subject.bytesPerValue)
                let kind = if decoded == subject.expected(frame) {
                    "the undamaged audio"
                } else if decoded.allSatisfy({ $0 == 0 }) {
                    "silence"
                } else {
                    "other audio"
                }
                Issue.record("\(label): decoded without an error and gave \(kind)")
            } catch is FLACDecoderError {
                // What it should be.
            } catch {
                Issue.record("\(label): an error of another kind: \(error)")
            }
            subject.decoder.reset()
            let difference = try subject.difference(decoding: 4)
            #expect(difference == nil, "the good frame after \(label)")
        }
    }

    @Test func refusesWhatCannotBeAFrameOfTheStream() throws {
        let subject = try Subject(FLACFixture.cdName)
        let decoder = subject.decoder
        let frame = subject.fixture.frames[0]
        let bytes = subject.fixture.bytes(of: frame)
        #expect(throws: FLACDecoderError.unusableFrame) { try decoder.decode(Data(), blockSize: frame.blockSize) }
        #expect(throws: FLACDecoderError.unusableFrame) { try decoder.decode(bytes, blockSize: 0) }
        #expect(throws: FLACDecoderError.unusableFrame) { try decoder.decode(bytes, blockSize: -1) }
        #expect(throws: FLACDecoderError.unusableFrame) { try decoder.decode(bytes, blockSize: subject.info.maxBlockSize + 1) }
        #expect(throws: FLACDecoderError.unusableFrame) { try decoder.decode(bytes, blockSize: .max) }
        // Longer than a frame of this stream can be.
        #expect(throws: FLACDecoderError.unusableFrame) { try decoder.decode(Data(count: 1_000_000), blockSize: frame.blockSize) }
        // Memory one byte too small: nothing is written to it.
        var storage = [UInt8](repeating: 0xAA, count: frame.blockSize * decoder.bytesPerFrame - 1)
        var refusal: FLACDecoderError?
        do {
            _ = try storage.withUnsafeMutableBytes { try decoder.decode(bytes, blockSize: frame.blockSize, into: $0) }
        } catch {
            refusal = error as? FLACDecoderError
        }
        #expect(refusal == .unusableFrame)
        #expect(storage.allSatisfy { $0 == 0xAA })
        // None of it reached the converter, so the stream goes on from its first frame.
        #expect(try subject.difference(decoding: 0) == nil)
        #expect(try subject.difference(decoding: 1) == nil)
    }

    /// Stream infos that pass `FLACStreamInfo` but that no encoder writes. Whether the system
    /// refuses them isn't known; what is checked is that the answer is a decoder or an error
    /// that names the refused call.
    @Test func anOddStreamInfoGivesADecoderOrAnErrorThatNamesTheCall() throws {
        let fixture = try FLACFixture.load(FLACFixture.cdName)
        let odd: [(rate: Int, channels: Int, bits: Int)] = [
            (1, 2, 16), (1_048_575, 8, 32), (44_100, 2, 4), (44_100, 7, 13), (655_350, 1, 20),
        ]
        for (rate, channels, bits) in odd {
            // Bytes 10 to 13 hold 20 bits of rate, 3 of channels - 1, 5 of bits - 1 (then the length).
            var block = [UInt8](fixture.streamInfoBlock)
            block[10] = UInt8(rate >> 12)
            block[11] = UInt8((rate >> 4) & 0xFF)
            block[12] = UInt8((rate & 0x0F) << 4 | (channels - 1) << 1 | (bits - 1) >> 4)
            block[13] = UInt8(((bits - 1) & 0x0F) << 4) | (block[13] & 0x0F)
            let info = try #require(FLACStreamInfo(block: Data(block)))
            #expect(info.sampleRate == rate && info.channels == channels && info.bitsPerSample == bits)
            do {
                let decoder = try FLACDecoder(info: info)
                #expect(decoder.bytesPerFrame == (bits > 16 ? 4 : 2) * channels)
                #expect(decoder.outputFormat.mSampleRate == Double(rate))
            } catch let error as FLACDecoderError {
                #expect(error.status != nil, "\(rate) Hz, \(channels) channels, \(bits) bit: \(error)")
            }
        }
    }

    // MARK: - Block sizes Apple's converter doesn't take as they are

    @Test func theConverterIsToldBlockSizesFrom192To32768() {
        #expect(FLACDecoder.converterBlockSizes == 192...32768)
        #expect(FLACDecoder.clampedForConverter(minimum: 4096, maximum: 4096) == 4096...4096)
        #expect(FLACDecoder.clampedForConverter(minimum: 192, maximum: 32768) == 192...32768)
        #expect(FLACDecoder.clampedForConverter(minimum: 16, maximum: 1019) == 192...1019)
        #expect(FLACDecoder.clampedForConverter(minimum: 100, maximum: 192) == 192...192)
        #expect(FLACDecoder.clampedForConverter(minimum: 128, maximum: 128) == 192...192)
        #expect(FLACDecoder.clampedForConverter(minimum: 16, maximum: 16) == 192...192)
        #expect(FLACDecoder.clampedForConverter(minimum: 16, maximum: 65535) == 192...32768)
        #expect(FLACDecoder.clampedForConverter(minimum: 40000, maximum: 65535) == 32768...32768)
    }

    /// The large-blocks file's frames, 65535, 40000, 4096 and 100 samples: the first two are
    /// refused before the converter sees them (iOS 18.5 decodes them to nothing), the others
    /// decode bit for bit, also straight after a refusal, with no reset.
    @Test func refusesFramesOverTheConvertersLimit() throws {
        let subject = try Subject(FLACFixture.largeBlocksName)
        let frames = subject.fixture.frames
        try #require(frames.map(\.blockSize) == [65535, 40000, 4096, 100])
        #expect(subject.decoder.converterBlocks.upperBound == 32768)
        for index in [0, 1] {
            let frame = frames[index]
            #expect(throws: FLACDecoderError.frameTooLarge(samples: frame.blockSize, limit: 32768)) {
                try subject.decoder.decode(subject.fixture.bytes(of: frame), blockSize: frame.blockSize)
            }
        }
        #expect(try subject.difference(decoding: 2) == nil)
        #expect(try subject.difference(decoding: 3) == nil)

        // Into memory of the caller's: a refusal writes nothing, and the next frame decodes.
        let bytesPerFrame = subject.decoder.bytesPerFrame
        var storage = [UInt8](repeating: 0xAA, count: subject.info.maxBlockSize * bytesPerFrame)
        let large = frames[1]
        var refusal: FLACDecoderError?
        do {
            try storage.withUnsafeMutableBytes {
                _ = try subject.decoder.decode(subject.fixture.bytes(of: large), blockSize: large.blockSize, into: $0)
            }
        } catch {
            refusal = error as? FLACDecoderError
        }
        #expect(refusal == .frameTooLarge(samples: 40000, limit: 32768))
        #expect(storage.allSatisfy { $0 == 0xAA })
        // Memory too small for the frame as well: the refusal is still the one that says why.
        var short = [UInt8](repeating: 0xAA, count: 4096 * bytesPerFrame)
        var shortRefusal: FLACDecoderError?
        do {
            try short.withUnsafeMutableBytes {
                _ = try subject.decoder.decode(subject.fixture.bytes(of: large), blockSize: large.blockSize, into: $0)
            }
        } catch {
            shortRefusal = error as? FLACDecoderError
        }
        #expect(shortRefusal == .frameTooLarge(samples: 40000, limit: 32768))
        #expect(short.allSatisfy { $0 == 0xAA })
        let small = frames[3]
        let written = try storage.withUnsafeMutableBytes {
            try subject.decoder.decode(subject.fixture.bytes(of: small), blockSize: small.blockSize, into: $0)
        }
        #expect(written == small.blockSize * bytesPerFrame)
        let decoded = Self.values(Data(storage[..<written]), bytesPerValue: subject.bytesPerValue)
        #expect(Self.difference(decoded, subject.expected(small)) == nil)
    }

    /// The stream info the reader uses stays the stream's own; only the converter is told
    /// other sizes. (Every sample of these files is compared by the tests above; the
    /// large-blocks file's that decode by `refusesFramesOverTheConvertersLimit`.)
    @Test(arguments: [
        (FLACFixture.tinyBlocksName, 16...1019, 192...1019),
        (FLACFixture.min100Name, 100...192, 192...192),
        (FLACFixture.block128Name, 128...128, 192...192),
        (FLACFixture.placeholderName, 16...65535, 192...32768),
        (FLACFixture.largeBlocksName, 4096...65535, 4096...32768),
        (FLACFixture.cdName, 4096...4096, 4096...4096),
    ])
    func theStreamKeepsItsOwnBlockSizes(name: String, own: ClosedRange<Int>, told: ClosedRange<Int>) throws {
        let subject = try Subject(name)
        #expect(subject.info.minBlockSize...subject.info.maxBlockSize == own)
        #expect(subject.decoder.info == subject.info)
        #expect(subject.decoder.converterBlocks == told)
    }

    /// What Apple's converter does with these streams told their own block sizes, as a report
    /// (one printed `CONVERTER:` line each), never a failure: a later system
    /// that takes them must not fail this suite. On macOS 27 a smallest block under 192 fails the
    /// cookie with '!dat', a largest block under 192 or over 32768 fails creating the converter
    /// with 'fmt?'. What this test does check is the decoder's own way: with the sizes adjusted,
    /// each of them gives a decoder (every sample is compared by the tests above).
    @Test func toldTheirOwnBlockSizesWhatTheConverterAnswersIsReported() throws {
        var lines: [String] = []
        for name in FLACFixture.smallBlockNames {
            let fixture = try FLACFixture.load(name)
            let info = try #require(FLACStreamInfo(block: fixture.streamInfoBlock))
            var line = "CONVERTER: \(name), told its own blocks \(info.minBlockSize) to \(info.maxBlockSize): "
            do {
                _ = try FLACDecoder(info: info, adjustsBlockSizes: false)
                line += "made, the cookie taken (not decoded): the adjustment may not be needed here"
            } catch {
                line += "refused: \(error)"
            }
            lines.append(line)
            print(line)
            do {
                _ = try FLACDecoder(info: info)
            } catch {
                Issue.record("\(name), the sizes adjusted: \(error)")
            }
        }
        #expect(lines.count == FLACFixture.smallBlockNames.count)
    }

    @Test func anErrorNamesTheCallAndTheStatus() {
        // 'fmt?' is 0x666D743F; '!dat' (kAudioCodecBadDataError) is 0x21646174.
        #expect(FLACDecoderError.text(for: kAudioConverterErr_FormatNotSupported) == "1718449215 ('fmt?')")
        #expect(FLACDecoderError.text(for: 0x2164_6174) == "560226676 ('!dat')")
        #expect(FLACDecoderError.text(for: -50) == "-50")
        #expect(FLACDecoderError.text(for: 0) == "0")
        #expect(FLACDecoderError.converterNotCreated(kAudioConverterErr_FormatNotSupported).description
            == "creating the converter failed: 1718449215 ('fmt?')")
        #expect(FLACDecoderError.magicCookieRefused(-50).description == "setting the magic cookie failed: -50")
        #expect(FLACDecoderError.decodeFailed(-50).status == -50)
        #expect(FLACDecoderError.wrongLength(expected: 4096, decoded: 0).status == nil)
        #expect(FLACDecoderError.unusableFrame.status == nil)
        #expect(FLACDecoderError.frameTooLarge(samples: 65535, limit: 32768).status == nil)
        #expect(FLACDecoderError.frameTooLarge(samples: 65535, limit: 32768).description
            == "a frame of 65535 samples is more than the 32768 that Apple's converter decodes")
    }
}
