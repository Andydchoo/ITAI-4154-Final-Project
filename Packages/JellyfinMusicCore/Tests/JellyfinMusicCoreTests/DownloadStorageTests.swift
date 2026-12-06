import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

@Suite("Download storage, file names and verification")
struct DownloadStorageTests {
    let scope = DownloadHarness.scope

    // MARK: - File names and paths

    @Test func relativePathsComeFromIDsOnly() {
        let track = DownloadHarness.track(1)
        let path = DownloadLocation.relativePath(partition: .pinned, scope: scope, itemID: track, fileExtension: "flac")
        #expect(path == "Pinned/\(scope.serverID)/\(scope.userID)/\(track).flac")
        #expect(DownloadLocation.relativePath(partition: .cache, scope: scope, itemID: track, fileExtension: "m4a")
            == "SmartCache/\(scope.serverID)/\(scope.userID)/\(track).m4a")
        // GUID-style IDs are normalized.
        let guid = "ABCDEF01-2345-6789-ABCD-EF0123456789"
        #expect(DownloadLocation.relativePath(partition: .pinned, scope: scope, itemID: guid, fileExtension: "mp3")?
            .hasSuffix("/abcdef0123456789abcdef0123456789.mp3") == true)
    }

    @Test func hostileNamesAreRefusedOrHashed() {
        for bad in ["../../etc/passwd", "a/b", "", "song.flac", "x\u{0}y", String(repeating: "a", count: 65), "Ünïcode"] {
            #expect(DownloadLocation.relativePath(partition: .pinned, scope: scope, itemID: bad, fileExtension: "flac") == nil, "\(bad)")
        }
        for ext in ["exe", "", "../flac", "FLAC", "flac/x", "ogg", "m3u8"] {
            #expect(DownloadLocation.relativePath(partition: .pinned, scope: scope, itemID: DownloadHarness.track(1), fileExtension: ext) == nil, "\(ext)")
        }
        // A scope that isn't plain hex is hashed into fixed-length components.
        let hostile = LibraryScope(serverID: "../../x", userID: "u/../../y")
        let path = DownloadLocation.relativePath(partition: .pinned, scope: hostile, itemID: DownloadHarness.track(1), fileExtension: "flac")!
        #expect(!path.contains(".."))
        #expect(path.split(separator: "/").count == 4)
        #expect(path.split(separator: "/")[1].count == 64)
    }

    @Test func storedPathsOnlyResolveInsideThePartitions() throws {
        let directory = try TemporaryDirectory()
        let location = DownloadLocation(baseDirectory: directory.url)
        #expect(location.resolve("Pinned/a/b/c.flac")?.path(percentEncoded: false) == directory.url.appending(path: "Pinned/a/b/c.flac").path(percentEncoded: false))
        for bad in ["/etc/passwd", "Pinned/../../x", "Pinned/./x", "Pinned//x", "Other/x.flac", "Library/a.sqlite",
                    "Staging/x", "Pinned", "SmartCache/a\\b", ""] {
            #expect(location.resolve(bad) == nil, "\(bad)")
        }
        #expect(DownloadLocation.partition(of: "SmartCache/a/b/c.m4a") == .cache)
        #expect(DownloadLocation.partition(of: "Pinned/a/b/c.m4a") == .pinned)
        #expect(DownloadLocation.partition(of: "Library/x") == nil)
    }

    @Test func rootsAreExcludedFromBackupAtEveryLaunch() throws {
        let directory = try TemporaryDirectory()
        let location = DownloadLocation(baseDirectory: directory.url.appending(path: "JellyfinMusic"))
        try location.prepareRoots()
        for partition in DownloadPartition.allCases {
            let values = try location.root(partition).resourceValues(forKeys: [.isExcludedFromBackupKey])
            #expect(values.isExcludedFromBackup == true)
        }
        // Something (a restore) cleared the flag: the next launch sets it again. (Reading it
        // back right after clearing isn't checked: macOS reports temporary folders as
        // excluded anyway.)
        var pinned = location.root(.pinned)
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try pinned.setResourceValues(values)
        try location.prepareRoots()
        pinned.removeAllCachedResourceValues()
        #expect(try pinned.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        // Never under Caches.
        #expect(!location.root(.cache).path().contains("/Caches/"))
        #expect(location.root(.pinned).lastPathComponent == "Pinned")
        #expect(location.root(.cache).lastPathComponent == "SmartCache")
    }

    @Test func applicationSupportIsTheBase() throws {
        let location = try DownloadLocation.applicationSupport()
        #expect(location.baseDirectory.path(percentEncoded: false).contains("Application Support/JellyfinMusic"))
    }

    @Test func aVersion2DatabaseGainsTheDownloadTablesAndKeepsItsLibrary() async throws {
        let directory = try TemporaryDirectory()
        try directory.location.prepare(for: scope)
        let url = directory.location.databaseURL(for: scope)
        do {
            // A database as Phase 04 left it: schema v2, one song, a sync watermark.
            let v2 = try SQLiteConnection(url: url)
            for migration in LibrarySchema.migrations where migration.version <= 2 {
                try v2.execute(migration.sql)
            }
            try v2.setUserVersion(2)
            try v2.run("INSERT INTO track(id, title, sort_name, artist_name, container) VALUES(?, 'Song', 'Song', 'Artist', 'flac')",
                       [.text(DownloadHarness.track(1))])
            try v2.run("INSERT INTO meta(key, value) VALUES('watermark', '1000'), ('lastSync', '1000')")
        }
        #expect(LibrarySchema.migrations.map(\.version).prefix(5) == [1, 2, 3, 4, 5], "append-only")
        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try SQLiteConnection(url: url).userVersion == LibrarySchema.currentVersion)
        // v3 kept the watermark; v5 (Phase 16) drops it so the next sync fills composers.
        #expect(try await store.writer.syncState().watermark == nil)
        #expect(try await store.writer.syncState().lastSync != nil)
        #expect(try await store.reader.songs(offset: 0, limit: 10).map(\.container) == ["flac"])
        #expect(try await store.reader.downloadsSnapshot() == DownloadsSnapshot())
        // The download manager's own connection opens on it.
        _ = try DownloadDatabase(url: url)
    }

    // MARK: - Sniffing and extensions

    @Test func filesAreRecognizedByTheirBytes() {
        func sniff(_ bytes: [UInt8]) -> AudioFileSignature { AudioFileSignature.sniff(Data(bytes)) }
        #expect(AudioFileSignature.sniff(Data("#EXTM3U\n#EXT-X-VERSION:3".utf8)) == .hlsPlaylist)
        #expect(AudioFileSignature.sniff(FakeDownloadTransport.m4a) == .mp4)
        #expect(AudioFileSignature.sniff(FakeDownloadTransport.flac) == .flac)
        #expect(AudioFileSignature.sniff(Data("ID3\u{3}".utf8)) == .mp3)
        #expect(sniff([0xFF, 0xFB, 0x90, 0x00]) == .mp3)
        #expect(sniff([0xFF, 0xF1, 0x50, 0x80]) == .adts)
        #expect(AudioFileSignature.sniff(Data("RIFF....WAVE".utf8)) == .wav)
        #expect(AudioFileSignature.sniff(Data("caff".utf8)) == .caf)
        #expect(AudioFileSignature.sniff(Data("OggS".utf8)) == .ogg)
        #expect(AudioFileSignature.sniff(Data("<!DOCTYPE html>".utf8)) == .text)
        #expect(AudioFileSignature.sniff(Data("{\"error\":1}".utf8)) == .text)
        #expect(AudioFileSignature.sniff(Data()) == .unknown)
        #expect(AudioFileExtension.forSignature(.mp4) == "m4a")
        #expect(AudioFileExtension.forSignature(.adts) == "aac")
        #expect(AudioFileExtension.forSignature(.ogg) == nil)
        #expect(AudioFileExtension.forSignature(.hlsPlaylist) == nil)
        for signature in AudioFileSignature.allCases {
            if let ext = AudioFileExtension.forSignature(signature) { #expect(AudioFileExtension.allowed.contains(ext)) }
        }
    }

    // MARK: - AVFoundation verification (real files, no network)

    @Test func realAudioPassesAndAWrongLengthFails() async throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appending(path: "tone.caf")
        try SampleStreamClient.writeTone(to: file, frequency: 440, seconds: 6)
        let verified = try await AVFoundationAudioVerifier().verify(file, expectedDuration: 6)
        #expect(abs(verified.duration - 6) < 0.1)
        #expect(verified.signature == .caf)
        await #expect(throws: AudioVerificationError.self) {
            try await AVFoundationAudioVerifier().verify(file, expectedDuration: 60)
        }
        // Unknown expected length: only playability is checked.
        _ = try await AVFoundationAudioVerifier().verify(file, expectedDuration: nil)
    }

    @Test func aTranscodeLikeM4AIsVerifiedAndACutOffOneIsNot() async throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appending(path: "song.m4a")
        try Self.writeAAC(to: file, seconds: 8)
        let verified = try await AVFoundationAudioVerifier().verify(file, expectedDuration: 8)
        #expect(verified.signature == .mp4)
        #expect(abs(verified.duration - 8) < 0.2)

        // The first 40 % of the file, as an interrupted transfer would leave it.
        let data = try Data(contentsOf: file)
        let cut = directory.url.appending(path: "cut.m4a")
        try data.prefix(data.count * 4 / 10).write(to: cut)
        await #expect(throws: AudioVerificationError.self) {
            try await AVFoundationAudioVerifier().verify(cut, expectedDuration: 8)
        }
    }

    @Test func playlistsErrorPagesAndEmptyFilesAreRejected() async throws {
        let directory = try TemporaryDirectory()
        let cases: [(String, Data, AudioVerificationError)] = [
            ("main.m4a", Data("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8\n".utf8), .hlsPlaylist),
            ("error.m4a", Data("<html><body>500</body></html>".utf8), .notAudio),
            ("empty.m4a", Data(), .notAudio),
            ("noise.flac", Data("fLaC".utf8) + Data(repeating: 7, count: 500), .undecodable),
        ]
        for (name, data, expected) in cases {
            let file = directory.url.appending(path: name)
            try data.write(to: file)
            await #expect(throws: expected, "\(name)") {
                try await AVFoundationAudioVerifier().verify(file, expectedDuration: 10)
            }
        }
    }

    /// AAC in an MP4 container (what `stream.m4a` delivers), from a generated tone.
    static func writeAAC(to url: URL, seconds: Double) throws {
        let sampleRate = 44_100.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<2 {
            let samples = buffer.floatChannelData![channel]
            for frame in 0..<Int(frames) { samples[frame] = Float(0.2 * sin(2 * .pi * 330 * Double(frame) / sampleRate)) }
        }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
                                       AVEncoderBitRateKey: 128_000]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
    }

    // MARK: - Real transport (URLSession) against a loopback server

    @Test func urlSessionTransportDownloadsIntoStagingWithTheHeader() async throws {
        let directory = try TemporaryDirectory()
        let server = try LoopbackHTTPServer()
        let base = try await server.start()
        defer { server.stop() }
        let body = FakeDownloadTransport.flac + Data(repeating: 1, count: 200_000)
        server.serve("/Audio/x/stream", .init(data: body, contentType: "audio/flac"))
        server.requireAuthorization("MediaBrowser Token=\"t\"")
        let transport = URLSessionDownloadTransport(mode: .foreground, stagingDirectory: directory.url.appending(path: "Staging"))
        defer { transport.invalidate() }

        var request = URLRequest(url: base.appending(path: "Audio/x/stream"))
        request.setValue("MediaBrowser Token=\"t\"", forHTTPHeaderField: "Authorization")
        let progress = ProgressBox()
        let response = try await transport.download(DownloadTransfer(key: "pinned-a-b-c", request: request, allowsMeteredNetwork: true)) {
            received, _ in progress.record(received)
        }
        #expect(response.status == 200)
        #expect(response.contentType == "audio/flac")
        #expect(response.file.lastPathComponent == "pinned-a-b-c.download")
        #expect(try Data(contentsOf: response.file) == body)
        #expect(progress.last == Int64(body.count))
        #expect(server.log.last?.authorization == "MediaBrowser Token=\"t\"")

        // Error statuses are answers, not exceptions.
        let missing = try await transport.download(DownloadTransfer(key: "pinned-a-b-d", request: URLRequest(url: base.appending(path: "nope")),
                                                                    allowsMeteredNetwork: true)) { _, _ in }
        #expect(missing.status == 401 || missing.status == 404)
        #expect(await transport.runningKeys().isEmpty)
    }

    @Test func urlSessionTransportReadsFileURLsForTheFixtureLibrary() async throws {
        let directory = try TemporaryDirectory()
        let source = directory.url.appending(path: "tone.caf")
        try SampleStreamClient.writeTone(to: source, frequency: 220, seconds: 1)
        let transport = URLSessionDownloadTransport(mode: .foreground, stagingDirectory: directory.url.appending(path: "Staging"))
        defer { transport.invalidate() }
        let response = try await transport.download(DownloadTransfer(key: "pinned-s-s-x", request: URLRequest(url: source),
                                                                     allowsMeteredNetwork: true)) { _, _ in }
        #expect(response.status == 200)
        #expect(try Data(contentsOf: response.file) == Data(contentsOf: source))
    }
}

