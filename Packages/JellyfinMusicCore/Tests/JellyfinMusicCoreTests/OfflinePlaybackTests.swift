import Foundation
import Observation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Downloaded files for the coordinator, by song ID.
@MainActor
final class FakeLocalFiles: LocalFileResolver {
    var files: [String: URL] = [:]
    var artwork: [String: URL] = [:]
    private(set) var lookups = 0

    func localFile(for trackID: String, in scope: LibraryScope) -> URL? {
        lookups += 1
        return scope == CoordinatorHarness.scope ? files[trackID] : nil
    }

    func localArtwork(for track: Track, in scope: LibraryScope) -> URL? {
        scope == CoordinatorHarness.scope ? artwork[track.albumID ?? track.id] : nil
    }
}

/// Records the quality the coordinator asks for.
struct QualityRecordingClient: StreamClient {
    let log: QualityLog
    var serverID: String? { "server" }

    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
        try source(for: track, startAt: seconds, forceTranscode: forceTranscode, quality: .original)
    }

    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool, quality: AudioQuality) throws -> StreamSource {
        log.append(quality)
        return StreamSource(trackID: track.id, url: URL(string: "https://music.example.com/\(track.id)")!,
                            delivery: quality == .original ? .direct : .transcode(startSeconds: seconds))
    }
}

final class QualityLog: Sendable {
    private let values = Mutex<[AudioQuality]>([])
    func append(_ quality: AudioQuality) { values.withLock { $0.append(quality) } }
    var all: [AudioQuality] { values.withLock { $0 } }
}

@MainActor
final class QualitySources: PlaybackSourceProvider {
    let log = QualityLog()
    func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient {
        QualityRecordingClient(log: log)
    }
}

@MainActor
@Suite("Offline playback and listening signals", .serialized)
struct OfflinePlaybackTests {
    typealias F = PlaybackFixtures

    private func offlineHarness(localSongs: [Int]) async -> (CoordinatorHarness, FakeLocalFiles) {
        let h = CoordinatorHarness()
        let local = FakeLocalFiles()
        for n in localSongs {
            local.files[F.track(n).id] = URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(F.track(n).id).flac")
        }
        h.coordinator.localFiles = local
        h.sources.error = ConnectionError.unreachable
        await h.activate()
        return (h, local)
    }

    @Test func downloadedSongsPlayWithoutTheServer() async {
        let (h, _) = await offlineHarness(localSongs: [1, 2, 3])
        h.coordinator.play(F.tracks(3))
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"], "opened at once, no connection needed")
        #expect(h.engine.items.allSatisfy { $0.source.delivery == .local && $0.source.url.isFileURL })
        #expect(h.engine.items.allSatisfy { $0.source.headers.isEmpty })
        #expect(h.coordinator.delivery == .local)
        #expect(h.sources.requests.isEmpty, "every song is local: no server contact at all")
        h.engine.report(.playing)
        #expect(h.coordinator.status == .playing)
        h.engine.finishCurrent()
        #expect(h.coordinator.current?.track.title == "Song 2")
        // Seeking a local file happens in place.
        h.coordinator.seek(to: 60)
        await h.eventually { h.engine.seeks == [60] }
    }

    @Test func aSongThatIsNotDownloadedWaitsForTheServerAndIsNeverSkipped() async {
        let (h, _) = await offlineHarness(localSongs: [1])
        h.coordinator.play(F.tracks(2))
        #expect(h.engineTitles == ["Song 1"], "the look-ahead stops at the first song that needs the server")
        h.engine.report(.playing)
        h.engine.finishCurrent()
        await h.eventually("gave up") {
            if case .failed = h.coordinator.status { true } else { false }
        }
        #expect(h.coordinator.current?.track.title == "Song 2", "paused on the song, not skipped")
        #expect(h.coordinator.status == .failed(.noServer) || h.coordinator.status == .failed(.network))
    }

    @Test func aDownloadedSongIsUsedEvenWhenAConnectionExists() async {
        let h = CoordinatorHarness()
        let local = FakeLocalFiles()
        local.files[F.track(2).id] = URL(filePath: "/tmp/x.flac")
        h.coordinator.localFiles = local
        await h.activate()
        h.coordinator.play(F.tracks(3))
        await h.eventually { !h.engine.items.isEmpty }
        #expect(h.engine.items.map(\.source.delivery) == [.direct, .local, .direct])
    }

