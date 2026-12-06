import AudioToolbox
import AVFoundation
import Foundation
@testable import JellyfinMusicCore
import Testing

/// The codec reader (Phase 36, increment 3; the user's decision 2, "Apple's decoder first"): WAV,
/// AIFC and CAF files whose packets hold µ-law, A-law, IMA4, DVI/IMA ADPCM, Microsoft ADPCM or
/// GSM 6.10, decoded by Apple's converter behind the PCM walk. Every sample is compared, channel
/// by channel, with Apple's own reading of the same file (`AVAudioFile`); the totals with Apple's,
/// but for a WAV `fact` that cuts the last block's padding (Apple plays it). Starts, seeks and the
/// end exact; hostile headers fail at the open as steps, never a trap; damage mid-song a failure step.
@Suite("Apple's decoder for WAV, AIFC and CAF codecs")
struct PCMCodecTrackReaderTests {
    /// A file `AVAudioFile` writes, and what the reader must make of it.
    struct Written: CustomTestStringConvertible, Sendable {
        let name: String
        let format: AudioFormatID
        let channels: Int
        let rate: Double
        let codec: EngineCodec
        var testDescription: String { name }
        /// The reader kind of its container (a WAV or AIFC download is `.pcm`, a CAF `.caf`).
        var kind: EngineReaderKind { name.hasSuffix(".caf") ? .caf : .pcm }
        /// IMA4's samples after a seek are Apple's seek's, not the continuous decode's.
        var dependsOnPackets: Bool { codec == .appleIMA4 }
    }

    static let written: [Written] = [
        Written(name: "ulaw-stereo.wav", format: kAudioFormatULaw, channels: 2, rate: 44_100, codec: .uLaw),
        Written(name: "ulaw-mono.aifc", format: kAudioFormatULaw, channels: 1, rate: 22_050, codec: .uLaw),
        Written(name: "ulaw-stereo.caf", format: kAudioFormatULaw, channels: 2, rate: 48_000, codec: .uLaw),
        Written(name: "alaw-mono.wav", format: kAudioFormatALaw, channels: 1, rate: 8_000, codec: .aLaw),
        Written(name: "alaw-stereo.aifc", format: kAudioFormatALaw, channels: 2, rate: 44_100, codec: .aLaw),
        Written(name: "alaw-mono.caf", format: kAudioFormatALaw, channels: 1, rate: 16_000, codec: .aLaw),
        Written(name: "ima4-stereo.aifc", format: kAudioFormatAppleIMA4, channels: 2, rate: 44_100, codec: .appleIMA4),
        Written(name: "ima4-mono.aifc", format: kAudioFormatAppleIMA4, channels: 1, rate: 32_000, codec: .appleIMA4),
        Written(name: "ima4-stereo.caf", format: kAudioFormatAppleIMA4, channels: 2, rate: 44_100, codec: .appleIMA4),
        Written(name: "ima4-mono.caf", format: kAudioFormatAppleIMA4, channels: 1, rate: 22_050, codec: .appleIMA4),
        // Six channels (5.1, L R C LFE Ls Rs): µ-law and A-law only (Apple's ADPCM coders take 1 or 2).
        Written(name: "ulaw-six.wav", format: kAudioFormatULaw, channels: 6, rate: 48_000, codec: .uLaw),
        Written(name: "ulaw-six.aifc", format: kAudioFormatULaw, channels: 6, rate: 48_000, codec: .uLaw),
        Written(name: "alaw-six.caf", format: kAudioFormatALaw, channels: 6, rate: 48_000, codec: .aLaw),
    ]

    /// Not a whole number of IMA4 packets (64): the last one's padding.
    static let frames = 30_001

    // MARK: - Apple's files

