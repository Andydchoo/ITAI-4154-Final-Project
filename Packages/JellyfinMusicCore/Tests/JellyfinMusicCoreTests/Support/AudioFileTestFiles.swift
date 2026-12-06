import AudioToolbox
import AVFoundation
import Foundation
@testable import JellyfinMusicCore
import Testing

/// The generated MP4-family and CAF files of `scripts/make_mp4_fixtures.py` (Phase 35, increment
/// 5b) with what the script recorded about them (`Fixtures/<name>.json`).
struct AudioFileFixture: CustomTestStringConvertible, Sendable {
    struct Listing: Decodable, Sendable {
        let container: String
        let sampleRate: Int
        let channels: Int
        let bits: Int
        let sourceSamples: Int64
        let fileLength: Int
        let boxes: [String]?
        let moovAtEnd: Bool?
        let appleValidFrames: Int64?
        let applePriming: Int64?
    }

    static let afAAC = "m4a-af-aac"
    static let ffAACEnd = "m4a-ff-aac-end"
    static let ffAACFast = "m4a-ff-aac-fast"
    static let afHE = "m4a-af-he"
    /// HE-AAC v2: a mono base layer at 22.05 kHz, decoded as stereo at 44.1 kHz.
    static let afHEv2 = "m4a-af-hev2"
    static let afALAC16 = "m4a-af-alac16"
    static let afALAC24 = "m4a-af-alac24"
    static let ffALAC = "m4a-ff-alac"
    /// Two sound tracks (the signal, then silence), their packets in turn in `mdat`.
    static let twoTracks = "m4a-ff-two-tracks"
    static let chapters = "m4b-ff-chapters"
    static let mp4 = "mp4-ff-aac"
    static let mov = "mov-ff-aac"
    /// A picture track (two frames of 32 × 32) before the sound track, as MP4 and as QuickTime.
    static let videoMP4 = "mp4-ff-video"
    static let videoMOV = "mov-ff-video"
    /// Six channels (5.1 AAC, `moov` after `mdat`), which the reader plays since Phase 36.
    static let surround = "m4a-ff-aac-51"
    static let cafAAC = "caf-af-aac"
    static let cafALAC = "caf-af-alac"
    /// `ffmpeg`'s CAF with Apple Lossless: its packet table after its audio.
    static let ffCAF = "caf-ff-alac"
    /// Every file Apple's own file reading (`AVAudioFile`) reads: all but the MOV.
    static let appleReadable = [afAAC, ffAACEnd, ffAACFast, afHE, afHEv2, afALAC16, afALAC24, ffALAC, twoTracks, chapters, mp4, videoMP4,
                                cafAAC, cafALAC, ffCAF]
    static let allNames = appleReadable + [mov, videoMOV]

    let name: String
    let data: Data
    let listing: Listing
    var testDescription: String { name }

    var fileExtension: String { listing.container }
    var kind: EngineReaderKind { listing.container == "caf" ? .caf : .mp4 }
    /// HE-AAC (v1 and v2): `afinfo` counts at the base layer's rate, half the decoded one.
    var isHighEfficiency: Bool { name == Self.afHE || name == Self.afHEv2 }
    /// The playable samples: `afinfo`'s valid frames (HE-AAC's doubled), or every sample the
    /// encoder was given.
    var totalSamples: Int64 { listing.appleValidFrames.map { isHighEfficiency ? $0 * 2 : $0 } ?? listing.sourceSamples }
    /// 16, or 32 for 24-bit Apple Lossless.
    var outputBits: Int { listing.bits == 24 ? 32 : 16 }
    /// The decoded samples before the first playable one: `afinfo`'s priming (HE-AAC's doubled).
    var priming: Int64 { (listing.applePriming ?? 0) * (isHighEfficiency ? 2 : 1) }

    struct Missing: Error { let name: String }