    /// Phase 29, decision 6 ("Keep today's behaviour"): the coordinator isn't told about a
    /// removal. Songs the player already holds keep their file source (an open file plays to
    /// its end even when deleted); every later queue entry asks for its file when its item
    /// is made, finds none, and comes from the server.
    @Test func afterDownloadsAreRemovedTheLoadedSongsKeepTheirFilesAndLaterOnesUseTheServer() async {
        let h = CoordinatorHarness()
        let local = FakeLocalFiles()
        for n in 1...5 {
            local.files[F.track(n).id] = URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(F.track(n).id).flac")
        }
        h.coordinator.localFiles = local
        await h.activate()
        h.coordinator.play(F.tracks(5))
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"])
        #expect(h.engine.items.allSatisfy { $0.source.delivery == .local })
        h.engine.report(.playing)

        // The user removes every download while song 1 plays.
        local.files = [:]
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"], "nothing is reopened because of a removal")
        #expect(h.engine.items.allSatisfy { $0.source.delivery == .local })
        #expect(h.coordinator.status == .playing)

        // Only downloads were played so far, so there is no connection yet: song 4 can't be
        // loaded ahead, and is opened from the server when it is reached.
        h.engine.finishCurrent()
        #expect(h.engineTitles == ["Song 2", "Song 3"])
        #expect(h.engine.items.allSatisfy { $0.source.delivery == .local })
        h.engine.finishCurrent()
        h.engine.finishCurrent()
        await h.eventually("song 4 opened from the server") { h.engine.items.first?.source.delivery == .direct }
        #expect(h.coordinator.current?.track.title == "Song 4", "not skipped")
        #expect(h.engineTitles.first == "Song 4")
        #expect(h.engine.items.allSatisfy { $0.source.delivery == .direct }, "nothing after the removal comes from a file")
    }

    /// The same without a connection: the songs already loaded play on, the next one is
    /// waited for and never skipped.
    @Test func offlineAfterDownloadsAreRemovedTheNextSongIsWaitedForNotSkipped() async {
        let (h, local) = await offlineHarness(localSongs: [1, 2, 3, 4, 5])
        h.coordinator.play(F.tracks(5))
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"])
        h.engine.report(.playing)
        local.files = [:]

        h.engine.finishCurrent()
        #expect(h.engineTitles == ["Song 2", "Song 3"], "song 4 has no file and no server: it isn't loaded")
        h.engine.finishCurrent()
        h.engine.finishCurrent()
        await h.eventually("gave up on song 4") {
            if case .failed = h.coordinator.status { true } else { false }
        }
        #expect(h.coordinator.current?.track.title == "Song 4", "paused on the song, not skipped")
    }

    @Test func aBrokenLocalFileFallsBackToTheServer() async {
        let h = CoordinatorHarness()
        let local = FakeLocalFiles()
        local.files[F.track(1).id] = URL(filePath: "/tmp/broken.flac")
        h.coordinator.localFiles = local
        await h.activate()
        h.coordinator.play(F.tracks(1))
        #expect(h.engine.items.first?.source.delivery == .local)
        h.engine.fail(0, .other)
        await h.eventually("retried from the server") { h.engine.items.first?.source.delivery == .direct }
        #expect(h.coordinator.current?.track.title == "Song 1")
    }

