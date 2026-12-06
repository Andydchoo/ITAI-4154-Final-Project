import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// A scripted transport: per song, a list of answers used in order (the last one repeats).
/// Files are written to the staging folder like the real transport does.
final class FakeDownloadTransport: DownloadTransport {
    enum Answer: Sendable {
        case file(Data, contentType: String? = "audio/flac", status: Int = 200)
        case error(URLError.Code)
        /// Waits until `release(_:)` or cancellation.
        case hang
        /// Waits until `releaseHeld()`, ignoring cancellation (a transfer that ends late).
        case hold
    }

    private struct State {
        var scripts: [String: [Answer]] = [:]
        var requests: [DownloadTransfer] = []
        var hanging: [String: CheckedContinuation<Void, any Error>] = [:]
        var cancelled: [String] = []
        var running: Set<String> = []
        var held: [CheckedContinuation<Void, Never>] = []
    }

    static let flac = Data("fLaC".utf8) + Data(repeating: 0, count: 2_000)
    static let m4a = Data([0, 0, 0, 0x20]) + Data("ftypM4A ".utf8) + Data(repeating: 0, count: 2_000)

    let staging: URL
    private let state = Mutex(State())
    let defaultAnswer: Answer

    init(staging: URL, defaultAnswer: Answer = .file(FakeDownloadTransport.flac)) {
        self.staging = staging
        self.defaultAnswer = defaultAnswer
    }

    func script(_ trackID: String, _ answers: [Answer]) {
        state.withLock { $0.scripts[JellyfinID.normalize(trackID)] = answers }
    }

    var requests: [DownloadTransfer] { state.withLock { $0.requests } }
    /// Requests for songs (not artwork).
    var audioRequests: [DownloadTransfer] { requests.filter { !$0.key.hasPrefix("art-") } }
    var cancelled: [String] { state.withLock { $0.cancelled } }
    var hangingKeys: Set<String> { state.withLock { Set($0.hanging.keys) } }
    var heldCount: Int { state.withLock { $0.held.count } }

    /// Lets the oldest `.hold` transfer finish.
    func releaseHeld() {
        let continuation = state.withLock { $0.held.isEmpty ? nil : $0.held.removeFirst() }
        continuation?.resume()
    }

    func requests(for trackID: String) -> [DownloadTransfer] {
        requests.filter { $0.key.hasSuffix("-" + JellyfinID.normalize(trackID)) }
    }

    func release(_ trackID: String) {
        let continuation = state.withLock { state in
            state.hanging.first { $0.key.hasSuffix("-" + JellyfinID.normalize(trackID)) }.map { key, value in
                state.hanging[key] = nil
                return value
            }
        }
        continuation?.resume()
    }

    func download(_ transfer: DownloadTransfer, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws -> DownloadedResponse {
        let track = String(transfer.key.split(separator: "-").last ?? "")
        let answer = state.withLock { state -> Answer in
            state.requests.append(transfer)
            guard var list = state.scripts[track], !list.isEmpty else { return defaultAnswer }
            let answer = list.removeFirst()
            if list.isEmpty { list = [answer] }
            state.scripts[track] = list
            return answer
        }
        switch answer {
        case .error(let code):
            throw URLError(code)
        case .hang:
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    state.withLock { $0.hanging[transfer.key] = continuation }
                }
            } onCancel: {
                let continuation = state.withLock { state in
                    state.cancelled.append(transfer.key)
                    return state.hanging.removeValue(forKey: transfer.key)
                }
                continuation?.resume(throwing: CancellationError())
            }
            return try write(Self.flac, contentType: "audio/flac", status: 200, transfer: transfer, progress: progress)
        case .hold:
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                state.withLock { $0.held.append(continuation) }
            }
            return try write(Self.flac, contentType: "audio/flac", status: 200, transfer: transfer, progress: progress)
        case .file(let data, let type, let status):
            return try write(data, contentType: type, status: status, transfer: transfer, progress: progress)
        }
    }

    private func write(_ data: Data, contentType: String?, status: Int, transfer: DownloadTransfer,
                       progress: @Sendable (Int64, Int64?) -> Void) throws -> DownloadedResponse {
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let file = staging.appending(path: transfer.key + ".download")
        try data.write(to: file)
        progress(Int64(data.count), nil)
        return DownloadedResponse(status: status, contentType: contentType, file: file, responseURL: transfer.request.url)
    }

    func cancel(key: String) async {
        let continuation = state.withLock { state in
            state.cancelled.append(key)
            return state.hanging.removeValue(forKey: key)
        }
        continuation?.resume(throwing: CancellationError())
    }

    func setRunning(_ keys: Set<String>) { state.withLock { $0.running = keys } }
    func runningKeys() async -> Set<String> { state.withLock { $0.running } }
}

/// Accepts any sniffable file with the expected duration, unless told otherwise per song.
final class FakeVerifier: AudioFileVerifying {
    private let failures = Mutex<[String: [AudioVerificationError]]>([:])
    private let calls = Mutex<[URL]>([])

    func fail(_ trackID: String, _ errors: [AudioVerificationError]) {
        failures.withLock { $0[JellyfinID.normalize(trackID)] = errors }
    }

    var verified: [URL] { calls.withLock { $0 } }

    func verify(_ file: URL, expectedDuration: Double?) async throws -> VerifiedAudio {
        calls.withLock { $0.append(file) }
        let track = String(file.deletingPathExtension().lastPathComponent.split(separator: "-").last ?? "")
        if let error = failures.withLock({ list -> AudioVerificationError? in
            guard var errors = list[track], !errors.isEmpty else { return nil }
            let first = errors.removeFirst()
            list[track] = errors
            return first
        }) {
            throw error
        }
        let head = try Data(contentsOf: file).prefix(16)
        let signature = AudioFileSignature.sniff(head)
        if signature == .hlsPlaylist { throw AudioVerificationError.hlsPlaylist }
        return VerifiedAudio(duration: expectedDuration ?? 1, signature: signature)
    }
}

