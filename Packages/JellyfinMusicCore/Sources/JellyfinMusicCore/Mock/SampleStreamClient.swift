import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Playback for the fixture library (previews, UI tests, `-FinMusicMockLibrary`): each song
/// plays a short generated tone from a local file, so no server is involved. File names
/// come from validated item IDs only.
struct SampleStreamClient: StreamClient {
    static let clipSeconds: Double = 20
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    var serverID: String? { nil }

    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
        guard JellyfinID.isValid(track.id) else { throw ConnectionError.invalidResponse }
        let url = directory.appending(path: "\(track.id.lowercased()).caf")
        if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            // A different pitch per track number, so songs are easy to tell apart by ear.
            let semitone = Double((track.trackNumber ?? 0) % 12)
            try Self.writeTone(to: url, frequency: 220 * pow(2, semitone / 12), seconds: Self.clipSeconds)
        }
        return StreamSource(trackID: track.id, url: url, delivery: .local)
    }

    /// Generated artwork for songs with an image tag: a square in a color picked from the
    /// album ID, so the player's artwork can be checked without a server.
    func artwork(for track: Track, size: ArtworkRequest.Size) async throws -> Data? {
        guard let request = track.artwork.request(serverID: LibraryScope.sample.serverID, size: size) else { return nil }
        return try await artwork(request)
    }

    /// Fixture lyrics, timed to the 20 s clip: synced for track 1 of an album (every other
    /// line with enhanced-LRC word timings, 0.25 s apart), plain text for track 2, none for the
    /// others (the missing state).
    func lyrics(for track: Track) async throws -> Lyrics? {
        switch track.trackNumber {
        case 1:
            func stamp(_ seconds: Double) -> String { String(format: "%02d:%05.2f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60)) }
            let lines = (0..<8).map { index in
                let start = 1.5 + Double(index) * 2
                let text = "Sample line \(index + 1) of \(track.title)"
                guard index.isMultiple(of: 2) else { return "[\(stamp(start))]\(text)" }
                let words = text.split(separator: " ").enumerated().map { "<\(stamp(start + Double($0.offset) * 0.25))>\($0.element)" }
                return "[\(stamp(start))]" + words.joined(separator: " ")
            }
            return LRCParser.parse((lines + ["[00:17.50]"]).joined(separator: "\n"), source: .server)
        case 2:
            return LRCParser.parse("First verse of \(track.title)\nIt has no timing\n\nSecond verse\nStill plain text", source: .server)
        default:
            return nil
        }
    }

    /// The same for any item with an image tag (albums, artists, playlists).
    func artwork(_ request: ArtworkRequest) async throws -> Data? {
        let size = request.size
        let seed = request.itemID.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let hue = CGFloat(seed % 360) / 360
        let pixels = size.rawValue
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let (r, g, b) = Self.rgb(hue: hue)
        context.setFillColor(red: r, green: g, blue: b, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.35)
        context.fillEllipse(in: CGRect(x: pixels / 4, y: pixels / 4, width: pixels / 2, height: pixels / 2))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A saturated color for a hue in 0..<1.
    private static func rgb(hue: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        func channel(_ offset: CGFloat) -> CGFloat {
            let k = (offset + hue * 6).truncatingRemainder(dividingBy: 6)
            return 0.75 - 0.5 * max(0, min(k, 4 - k, 1))
        }
        return (channel(5), channel(3), channel(1))
    }

    /// A quiet sine tone with short fades, as 16-bit mono PCM in CAF. Written to a temporary
    /// name and moved into place, so a reader never sees half a file.
    static func writeTone(to url: URL, frequency: Double, seconds: Double, sampleRate: Double = 22_050) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = url.deletingLastPathComponent().appending(path: UUID().uuidString + ".partial.caf")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw ConnectionError.invalidResponse
        }
        let frames = AVAudioFrameCount(seconds * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let samples = buffer.floatChannelData?[0] else {
            throw ConnectionError.invalidResponse
        }
        buffer.frameLength = frames
        let fade = Int(0.02 * sampleRate)
        for frame in 0..<Int(frames) {
            let envelope = min(1, Double(min(frame, Int(frames) - 1 - frame)) / Double(fade))
            samples[frame] = Float(0.2 * envelope * sin(2 * .pi * frequency * Double(frame) / sampleRate))
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let file = try AVAudioFile(forWriting: partial, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try? FileManager.default.removeItem(at: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: url)
        }
    }
}

extension SampleLibrarySource: PlaybackSourceProvider {
    public func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient {
        SampleStreamClient(directory: FileManager.default.temporaryDirectory.appending(path: "FinMusicSampleAudio", directoryHint: .isDirectory))
    }
}

/// Downloads for the fixture library (UI tests, `-FinMusicMockLibrary`): the "server file" of
/// a song is its generated tone, fetched through the real transport from a `file:` URL, then
/// verified and committed like any download. No network involved.
struct SampleDownloadSource: DownloadSource {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    var serverID: String { LibraryScope.sample.serverID }

    func audioRequest(for track: Track, quality: AudioQuality, forceTranscode: Bool) throws -> DownloadRequest {
        let source = try SampleStreamClient(directory: directory).source(for: track, startAt: 0, forceTranscode: false)
        return DownloadRequest(request: URLRequest(url: source.url), expectedDuration: SampleStreamClient.clipSeconds,
                               isTranscode: false, quality: .original)
    }

    func artworkRequest(itemID: String, tag: String?) throws -> URLRequest? { nil }

}

extension SampleLibrarySource: DownloadSourceProvider {
    public func downloadSource(for scope: LibraryScope) async throws -> any DownloadSource {
        SampleDownloadSource(directory: FileManager.default.temporaryDirectory.appending(path: "FinMusicSampleAudio", directoryHint: .isDirectory))
    }
}