    @Test func artworkOfPinnedDownloadsIsReadLocally() async throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appending(path: "art.jpg")
        try Data("jpeg".utf8).write(to: file)
        let (h, local) = await offlineHarness(localSongs: [1])
        local.artwork[F.track(1).albumID!] = file
        let data = await h.coordinator.artwork(for: F.track(1), size: .header)
        #expect(data == Data("jpeg".utf8))
        #expect(h.sources.requests.isEmpty)
    }

    @Test func streamsUseTheQualityTheAppSets() async {
        let engine = FakePlayerEngine()
        let sources = QualitySources()
        let coordinator = PlaybackCoordinator(engine: engine, sources: sources, store: nil)
        await coordinator.activate(scope: CoordinatorHarness.scope)
        coordinator.streamQuality = .aac128
        coordinator.play(F.tracks(2))
        for _ in 0..<200 where engine.items.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(sources.log.all == [.aac128, .aac128])
        #expect(engine.items.first?.source.delivery == .transcode(startSeconds: 0))
    }

    @Test func wholeListensAndSkipsAreReported() async {
        let h = CoordinatorHarness()
        var events: [ListenEvent] = []
        var localPlays: [String] = []
        let local = FakeLocalFiles()
        local.files[F.track(1).id] = URL(filePath: "/tmp/one.flac")
        h.coordinator.localFiles = local
        h.coordinator.onListen = { events.append($0) }
        h.coordinator.onLocalPlay = { localPlays.append($0) }
        await h.activate()
        h.coordinator.play(F.tracks(4))
        // The local song opens at once; the look-ahead follows once the background connection is up.
        await h.eventually { h.engine.items.count == 3 }
        #expect(localPlays == [F.track(1).id])
        // 100 s of a 180 s song, then on to the next by itself: meaningful.
        for t in stride(from: 1.0, through: 100, by: 1) { h.engine.time(t) }
        h.engine.finishCurrent()
        #expect(events.map(\.kind) == [.meaningful])
        #expect(events.first?.trackID == F.track(1).id)
        // 5 s of song 2, then Next: a skip.
        for t in stride(from: 1.0, through: 5, by: 1) { h.engine.time(t) }
        h.coordinator.next()
        #expect(events.map(\.kind) == [.meaningful, .skip])
        // Jumping to the end of song 3 and moving on doesn't make it meaningful: it's a skip.
        h.coordinator.seek(to: 170)
        h.coordinator.next()
        #expect(events.map(\.kind) == [.meaningful, .skip, .skip])
    }
}

@MainActor
@Suite("Downloads model", .serialized)
struct DownloadsModelTests {
    typealias H = DownloadHarness

    @MainActor
    final class Sources: DownloadSourceProvider {
        var fail = false
        func downloadSource(for scope: LibraryScope) async throws -> any DownloadSource {
            if fail { throw ConnectionError.unreachable }
            return FakeDownloadSource()
        }
    }

