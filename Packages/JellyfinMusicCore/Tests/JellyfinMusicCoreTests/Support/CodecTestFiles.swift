import AVFoundation
import Foundation
@testable import JellyfinMusicCore

/// Generated codec files for the codec reader's tests (Phase 36, increment 3): µ-law, A-law and
/// IMA4 written by Apple's `AVAudioFile` (which writes those, in WAV, AIFC and CAF), and DVI/IMA
/// ADPCM, Microsoft ADPCM and GSM 6.10 built by hand from seeded random blocks (no tool on the Mac
/// writes them but `ffmpeg`; every block of seeded bytes with a valid header is a valid block of
/// these codecs, and Apple's own reading of the same file is the reference). No song text.
enum CodecTestFiles {
    // MARK: - Written by AVAudioFile

    /// `frames` of `PCMTestFiles`' signal written by `AVAudioFile` in `format` (µ-law, A-law,
    /// IMA4) to `url`, whose extension picks the file type (`wav`, `aifc`, `caf`). Three channels
    /// and more carry `layout` (the WAV writer then writes `WAVE_FORMAT_EXTENSIBLE` with its mask).
    static func writeApple(
        _ url: URL, format: AudioFormatID, frames: Int, channels: Int, rate: Double = 44_100,
        layout: AudioChannelLayoutTag = kAudioChannelLayoutTag_MPEG_5_1_A
    ) throws {
        var settings: [String: Any] = [AVFormatIDKey: format, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
        let pcm: AVAudioFormat
        if channels > 2 {
            guard let channelLayout = AVAudioChannelLayout(layoutTag: layout) else { throw CocoaError(.featureUnsupported) }
            settings[AVChannelLayoutKey] = Data(bytes: channelLayout.layout, count: MemoryLayout<AudioChannelLayout>.size)
            pcm = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: channelLayout)
        } else {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)) else {
                throw CocoaError(.featureUnsupported)
            }
            pcm = format
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(frames)), let data = buffer.floatChannelData else {
            throw CocoaError(.featureUnsupported)
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<channels {
            for n in 0..<frames { data[channel][n] = PCMTestFiles.value(n, channel: channel, rate: rate) }
        }
        // The file is written out when it goes away, at the end of the scope.
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
    }

    /// Apple's own read of `count` samples per channel from `sample` on (`AVAudioFile`'s seek,
    /// `framePosition`), interleaved 16-bit values: the reference after a seek for a codec whose
    /// packets depend on the ones before (IMA4).
    static func appleRead(_ url: URL, from sample: Int64, count: Int) throws -> [Int32] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        file.framePosition = sample
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096) else { throw CocoaError(.featureUnsupported) }
        let channels = Int(file.processingFormat.channelCount)
        var values: [Int32] = []
        while values.count < count * channels, file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.int16ChannelData else { break }
            values += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength) * channels).map(Int32.init)
        }
        return Array(values.prefix(count * channels))
    }

    /// Apple's own read of every sample it gives from the start, stopping at the first read that
    /// fails (`AVAudioFile` says `eofErr` for a file cut inside a block whose header claims more):
    /// what it read, and its length.
    static func appleReadToFailure(_ url: URL) throws -> (frames: Int64, values: [Int32]) {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096) else { throw CocoaError(.featureUnsupported) }
        let channels = Int(file.processingFormat.channelCount)
        var values: [Int32] = []
        while file.framePosition < file.length {
            do { try file.read(into: buffer) } catch { break }
            guard buffer.frameLength > 0, let data = buffer.int16ChannelData else { break }
            values += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength) * channels).map(Int32.init)
        }
        return (file.length, values)
    }

    // MARK: - Built by hand

    /// A seeded byte for byte `n` of the blocks of `seed`.
    static func byte(_ n: Int, seed: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: Int((PCMTestFiles.noise(n, seed) + 1) * 128))
    }

    /// Microsoft ADPCM's seven standard coefficient pairs.
    static let standardCoefficients: [(Int16, Int16)] = [(256, 0), (512, -256), (0, 0), (192, 64), (240, 0), (460, -208), (392, -232)]

    /// Samples per block of each ADPCM for a block of `blockAlign` bytes.
    static func imaFrames(blockAlign: Int, channels: Int) -> Int { (blockAlign / channels - 4) * 2 + 1 }
    static func msFrames(blockAlign: Int, channels: Int) -> Int { (blockAlign / channels - 7) * 2 + 2 }

    /// DVI/IMA ADPCM's `fmt ` (tag 0x11, 4 bits, `cbSize` 2 and the samples per block).
    static func imaFormat(channels: Int, rate: Int, blockAlign: Int, framesPerBlock: Int? = nil, bits: Int = 4) -> PCMTestFiles.Chunk {
        let frames = framesPerBlock ?? imaFrames(blockAlign: blockAlign, channels: channels)
        return PCMTestFiles.Chunk("fmt ", head(tag: 0x11, channels: channels, rate: rate, blockAlign: blockAlign, frames: frames, bits: bits)
            + PCMTestFiles.little(2, 2) + PCMTestFiles.little(UInt64(frames), 2))
    }

    /// Microsoft ADPCM's `fmt ` (tag 2, 4 bits, `cbSize` 4 + 4 × the pairs, the samples per block,
    /// the pairs' count and the pairs); `extensionSize` and `count` as written when given.
    static func msFormat(
        channels: Int, rate: Int, blockAlign: Int, coefficients: [(Int16, Int16)] = standardCoefficients,
        extensionSize: Int? = nil, count: Int? = nil, framesPerBlock: Int? = nil
    ) -> PCMTestFiles.Chunk {
        let frames = framesPerBlock ?? msFrames(blockAlign: blockAlign, channels: channels)
        var body = head(tag: 2, channels: channels, rate: rate, blockAlign: blockAlign, frames: frames, bits: 4)
        body += PCMTestFiles.little(UInt64(extensionSize ?? 4 + 4 * coefficients.count), 2) + PCMTestFiles.little(UInt64(frames), 2)
        body += PCMTestFiles.little(UInt64(count ?? coefficients.count), 2)
        for (first, second) in coefficients {
            body += PCMTestFiles.little(UInt64(UInt16(bitPattern: first)), 2) + PCMTestFiles.little(UInt64(UInt16(bitPattern: second)), 2)
        }
        return PCMTestFiles.Chunk("fmt ", body)
    }

    /// GSM 6.10's `fmt ` (tag 0x31, 65-byte blocks of 320 samples, `cbSize` 2), mono.
    static func gsmFormat(rate: Int = 8_000, channels: Int = 1, blockAlign: Int = 65) -> PCMTestFiles.Chunk {
        PCMTestFiles.Chunk("fmt ", head(tag: 0x31, channels: channels, rate: rate, blockAlign: blockAlign, frames: 320, bits: 0)
            + PCMTestFiles.little(2, 2) + PCMTestFiles.little(320, 2))
    }

    /// `WAVEFORMATEX`'s first 16 bytes.
    private static func head(tag: UInt16, channels: Int, rate: Int, blockAlign: Int, frames: Int, bits: Int) -> Data {
        PCMTestFiles.little(UInt64(tag), 2) + PCMTestFiles.little(UInt64(channels), 2) + PCMTestFiles.little(UInt64(rate), 4)
            + PCMTestFiles.little(UInt64(rate * blockAlign / max(1, frames)), 4) + PCMTestFiles.little(UInt64(blockAlign), 2)
            + PCMTestFiles.little(UInt64(bits), 2)
    }

    static func fact(_ samples: UInt32) -> PCMTestFiles.Chunk { PCMTestFiles.Chunk("fact", PCMTestFiles.little(UInt64(samples), 4)) }

    /// `count` DVI/IMA blocks of `blockAlign` bytes: each channel's header (a seeded predictor and
    /// a step index from 0 to 88, then 0), then seeded nibbles.
    static func imaBlocks(_ count: Int, channels: Int, blockAlign: Int, seed: Int = 1) -> Data {
        var data = Data((0..<count * blockAlign).map { byte($0, seed: seed) })
        for block in 0..<count {
            for channel in 0..<channels {
                let at = block * blockAlign + channel * 4
                data[at + 2] = data[at + 2] % 89
                data[at + 3] = 0
            }
        }
        return data
    }

    /// `count` Microsoft ADPCM blocks: each channel's predictor index (below `coefficients`), its
    /// delta (16 to 511), two seeded samples, then seeded nibbles.
    static func msBlocks(_ count: Int, channels: Int, blockAlign: Int, coefficients: Int = 7, seed: Int = 2) -> Data {
        var data = Data((0..<count * blockAlign).map { byte($0, seed: seed) })
        for block in 0..<count {
            let at = block * blockAlign
            for channel in 0..<channels {
                data[at + channel] = data[at + channel] % UInt8(coefficients)
                let delta = channels + channel * 2
                data[at + delta] = 16 + data[at + delta] % 240
                data[at + delta + 1] = data[at + delta + 1] % 2
            }
        }
        return data
    }

    /// `count` GSM 6.10 blocks of 65 seeded bytes (every 65 bytes are two GSM frames).
    static func gsmBlocks(_ count: Int, seed: Int = 3) -> Data {
        Data((0..<count * 65).map { byte($0, seed: seed) })
    }

    /// `count` IMA4 packets of 34 bytes a channel: a seeded predictor (9 bits) and a step index
    /// from 0 to 88 (7 bits), then seeded nibbles.
    static func ima4Packets(_ count: Int, channels: Int, seed: Int = 4) -> Data {
        var data = Data((0..<count * 34 * channels).map { byte($0, seed: seed) })
        for packet in 0..<count * channels {
            let at = packet * 34
            data[at + 1] = data[at + 1] & 0x80 | (data[at + 1] & 0x7F) % 89
        }
        return data
    }

    /// CAF's `desc` of a codec: its format ID, no flags, its packet's bytes and samples.
    static func cafDescription(rate: Double, format: AudioFormatID, bytesPerPacket: Int, framesPerPacket: Int, channels: Int, bits: Int = 0) -> PCMTestFiles.Chunk {
        PCMTestFiles.Chunk("desc", PCMTestFiles.big(rate.bitPattern, 8) + PCMTestFiles.big(UInt64(format), 4) + PCMTestFiles.big(0, 4)
            + PCMTestFiles.big(UInt64(bytesPerPacket), 4) + PCMTestFiles.big(UInt64(framesPerPacket), 4)
            + PCMTestFiles.big(UInt64(channels), 4) + PCMTestFiles.big(UInt64(bits), 4))
    }

    /// CAF's `pakt` for packets of one size: no packet count, the valid, priming and remainder frames.
    static func cafPacketTable(valid: Int64, priming: Int32 = 0, remainder: Int32) -> PCMTestFiles.Chunk {
        PCMTestFiles.Chunk("pakt", PCMTestFiles.big(0, 8) + PCMTestFiles.big(UInt64(bitPattern: valid), 8)
            + PCMTestFiles.big(UInt64(UInt32(bitPattern: priming)), 4) + PCMTestFiles.big(UInt64(UInt32(bitPattern: remainder)), 4))
    }

    // MARK: - Reading through the engine's reader

    /// Every step of the reader on the file at `url` (`kind`'s open, a `LocalFileSource`) from
    /// `sample`: the values given before the end or a failure, and the failure.
    static func decodeToFailure(_ url: URL, kind: EngineReaderKind, from sample: Int64 = 0) async throws -> (values: [Int32], failure: EngineFailure?) {
        let source = try LocalFileSource(url: url)
        defer { Task { await source.close() } }
        let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: kind), header: try await kind.open(source, filling: true))
        track.start(at: sample)
        var values: [Int32] = []
        while true {
            switch track.next() {
            case .pcm(let pcm): values += EngineValues.values(pcm.bytes, bytesPerValue: track.bitsPerChannel / 8)
            case .needs(let range): try track.supply(try await EngineTrack.fetch(range, from: source))
            case .end: return (values, nil)
            case .failed(let failure): return (values, failure)
            }
        }
    }

    /// The failure `kind`'s open (or the track's making) ends in for `file`, nil when it opens.
    static func openFailure(_ file: Data, kind: EngineReaderKind, in folder: URL) async throws -> EngineFailure? {
        let url = folder.appending(path: "\(UUID().uuidString).bin")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let source = try LocalFileSource(url: url)
        var failure: EngineFailure?
        do {
            let header = try await kind.open(source, filling: true)
            _ = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: kind), header: header)
        } catch {
            failure = EngineFailure(error)
        }
        await source.close()
        return failure
    }
}
