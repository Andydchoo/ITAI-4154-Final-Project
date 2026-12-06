import AVFoundation
import Foundation

/// What a downloaded file turned out to be.
public enum AudioFileSignature: String, Sendable, Equatable, CaseIterable {
    case mp4, flac, mp3, wav, aiff, caf, adts, ogg
    /// An HLS playlist (`#EXTM3U`): never a download.
    case hlsPlaylist
    /// HTML, JSON or other text: an error page, never audio.
    case text
    case unknown

    /// Sniffs the first bytes of a file. Content types from the server aren't trusted alone
    /// (12.1.0 labels a MOV/AAC file `audio/flac`).
    public static func sniff(_ data: Data) -> AudioFileSignature {
        let bytes = [UInt8](data.prefix(16))
        func starts(_ text: String, at offset: Int = 0) -> Bool {
            let pattern = Array(text.utf8)
            return bytes.count >= offset + pattern.count && Array(bytes[offset..<offset + pattern.count]) == pattern
        }
        if starts("#EXTM3U") { return .hlsPlaylist }
        if starts("ftyp", at: 4) { return .mp4 }
        if starts("fLaC") { return .flac }
        if starts("ID3") { return .mp3 }
        if starts("RIFF") { return .wav }
        if starts("FORM") { return .aiff }
        if starts("caff") { return .caf }
        if starts("OggS") { return .ogg }
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] & 0xF6 == 0xF0 { return .adts }
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] & 0xE0 == 0xE0 { return .mp3 }
        let trimmed = bytes.drop { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D || $0 == 0xEF || $0 == 0xBB || $0 == 0xBF }
        if let first = trimmed.first, first == UInt8(ascii: "<") || first == UInt8(ascii: "{") || first == UInt8(ascii: "[") {
            return .text
        }
        return .unknown
    }
}

/// A file that passed verification.
public struct VerifiedAudio: Equatable, Sendable {
    /// Seconds, as AVFoundation reports them for the file.
    public let duration: Double
    public let signature: AudioFileSignature

    public init(duration: Double, signature: AudioFileSignature) {
        self.duration = duration
        self.signature = signature
    }
}

enum AudioVerificationError: Error, Equatable, Sendable {
    /// The response was an HLS playlist; downloads must be single files.
    case hlsPlaylist
    /// Not audio (an error page, an empty file, an unknown format).
    case notAudio
    /// AVFoundation can't open or decode it.
    case undecodable
    /// It decodes, but its length doesn't match the song (e.g. a cut-off transfer).
    case durationMismatch(expected: Double, actual: Double)
    /// Decoding from the middle of the file failed, so seeking wouldn't work offline.
    case notSeekable
}

/// Checks a downloaded file before it's committed. Transcodes may arrive without a
/// `Content-Length`, so the size alone proves nothing: the file must open as audio, its
/// duration must be close to the song's `RunTimeTicks`, and decoding must work from the
/// middle (what an offline seek needs).
public protocol AudioFileVerifying: Sendable {
    func verify(_ file: URL, expectedDuration: Double?) async throws -> VerifiedAudio
}

/// The real check, with AVFoundation, on the file alone (no network).
public struct AVFoundationAudioVerifier: AudioFileVerifying {
    /// Allowed difference between the file's and the server's duration: the larger of
    /// `absoluteTolerance` and `relativeTolerance` of the song.
    public var absoluteTolerance: Double = 3
    public var relativeTolerance: Double = 0.03

    public init() {}

    public func verify(_ file: URL, expectedDuration: Double?) async throws -> VerifiedAudio {
        let handle = try FileHandle(forReadingFrom: file)
        let head = try handle.read(upToCount: 64) ?? Data()
        try handle.close()
        let signature = AudioFileSignature.sniff(head)
        switch signature {
        case .hlsPlaylist: throw AudioVerificationError.hlsPlaylist
        case .text, .unknown: throw AudioVerificationError.notAudio
        default: break
        }

        let asset = AVURLAsset(url: file)
        let tracks: [AVAssetTrack]
        let time: CMTime
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
            time = try await asset.load(.duration)
        } catch {
            throw AudioVerificationError.undecodable
        }
        let duration = time.seconds
        guard let track = tracks.first, duration.isFinite, duration > 0 else {
            throw AudioVerificationError.undecodable
        }
        if let expected = expectedDuration, expected > 0 {
            let tolerance = max(absoluteTolerance, expected * relativeTolerance)
            if abs(duration - expected) > tolerance {
                throw AudioVerificationError.durationMismatch(expected: expected, actual: duration)
            }
        }
        // Decode a moment from the start and from the middle.
        guard try Self.decodes(asset: asset, track: track, from: 0, seconds: min(1, duration)) else {
            throw AudioVerificationError.undecodable
        }
        let middle = duration / 2
        guard try Self.decodes(asset: asset, track: track, from: middle, seconds: min(1, duration - middle)) else {
            throw AudioVerificationError.notSeekable
        }
        return VerifiedAudio(duration: duration, signature: signature)
    }

    /// Whether decoding `seconds` of PCM from `start` produces any audio.
    static func decodes(asset: AVAsset, track: AVAssetTrack, from start: Double, seconds: Double) throws -> Bool {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            return false
        }
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 44_100),
            duration: CMTime(seconds: max(seconds, 0.05), preferredTimescale: 44_100)
        )
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        guard reader.startReading() else { return false }
        var frames = 0
        while let buffer = output.copyNextSampleBuffer() {
            frames += CMSampleBufferGetNumSamples(buffer)
        }
        let ok = reader.status != .failed && frames > 0
        reader.cancelReading()
        return ok
    }
}
