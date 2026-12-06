import AVFoundation
import Foundation
@testable import JellyfinMusicCore
import Testing

/// The generated MP3 and ADTS files of `scripts/make_mp3_fixtures.py` (Phase 35, increment 5) with
/// what their own headers say (`Fixtures/<name>.json`), hand-built ID3v2 tags, and the reader driven
/// over a file.
struct AudioStreamFixture: CustomTestStringConvertible, Sendable {
    struct Listing: Decodable, Sendable {
        let kind: String
        let sampleRate: Int
        let channels: Int
        let sourceSamples: Int
        let fileLength: Int
        let audioStart: Int
        let frames: Int
        let priming: Int
        let totalSamples: Int64
        let appleValidFrames: Int64?
        let delay: Int?
        let padding: Int?
    }

    static let cbr = "mp3-lame-cbr"
    static let vbr = "mp3-lame-vbr"
    static let noTag = "mp3-notag"
    static let adtsLC = "adts-lc"
    static let adtsHE = "adts-he"
    static let adtsHEv2 = "adts-hev2"
    static let allNames = [cbr, vbr, noTag, adtsLC, adtsHE, adtsHEv2]
    /// AAC-LC from `ffmpeg`'s own encoder, as the server's converted song is made (Phase 35,
    /// increment 6). Not among `allNames`: its decoder isn't bit-exact after a seek (the noise its
    /// encoder leaves to the decoder is other noise after a reset), so the tests that use it say so.
    static let adtsFF = "adts-ff"

    let name: String
    let data: Data
    let listing: Listing
    var testDescription: String { name }

    var kind: EngineReaderKind { listing.kind == "mp3" ? .mp3 : .adts }
    var fileExtension: String { listing.kind == "mp3" ? "mp3" : "aac" }

    struct Missing: Error { let name: String }

    static func load(_ name: String) throws -> AudioStreamFixture {
        let ext = name.hasPrefix("mp3") ? "mp3" : "aac"
        guard let file = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"),
              let listingFile = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
        else { throw Missing(name: name) }
        let data = try Data(contentsOf: file)
        let listing = try JSONDecoder().decode(Listing.self, from: Data(contentsOf: listingFile))
        guard listing.fileLength == data.count else { throw Missing(name: name) }
        return AudioStreamFixture(name: name, data: data, listing: listing)
    }

    /// The repo's older LAME fixtures (Phase 13): one continuous 2 s tone cut into three parts.
    static func tone(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "mp3", subdirectory: "Fixtures") else { throw Missing(name: name) }
        return try Data(contentsOf: url)
    }
}

enum AudioStreamTestFiles {
    /// An ID3v2.3 tag of `frames` (id, body), unsynchronised never, with `padding` zero bytes.
    static func id3(_ frames: [(String, Data)], padding: Int = 64) -> Data {
        var body = Data()
        for (id, content) in frames {
            body.append(Data(id.utf8))
            body.append(PCMTestFiles.big(UInt64(content.count), 4))
            body.append(contentsOf: [0, 0])
            body.append(content)
        }
        body.append(Data(count: padding))
        let size = body.count
        var tag = Data("ID3".utf8)
        tag.append(contentsOf: [3, 0, 0])
        tag.append(contentsOf: [UInt8(size >> 21 & 0x7F), UInt8(size >> 14 & 0x7F), UInt8(size >> 7 & 0x7F), UInt8(size & 0x7F)])
        tag.append(body)
        return tag
    }