    /// The whole file from its start: Apple's samples and total, the codec's word, and for six
    /// channels the layout Apple reads (the WAV mask, AIFC's `CHAN`, CAF's `chan`).
    @Test(arguments: written)
    func aFileAppleWritesDecodesAsAppleReadsIt(_ file: Written) async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: file.name)
            try CodecTestFiles.writeApple(url, format: file.format, frames: Self.frames, channels: file.channels, rate: file.rate)
            let apple = try PCMTestFiles.appleRead(url, bits: 16)
            let decoded = try await AudioFileTestFiles.decode(url, kind: file.kind)
            #expect(decoded.track.reader.codec == file.codec)
            #expect(decoded.track.totalSamples == apple.frames, "Apple's total")
            #expect(decoded.track.trackFormat.channels == file.channels)
            #expect(decoded.track.bitsPerChannel == 16)
            #expect(decoded.first == 0)
            #expect(decoded.values.count == Int(apple.frames) * file.channels, "exactly the total, the end exact")
            #expect(EngineValues.difference(decoded.values, apple.values) == nil)
            #expect(decoded.header.openNote?.hasPrefix("codec \(file.codec.rawValue), ") == true, "\(decoded.header.openNote ?? "none")")
            if file.channels > 2 {
                #expect(EngineChannelLayoutTests.equivalent(decoded.track.channelLayout, try EngineChannelLayoutTests.appleLayout(url)),
                        "\(decoded.track.channelLayout)")
                #expect(EngineChannelLayoutTests.carried(decoded.track) == decoded.track.channelLayout, "the renderer gets it")
            }
            // IMA4's total: AIFC counts packets (Apple's 64 × 469), CAF has the valid frames.
            if file.codec == .appleIMA4 {
                #expect(decoded.track.totalSamples == (file.kind == .caf ? Int64(Self.frames) : Int64(469 * 64)))
            }
        }
    }

    /// A start in the middle (not on a packet's edge) and one 10 samples before the end: the first
    /// PCM at the asked sample, then Apple's samples (for IMA4 Apple's own seek's, which differ from
    /// the continuous decode by up to 127 LSB as a reset decoder's do), and the end exact; a start
    /// at the total is the end at once.
    @Test(arguments: written)
    func aStartMidSongAndNearTheEndIsExact(_ file: Written) async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: file.name)
            try CodecTestFiles.writeApple(url, format: file.format, frames: Self.frames, channels: file.channels, rate: file.rate)
            let apple = try PCMTestFiles.appleRead(url, bits: 16)
            let total = apple.frames
            for target in [total / 2 + 5, total - 10] {
                let count = Int(min(3_000, total - target))
                let seek = try await AudioFileTestFiles.decode(url, kind: file.kind, from: target, count: Int64(count))
                #expect(seek.first == target, "\(target)")
                #expect(seek.values.count == count * file.channels, "\(target)")
                let expected = file.dependsOnPackets
                    ? try CodecTestFiles.appleRead(url, from: target, count: count)
                    : AudioStreamTestFiles.slice(apple.values, target..<target + Int64(count), channels: file.channels)
                #expect(EngineValues.difference(seek.values, expected) == nil, "\(target)")
            }
            let atEnd = try await AudioFileTestFiles.decode(url, kind: file.kind, from: total)
            #expect(atEnd.first == nil && atEnd.values.isEmpty)
        }
    }

    // MARK: - Hand-built ADPCM and GSM

    /// A hand-built codec WAV: its `fmt `, its blocks, and the reference's facts.
    struct Built: CustomTestStringConvertible, Sendable {
        let name: String
        let channels: Int
        let rate: Int
        let blockAlign: Int
        let framesPerBlock: Int
        let codec: EngineCodec
        let blocks: Int
        var testDescription: String { name }

        func format() -> PCMTestFiles.Chunk {
            switch codec {
            case .imaADPCM: CodecTestFiles.imaFormat(channels: channels, rate: rate, blockAlign: blockAlign)
            case .msADPCM: CodecTestFiles.msFormat(channels: channels, rate: rate, blockAlign: blockAlign)
            default: CodecTestFiles.gsmFormat(rate: rate)
            }
        }

        func audio() -> Data {
            switch codec {
            case .imaADPCM: CodecTestFiles.imaBlocks(blocks, channels: channels, blockAlign: blockAlign)
            case .msADPCM: CodecTestFiles.msBlocks(blocks, channels: channels, blockAlign: blockAlign)
            default: CodecTestFiles.gsmBlocks(blocks)
            }
        }

        /// GSM 6.10's samples after a seek depend on the frames before (its pre-roll is 2 packets:
        /// `aGSMStartAfterTwoPacketsOfPreRollIsCloseToTheContinuousDecode`).
        var dependsOnPackets: Bool { codec == .gsm610 }
    }

    static let built: [Built] = [
        Built(name: "ima-mono", channels: 1, rate: 8_000, blockAlign: 1_024, framesPerBlock: 2_041, codec: .imaADPCM, blocks: 30),
        Built(name: "ima-stereo", channels: 2, rate: 44_100, blockAlign: 2_048, framesPerBlock: 2_041, codec: .imaADPCM, blocks: 30),
        Built(name: "ms-mono", channels: 1, rate: 22_050, blockAlign: 512, framesPerBlock: 1_012, codec: .msADPCM, blocks: 40),
        Built(name: "ms-stereo", channels: 2, rate: 44_100, blockAlign: 1_024, framesPerBlock: 1_012, codec: .msADPCM, blocks: 40),
        Built(name: "gsm", channels: 1, rate: 8_000, blockAlign: 65, framesPerBlock: 320, codec: .gsm610, blocks: 60),
    ]

    /// Without `fact`: every block's samples, as Apple reads them. With a `fact` that ends inside
    /// the last block: that many (the encoder's padding cut; Apple's reading ignores `fact` and plays
    /// it), the samples before it Apple's. A start mid-song lands on its sample (DVI and Microsoft
    /// ADPCM with Apple's continuous samples: their blocks stand alone).
    @Test(arguments: built)
    func aHandBuiltADPCMOrGSMWAVDecodesAsAppleReadsIt(_ file: Built) async throws {
        try await TemporaryFolder.with { folder in
            #expect(CodecTestFiles.imaFrames(blockAlign: file.blockAlign, channels: file.channels) == file.framesPerBlock || file.codec != .imaADPCM)
            #expect(CodecTestFiles.msFrames(blockAlign: file.blockAlign, channels: file.channels) == file.framesPerBlock || file.codec != .msADPCM)
            let all = Int64(file.blocks * file.framesPerBlock)
            let plain = folder.appending(path: "\(file.name).wav")
            try PCMTestFiles.wav([file.format(), .init("data", file.audio())]).write(to: plain)
            let apple = try PCMTestFiles.appleRead(plain, bits: 16)
            #expect(apple.frames == all, "Apple's: every block")
            let decoded = try await AudioFileTestFiles.decode(plain, kind: .pcm)
            #expect(decoded.track.reader.codec == file.codec)
            #expect(decoded.track.totalSamples == all)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil)

            let fact = all - Int64(file.framesPerBlock) + 123
            let cut = folder.appending(path: "\(file.name)-fact.wav")
            try PCMTestFiles.wav([file.format(), CodecTestFiles.fact(UInt32(fact)), .init("data", file.audio())]).write(to: cut)
            let withFact = try await AudioFileTestFiles.decode(cut, kind: .pcm)
            #expect(withFact.track.totalSamples == fact)
            #expect(withFact.values.count == Int(fact) * file.channels)
            #expect(EngineValues.difference(withFact.values, Array(apple.values.prefix(Int(fact) * file.channels))) == nil)
            #expect(try PCMTestFiles.appleRead(cut, bits: 16).frames == all, "Apple ignores `fact`")

            let target = fact / 2 + 7
            let seek = try await AudioFileTestFiles.decode(cut, kind: .pcm, from: target, count: 2_000)
            #expect(seek.first == target)
            #expect(seek.values.count == 2_000 * file.channels)
            if !file.dependsOnPackets {
                #expect(EngineValues.difference(seek.values, AudioStreamTestFiles.slice(apple.values, target..<target + 2_000, channels: file.channels)) == nil)
            }
            let last = try await AudioFileTestFiles.decode(cut, kind: .pcm, from: fact - 3)
            #expect(last.first == fact - 3 && last.values.count == 3 * file.channels, "the end exact")
        }
    }

    /// Microsoft ADPCM with its own coefficients (a pair changed): the table reaches Apple's
    /// converter in the cookie, so the samples are Apple's (without it they would be the standard
    /// table's: measured up to 2480 LSB off).
    @Test func microsoftADPCMWithItsOwnCoefficientsDecodesAsAppleReadsIt() async throws {
        var coefficients = CodecTestFiles.standardCoefficients
        coefficients[0] = (300, -50)
        coefficients.append((128, 64))
        let file = PCMTestFiles.wav([
            CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024, coefficients: coefficients),
            .init("data", CodecTestFiles.msBlocks(20, channels: 2, blockAlign: 1_024, coefficients: 8)),
        ])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "custom.wav")
            try file.write(to: url)
            let apple = try PCMTestFiles.appleRead(url, bits: 16)
            let decoded = try await AudioFileTestFiles.decode(url, kind: .pcm)
            #expect(decoded.track.totalSamples == apple.frames)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil)
            let layout = try #require(decoded.header as? PCMLayout)
            let cookie = try #require(layout.format.codec?.cookie)
            // `frma` (12), the `fmt ` atom (8 + 18 + 4 + 4 × 8 pairs), the terminator (8).
            let length: Int = 12 + 8 + 18 + 4 + 32 + 8
            #expect(cookie.count == length)
            #expect(Array(cookie[4..<8]) == Array("frma".utf8))
        }
    }

    /// CAF with the WAV codecs' Apple IDs and IMA4, hand-built: a packet table after the audio (as
    /// `ffmpeg` writes it) or before it, or none. Its valid frames are the total, as Apple reads them.
    @Test func handBuiltCAFsWithAPacketTableBeforeOrAfterTheAudioDecodeAsAppleReadsThem() async throws {
        let ima = CodecTestFiles.imaBlocks(20, channels: 2, blockAlign: 1_024)
        let ms = CodecTestFiles.msBlocks(20, channels: 1, blockAlign: 512)
        let gsm = CodecTestFiles.gsmBlocks(30)
        let ima4 = CodecTestFiles.ima4Packets(300, channels: 2)
        let caf = PCMTestFiles.caf
        let files: [(String, Data, EngineCodec, Int64)] = [
            ("ima after", caf([CodecTestFiles.cafDescription(rate: 44_100, format: kAudioFormatDVIIntelIMA, bytesPerPacket: 1_024, framesPerPacket: 1_017, channels: 2, bits: 4),
                               PCMTestFiles.cafData(ima), CodecTestFiles.cafPacketTable(valid: 20 * 1_017 - 500, remainder: 500)]), .imaADPCM, 20 * 1_017 - 500),
            ("ms before", caf([CodecTestFiles.cafDescription(rate: 22_050, format: PCMCodec.microsoftADPCM, bytesPerPacket: 512, framesPerPacket: 1_012, channels: 1, bits: 4),
                               CodecTestFiles.cafPacketTable(valid: 20 * 1_012 - 11, remainder: 11), PCMTestFiles.cafData(ms)]), .msADPCM, 20 * 1_012 - 11),
            ("gsm none", caf([CodecTestFiles.cafDescription(rate: 8_000, format: kAudioFormatMicrosoftGSM, bytesPerPacket: 65, framesPerPacket: 320, channels: 1),
                              PCMTestFiles.cafData(gsm)]), .gsm610, 30 * 320),
            ("ima4 after", caf([CodecTestFiles.cafDescription(rate: 44_100, format: kAudioFormatAppleIMA4, bytesPerPacket: 68, framesPerPacket: 64, channels: 2),
                                PCMTestFiles.cafData(ima4), CodecTestFiles.cafPacketTable(valid: 300 * 64 - 40, remainder: 40)]), .appleIMA4, 300 * 64 - 40),
        ]
        try await TemporaryFolder.with { folder in
            for (name, data, codec, total) in files {
                let url = folder.appending(path: "\(name.replacingOccurrences(of: " ", with: "-")).caf")
                try data.write(to: url)
                let apple = try PCMTestFiles.appleRead(url, bits: 16)
                #expect(apple.frames == total, "\(name): Apple's")
                let decoded = try await AudioFileTestFiles.decode(url, kind: .caf)
                #expect(decoded.track.reader.codec == codec, "\(name)")
                #expect(decoded.track.totalSamples == total, "\(name)")
                // `AVAudioFile`'s length honours the packet table, but its reads of DVI and
                // Microsoft ADPCM in a CAF give the last packet whole (its remainder too): the
                // first `total` samples are compared.
                let channels = decoded.track.trackFormat.channels
                #expect(apple.values.count >= Int(total) * channels, "\(name)")
                #expect(EngineValues.difference(decoded.values, Array(apple.values.prefix(Int(total) * channels))) == nil, "\(name)")
            }
        }
    }

    /// GSM 6.10's frames depend on the ones before: a start decodes 2 packets of pre-roll first (the
    /// user's answer at increment 3's review, "2 packets"). On seeded random frames (no GSM encoder
    /// on the Mac), the target packet's RMS difference from Apple's continuous decode, averaged
    /// over 38 targets, stays under 1,000 of 32,768; with 1 packet of pre-roll it was about 2,300,
    /// with none about 14,000 (measured), so this fails with either.
    @Test func aGSMStartAfterTwoPacketsOfPreRollIsCloseToTheContinuousDecode() async throws {
        #expect(PCMCodec(word: .gsm610, formatID: kAudioFormatMicrosoftGSM, bytesPerPacket: 65, framesPerPacket: 320, cookie: []).preroll == 2)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "gsm.wav")
            try PCMTestFiles.wav([CodecTestFiles.gsmFormat(), .init("data", CodecTestFiles.gsmBlocks(120))]).write(to: url)
            let apple = try PCMTestFiles.appleRead(url, bits: 16)
            var rms: [Double] = []
            for packet in stride(from: 4, to: 118, by: 3) {
                let target = Int64(packet * 320)
                let seek = try await AudioFileTestFiles.decode(url, kind: .pcm, from: target, count: 320)
                #expect(seek.first == target)
                let expected = AudioStreamTestFiles.slice(apple.values, target..<target + 320, channels: 1)
                #expect(seek.values.count == expected.count)
                let squares = zip(seek.values, expected).reduce(0.0) { sum, pair in
                    let difference = Double(pair.0) - Double(pair.1)
                    return sum + difference * difference
                }
                rms.append((squares / 320).squareRoot())
            }
            let mean = rms.reduce(0, +) / Double(rms.count)
            #expect(rms.count == 38)
            #expect(mean < 1_000, "mean RMS difference \(mean)")
            // Off a packet's edge, the start is still exact.
            let off = try await AudioFileTestFiles.decode(url, kind: .pcm, from: 50 * 320 + 111, count: 100)
            #expect(off.first == Int64(50 * 320 + 111) && off.values.count == 100)
        }
    }

    /// A CAF `pakt` with a priming of a few hundred frames: the total is the valid frames, the
    /// first sample out is the first after the priming (a start at 0 drops exactly the priming),
    /// and a start mid-song lands on its sample. IMA4 (the table before the audio): Apple's
    /// `AVAudioFile` honours the priming, so its read is the reference. DVI ADPCM (the table after
    /// the audio): `AVAudioFile`'s length honours it but its reads don't drop it (measured), so the
    /// reference is Apple's read of the same packets without a table, from the priming on.
    @Test func aCAFPacketTablesPrimingIsDroppedExactly() async throws {
        let ima4 = CodecTestFiles.ima4Packets(300, channels: 2)
        let ima4Description = CodecTestFiles.cafDescription(rate: 44_100, format: kAudioFormatAppleIMA4, bytesPerPacket: 68, framesPerPacket: 64, channels: 2)
        let dvi = CodecTestFiles.imaBlocks(20, channels: 2, blockAlign: 1_024)
        let dviDescription = CodecTestFiles.cafDescription(rate: 44_100, format: kAudioFormatDVIIntelIMA, bytesPerPacket: 1_024, framesPerPacket: 1_017,
                                                           channels: 2, bits: 4)
        let caf = PCMTestFiles.caf
        try await TemporaryFolder.with { folder in
            func write(_ data: Data, _ name: String) throws -> URL {
                let url = folder.appending(path: name)
                try data.write(to: url)
                return url
            }
            // IMA4, 300 frames of priming, the table before the audio.
            let ima4Total = Int64(300 * 64 - 300 - 40)
            let primed = try write(caf([ima4Description, CodecTestFiles.cafPacketTable(valid: ima4Total, priming: 300, remainder: 40),
                                        PCMTestFiles.cafData(ima4)]), "ima4-primed.caf")
            let plain = try write(caf([ima4Description, PCMTestFiles.cafData(ima4)]), "ima4-plain.caf")
            let apple = try PCMTestFiles.appleRead(primed, bits: 16)
            let continuous = try PCMTestFiles.appleRead(plain, bits: 16)
            #expect(apple.frames == ima4Total, "Apple's length: the valid frames")
            #expect(Array(apple.values.prefix(2_000)) == Array(continuous.values[600..<2_600]), "Apple's read drops the priming")
            let decoded = try await AudioFileTestFiles.decode(primed, kind: .caf)
            #expect(decoded.track.totalSamples == ima4Total)
            #expect(decoded.first == 0)
            #expect((decoded.header as? PCMLayout)?.priming == 300)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil)

            // DVI ADPCM, 500 frames of priming, the table after the audio.
            let dviTotal = Int64(20 * 1_017 - 500 - 17)
            let dviPrimed = try write(caf([dviDescription, PCMTestFiles.cafData(dvi), CodecTestFiles.cafPacketTable(valid: dviTotal, priming: 500, remainder: 17)]),
                                      "dvi-primed.caf")
            let dviPlain = try write(caf([dviDescription, PCMTestFiles.cafData(dvi)]), "dvi-plain.caf")
            #expect(try PCMTestFiles.appleRead(dviPrimed, bits: 16).frames == dviTotal, "Apple's length honours the table")
            let reference = Array(try PCMTestFiles.appleRead(dviPlain, bits: 16).values[1_000..<1_000 + Int(dviTotal) * 2])
            let dviDecoded = try await AudioFileTestFiles.decode(dviPrimed, kind: .caf)
            #expect(dviDecoded.track.totalSamples == dviTotal)
            #expect(dviDecoded.first == 0)
            #expect((dviDecoded.header as? PCMLayout)?.priming == 500)
            #expect(EngineValues.difference(dviDecoded.values, reference) == nil)
            let target = dviTotal / 2 + 3
            let seek = try await AudioFileTestFiles.decode(dviPrimed, kind: .caf, from: target, count: 1_000)
            #expect(seek.first == target)
            #expect(EngineValues.difference(seek.values, AudioStreamTestFiles.slice(reference, target..<target + 1_000)) == nil)
        }
    }

    /// A linear PCM CAF's `kuki` is skipped whatever its size (the codec walk's 1,100-byte limit is
    /// a codec CAF's only), and so is its `pakt`.
    @Test func aPCMCAFsLargeCookieIsSkipped() async throws {
        let audio = PCMTestFiles.integers(frames: 100, channels: 2, bits: 16, bytes: 2, bigEndian: false)
        let file = PCMTestFiles.caf([
            PCMTestFiles.desc(rate: 44_100, littleEndian: true, channels: 2, bits: 16, bytes: 2), .init("kuki", Data(count: 5_000)),
            CodecTestFiles.cafPacketTable(valid: 7, priming: 50, remainder: 0), PCMTestFiles.cafData(audio.data),
        ])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "pcm-kuki.caf")
            try file.write(to: url)
            let decoded = try await AudioFileTestFiles.decode(url, kind: .caf)
            #expect(decoded.track.reader.codec == .pcm)
            #expect(decoded.track.totalSamples == 100)
            #expect(EngineValues.difference(decoded.values, audio.expected) == nil)
        }
    }

    /// Fed 1, 2 or 3 bytes at a time, a codec WAV's and CAF's walk gives the layout of one read.
    @Test func aCodecHeaderFedInPiecesGivesTheSameLayout() {
        let files = [
            PCMTestFiles.wav([.init("LIST", Data(count: 5)), CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024), CodecTestFiles.fact(5_000),
                              .init("data", CodecTestFiles.msBlocks(5, channels: 2, blockAlign: 1_024))]),
            PCMTestFiles.caf([CodecTestFiles.cafDescription(rate: 44_100, format: kAudioFormatAppleIMA4, bytesPerPacket: 34, framesPerPacket: 64, channels: 1),
                              .init("kuki", Data(count: 3)), CodecTestFiles.cafPacketTable(valid: 100, remainder: 28), PCMTestFiles.cafData(Data(count: 34 * 2))]),
        ]
        for file in files {
            let whole = PCMHeaderWalkTests.walk(file)
            #expect(PCMHeaderWalkTests.frames(whole) != nil, "\(whole)")
            for piece in 1...3 {
                #expect(PCMHeaderWalkTests.walk(file, piece: piece) == whole, "pieces of \(piece)")
            }
        }
    }

    // MARK: - Hostile headers and damage

    /// One hostile file: its name, its bytes, the reader kind of its container, the open's failure.
    struct Hostile {
        let name: String
        let file: Data
        var kind: EngineReaderKind = .pcm
        let failure: EngineFailure
    }

    static func wav(_ chunks: [PCMTestFiles.Chunk]) -> Data { PCMTestFiles.wav(chunks) }

    static let damaged = EngineFailure.unreadable(.pcm, .damagedHeader)
    static let unsupported = EngineFailure.unreadable(.pcm, .unsupportedEncoding)

    /// DVI/IMA ADPCM WAVs whose numbers don't fit, or that Apple's converter doesn't decode.
    static func hostileIMA() -> [Hostile] {
        let ima = CodecTestFiles.imaBlocks(4, channels: 2, blockAlign: 1_024)
        let format = { (channels: Int, align: Int, frames: Int?) in CodecTestFiles.imaFormat(channels: channels, rate: 44_100, blockAlign: align, framesPerBlock: frames) }
        let bare = PCMTestFiles.Chunk("fmt ", CodecTestFiles.imaFormat(channels: 2, rate: 44_100, blockAlign: 1_024).body.prefix(16))
        return [
            Hostile(name: "IMA block align 0", file: wav([format(2, 0, 1_017), .init("data", ima)]), failure: damaged),
            Hostile(name: "IMA block align 65535", file: wav([format(1, 65_535, 65_535), .init("data", ima)]), failure: damaged),
            Hostile(name: "IMA samples per block 0", file: wav([format(2, 1_024, 0), .init("data", ima)]), failure: damaged),
            Hostile(name: "IMA samples per block 65535", file: wav([format(2, 1_024, 65_535), .init("data", ima)]), failure: damaged),
            Hostile(name: "IMA samples per block off by 7", file: wav([format(2, 1_024, 1_024), .init("data", ima)]), failure: damaged),
            Hostile(name: "IMA without its extension", file: wav([bare, .init("data", ima)]), failure: damaged),
            Hostile(name: "IMA of 3 bits", file: wav([CodecTestFiles.imaFormat(channels: 2, rate: 44_100, blockAlign: 1_024, bits: 3), .init("data", ima)]),
                    failure: unsupported),
            Hostile(name: "IMA of 3 channels", file: wav([format(3, 1_536, nil), .init("data", Data(count: 1_536))]), failure: unsupported),
            // The block fits the rule, but Apple's converter takes blocks of 2048 bytes at most.
            Hostile(name: "IMA block of 4096 bytes", file: wav([format(1, 4_096, nil), .init("data", Data(count: 8_192))]), failure: unsupported),
            Hostile(name: "ADPCM inside WAVE_FORMAT_EXTENSIBLE",
                    file: wav([PCMTestFiles.fmt(tag: 0xFFFE, channels: 2, rate: 44_100, bits: 4, bytes: 1, subformat: 0x11), .init("data", ima)]), failure: unsupported),
            Hostile(name: "no whole block", file: wav([format(2, 1_024, nil), .init("data", Data(count: 1_000))]), failure: .unreadable(.pcm, .noAudio)),
        ]
    }

    /// Microsoft ADPCM, GSM and µ-law WAVs whose numbers don't fit, or that the converter refuses.
    static func hostileOtherWAV() -> [Hostile] {
        let ms = CodecTestFiles.msBlocks(4, channels: 2, blockAlign: 1_024)
        let cut = PCMTestFiles.Chunk("fmt ", CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024).body.prefix(30))
        var law = PCMTestFiles.little(7, 2) + PCMTestFiles.little(2, 2) + PCMTestFiles.little(8_000, 4)
        law += PCMTestFiles.little(24_000, 4) + PCMTestFiles.little(3, 2) + PCMTestFiles.little(8, 2)
        return [
            Hostile(name: "MS no coefficients", file: wav([CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024, coefficients: []), .init("data", ms)]),
                    failure: damaged),
            Hostile(name: "MS a count beyond cbSize", file: wav([CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024, count: 8), .init("data", ms)]),
                    failure: damaged),
            Hostile(name: "MS cbSize 2", file: wav([CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024, extensionSize: 2), .init("data", ms)]),
                    failure: damaged),
            Hostile(name: "MS a table cut by the chunk", file: wav([cut, .init("data", ms)]), failure: damaged),
            Hostile(name: "MS count 65535", file: wav([CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024, extensionSize: 65_535, count: 65_535),
                                                       .init("data", ms)]), failure: damaged),
            Hostile(name: "MS block of 7 bytes a channel", file: wav([CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 14, framesPerBlock: 2),
                                                                      .init("data", ms)]), failure: damaged),
            Hostile(name: "GSM stereo", file: wav([CodecTestFiles.gsmFormat(channels: 2, blockAlign: 130), .init("data", Data(count: 1_300))]), failure: unsupported),
            Hostile(name: "GSM block of 64", file: wav([CodecTestFiles.gsmFormat(blockAlign: 64), .init("data", Data(count: 640))]), failure: damaged),
            Hostile(name: "µ-law of 16 bits", file: wav([PCMTestFiles.fmt(tag: 7, channels: 2, rate: 44_100, bits: 16, bytes: 2), .init("data", Data(count: 400))]),
                    failure: unsupported),
            Hostile(name: "µ-law block align 3 for 2 channels", file: wav([PCMTestFiles.Chunk("fmt ", law), .init("data", Data(count: 300))]), failure: damaged),
        ]
    }

    /// AIFC and CAF files of codecs that don't fit or that no reader takes (a codec CAF's failures
    /// name the CAF reader).
    static func hostileAIFCAndCAF() -> [Hostile] {
        let ima = CodecTestFiles.imaBlocks(4, channels: 2, blockAlign: 1_024)
        let description = CodecTestFiles.cafDescription
        let mace = PCMTestFiles.comm(channels: 1, frames: 100, bits: 8, rate: 22_050, compression: "MAC3")
        let ima4 = PCMTestFiles.comm(channels: 3, frames: 2, bits: 0, rate: 44_100, compression: "ima4")
        return [
            Hostile(name: "AIFC MAC3", file: PCMTestFiles.aiff([mace, PCMTestFiles.ssnd(Data(count: 200))], aifc: true), failure: unsupported),
            Hostile(name: "AIFC IMA4 of 3 channels", file: PCMTestFiles.aiff([ima4, PCMTestFiles.ssnd(Data(count: 204))], aifc: true), failure: unsupported),
            Hostile(name: "CAF IMA4 of 70 bytes", file: PCMTestFiles.caf([
                description(44_100, kAudioFormatAppleIMA4, 70, 64, 2, 0), PCMTestFiles.cafData(Data(count: 700)),
            ]), kind: .caf, failure: .unreadable(.caf, .damagedHeader)),
            Hostile(name: "CAF IMA4 of 3 channels", file: PCMTestFiles.caf([
                description(44_100, kAudioFormatAppleIMA4, 102, 64, 3, 0), PCMTestFiles.cafData(Data(count: 1_020)),
            ]), kind: .caf, failure: .unreadable(.caf, .unsupportedEncoding)),
            Hostile(name: "CAF µ-law of 2^32 - 1 frames a packet", file: PCMTestFiles.caf([
                description(8_000, kAudioFormatULaw, 1, 0xFFFF_FFFF, 1, 8), PCMTestFiles.cafData(Data(count: 100)),
            ]), kind: .caf, failure: .unreadable(.caf, .damagedHeader)),
            Hostile(name: "CAF kuki of 2000 bytes", file: PCMTestFiles.caf([
                description(44_100, kAudioFormatDVIIntelIMA, 1_024, 1_017, 2, 4), .init("kuki", Data(count: 2_000)), PCMTestFiles.cafData(ima),
            ]), kind: .caf, failure: .unreadable(.caf, .unsupportedEncoding)),
            Hostile(name: "CAF MACE", file: PCMTestFiles.caf([
                description(22_050, kAudioFormatMACE3, 2, 6, 1, 0), PCMTestFiles.cafData(Data(count: 200)),
            ]), kind: .caf, failure: .unreadable(.caf, .unsupportedEncoding)),
        ]
    }

    @Test func hostileCodecHeadersFailAtTheOpenAndNeverTrap() async throws {
        let cases = Self.hostileIMA() + Self.hostileOtherWAV() + Self.hostileAIFCAndCAF()
        try await TemporaryFolder.with { folder in
            for hostile in cases {
                let failure = try await CodecTestFiles.openFailure(hostile.file, kind: hostile.kind, in: folder)
                #expect(failure == hostile.failure, "\(hostile.name): \(String(describing: failure))")
                let mapped = OwnPlayerEngine.playbackFailure(failure ?? .cancelled)
                #expect(mapped == .unsupportedFormat, "\(hostile.name): the coordinator's converted retry")
                // Their starts, claiming to be as long as can be: no trap.
                var walk = PCMHeaderWalk(fileLength: .max)
                _ = walk.feed(hostile.file.prefix(60), at: 0)
            }
        }
    }

    /// A `fact` count beyond the data, of 0, or more than a block short: the blocks' own samples
    /// (Apple's). A part block at the data's end (a `data` size that isn't whole blocks), and a
    /// file cut inside a block (the header claiming more): whole blocks only, as Apple reads them.
    /// A CAF packet table that claims more valid frames than the packets hold: the packets'.
    @Test func countsThatDisagreeWithTheDataAndPartBlocksEndWhereApplesReadingEnds() async throws {
        let format = CodecTestFiles.imaFormat(channels: 2, rate: 44_100, blockAlign: 1_024)
        let blocks = CodecTestFiles.imaBlocks(12, channels: 2, blockAlign: 1_024)
        let all = Int64(12 * 1_017)
        let wav = Self.wav
        let full = wav([format, CodecTestFiles.fact(UInt32(all - 100)), .init("data", blocks)])
        let files: [(String, Data, EngineReaderKind, Int64)] = [
            ("fact beyond the data", wav([format, CodecTestFiles.fact(10_000_000), .init("data", blocks)]), .pcm, all),
            ("fact 0", wav([format, CodecTestFiles.fact(0), .init("data", blocks)]), .pcm, all),
            ("fact a block short", wav([format, CodecTestFiles.fact(UInt32(all - 1_017)), .init("data", blocks)]), .pcm, all),
            ("a part block at the end", wav([format, .init("data", blocks.prefix(11 * 1_024 + 524))]), .pcm, 11 * 1_017),
            ("cut inside a block", full.prefix(full.count - 1_500), .pcm, 10 * 1_017),
            ("CAF valid frames beyond the packets", PCMTestFiles.caf([
                CodecTestFiles.cafDescription(rate: 44_100, format: kAudioFormatDVIIntelIMA, bytesPerPacket: 1_024, framesPerPacket: 1_017, channels: 2),
                CodecTestFiles.cafPacketTable(valid: all + 1, remainder: 0), PCMTestFiles.cafData(blocks),
            ]), .caf, all),
        ]
        try await TemporaryFolder.with { folder in
            for (name, file, kind, total) in files {
                let url = folder.appending(path: "\(name.replacingOccurrences(of: " ", with: "-")).\(kind == .caf ? "caf" : "wav")")
                try file.write(to: url)
                let apple = try CodecTestFiles.appleReadToFailure(url)
                let decoded = try await AudioFileTestFiles.decode(url, kind: kind)
                #expect(decoded.track.totalSamples == total, "\(name)")
                #expect(Int64(apple.values.count / 2) == total, "\(name): Apple's \(apple.frames), \(apple.values.count / 2) read")
                #expect(EngineValues.difference(decoded.values, Array(apple.values.prefix(Int(total) * 2))) == nil, "\(name)")
            }
        }
    }

    /// A Microsoft ADPCM block whose predictor index is beyond the table (block 10 of 20): Apple's
    /// converter fails that call, and the reader fails as `damagedAudio` there: what came before is
    /// Apple's, nothing is skipped and nothing after it is given.
    @Test func aDamagedBlockMidSongIsAFailureStep() async throws {
        var blocks = CodecTestFiles.msBlocks(20, channels: 2, blockAlign: 1_024)
        blocks[10 * 1_024] = 50
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "damaged.wav")
            try PCMTestFiles.wav([CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024), .init("data", blocks)]).write(to: url)
            let clean = folder.appending(path: "clean.wav")
            try PCMTestFiles.wav([CodecTestFiles.msFormat(channels: 2, rate: 44_100, blockAlign: 1_024), .init("data", blocks.prefix(10 * 1_024))]).write(to: clean)
            let apple = try PCMTestFiles.appleRead(clean, bits: 16)
            let result = try await CodecTestFiles.decodeToFailure(url, kind: .pcm)
            #expect(result.failure == .unreadable(.pcm, .damagedAudio))
            #expect(result.values.count <= 10 * 1_012 * 2, "nothing of the damaged block or after it")
            #expect(result.values.count >= 8 * 1_012 * 2, "the calls before it: \(result.values.count)")
            #expect(EngineValues.difference(result.values, Array(apple.values.prefix(result.values.count))) == nil)
            let mapped = OwnPlayerEngine.playbackFailure(result.failure ?? .cancelled)
            #expect(mapped == .unsupportedFormat)
        }
    }

    /// Seconds arrived: from the next packet's byte over the bytes per second; `.infinity` once
    /// every byte to the audio's end is there (a chunk after it doesn't count).
    @Test func secondsArrivedCountsWholeBytesOfTheAudio() async throws {
        let blocks = CodecTestFiles.imaBlocks(10, channels: 2, blockAlign: 1_024)
        let file = PCMTestFiles.wav([CodecTestFiles.imaFormat(channels: 2, rate: 44_100, blockAlign: 1_024), .init("data", blocks), .init("LIST", Data(count: 3_000))])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "arrived.wav")
            try file.write(to: url)
            let source = try LocalFileSource(url: url)
            let layout = try await PCMTrackReader.readLayout(from: source, readAhead: 0)
            let reader = try PCMCodecTrackReader(layout: layout)
            func snapshot(_ end: Int64) -> EngineByteSnapshot {
                EngineByteSnapshot(
                    totalLength: Int64(file.count), cachedRanges: [0..<end], bytesReceived: 0, bytesFromNetwork: 0,
                    requestCount: 1, isFetching: true, isComplete: false, lastFailure: nil, retryCount: 0, pendingRetryDelay: nil, lastDataAt: nil
                )
            }
            #expect(reader.secondsArrived(in: snapshot(layout.audioEnd)) == .infinity)
            let half = reader.secondsArrived(in: snapshot(layout.audioStart + 5 * 1_024))
            #expect(abs(half - 5.0 * 1_017 / 44_100) < 1e-9, "\(half)")
            #expect(reader.secondsArrived(in: snapshot(layout.audioStart - 1)) == 0)
            await source.close()
        }
    }
}
