import AVFoundation
import Foundation
@testable import JellyfinMusicCore
import Testing

/// The PCM reader (WAV, AIFF/AIFC, CAF read directly, Phase 35 increment 4) on files written by
/// Apple's `AVAudioFile` and on hand-built ones, every sample compared with Apple's own read of
/// the same file; exact totals and seeks; the chunk walk; the failures.
@Suite("PCM track reader")
struct PCMTrackReaderTests {
    /// A file `AVAudioFile` writes, and what the reader must make of it.
    struct Written: CustomTestStringConvertible, Sendable {
        let name: String
        let bits: Int
        let float: Bool
        let bigEndian: Bool
        let channels: Int
        let rate: Double
        let outputBits: Int
        var testDescription: String { name }

        var settings: [String: Any] {
            PCMTestFiles.settings(bits: bits, float: float, bigEndian: bigEndian, rate: rate, channels: channels)
        }
    }

    static let written: [Written] = [
        Written(name: "16.wav", bits: 16, float: false, bigEndian: false, channels: 2, rate: 44_100, outputBits: 16),
        Written(name: "24.wav", bits: 24, float: false, bigEndian: false, channels: 2, rate: 48_000, outputBits: 32),
        Written(name: "32.wav", bits: 32, float: false, bigEndian: false, channels: 2, rate: 44_100, outputBits: 32),
        Written(name: "float.wav", bits: 32, float: true, bigEndian: false, channels: 2, rate: 96_000, outputBits: 32),
        Written(name: "8.wav", bits: 8, float: false, bigEndian: false, channels: 1, rate: 22_050, outputBits: 16),
        // Apple writes an `.aiff` as AIFC: `twos` for 16 bit, `NONE` for 8, `in24` for 24.
        Written(name: "16.aiff", bits: 16, float: false, bigEndian: true, channels: 2, rate: 44_100, outputBits: 16),
        Written(name: "8.aiff", bits: 8, float: false, bigEndian: true, channels: 1, rate: 44_100, outputBits: 16),
        Written(name: "24.aiff", bits: 24, float: false, bigEndian: true, channels: 2, rate: 44_100, outputBits: 32),
        Written(name: "float.aifc", bits: 32, float: true, bigEndian: true, channels: 2, rate: 44_100, outputBits: 32),
        // The sample library's own format (`SampleLibrarySource.writeTone`).
        Written(name: "16le.caf", bits: 16, float: false, bigEndian: false, channels: 1, rate: 22_050, outputBits: 16),
        Written(name: "16be.caf", bits: 16, float: false, bigEndian: true, channels: 2, rate: 44_100, outputBits: 16),
        Written(name: "24.caf", bits: 24, float: false, bigEndian: false, channels: 2, rate: 88_200, outputBits: 32),
        Written(name: "float.caf", bits: 32, float: true, bigEndian: false, channels: 2, rate: 44_100, outputBits: 32),
    ]

    /// 10,000 frames: two full packets of 4096 and a short one.
    static let frames = 10_000