final class ProgressBox: Sendable {
    private let value = Mutex<Int64?>(nil)
    func record(_ received: Int64) { value.withLock { $0 = received } }
    var last: Int64? { value.withLock { $0 } }
}


@Suite("Background transport fallback")
struct FallbackTransportTests {
    func transfer(_ track: Int) -> DownloadTransfer {
        DownloadTransfer(key: "pinned-a-b-\(DownloadHarness.track(track))",
                         request: URLRequest(url: URL(string: "https://music.example.com/x")!), allowsMeteredNetwork: true)
    }

    @Test func aStalledBackgroundTransferIsRedoneInTheForeground() async throws {
        let directory = try TemporaryDirectory()
        let primary = FakeDownloadTransport(staging: directory.url, defaultAnswer: .hang)
        let fallback = FakeDownloadTransport(staging: directory.url)
        let transport = FallbackDownloadTransport(primary: primary, fallback: fallback, firstByteTimeout: .milliseconds(30))
        let response = try await transport.download(transfer(1)) { _, _ in }
        #expect(response.status == 200)
        #expect(primary.requests.count == 1 && fallback.requests.count == 1)
        #expect(!primary.cancelled.isEmpty, "the stalled background task was cancelled")
    }

    @Test func aConnectivityFailureIsRetriedInTheForegroundButOthersAreNot() async throws {
        let directory = try TemporaryDirectory()
        let primary = FakeDownloadTransport(staging: directory.url)
        primary.script(DownloadHarness.track(1), [.error(.cannotConnectToHost)])
        primary.script(DownloadHarness.track(2), [.error(.badServerResponse)])
        let fallback = FakeDownloadTransport(staging: directory.url)
        let transport = FallbackDownloadTransport(primary: primary, fallback: fallback, firstByteTimeout: .seconds(5))
        _ = try await transport.download(transfer(1)) { _, _ in }
        #expect(fallback.requests.count == 1)
        await #expect(throws: URLError.self) { try await transport.download(transfer(2)) { _, _ in } }
        #expect(fallback.requests.count == 1)
    }

    @Test func aWorkingBackgroundTransferIsKept() async throws {
        let directory = try TemporaryDirectory()
        let primary = FakeDownloadTransport(staging: directory.url)
        let fallback = FakeDownloadTransport(staging: directory.url)
        let transport = FallbackDownloadTransport(primary: primary, fallback: fallback, firstByteTimeout: .milliseconds(20))
        _ = try await transport.download(transfer(1)) { _, _ in }
        try await Task.sleep(for: .milliseconds(40))
        #expect(primary.requests.count == 1 && fallback.requests.isEmpty)
    }
}