struct FakeDownloadSource: DownloadSource {
    var serverID: String = "server"

    func audioRequest(for track: Track, quality: AudioQuality, forceTranscode: Bool) throws -> DownloadRequest {
        let transcode = forceTranscode || quality.transcodeBitRate != nil || !DirectPlayPolicy.canPlayDirectly(container: track.container)
        let url = URL(string: "https://music.example.com/Audio/\(track.id)/\(transcode ? "stream.m4a" : "stream")")!
        var request = URLRequest(url: url)
        request.setValue("MediaBrowser Token=\"secret\"", forHTTPHeaderField: "Authorization")
        return DownloadRequest(request: request, expectedDuration: track.duration?.timeInterval, isTranscode: transcode,
                               quality: transcode ? (quality == .aac128 ? .aac128 : .aac256) : .original)
    }

    func artworkRequest(itemID: String, tag: String?) throws -> URLRequest? {
        tag == nil ? nil : URLRequest(url: URL(string: "https://music.example.com/Items/\(itemID)/Images/Primary")!)
    }
}

/// One library database with an album, a playlist and loose songs, plus everything a
/// download manager needs, in a temporary folder.
final class DownloadHarness {
    static let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    let directory: TemporaryDirectory
    let scope: LibraryScope
    let store: LibraryStore
    let location: DownloadLocation
    let transport: FakeDownloadTransport
    let verifier = FakeVerifier()
    var settings = DownloadSettings()
    let clock = TestClock()

    static func id(_ prefix: String, _ n: Int) -> String { FakeLibraryServer.hex(prefix, n) }
    static func track(_ n: Int) -> String { id("tr", n) }
    static let album = id("al", 1)
    static let playlist = id("pl", 1)

    init(scope: LibraryScope = DownloadHarness.scope) throws {
        self.directory = try TemporaryDirectory()
        self.scope = scope
        store = try LibraryStore.open(scope, in: self.directory.location)
        location = DownloadLocation(baseDirectory: self.directory.url.appending(path: "JellyfinMusic", directoryHint: .isDirectory))
        transport = FakeDownloadTransport(staging: location.stagingDirectory)
    }

    /// Album 1 with songs 1–4 (song 4 is Ogg), songs 5–6 without album, playlist 1 = songs 2, 5.
    func seed() async throws {
        try await store.writer.upsert([AlbumRecord(id: Self.album, title: "Album", artistName: "Artist", imageTag: "albumtag")])
        var records = (1...4).map {
            TrackRecord(id: Self.track($0), title: "Song \($0)", artistName: "Artist", albumID: Self.album, albumTitle: "Album",
                        trackNumber: $0, discNumber: 1, duration: 180, imageTag: "albumtag", container: $0 == 4 ? "ogg" : "flac")
        }
        records += (5...6).map {
            TrackRecord(id: Self.track($0), title: "Song \($0)", artistName: "Other", duration: 240, container: "mp3")
        }
        try await store.writer.upsert(records)
        try await store.writer.upsert([PlaylistRecord(id: Self.playlist, name: "Mix", trackCount: 2)])
        try await store.writer.replaceEntries(ofPlaylist: Self.playlist, with: [
            PlaylistEntryRecord(entryID: Self.id("pe", 1), trackID: Self.track(2)),
            PlaylistEntryRecord(entryID: Self.id("pe", 2), trackID: Self.track(5)),
        ])
    }

    var now: Date { clock.now }

    func advance(days: Double) {
        clock.advance(by: days * 86_400)
    }

    func manager(
        location: DownloadLocation? = nil, transport: (any DownloadTransport)? = nil,
        configure: (inout DownloadManager.Configuration) -> Void = { _ in }
    ) throws -> DownloadManager {
        var configuration = DownloadManager.Configuration()
        configuration.retryDelays = [.milliseconds(5), .milliseconds(5)]
        configuration.smartCacheDebounce = .milliseconds(1)
        configure(&configuration)
        let clock = self.clock
        return try DownloadManager(
            store: store, location: location ?? self.location, transport: transport ?? self.transport, verifier: verifier,
            configuration: configuration, now: { clock.now }
        )
    }

    /// A started manager with a source, on Wi-Fi.
    func started(source: FakeDownloadSource = FakeDownloadSource(), network: NetworkAccess = .unmetered,
                 configure: (inout DownloadManager.Configuration) -> Void = { _ in }) async throws -> DownloadManager {
        let manager = try self.manager(configure: configure)
        try await manager.start(settings: settings, network: network)
        await manager.setSource(source)
        return manager
    }

    func snapshot() async throws -> DownloadsSnapshot {
        try await store.reader.downloadsSnapshot()
    }

    func fileURL(_ trackID: String, _ partition: DownloadPartition) async throws -> URL? {
        guard let path = try await snapshot().files[trackID],
              DownloadLocation.partition(of: path) == partition else { return nil }
        return location.resolve(path)
    }

    func exists(_ url: URL?) -> Bool {
        url.map { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) } ?? false
    }

    func eventually(_ what: String = "", timeout: Duration = .seconds(5), _ condition: () async throws -> Bool) async rethrows {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let ok = try await condition()
        #expect(ok, "timed out: \(what)")
    }
}

final class TestClock: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
    var now: Date { date.withLock { $0 } }
    func advance(by seconds: TimeInterval) { date.withLock { $0 = $0.addingTimeInterval(seconds) } }
}