    @Test(arguments: written)
    func aFileAppleWritesDecodesSampleForSampleWithItsExactTotal(_ file: Written) async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: file.name)
            try PCMTestFiles.write(url, settings: file.settings, frames: Self.frames, channels: file.channels, rate: file.rate)
            let apple = try PCMTestFiles.appleRead(url, bits: file.outputBits)
            #expect(apple.frames == Int64(Self.frames))
            let decoded = try await PCMTestFiles.decode(url)
            #expect(decoded.track.totalSamples == Int64(Self.frames))
            #expect(decoded.track.bitsPerChannel == file.outputBits)
            #expect(decoded.track.sampleRate == Int(file.rate))
            #expect(decoded.track.trackFormat.channels == file.channels)
            #expect(decoded.track.trackFormat.largestPacketSamples == PCMTrackReader.packetFrames)
            #expect(decoded.first == 0)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil,
                    "\(EngineValues.difference(decoded.values, apple.values) ?? "") \(decoded.values.prefix(6)) \(apple.values.prefix(6))")
        }
    }

    @Test(arguments: [Written(name: "16.wav", bits: 16, float: false, bigEndian: false, channels: 2, rate: 44_100, outputBits: 16),
                      Written(name: "24.aiff", bits: 24, float: false, bigEndian: true, channels: 2, rate: 44_100, outputBits: 32),
                      Written(name: "16le.caf", bits: 16, float: false, bigEndian: false, channels: 1, rate: 22_050, outputBits: 16)])
    func aSeekStartsExactlyAtTheAskedSampleWithTheFilesSamples(_ file: Written) async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: file.name)
            try PCMTestFiles.write(url, settings: file.settings, frames: Self.frames, channels: file.channels, rate: file.rate)
            let apple = try PCMTestFiles.appleRead(url, bits: file.outputBits)
            for sample: Int64 in [1, 4_095, 4_096, 5_000, 9_999] {
                let decoded = try await PCMTestFiles.decode(url, from: sample, count: 300)
                #expect(decoded.first == sample)
                let start = Int(sample) * file.channels
                let end = min(apple.values.count, start + 300 * file.channels)
                #expect(EngineValues.difference(decoded.values, Array(apple.values[start..<end])) == nil, "from \(sample)")
            }
            // At the total: the end at once.
            let atEnd = try await PCMTestFiles.decode(url, from: Int64(Self.frames), count: 10)
            #expect(atEnd.first == nil)
            #expect(atEnd.values.isEmpty)
        }
    }

    /// A seek makes no search: its first packet is the file's bytes of that sample on, nothing
    /// dropped, and `.needs` names whole frames from the sample's byte.
    @Test func aSeeksFirstNeedIsTheComputedByteAndItsPacketDropsNothing() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "16.wav")
            try PCMTestFiles.write(url, settings: PCMTestFiles.settings(bits: 16), frames: Self.frames)
            let source = try LocalFileSource(url: url)
            let layout = try await PCMTrackReader.readLayout(from: source, readAhead: 0)
            let reader = try PCMTrackReader(layout: layout)
            reader.start(at: 5_000)
            guard case .needs(let range) = reader.next() else {
                Issue.record("a fresh reader needs bytes")
                return
            }
            let byte = layout.audioStart + 5_000 * 4
            #expect(range == byte..<byte + Int64(PCMTrackReader.packetFrames) * 4)
            let fetched = try await EngineTrack.fetch(range, from: source)
            reader.supply(fetched.bytes, at: fetched.offset)
            guard case .pcm(let pcm) = reader.next() else {
                Issue.record("the bytes hold a packet")
                return
            }
            #expect(pcm.firstSample == 5_000)
            #expect(pcm.dropped == 0)
            #expect(pcm.frame.firstSample == 5_000)
            #expect(pcm.frame.offset == byte)
            #expect(pcm.frame.blockSize == pcm.frameCount)
            #expect(pcm.frame.length == pcm.frameCount * 4)
            await source.close()
        }
    }

    // MARK: - Hand-built files

    /// Hand-built bytes of formats Apple doesn't write, each compared with the generated values
    /// and with Apple's own read of the same file.
    struct Built: CustomTestStringConvertible, Sendable {
        let name: String
        let file: Data
        let expected: [Int32]
        let outputBits: Int
        var testDescription: String { name }
    }

    static let built: [Built] = {
        let frames = 5_000
        var cases: [Built] = []
        // WAV_FORMAT_EXTENSIBLE, 24 bit in 3 bytes, three channels.
        let ext = PCMTestFiles.integers(frames: frames, channels: 3, bits: 24, bytes: 3, bigEndian: false)
        cases.append(Built(name: "extensible 24-bit 3 channels", file: PCMTestFiles.wav([
            PCMTestFiles.fmt(tag: 0xFFFE, channels: 3, rate: 48_000, bits: 24, bytes: 3, subformat: 1), .init("data", ext.data),
        ]), expected: ext.expected, outputBits: 32))
        // WAV_FORMAT_EXTENSIBLE, 20 valid bits left-justified in 24.
        let valid = PCMTestFiles.integers(frames: frames, channels: 2, bits: 20, bytes: 3, bigEndian: false)
        cases.append(Built(name: "extensible 20 of 24 bits", file: PCMTestFiles.wav([
            PCMTestFiles.fmt(tag: 0xFFFE, channels: 2, rate: 44_100, bits: 24, bytes: 3, validBits: 20, subformat: 1), .init("data", valid.data),
        ]), expected: valid.expected, outputBits: 32))
        // WAV_FORMAT_EXTENSIBLE, 16 bit.
        let ext16 = PCMTestFiles.integers(frames: frames, channels: 2, bits: 16, bytes: 2, bigEndian: false)
        cases.append(Built(name: "extensible 16-bit", file: PCMTestFiles.wav([
            PCMTestFiles.fmt(tag: 0xFFFE, channels: 2, rate: 44_100, bits: 16, bytes: 2, subformat: 1), .init("data", ext16.data),
        ]), expected: ext16.expected, outputBits: 16))
        // AIFC `sowt` (little-endian 16 bit), which Apple's writer doesn't produce.
        let sowt = PCMTestFiles.integers(frames: frames, channels: 2, bits: 16, bytes: 2, bigEndian: false)
        cases.append(Built(name: "AIFC sowt", file: PCMTestFiles.aiff([
            PCMTestFiles.comm(channels: 2, frames: frames, bits: 16, rate: 44_100, compression: "sowt"), PCMTestFiles.ssnd(sowt.data),
        ], aifc: true), expected: sowt.expected, outputBits: 16))
        // Plain AIFF (not AIFC), 16 bit, `SSND` with an offset, an odd chunk with its pad byte before it.
        let plain = PCMTestFiles.integers(frames: frames, channels: 2, bits: 16, bytes: 2, bigEndian: true)
        cases.append(Built(name: "AIFF 16-bit, odd chunk, SSND offset", file: PCMTestFiles.aiff([
            PCMTestFiles.comm(channels: 2, frames: frames, bits: 16, rate: 44_100), .init("NAME", PCMTestFiles.ascii("abc")),
            PCMTestFiles.ssnd(plain.data, offset: 6),
        ], aifc: false), expected: plain.expected, outputBits: 16))
        // AIFF with `SSND` before `COMM` (allowed).
        cases.append(Built(name: "AIFF SSND before COMM", file: PCMTestFiles.aiff([
            PCMTestFiles.ssnd(plain.data), PCMTestFiles.comm(channels: 2, frames: frames, bits: 16, rate: 44_100),
        ], aifc: false), expected: plain.expected, outputBits: 16))
        // WAV with odd-sized chunks and pad bytes before and after `fmt `.
        let odd = PCMTestFiles.integers(frames: frames, channels: 2, bits: 16, bytes: 2, bigEndian: false)
        cases.append(Built(name: "WAV odd chunks with pads", file: PCMTestFiles.wav([
            .init("JUNK", Data(count: 3)), PCMTestFiles.fmt(tag: 1, channels: 2, rate: 44_100, bits: 16, bytes: 2),
            .init("LIST", Data(count: 5)), .init("data", odd.data),
        ]), expected: odd.expected, outputBits: 16))
        // CAF big-endian 24 bit (hand-built: Apple writes little endian when asked for CAF 24).
        let caf24 = PCMTestFiles.integers(frames: frames, channels: 2, bits: 24, bytes: 3, bigEndian: true)
        cases.append(Built(name: "CAF 24-bit big endian", file: PCMTestFiles.caf([
            PCMTestFiles.desc(rate: 44_100, littleEndian: false, channels: 2, bits: 24, bytes: 3), .init("free", Data(count: 7)),
            PCMTestFiles.cafData(caf24.data),
        ]), expected: caf24.expected, outputBits: 32))
        // CAF 32-bit integer little endian.
        let caf32 = PCMTestFiles.integers(frames: frames, channels: 1, bits: 32, bytes: 4, bigEndian: false)
        cases.append(Built(name: "CAF 32-bit", file: PCMTestFiles.caf([
            PCMTestFiles.desc(rate: 48_000, littleEndian: true, channels: 1, bits: 32, bytes: 4), PCMTestFiles.cafData(caf32.data),
        ]), expected: caf32.expected, outputBits: 32))
        return cases
    }()

    @Test(arguments: built)
    func aHandBuiltFileDecodesToItsValuesAsAppleReadsIt(_ built: Built) async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "built.bin")
            try built.file.write(to: url)
            let decoded = try await PCMTestFiles.decode(url)
            #expect(decoded.track.totalSamples == Int64(built.expected.count / decoded.track.trackFormat.channels))
            #expect(decoded.track.bitsPerChannel == built.outputBits)
            #expect(EngineValues.difference(decoded.values, built.expected) == nil)
            // The hand-built bytes are a file Apple reads the same way.
            let typed = folder.appending(path: Self.appleName(built.file))
            try built.file.write(to: typed)
            let apple = try PCMTestFiles.appleRead(typed, bits: built.outputBits)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil)
        }
    }

    /// A name with the extension Apple's reader expects for the bytes.
    static func appleName(_ file: Data) -> String {
        switch file.prefix(4) {
        case PCMTestFiles.ascii("RIFF"): "apple.wav"
        case PCMTestFiles.ascii("FORM"): "apple.aiff"
        default: "apple.caf"
        }
    }

    /// Floats are scaled by 2^31, rounded and clamped; NaN is silence. 64-bit floats too (Apple's
    /// writer gives 32 when 64 are asked).
    @Test func floatsAreClampedAndNaNIsSilenceIn32And64Bits() async throws {
        let values: [Double] = [1.5, -1.5, .nan, 0.5, -1, 1, 0.25, -0.000_000_1]
        let expected: [Int32] = [.max, .min, 0, 1 << 30, .min, .max, 1 << 29, Int32((-0.000_000_1 * 2_147_483_648).rounded())]
        try await TemporaryFolder.with { folder in
            let wav32 = PCMTestFiles.wav([
                PCMTestFiles.fmt(tag: 3, channels: 2, rate: 44_100, bits: 32, bytes: 4), .init("data", PCMTestFiles.floats(values, bytes: 4, bigEndian: false)),
            ])
            let wav64 = PCMTestFiles.wav([
                PCMTestFiles.fmt(tag: 3, channels: 2, rate: 44_100, bits: 64, bytes: 8), .init("data", PCMTestFiles.floats(values, bytes: 8, bigEndian: false)),
            ])
            let aifc64 = PCMTestFiles.aiff([
                PCMTestFiles.comm(channels: 2, frames: 4, bits: 64, rate: 44_100, compression: "fl64"),
                PCMTestFiles.ssnd(PCMTestFiles.floats(values, bytes: 8, bigEndian: true)),
            ], aifc: true)
            let cafBig = PCMTestFiles.caf([
                PCMTestFiles.desc(rate: 44_100, float: true, littleEndian: false, channels: 2, bits: 32, bytes: 4),
                PCMTestFiles.cafData(PCMTestFiles.floats(values, bytes: 4, bigEndian: true)),
            ])
            for (index, file) in [wav32, wav64, aifc64, cafBig].enumerated() {
                let url = folder.appending(path: "float-\(index).bin")
                try file.write(to: url)
                let decoded = try await PCMTestFiles.decode(url)
                #expect(decoded.track.totalSamples == 4, "file \(index)")
                // Float(-1e-7) isn't -1e-7: the 32-bit files' last value is their float's.
                var wanted = expected
                if index == 0 || index == 3 { wanted[7] = PCMTrackReader.integer(Double(Float(-0.000_000_1))) }
                #expect(decoded.values == wanted, "file \(index)")
            }
        }
    }

    // MARK: - The chunk walk

    /// A 3 MB chunk before the audio (a picture in `id3 `) is skipped by its size: the walk reads
    /// a small part of the file, not the chunk.
    @Test func aBigChunkBeforeTheDataIsNotReadThrough() async throws {
        let audio = PCMTestFiles.integers(frames: 2_000, channels: 2, bits: 16, bytes: 2, bigEndian: false)
        let file = PCMTestFiles.wav([
            PCMTestFiles.fmt(tag: 1, channels: 2, rate: 44_100, bits: 16, bytes: 2), .init("id3 ", Data(count: 3_000_001)),
            .init("data", audio.data),
        ])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "big.wav")
            try file.write(to: url)
            for readAhead in [0, FLACHeaderWalk.defaultReadAhead] {
                let source = CountingByteSource(try LocalFileSource(url: url))
                let layout = try await PCMTrackReader.readLayout(from: source, readAhead: readAhead)
                #expect(layout.frameCount == 2_000)
                #expect(layout.audioStart == Int64(file.count - audio.data.count))
                let read = await source.bytesRead
                #expect(read < 300_000, "read \(read) bytes for the header")
                await source.close()
            }
            let decoded = try await PCMTestFiles.decode(url)
            #expect(EngineValues.difference(decoded.values, audio.expected) == nil)
        }
    }

    /// A data size of 0 or `0xFFFFFFFF` (WAV) or -1 (CAF) runs to the end of the file.
    @Test func aDataSizeOfZeroAllOnesOrMinusOneRunsToTheEndOfTheFile() async throws {
        let audio = PCMTestFiles.integers(frames: 3_000, channels: 2, bits: 16, bytes: 2, bigEndian: false)
        let fmt = PCMTestFiles.fmt(tag: 1, channels: 2, rate: 44_100, bits: 16, bytes: 2)
        let files = [
            PCMTestFiles.wav([fmt, .init("data", audio.data, claimedSize: 0)]),
            PCMTestFiles.wav([fmt, .init("data", audio.data, claimedSize: 0xFFFF_FFFF)]),
            PCMTestFiles.caf([
                PCMTestFiles.desc(rate: 44_100, littleEndian: true, channels: 2, bits: 16, bytes: 2), PCMTestFiles.cafData(audio.data, claimedSize: -1),
            ]),
        ]
        try await TemporaryFolder.with { folder in
            for (index, file) in files.enumerated() {
                let url = folder.appending(path: "open-\(index).bin")
                try file.write(to: url)
                let decoded = try await PCMTestFiles.decode(url)
                #expect(decoded.track.totalSamples == 3_000, "file \(index)")
                #expect(EngineValues.difference(decoded.values, audio.expected) == nil, "file \(index)")
            }
        }
    }

    /// A data size longer than the file (a cut file) plays the whole frames the file has; a part
    /// frame at the end is not audio.
    @Test func aClaimedSizeLongerThanTheFileIsCutToItsWholeFrames() async throws {
        let audio = PCMTestFiles.integers(frames: 3_000, channels: 2, bits: 16, bytes: 2, bigEndian: false)
        let file = PCMTestFiles.wav([
            PCMTestFiles.fmt(tag: 1, channels: 2, rate: 44_100, bits: 16, bytes: 2), .init("data", audio.data + Data([1, 2]), claimedSize: 1_000_000),
        ])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "cut.wav")
            try file.write(to: url)
            let decoded = try await PCMTestFiles.decode(url)
            #expect(decoded.track.totalSamples == 3_000)
            #expect(EngineValues.difference(decoded.values, audio.expected) == nil)
        }
    }

    /// Chunks after the data (a `LIST`, an `id3 `) are not audio.
    @Test func aTrailingChunkAfterTheDataIsNotAudio() async throws {
        let audio = PCMTestFiles.integers(frames: 3_000, channels: 2, bits: 16, bytes: 2, bigEndian: false)
        let file = PCMTestFiles.wav([
            PCMTestFiles.fmt(tag: 1, channels: 2, rate: 44_100, bits: 16, bytes: 2), .init("data", audio.data),
            .init("LIST", Data(repeating: 0x7F, count: 4_001)), .init("id3 ", Data(repeating: 0x55, count: 100)),
        ])
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "trailing.wav")
            try file.write(to: url)
            let decoded = try await PCMTestFiles.decode(url)
            #expect(decoded.track.totalSamples == 3_000)
            #expect(EngineValues.difference(decoded.values, audio.expected) == nil)
            // Every byte to the audio's end is there: the trailing chunks don't count.
            let source = try LocalFileSource(url: url)
            let layout = try await PCMTrackReader.readLayout(from: source, readAhead: 0)
            let reader = try PCMTrackReader(layout: layout)
            let partial = EngineByteSnapshot(
                totalLength: Int64(file.count), cachedRanges: [0..<layout.audioEnd], bytesReceived: 0, bytesFromNetwork: 0,
                requestCount: 1, isFetching: true, isComplete: false, lastFailure: nil, retryCount: 0, pendingRetryDelay: nil, lastDataAt: nil
            )
            #expect(reader.secondsArrived(in: partial) == .infinity)
            let half = EngineByteSnapshot(
                totalLength: Int64(file.count), cachedRanges: [0..<layout.audioStart + 1_500 * 4], bytesReceived: 0, bytesFromNetwork: 0,
                requestCount: 1, isFetching: true, isComplete: false, lastFailure: nil, retryCount: 0, pendingRetryDelay: nil, lastDataAt: nil
            )
            #expect(abs(reader.secondsArrived(in: half) - 1_500.0 / 44_100) < 1e-9)
            await source.close()
        }
    }

    // MARK: - Failures

    @Test func damagedAndUnsupportedHeadersFailWithTheReaderNeutralCase() async throws {
        let pcm16 = PCMTestFiles.integers(frames: 100, channels: 2, bits: 16, bytes: 2, bigEndian: false).data
        let fmt = PCMTestFiles.fmt(tag: 1, channels: 2, rate: 44_100, bits: 16, bytes: 2)
        var cafVersion2 = PCMTestFiles.caf([PCMTestFiles.desc(rate: 44_100, littleEndian: true, channels: 2, bits: 16, bytes: 2), PCMTestFiles.cafData(pcm16)])
        cafVersion2.replaceSubrange(4..<6, with: Data([0, 2]))
        let cases: [(String, Data, EngineFailure)] = [
            ("not a format", Data(repeating: 0x41, count: 5_000), .unreadable(.pcm, .notThisFormat)),
            ("too short", PCMTestFiles.ascii("RIFF"), .unreadable(.pcm, .notThisFormat)),
            // Since Phase 36's increment 3 Microsoft ADPCM is decoded (`PCMCodecTrackReaderTests`); a
            // `fmt ` without its extension (samples per block, the coefficients) is damaged.
            ("ADPCM without its extension", PCMTestFiles.wav([PCMTestFiles.fmt(tag: 2, channels: 2, rate: 44_100, bits: 4, bytes: 1), .init("data", pcm16)]),
             .unreadable(.pcm, .damagedHeader)),
            ("MP3 in a WAV", PCMTestFiles.wav([PCMTestFiles.fmt(tag: 0x55, channels: 2, rate: 44_100, bits: 0, bytes: 1), .init("data", pcm16)]),
             .unreadable(.pcm, .unsupportedEncoding)),
            ("extensible, other subformat", PCMTestFiles.wav([PCMTestFiles.fmt(tag: 0xFFFE, channels: 2, rate: 44_100, bits: 16, bytes: 2, subformat: 2), .init("data", pcm16)]),
             .unreadable(.pcm, .unsupportedEncoding)),
            ("RF64", PCMTestFiles.wav([fmt, .init("data", pcm16)], magic: "RF64"), .unreadable(.pcm, .unsupportedEncoding)),
            ("RIFX", PCMTestFiles.wav([fmt, .init("data", pcm16)], magic: "RIFX"), .unreadable(.pcm, .unsupportedEncoding)),
            ("short fmt", PCMTestFiles.wav([.init("fmt ", Data(count: 10)), .init("data", pcm16)]), .unreadable(.pcm, .damagedHeader)),
            ("data before fmt", PCMTestFiles.wav([.init("data", pcm16), fmt]), .unreadable(.pcm, .damagedHeader)),
            ("no data", PCMTestFiles.wav([fmt, .init("LIST", Data(count: 20))]), .unreadable(.pcm, .noAudio)),
            ("empty data at the end", PCMTestFiles.wav([fmt, .init("data", Data())]), .unreadable(.pcm, .noAudio)),
            ("fmt cut", PCMTestFiles.wav([fmt]).prefix(30), .unreadable(.pcm, .truncated)),
            ("nine channels", PCMTestFiles.wav([PCMTestFiles.fmt(tag: 1, channels: 9, rate: 44_100, bits: 16, bytes: 2), .init("data", Data(count: 1_800))]),
             .unreadable(.pcm, .unsupportedEncoding)),
            ("a rate the timeline can't hold", PCMTestFiles.wav([PCMTestFiles.fmt(tag: 1, channels: 2, rate: 7_000, bits: 16, bytes: 2), .init("data", pcm16)]),
             .unsupportedSampleRate(7_000)),
            // µ-law is decoded since Phase 36's increment 3; MACE isn't (Apple's converter refuses it).
            ("AIFC MAC3", PCMTestFiles.aiff([PCMTestFiles.comm(channels: 2, frames: 100, bits: 8, rate: 44_100, compression: "MAC3"), PCMTestFiles.ssnd(pcm16)], aifc: true),
             .unreadable(.pcm, .unsupportedEncoding)),
            ("AIFF fractional rate", PCMTestFiles.aiff([PCMTestFiles.comm(channels: 2, frames: 100, bits: 16, rate: 44_100.5), PCMTestFiles.ssnd(pcm16)], aifc: false),
             .unsupportedSampleRate(44_100)),
            ("AIFF without SSND", PCMTestFiles.aiff([PCMTestFiles.comm(channels: 2, frames: 100, bits: 16, rate: 44_100)], aifc: false), .unreadable(.pcm, .noAudio)),
            ("CAF without desc first", PCMTestFiles.caf([.init("free", Data(count: 4)), PCMTestFiles.desc(rate: 44_100, littleEndian: true, channels: 2, bits: 16, bytes: 2),
                                                          PCMTestFiles.cafData(pcm16)]), .unreadable(.pcm, .damagedHeader)),
            ("CAF aac", PCMTestFiles.caf([PCMTestFiles.desc(rate: 44_100, format: "aac ", littleEndian: false, channels: 2, bits: 0, bytes: 0), PCMTestFiles.cafData(pcm16)]),
             .unreadable(.pcm, .unsupportedEncoding)),
            ("CAF version 2", cafVersion2, .unreadable(.pcm, .unsupportedEncoding)),
            ("CAF negative size before data", PCMTestFiles.caf([PCMTestFiles.desc(rate: 44_100, littleEndian: true, channels: 2, bits: 16, bytes: 2),
                                                                 .init("free", Data(count: 4), claimedSize: -1), PCMTestFiles.cafData(pcm16)]),
             .unreadable(.pcm, .damagedHeader)),
            ("data offset past the end", PCMTestFiles.aiff([PCMTestFiles.comm(channels: 2, frames: 100, bits: 16, rate: 44_100),
                                                            .init("SSND", PCMTestFiles.big(1_000_000, 4) + PCMTestFiles.big(0, 4) + pcm16)], aifc: false),
             .unreadable(.pcm, .damagedHeader)),
        ]
        try await TemporaryFolder.with { folder in
            for (name, file, expected) in cases {
                let failure = try await PCMTestFiles.openFailure(file, in: folder)
                #expect(failure == expected, "\(name)")
            }
        }
    }

    /// Apple Lossless in a CAF (which `AVAudioFile` writes) isn't PCM: unsupported by this
    /// reader, never a trap. Since increment 5b the engine reads it with its other CAF reader
    /// (`EngineAudioFileReader`).
    @Test func anAppleLosslessCAFIsUnsupportedByThePCMReader() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "alac.caf")
            try PCMTestFiles.write(url, settings: PCMTestFiles.appleLosslessSettings(), frames: Self.frames)
            let failure = try await PCMTestFiles.openFailure(try Data(contentsOf: url), in: folder)
            #expect(failure == .unreadable(.pcm, .unsupportedEncoding))
        }
    }

    /// A file that became shorter after its open, within a frame: the bytes handed over for the
    /// packet hold no whole frame, which fails the song; nothing is skipped. (A file cut on a
    /// packet's edge: the next test.)
    @Test func aFileCutAfterItsOpenFailsAsTruncated() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "16.wav")
            try PCMTestFiles.write(url, settings: PCMTestFiles.settings(bits: 16), frames: Self.frames)
            let source = try LocalFileSource(url: url)
            let layout = try await PCMTrackReader.readLayout(from: source, readAhead: 0)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .pcm), header: layout)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(layout.audioStart + 2_000 * 4 + 2))
            try handle.close()
            await #expect(throws: EngineFailure.unreadable(.pcm, .truncated)) {
                _ = try await EngineTrackDriver.decode(track, from: 0, count: Int64(Self.frames))
            }
            await source.close()
        }
    }

    /// A file that became shorter after its open, exactly on a packet's edge: the read there
    /// brings nothing, and the reader says its own word (before Phase 35's increment 6 the fetch
    /// threw FLAC's `.reader(.truncated)` for it).
    @Test func aFileCutOnAPacketsEdgeAfterItsOpenFailsWithThePCMReadersWord() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "16.wav")
            try PCMTestFiles.write(url, settings: PCMTestFiles.settings(bits: 16), frames: Self.frames)
            let source = try LocalFileSource(url: url)
            let layout = try await PCMTrackReader.readLayout(from: source, readAhead: 0)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .pcm), header: layout)
            let edge = layout.audioStart + Int64(PCMTrackReader.packetFrames) * 4
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(edge))
            try handle.close()
            // The reader has the bytes of nothing yet: its first packet is whole, the second isn't there.
            track.start(at: 0)
            var samples: Int64 = 0
            var failure: EngineFailure?
            var fetchedNothing = false
            loop: for _ in 0..<64 {
                switch track.next() {
                case .pcm(let pcm): samples += Int64(pcm.frameCount)
                case .needs(let range):
                    // One packet at a time, so the read after the first packet starts at the cut.
                    let fetched = try await EngineTrack.fetch(range, from: source, limit: Int64(range.count))
                    if fetched.bytes.isEmpty { fetchedNothing = true }
                    try track.supply(fetched)
                case .end:
                    Issue.record("a cut file must not end as if it were whole")
                    break loop
                case .failed(let found):
                    failure = found
                    break loop
                }
            }
            #expect(fetchedNothing, "the read at the cut brings nothing instead of throwing")
            #expect(samples == Int64(PCMTrackReader.packetFrames))
            #expect(failure == .unreadable(.pcm, .truncated))
            await source.close()
        }
    }

    @Test func theExtendedRateIsReadExactly() {
        for rate in [8_000.0, 22_050, 44_100, 48_000, 96_000, 192_000, 384_000, 1] {
            #expect(PCMHeaderWalk.extendedRate(PCMTestFiles.extended(rate)) == .success(Int(rate)))
        }
        #expect(PCMHeaderWalk.extendedRate(PCMTestFiles.extended(44_100.5)) == .failure(.unsupportedSampleRate(44_100)))
        #expect(PCMHeaderWalk.extendedRate([UInt8](repeating: 0, count: 10)) == .failure(.unreadable(.pcm, .damagedHeader)))
        #expect(PCMHeaderWalk.extendedRate([0xFF] + [UInt8](repeating: 0xFF, count: 9)) == .failure(.unreadable(.pcm, .damagedHeader)))
    }
}