    static func load(_ name: String) throws -> AudioFileFixture {
        let ext = String(name.prefix(while: { $0 != "-" }))
        guard let file = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"),
              let listingFile = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
        else { throw Missing(name: name) }
        let data = try Data(contentsOf: file)
        let listing = try JSONDecoder().decode(Listing.self, from: Data(contentsOf: listingFile))
        guard listing.fileLength == data.count else { throw Missing(name: name) }
        return AudioFileFixture(name: name, data: data, listing: listing)
    }

    func write(in folder: URL, name: String? = nil) throws -> URL {
        let url = folder.appending(path: "\(name ?? self.name).\(fileExtension)")
        try data.write(to: url)
        return url
    }
}

enum AudioFileTestFiles {
    /// The file at `url` through the reader of `kind` (its own open, as the output's), from a
    /// `LocalFileSource`, decoded from `sample` (at most `count` samples per channel).
    static func decode(
        _ url: URL, kind: EngineReaderKind, from sample: Int64 = 0, count: Int64 = .max
    ) async throws -> (track: EngineTrack, header: any EngineTrackHeader, first: Int64?, values: [Int32]) {
        let source = try LocalFileSource(url: url)
        do {
            let header = try await kind.open(source, filling: true)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: kind), header: header)
            let (first, values) = try await EngineTrackDriver.decode(track, from: sample, count: count)
            await source.close()
            return (track, header, first, values)
        } catch {
            await source.close()
            throw error
        }
    }

    /// Apple's own read of the file at `url` in `bits` (16 or 32), every sample it gives.
    static func appleRead(_ url: URL, bits: Int) throws -> (frames: Int64, values: [Int32]) {
        bits == 16 ? try AudioStreamTestFiles.appleRead(url) : try PCMTestFiles.appleRead(url, bits: 32)
    }

    // MARK: - Files made for a test

    /// `seconds` of 16-bit Apple Lossless in an M4A, written by `AVAudioFile` (`PCMTestFiles`'
    /// signal, a tone and noise: about 160 KB a second, so a file of megabytes in a tenth of a
    /// second). `AVAudioFile` puts `moov` first, then a `free` box of some 18 KB, then `mdat`.
    static func writeAppleLossless(_ url: URL, seconds: Int, rate: Double = 44_100) throws {
        try PCMTestFiles.write(url, settings: PCMTestFiles.appleLosslessSettings(rate: rate), frames: seconds * Int(rate), rate: rate)
    }

    /// The top-level boxes of an MP4 file: type, offset, size (32-bit sizes only).
    static func boxes(_ file: Data) -> [(type: String, offset: Int, size: Int)] {
        var out: [(String, Int, Int)] = []
        var at = 0
        while at + 8 <= file.count {
            let size = file.subdata(in: at..<at + 4).reduce(0) { $0 << 8 | Int($1) }
            guard size >= 8, at + size <= file.count else { break }
            out.append((String(decoding: file.subdata(in: at + 4..<at + 8), as: UTF8.self), at, size))
            at += size
        }
        return out
    }

    /// The types of an MP4 file's top-level boxes, in order.
    static func boxTypes(_ file: Data) -> [String] { boxes(file).map { $0.type } }

    /// The types of a CAF file's chunks, in order.
    static func chunkTypes(_ file: Data) -> [String] { chunks(file).map { $0.type } }

    /// `file` (an MP4 with `moov` before `mdat`) with its `moov` at the end: a copy of it appended,
    /// the first one left in place as a `free` box, so that no byte of the audio moves (the sample
    /// table's offsets are from the file's start).
    static func movingMovieToTheEnd(_ file: Data) throws -> Data {
        let moov = try #require(boxes(file).first { $0.type == "moov" })
        var out = file
        out.replaceSubrange(moov.offset + 4..<moov.offset + 8, with: Data("free".utf8))
        out.append(file.subdata(in: moov.offset..<moov.offset + moov.size))
        return out
    }

    /// The chunks of a CAF file after its 8-byte head: type, offset, the body's size.
    static func chunks(_ file: Data) -> [(type: String, offset: Int, size: Int)] {
        var out: [(String, Int, Int)] = []
        var at = 8
        while at + 12 <= file.count {
            let size = file.subdata(in: at + 4..<at + 12).reduce(0) { $0 << 8 | Int($1) }
            guard size >= 0, at + 12 + size <= file.count else { break }
            out.append((String(decoding: file.subdata(in: at..<at + 4), as: UTF8.self), at, size))
            at += 12 + size
        }
        return out
    }

    /// `file` (a CAF with its packet table before its audio) with the `pakt` chunk moved to the
    /// end, as `ffmpeg` writes a CAF.
    static func movingPacketTableToTheEnd(_ file: Data) throws -> Data {
        let all = chunks(file)
        let pakt = try #require(all.first { $0.type == "pakt" })
        let data = try #require(all.last)
        try #require(data.type == "data" && data.offset + 12 + data.size == file.count && pakt.offset < data.offset)
        let table = file.subdata(in: pakt.offset..<pakt.offset + 12 + pakt.size)
        var out = file
        out.removeSubrange(pakt.offset..<pakt.offset + 12 + pakt.size)
        out.append(table)
        return out
    }

    /// `file` (an MP4 with Apple Lossless and no packet table, `ffmpeg`'s) with its media time scale
    /// one more than it is: then nothing gives the reader a total (`stts` counts in that scale),
    /// and its open says every packet's samples.
    static func withoutATotal(_ file: Data) throws -> Data {
        var out = file
        let mdhd = try #require(file.range(of: Data("mdhd".utf8)))
        // Version and flags, two times, then the time scale.
        let scale = mdhd.upperBound + 12..<mdhd.upperBound + 16
        let value = file.subdata(in: scale).reduce(0) { $0 << 8 | UInt64($1) }
        out.replaceSubrange(scale, with: PCMTestFiles.big(value + 1, 4))
        return out
    }

    /// `file` with the first box of type `from` renamed to `to` (the same length).
    static func renamingBox(_ file: Data, _ from: String, to: String) throws -> Data {
        let box = try #require(boxes(file).first { $0.type == from })
        var out = file
        out.replaceSubrange(box.offset + 4..<box.offset + 8, with: Data(to.utf8))
        return out
    }

    /// `file` with the first `find` in it replaced by `with` (the same length).
    static func replacing(_ file: Data, _ find: String, with: String) throws -> Data {
        let range = try #require(file.range(of: Data(find.utf8)))
        try #require(find.utf8.count == with.utf8.count)
        var out = file
        out.replaceSubrange(range, with: Data(with.utf8))
        return out
    }

    /// Where packet `packet` of the file at `url` begins in it, by Apple's random-access file
    /// reading (`AudioFile`, not the stream parser the reader uses): the packet's bytes, found in
    /// the file's. Nil when they aren't found exactly once.
    static func packetOffset(_ url: URL, packet: Int64) throws -> Int64? {
        var opened: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &opened) == noErr, let file = opened else { return nil }
        defer { AudioFileClose(file) }
        var largest: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioFileGetProperty(file, kAudioFilePropertyMaximumPacketSize, &size, &largest) == noErr, largest > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: Int(largest))
        var bytes = largest
        var count: UInt32 = 1
        var description = AudioStreamPacketDescription()
        guard AudioFileReadPacketData(file, false, &bytes, &description, packet, &count, &buffer) == noErr, count == 1, bytes > 0 else { return nil }
        let data = try Data(contentsOf: url)
        let needle = Data(buffer.prefix(Int(bytes)))
        guard let found = data.range(of: needle), data.range(of: needle, in: found.lowerBound + 1..<data.count) == nil else { return nil }
        return Int64(found.lowerBound)
    }
}