    func eventually(_ what: String = "", _ condition: () -> Bool) async {
        for _ in 0..<1_000 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition(), "timed out: \(what)")
    }

    /// Waits until `condition` holds, woken by the model's own changes: no polling, so a
    /// busy main actor can't make it time out (the tests using it have a time limit instead).
    func observed(_ condition: @escaping @MainActor () -> Bool) async {
        while !condition() {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                withObservationTracking { _ = condition() } onChange: { continuation.resume() }
            }
            // `onChange` runs before the new value is set.
            await Task.yield()
        }
    }

    @Test(.timeLimit(.minutes(1))) func aSelectionIsEstimatedAndRemovedAndTheModelShowsItWhenTheCommandReturns() async throws {
        let h = try H()
        try await h.seed()
        let model = DownloadsModel(location: h.location, transport: h.transport, sources: Sources(), verifier: h.verifier)
        model.attach(h.store)
        model.setConnected(true)
        let album = DownloadCollection(kind: .album, itemID: H.album)
        let playlist = DownloadCollection(kind: .playlist, itemID: H.playlist)
        await observed { model.lastReconciliation != nil }
        await model.download(album)
        await model.download(playlist)
        await observed { model.state(of: album) == .downloaded && model.state(of: playlist) == .downloaded }
        let removed = try #require(model.localFile(for: H.track(1), in: h.scope))

        let removal = DownloadRemoval(collections: [album])
        #expect(await model.estimate(removal)?.songs == 3, "song 2 stays for the playlist")
        #expect(model.state(of: album) == .downloaded, "an estimate changes nothing")

        await model.remove(removal)
        #expect(model.state(of: album) == .notDownloaded)
        #expect(model.snapshot.albums.isEmpty && model.snapshot.playlists.count == 1)
        #expect(Set(model.snapshot.songs.map(\.id)) == [H.track(2), H.track(5)])
        #expect(model.snapshot.usage.pinnedSongs == 2, "the storage numbers are current at once")
        #expect(!model.isAvailableOffline(H.track(1)) && model.isAvailableOffline(H.track(2)))
        #expect(model.localFile(for: H.track(1), in: h.scope) == nil, "the player isn't offered a removed file")
        #expect(!FileManager.default.fileExists(atPath: removed.path(percentEncoded: false)))

        await model.remove(DownloadRemoval(collections: [playlist]))
        #expect(model.snapshot.isEmpty)
        model.attach(nil)
        #expect(await model.estimate(removal) == nil, "no account, no estimate")
    }

    @Test(.timeLimit(.minutes(1))) func cachedSongsAreRemovedAndTheCacheClearedThroughTheModel() async throws {
        let h = try H()
        try await h.seed()
        var configuration = DownloadManager.Configuration()
        configuration.smartCacheDebounce = .milliseconds(1)
        let model = DownloadsModel(location: h.location, transport: h.transport, sources: Sources(), verifier: h.verifier,
                                   configuration: configuration)
        model.attach(h.store)
        model.setConnected(true)
        await observed { model.lastReconciliation != nil }
        for id in [H.track(5), H.track(6)] {
            for _ in 0..<3 {
                let event = ListenEvent(trackID: id, kind: .meaningful, date: Date(), heardAll: true)
                try await h.store.writer.recordListen(event, reportPlay: false)
                model.listenRecorded(event)
            }
        }
        await observed { model.snapshot.cached.count == 2 }

        await model.remove(DownloadRemoval(cachedSongs: [H.track(5)]))
        #expect(model.snapshot.cached.map(\.track.id) == [H.track(6)])
        #expect(!model.isAvailableOffline(H.track(5)))
        #expect(model.snapshot.usage.cachedSongs == 1)

        await model.clearSmartCache()
        #expect(model.snapshot.cached.isEmpty)
        #expect(model.snapshot.usage.cachedAudio == 0)
        #expect(model.snapshot.isEmpty)
        model.attach(nil)
    }

    @Test func modelDownloadsAndResolvesLocalFilesForItsScopeOnly() async throws {
        let h = try H()
        try await h.seed()
        var saved: [DownloadSettings] = []
        let model = DownloadsModel(location: h.location, transport: h.transport, sources: Sources(), verifier: h.verifier,
                                   persistSettings: { saved.append($0) })
        model.attach(h.store)
        model.setConnected(true)
        await eventually("reconciled") { model.lastReconciliation != nil }
        let album = DownloadCollection(kind: .album, itemID: H.album)
        #expect(model.state(of: album) == .notDownloaded)
        await model.download(album)
        await eventually("downloaded") { model.state(of: album) == .downloaded }
        #expect(model.snapshot.albums.count == 1)
        #expect(model.isAvailableOffline(H.track(1)))
        #expect(model.isPinned(H.track(1)))
        let url = try #require(model.localFile(for: H.track(1), in: h.scope))
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
        #expect(model.localFile(for: H.track(1), in: LibraryScope(serverID: "other", userID: "x")) == nil)
        await eventually("artwork") { model.localArtwork(for: Track(id: H.track(1), title: "", artistName: "", albumID: H.album,
                                                                     albumTitle: nil, trackNumber: nil, discNumber: nil, duration: nil), in: h.scope) != nil }

        // A file deleted behind the app's back isn't offered to the player.
        try FileManager.default.removeItem(at: url)
        #expect(model.localFile(for: H.track(1), in: h.scope) == nil)

        model.settings.smartCacheEnabled = false
        #expect(saved.last?.smartCacheEnabled == false)

        await model.remove(album)
        await eventually("removed") { model.state(of: album) == .notDownloaded }
        model.attach(nil)
        #expect(model.scope == nil && model.snapshot == DownloadsSnapshot())
    }

    /// Phase 38: offline autoplay asks which songs have a file; another account has none.
    @Test func downloadedTrackIDsAreForItsScopeOnly() async throws {
        let h = try H()
        try await h.seed()
        let model = DownloadsModel(location: h.location, transport: h.transport, sources: Sources(), verifier: h.verifier)
        model.attach(h.store)
        model.setConnected(true)
        await eventually("reconciled") { model.lastReconciliation != nil }
        #expect(model.downloadedTrackIDs(in: h.scope).isEmpty, "nothing downloaded yet")
        let album = DownloadCollection(kind: .album, itemID: H.album)
        await model.download(album)
        await eventually("downloaded") { model.state(of: album) == .downloaded }
        let ids = model.downloadedTrackIDs(in: h.scope)
        #expect(ids.contains(H.track(1)))
        #expect(ids == Set(model.snapshot.files.keys))
        #expect(model.downloadedTrackIDs(in: LibraryScope(serverID: "other", userID: "x")).isEmpty)
        model.attach(nil)
        #expect(model.downloadedTrackIDs(in: h.scope).isEmpty, "closed")
    }

    /// A source that names its host, so a request shows which connection check it came from.
    struct HostSource: DownloadSource {
        let host: String
        var serverID: String { "server" }

        func audioRequest(for track: Track, quality: AudioQuality, forceTranscode: Bool) throws -> DownloadRequest {
            let request = URLRequest(url: URL(string: "https://\(host)/Audio/\(track.id)/stream")!)
            return DownloadRequest(request: request, expectedDuration: track.duration?.timeInterval, isTranscode: false, quality: .original)
        }

        func artworkRequest(itemID: String, tag: String?) throws -> URLRequest? { nil }
    }

    /// The first connection check waits until the test lets it answer (with "stale"); every
    /// later one answers at once (with "fresh").
    @MainActor
    final class RacingSources: DownloadSourceProvider {
        private var held: CheckedContinuation<Void, Never>?
        private var fetches = 0
        let holding: AsyncStream<Void>
        private let isHolding: AsyncStream<Void>.Continuation

        init() {
            (holding, isHolding) = AsyncStream.makeStream(of: Void.self)
        }

        func downloadSource(for scope: LibraryScope) async throws -> any DownloadSource {
            fetches += 1
            guard fetches == 1 else { return HostSource(host: "fresh.example.com") }
            await withCheckedContinuation { continuation in
                held = continuation
                isHolding.yield()
            }
            return HostSource(host: "stale.example.com")
        }

        func release() {
            held?.resume()
            held = nil
        }
    }

    /// The Downloads side of `PersonalModelTests.anOlderConnectionCheckCannotOverrideANewerOne`.
    @Test func anOlderConnectionCheckCannotOverrideANewerOne() async throws {
        let h = try H()
        try await h.seed()
        // Songs 1 and 2 wait, so songs 3 and 4 are asked for with the source set by then.
        h.transport.script(H.track(1), [.hang])
        h.transport.script(H.track(2), [.hang])
        let sources = RacingSources()
        let model = DownloadsModel(location: h.location, transport: h.transport, sources: sources, verifier: h.verifier)
        model.attach(h.store)
        await eventually("reconciled") { model.lastReconciliation != nil }

        model.setConnected(true)  // the slow check
        for await _ in sources.holding { break }
        model.setConnected(false)
        model.setConnected(true)  // answers at once
        let album = DownloadCollection(kind: .album, itemID: H.album)
        await model.download(album)
        await eventually("songs 1 and 2 are being fetched") { h.transport.hangingKeys.count == 2 }

        // The slow check answers last. Its answer has reached the manager, or was dropped,
        // before the next songs start: the round trip below queues behind it.
        sources.release()
        await Task.yield()
        await model.retryFailed()
        h.transport.release(H.track(1))
        h.transport.release(H.track(2))
        await eventually("downloaded") { model.state(of: album) == .downloaded }

        #expect(h.transport.audioRequests.count == 4)
        #expect(h.transport.audioRequests.allSatisfy { $0.request.url?.host() == "fresh.example.com" },
                "the slow check for the earlier connected state won")
        model.attach(nil)
    }

    @Test func aSingleSongShowsItsDownloadUntilItIsDone() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(5), [.hang])
        h.transport.script(H.track(6), [.file(Data("<html>".utf8), contentType: "text/html", status: 404)])
        let model = DownloadsModel(location: h.location, transport: h.transport, sources: Sources(), verifier: h.verifier)
        model.attach(h.store)
        model.setConnected(true)
        await eventually("reconciled") { model.lastReconciliation != nil }
        #expect(model.transfer(of: H.track(5)) == nil)

        await model.download(DownloadCollection(kind: .song, itemID: H.track(5)))
        #expect(model.transfer(of: H.track(5)) == .waiting)
        await eventually("transferring") { !h.transport.hangingKeys.isEmpty }
        h.transport.release(H.track(5))
        await eventually("done") { model.isAvailableOffline(H.track(5)) }
        #expect(model.transfer(of: H.track(5)) == nil)

        await model.download(DownloadCollection(kind: .song, itemID: H.track(6)))
        await eventually("failed") { model.transfer(of: H.track(6)) == .failed }
        model.attach(nil)
    }

    /// Holds free-space reads until `open()`.
    final class FreeSpaceGate: Sendable {
        private struct State {
            var isOpen = false
            var calls = 0
            var waiting: [CheckedContinuation<Void, Never>] = []
        }
        private let state = Mutex(State())

        var calls: Int { state.withLock { $0.calls } }

        func read(_ url: URL) async -> Int64? {
            let wait = state.withLock { state in
                state.calls += 1
                return !state.isOpen
            }
            if wait {
                await withCheckedContinuation { continuation in
                    let resume = state.withLock { state in
                        if state.isOpen { return true }
                        state.waiting.append(continuation)
                        return false
                    }
                    if resume { continuation.resume() }
                }
            }
            return 1_000_000
        }

        func open() {
            let waiting = state.withLock { state in
                state.isOpen = true
                defer { state.waiting = [] }
                return state.waiting
            }
            waiting.forEach { $0.resume() }
        }
    }

    /// T1/T4 (Phase 13): reloads overlap. The first one after opening also reads the free
    /// space, which took about 25 ms, while the rest take microseconds. In that time a whole
    /// download finished, and the first reload then put back the empty downloads it had
    /// read before. Nothing changed afterwards, so the song stayed "not downloaded".
    @Test func aSlowerOlderReloadDoesNotPutBackAnEarlierState() async throws {
        let h = try H()
        try await h.seed()
        let gate = FreeSpaceGate()
        let model = DownloadsModel(location: h.location, transport: h.transport, sources: Sources(), verifier: h.verifier,
                                   freeSpace: gate.read)
        model.attach(h.store)
        model.setConnected(true)
        await eventually("reconciled") { model.lastReconciliation != nil }
        await eventually("free space asked") { gate.calls == 1 }

        await model.download(DownloadCollection(kind: .song, itemID: H.track(5)))
        await eventually("done") { model.isAvailableOffline(H.track(5)) }

        gate.open()
        await eventually("free space read") { model.availableCapacity == 1_000_000 }
        #expect(model.isAvailableOffline(H.track(5)))
        #expect(model.snapshot.songs.map(\.id) == [H.track(5)])
        model.attach(nil)
    }

    @Test func transcodesHaveAnEstimatedSizeForProgress() {
        let request = URLRequest(url: URL(string: "https://music.example.com/Audio/x/stream.m4a")!)
        let transcode = DownloadRequest(request: request, expectedDuration: 180, isTranscode: true, quality: .aac256)
        #expect(transcode.estimatedBytes == 5_932_800)
        #expect(DownloadRequest(request: request, expectedDuration: 180, isTranscode: false, quality: .original).estimatedBytes == nil)
        #expect(DownloadRequest(request: request, expectedDuration: nil, isTranscode: true, quality: .aac128).estimatedBytes == nil)
    }

    @Test func offlineTheSavedDownloadsStillOpen() async throws {
        let h = try H()
        try await h.seed()
        let first = DownloadsModel(location: h.location, transport: h.transport, sources: Sources(), verifier: h.verifier)
        first.attach(h.store)
        first.setConnected(true)
        await eventually { first.lastReconciliation != nil }
        await first.download(DownloadCollection(kind: .song, itemID: H.track(5)))
        await eventually { first.isAvailableOffline(H.track(5)) }
        first.attach(nil)

        // Relaunch without a connection.
        let sources = Sources()
        sources.fail = true
        let second = DownloadsModel(location: h.location, transport: h.transport, sources: sources, verifier: h.verifier)
        second.setNetwork(.offline)
        second.attach(h.store)
        second.setConnected(false)
        await eventually { second.lastReconciliation != nil && second.isAvailableOffline(H.track(5)) }
        #expect(second.localFile(for: H.track(5), in: h.scope) != nil)
        #expect(second.snapshot.songs.map(\.id) == [H.track(5)])
    }
}