    /// A picture frame's body of `count` pseudo-random bytes (a PNG's head, then noise).
    static func picture(_ count: Int) -> Data {
        var data = Data([0x00]) + Data("image/png".utf8) + Data([0x00, 0x03, 0x00])
        data.append(contentsOf: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var state: UInt32 = 12_345
        for _ in 0..<count {
            state = state &* 1_103_515_245 &+ 12_345
            data.append(UInt8(truncatingIfNeeded: state >> 16))
        }
        return data
    }

    /// A `COMM` frame's body holding iTunes' gapless comment.
    static func iTunSMPB(priming: Int, padding: Int, samples: Int) -> Data {
        let text = String(format: " 00000000 %08X %08X %016X 00000000 00000000", priming, padding, samples)
        return Data([0x00]) + Data("eng".utf8) + Data("iTunSMPB".utf8) + Data([0x00]) + Data(text.utf8)
    }

    /// Apple's own read (`AVAudioFile`, 16 bit): its length, and every sample it gives until its
    /// read stops (for LAME 4.0's CBR file it says 367,152 frames and gives 366,912, then fails
    /// with `eofErr`).
    static func appleRead(_ url: URL) throws -> (frames: Int64, values: [Int32]) {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096) else { throw CocoaError(.featureUnsupported) }
        var values: [Int32] = []
        while file.framePosition < file.length {
            do { try file.read(into: buffer) } catch { break }
            guard buffer.frameLength > 0, let data = buffer.int16ChannelData else { break }
            values += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength) * Int(file.processingFormat.channelCount)).map(Int32.init)
        }
        return (file.length, values)
    }

    /// `data` (an MP3 with a LAME tag in its first frame) with the tag's padding set to `padding`.
    static func lamePadding(_ data: Data, _ padding: Int) throws -> Data {
        var data = data
        let lame = Data("LAME".utf8)
        let at = try #require(data.prefix(2_000).range(of: lame)?.lowerBound)
        data[at + 22] = (data[at + 22] & 0xF0) | UInt8(padding >> 8 & 0x0F)
        data[at + 23] = UInt8(padding & 0xFF)
        return data
    }

    /// `data` (an MP3 whose first frame is a Xing/Info frame with a frame count) with the count set
    /// to `frames`.
    static func xingFrames(_ data: Data, _ frames: Int) throws -> Data {
        var data = data
        let at = try #require(data.prefix(2_000).range(of: Data("Xing".utf8))?.lowerBound ?? data.prefix(2_000).range(of: Data("Info".utf8))?.lowerBound)
        let flags = data[at + 7]
        try #require(flags & 1 == 1, "the frame count is there")
        for i in 0..<4 { data[at + 8 + i] = UInt8(frames >> (24 - 8 * i) & 0xFF) }
        return data
    }

    /// The frames of an MP3 or ADTS file through a source that looks still arriving
    /// (`ArrivingByteSource`: nothing counted at the open), decoded from `sample`.
    static func decodeAsStream(
        _ url: URL, kind: EngineReaderKind, from sample: Int64 = 0, count: Int64 = .max
    ) async throws -> (track: EngineTrack, layout: EngineAudioStreamLayout, first: Int64?, values: [Int32]) {
        let source = try ArrivingByteSource(url)
        do {
            let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: kind, readAhead: 0)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: kind), header: layout)
            let (first, values) = try await EngineTrackDriver.decode(track, from: sample, count: count)
            await source.close()
            return (track, layout, first, values)
        } catch {
            await source.close()
            throw error
        }
    }

    // MARK: - Tags at a file's end

    static func little32(_ value: Int) -> Data { PCMTestFiles.little(UInt64(value), 4) }

    /// An APE tag of one item whose value is `value` (key `Cover Art (Front)`), its footer last,
    /// with a header first when `header`; version 2000 (APEv2) or 1000 (APEv1, never a header).
    static func ape(_ value: Data, header: Bool, version: Int = 2_000) -> Data {
        let items = little32(value.count) + little32(0) + Data("Cover Art (Front)".utf8) + Data([0]) + value
        func block(isHeader: Bool) -> Data {
            var flags = header ? 1 << 31 : 0
            if isHeader { flags |= 1 << 29 }
            return Data("APETAGEX".utf8) + little32(version) + little32(items.count + 32) + little32(1) + little32(flags) + Data(count: 8)
        }
        return (header ? block(isHeader: true) : Data()) + items + block(isHeader: false)
    }

    /// Lyrics3 v2: `LYRICSBEGIN`, the fields, their size in 6 digits, `LYRICS200`.
    static func lyrics3v2(_ fields: Data) -> Data {
        let block = Data("LYRICSBEGIN".utf8) + fields
        return block + Data(String(format: "%06d", block.count).utf8) + Data("LYRICS200".utf8)
    }

    /// Lyrics3 v1: `LYRICSBEGIN`, at most 5,089 bytes of text, `LYRICSEND`.
    static func lyrics3v1(_ text: Data) -> Data { Data("LYRICSBEGIN".utf8) + text + Data("LYRICSEND".utf8) }

    static func id3v1() -> Data { Data("TAG".utf8) + Data(repeating: 0x20, count: 125) }
    static func id3v1Extended() -> Data { Data("TAG+".utf8) + Data(repeating: 0x20, count: 223) }

    /// `count` bytes of text that look like a tag's (letters).
    static func letters(_ count: Int) -> Data { Data(repeating: 0x41, count: count) }

    static func text(_ value: String) -> Data { Data([0x00]) + Data(value.utf8) }

    /// The file at `url` through a `LocalFileSource` (or `wrap` of it) and the reader of `kind`,
    /// decoded from `sample` (at most `count` samples per channel; all by default).
    static func decode(
        _ url: URL, kind: EngineReaderKind, from sample: Int64 = 0, count: Int64 = .max, readAhead: Int = 0
    ) async throws -> (track: EngineTrack, layout: EngineAudioStreamLayout, first: Int64?, values: [Int32]) {
        let source = try LocalFileSource(url: url)
        do {
            let layout = try await EngineAudioStreamReader.readLayout(from: source, kind: kind, readAhead: readAhead)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: kind), header: layout)
            let (first, values) = try await EngineTrackDriver.decode(track, from: sample, count: count)
            await source.close()
            return (track, layout, first, values)
        } catch {
            await source.close()
            throw error
        }
    }

    /// The values of `values` (left and right in turn) for samples `range`, as `[Int32]`.
    static func slice(_ values: [Int32], _ range: Range<Int64>, channels: Int = 2) -> [Int32] {
        Array(values[Int(range.lowerBound) * channels..<min(values.count, Int(range.upperBound) * channels)])
    }

    /// The largest difference between two lists of samples of the same length; nil when the
    /// lengths differ.
    static func largestDifference(_ a: [Int32], _ b: [Int32]) -> Int32? {
        guard a.count == b.count else { return nil }
        return zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) }
    }
}

