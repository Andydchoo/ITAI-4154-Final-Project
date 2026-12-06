import AVFoundation
import Foundation
@testable import JellyfinMusicCore

/// Generated PCM files for the PCM reader's tests (Phase 35, increment 4): files written by
/// Apple's `AVAudioFile` where it writes the format, hand-built bytes otherwise, and Apple's own
/// read of a file to compare with. Generated audio only (a tone and a seeded wobble), no song text.
enum PCMTestFiles {
    // MARK: - Written by AVAudioFile

    /// The written signal, full scale ±1: a tone per channel and a seeded wobble, peaks at 0.9.
    static func value(_ n: Int, channel: Int, rate: Double) -> Float {
        let tone = 0.7 * sin(2 * .pi * Double(220 + 110 * channel) * Double(n) / rate)
        return Float(tone + 0.2 * noise(n, channel))
    }

    /// A seeded number in -1..<1 for frame `n` of `channel`.
    static func noise(_ n: Int, _ channel: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: n) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(channel) &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 31
        x &*= 0x94D0_49BB_1331_11EB
        x ^= x >> 29
        return Double(x >> 11) / Double(1 << 52) - 1
    }

    static func settings(bits: Int, float: Bool = false, bigEndian: Bool = false, rate: Double = 44_100, channels: Int = 2) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: bits, AVLinearPCMIsFloatKey: float, AVLinearPCMIsBigEndianKey: bigEndian,
        ]
    }

    /// Apple Lossless in a CAF, which the PCM reader doesn't take.
    static func appleLosslessSettings(rate: Double = 44_100, channels: Int = 2) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVEncoderBitDepthHintKey: 16]
    }

    /// `frames` of the signal written with `AVAudioFile` to `url` (its extension picks the file
    /// type), mono or stereo.
    static func write(_ url: URL, settings: [String: Any], frames: Int, channels: Int = 2, rate: Double = 44_100) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData
        else { throw CocoaError(.featureUnsupported) }
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<channels {
            for n in 0..<frames { data[channel][n] = value(n, channel: channel, rate: rate) }
        }
        // The file is written out when it goes away, at the end of the scope.
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
    }

    /// Apple's own read of the file at `url`: its frames and its samples interleaved as signed
    /// integers of `bits` (16 or 32, as the PCM reader gives them).
    /// A read may give fewer frames than asked (seen with 32-bit integer WAV): it reads until
    /// the file's end.
    static func appleRead(_ url: URL, bits: Int) throws -> (frames: Int64, values: [Int32]) {
        let file = try AVAudioFile(forReading: url, commonFormat: bits == 16 ? .pcmFormatInt16 : .pcmFormatInt32, interleaved: true)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096) else {
            throw CocoaError(.featureUnsupported)
        }
        var values: [Int32] = []
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            let count = Int(buffer.frameLength) * Int(file.processingFormat.channelCount)
            if bits == 16, let data = buffer.int16ChannelData {
                values += UnsafeBufferPointer(start: data[0], count: count).map(Int32.init)
            } else if let data = buffer.int32ChannelData {
                values += UnsafeBufferPointer(start: data[0], count: count)
            } else {
                throw CocoaError(.featureUnsupported)
            }
        }
        return (file.length, values)
    }

    // MARK: - Hand-built

    struct Chunk {
        let id: String
        let body: Data
        /// The size written in the head; nil: the body's.
        var claimedSize: Int64?

        init(_ id: String, _ body: Data, claimedSize: Int64? = nil) {
            self.id = id
            self.body = body
            self.claimedSize = claimedSize
        }
    }

    /// A seeded integer sample of `bits` for frame `n` of `channel`; frame 0 is the smallest
    /// value, frame 1 the largest.
    static func integer(_ n: Int, channel: Int, bits: Int) -> Int64 {
        let largest = Int64(1) << (bits - 1) - 1
        if n == 0 { return -largest - 1 }
        if n == 1 { return largest }
        return Int64(noise(n, channel) * Double(largest))
    }

    /// The reader's output for the integer sample `value` of `bits` (left-justified in `bytes`):
    /// 16 bit for 1- and 2-byte samples, 32 bit for 3- and 4-byte ones, high bits.
    static func expected(_ value: Int64, bits: Int, bytes: Int) -> Int32 {
        let outBits = bytes <= 2 ? 16 : 32
        return Int32(truncatingIfNeeded: value << (outBits - bits))
    }

    /// Interleaved integer samples of `bits` in containers of `bytes`, little or big endian, and
    /// the reader's output for them.
    static func integers(frames: Int, channels: Int, bits: Int, bytes: Int, bigEndian: Bool, unsigned: Bool = false) -> (data: Data, expected: [Int32]) {
        var data = Data(capacity: frames * channels * bytes)
        var out: [Int32] = []
        for n in 0..<frames {
            for channel in 0..<channels {
                let value = integer(n, channel: channel, bits: bits)
                out.append(expected(value, bits: bits, bytes: bytes))
                var stored = UInt64(bitPattern: value << (bytes * 8 - bits))
                if unsigned { stored = UInt64(bitPattern: value + 128) }
                let little = (0..<bytes).map { UInt8(truncatingIfNeeded: stored >> (8 * $0)) }
                data.append(contentsOf: bigEndian ? little.reversed() : little)
            }
        }
        return (data, out)
    }

    /// Floats as bytes (4 or 8 each), little or big endian.
    static func floats(_ values: [Double], bytes: Int, bigEndian: Bool) -> Data {
        var data = Data()
        for value in values {
            let bits = bytes == 4 ? UInt64(Float(value).bitPattern) : value.bitPattern
            let little = (0..<bytes).map { UInt8(truncatingIfNeeded: bits >> (8 * $0)) }
            data.append(contentsOf: bigEndian ? little.reversed() : little)
        }
        return data
    }

    static func little(_ value: UInt64, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
    static func big(_ value: UInt64, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * (bytes - 1 - $0))) }) }
    static func ascii(_ text: String) -> Data { Data(text.utf8) }

    /// A RIFF/WAVE file of `chunks`, each body padded to an even length; `riffSize` the RIFF
    /// header's size as written (nil: the right one).
    static func wav(_ chunks: [Chunk], magic: String = "RIFF", riffSize: UInt32? = nil) -> Data {
        var body = ascii("WAVE")
        for chunk in chunks {
            body += ascii(chunk.id) + little(UInt64(chunk.claimedSize ?? Int64(chunk.body.count)), 4) + chunk.body
            if chunk.body.count % 2 == 1 { body.append(0) }
        }
        return ascii(magic) + little(UInt64(riffSize ?? UInt32(body.count)), 4) + body
    }

    /// `fmt `: 16 bytes, or 40 with `WAVE_FORMAT_EXTENSIBLE` (`subformat` the real tag).
    static func fmt(tag: UInt16, channels: Int, rate: Int, bits: Int, bytes: Int, validBits: Int? = nil, subformat: UInt16? = nil) -> Chunk {
        let blockAlign = channels * bytes
        var body = little(UInt64(tag), 2) + little(UInt64(channels), 2) + little(UInt64(rate), 4)
            + little(UInt64(rate * blockAlign), 4) + little(UInt64(blockAlign), 2) + little(UInt64(bits), 2)
        if let subformat {
            body += little(22, 2) + little(UInt64(validBits ?? bits), 2) + little(UInt64((1 << channels) - 1), 4)
            body += little(UInt64(subformat), 2) + Data([0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
        }
        return Chunk("fmt ", body)
    }

    /// A FORM file (`AIFF`, or `AIFC` with an `FVER` chunk first) of `chunks`, padded to even;
    /// `formSize` the FORM header's size as written (nil: the right one).
    static func aiff(_ chunks: [Chunk], aifc: Bool, formSize: UInt32? = nil) -> Data {
        var body = ascii(aifc ? "AIFC" : "AIFF")
        let all = (aifc ? [Chunk("FVER", big(0xA280_5140, 4))] : []) + chunks
        for chunk in all {
            body += ascii(chunk.id) + big(UInt64(chunk.claimedSize ?? Int64(chunk.body.count)), 4) + chunk.body
            if chunk.body.count % 2 == 1 { body.append(0) }
        }
        return ascii("FORM") + big(UInt64(formSize ?? UInt32(body.count)), 4) + body
    }

    /// `COMM`, with AIFC's compression type and an empty name when given.
    static func comm(channels: Int, frames: Int, bits: Int, rate: Double, compression: String? = nil) -> Chunk {
        var body = big(UInt64(channels), 2) + big(UInt64(frames), 4) + big(UInt64(bits), 2) + Data(extended(rate))
        if let compression { body += ascii(compression) + Data([0, 0]) }
        return Chunk("COMM", body)
    }

    static func ssnd(_ audio: Data, offset: Int = 0) -> Chunk {
        Chunk("SSND", big(UInt64(offset), 4) + big(0, 4) + Data(count: offset) + audio)
    }

    /// The 80-bit extended float of a positive whole or fractional rate.
    static func extended(_ value: Double) -> [UInt8] {
        let exponent = Int(floor(log2(value)))
        let mantissa = UInt64(value / pow(2, Double(exponent - 63)))
        let biased = UInt16(exponent + 16383)
        return [UInt8(biased >> 8), UInt8(biased & 0xFF)] + (0..<8).map { UInt8(truncatingIfNeeded: mantissa >> (8 * (7 - $0))) }
    }

    /// A CAF file of `chunks` (no padding), each with a 64-bit size.
    static func caf(_ chunks: [Chunk]) -> Data {
        var data = ascii("caff") + big(1, 2) + big(0, 2)
        for chunk in chunks {
            data += ascii(chunk.id) + big(UInt64(bitPattern: chunk.claimedSize ?? Int64(chunk.body.count)), 8) + chunk.body
        }
        return data
    }

    /// CAF's `desc`: lpcm by default, its flags CAF's (bit 0 float, bit 1 little endian).
    static func desc(rate: Double, format: String = "lpcm", float: Bool = false, littleEndian: Bool, channels: Int, bits: Int, bytes: Int) -> Chunk {
        let flags: UInt64 = (float ? 1 : 0) | (littleEndian ? 2 : 0)
        let body = big(rate.bitPattern, 8) + ascii(format) + big(flags, 4) + big(UInt64(channels * bytes), 4) + big(1, 4)
            + big(UInt64(channels), 4) + big(UInt64(bits), 4)
        return Chunk("desc", body)
    }

    /// CAF's `data`: the edit count, then the audio.
    static func cafData(_ audio: Data, claimedSize: Int64? = nil) -> Chunk {
        Chunk("data", big(0, 4) + audio, claimedSize: claimedSize)
    }

    // MARK: - Reading through the engine's reader

    /// The file at `url` through a `LocalFileSource` and the PCM reader, decoded from `sample`
    /// (at most `count` samples per channel; all by default), and the open track.
    static func decode(_ url: URL, from sample: Int64 = 0, count: Int64 = .max) async throws -> (track: EngineTrack, first: Int64?, values: [Int32]) {
        let source = try LocalFileSource(url: url)
        let song = EngineSong(tag: 1, source: source, reader: .pcm)
        do {
            let layout = try await PCMTrackReader.readLayout(from: source, readAhead: 0)
            let track = try EngineTrack(song: song, header: layout)
            let (first, values) = try await EngineTrackDriver.decode(track, from: sample, count: count)
            await source.close()
            return (track, first, values)
        } catch {
            await source.close()
            throw error
        }
    }

    /// The failure the PCM reader's open (or the track's) ends in for `file`, nil when it opens.
    static func openFailure(_ file: Data, in folder: URL) async throws -> EngineFailure? {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(UUID().uuidString).bin")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let source = try LocalFileSource(url: url)
        var failure: EngineFailure?
        do {
            let layout = try await PCMTrackReader.readLayout(from: source, readAhead: 0)
            _ = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .pcm), header: layout)
        } catch {
            failure = EngineFailure(error)
        }
        await source.close()
        return failure
    }
}

/// A byte source that counts the bytes it hands over (the walk must not read a big chunk through).
actor CountingByteSource: EngineByteSource {
    let inner: LocalFileSource
    private(set) var bytesRead: Int64 = 0
    private(set) var reads: [Range<Int64>] = []

    init(_ inner: LocalFileSource) {
        self.inner = inner
    }

    func read(_ range: Range<Int64>, reachAhead: Int64?) async throws -> Data {
        let data = try await inner.read(range, reachAhead: reachAhead)
        bytesRead += Int64(data.count)
        reads.append(range)
        return data
    }

    nonisolated var snapshot: EngineByteSnapshot { inner.snapshot }
    func setFilling(_ enabled: Bool) {}
    func close() { Task { [inner] in await inner.close() } }
}

/// A temporary folder for one test, removed afterwards.
enum TemporaryFolder {
    @discardableResult
    static func with<T>(isolation: isolated (any Actor)? = #isolation, _ body: (URL) async throws -> T) async throws -> T {
        let folder = FileManager.default.temporaryDirectory.appending(path: "PCMTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await body(folder)
    }
}