/// A local file whose snapshot says it is still arriving (every byte there, but not complete), so
/// the open counts no frames ahead, as for a stream; it records what is read. With
/// `nothingArrived` its snapshot says no byte has arrived yet (every read is still served at
/// once), so a header walk asks for exactly the bytes it needs and they can be counted.
actor ArrivingByteSource: EngineByteSource {
    let inner: LocalFileSource
    let length: Int64
    let nothingArrived: Bool
    private(set) var reads: [Range<Int64>] = []

    init(_ url: URL, nothingArrived: Bool = false) throws {
        inner = try LocalFileSource(url: url)
        length = Int64((try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int) ?? 0)
        self.nothingArrived = nothingArrived
    }

    func read(_ range: Range<Int64>, reachAhead: Int64?) async throws -> Data {
        reads.append(range)
        return try await inner.read(range, reachAhead: reachAhead)
    }

    nonisolated var snapshot: EngineByteSnapshot {
        EngineByteSnapshot(
            totalLength: length, cachedRanges: nothingArrived ? [] : [0..<length], bytesReceived: length, bytesFromNetwork: 0, requestCount: 0,
            isFetching: false, isComplete: false, lastFailure: nil, retryCount: 0, pendingRetryDelay: nil, lastDataAt: nil
        )
    }

    func setFilling(_ enabled: Bool) {}
    func close() { Task { [inner] in await inner.close() } }
}
