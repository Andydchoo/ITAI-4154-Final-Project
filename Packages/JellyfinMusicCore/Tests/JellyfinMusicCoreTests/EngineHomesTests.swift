import Foundation
@testable import JellyfinMusicCore
import Synchronization
import Testing

/// Phase 36, increment 1: homes on the own engine for two kinds of song Apple's player played
/// until then, through the real coordinator and the real `OwnPlayerEngine` on the fake renderer,
/// from loopback servers.
/// - **A streamed original with no container in the library** (decision 3, "Converted song", with
///   "Keep the FLAC try"): read as FLAC on one request for its first bytes; a FLAC plays as the
///   original, anything else fails as `.unsupportedFormat` and comes back as a converted song.
/// - **A streamed song while offline** (decision 4, "Same as today"): its fetch fails as
///   `.network`, the coordinator waits for the network, never skips, and plays the song when the
///   network returns.
@MainActor
@Suite("Homes on the own engine: no container, offline", .serialized)
struct EngineHomesTests {
    typealias T = OwnPlayerEngineTests

    /// Where a song's original is, changed by a test (the network coming back).
    final class Location: Sendable {
        let url: Mutex<URL>
        init(_ url: URL) { self.url = Mutex(url) }
        func set(_ new: URL) { url.withLock { $0 = new } }
        var now: URL { url.withLock { $0 } }
    }

    final class Count: Sendable {
        private let count = Mutex(0)
        func add() { count.withLock { $0 += 1 } }
        var value: Int { count.withLock { $0 } }
    }

    /// A client as `JellyfinStreamClient` behaves for a song the library gives no container: the
    /// original with `container` nil, and the server's conversion when forced.
    struct NoContainerClient: StreamClient {
        let original: Location
        let converted: URL?
        /// The library's container (nil: none, the case of decision 3).
        var container: String? = nil
        /// How many forced (converted) sources were made.
        let forced = Count()
        var serverID: String? { "server" }

        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
            if forceTranscode {
                forced.add()
                guard let converted else { throw PlaybackFailure.server }
                return StreamSource(trackID: track.id, url: converted, headers: ["Authorization": EngineTestRig.token],
                                    delivery: .transcode(startSeconds: seconds), bitRate: 256_000)
            }
            return StreamSource(trackID: track.id, url: original.now, headers: ["Authorization": EngineTestRig.token],
                                delivery: .direct, container: container)
        }
    }

    @MainActor
    final class Sources: PlaybackSourceProvider {
        let client: NoContainerClient
        private(set) var asked = 0
        init(_ client: NoContainerClient) { self.client = client }
        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient {
            asked += 1
            return client
        }
    }

    /// The coordinator on the harness's engine, both writing into one event log (the coordinator
    /// takes the engine's events, so the harness's recorder hears none: the tests read the log).
    static func coordinator(_ rig: EngineTestRig, _ h: T.Harness, _ sources: Sources) -> (PlaybackCoordinator, PlaybackEventLog) {
        let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
        let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store)
        let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
        coordinator.eventLog = log
        h.engine.eventLog = log
        return (coordinator, log)
    }

    /// Whether the engine has logged a failure of a song for the network (read without the
    /// address checks of `logLines`, while waiting).
    static func saysANetworkFailure(_ log: PlaybackEventLog) -> Bool {
        log.flush()
        guard let text = try? String(contentsOf: log.fileURL, encoding: .utf8) else { return false }
        return text.split(separator: "\n").contains { $0.contains("failed") && $0.contains("network") }
    }

    /// The coordinator's moves to another song in the log (`next <TAG> <delivery>`,
    /// `PlaybackCoordinator`'s line when the engine advances). A move the
    /// coordinator makes itself after an end with nothing to follow is a `load` line instead: the
    /// tests check the queue's index too.
    static func moves(_ lines: [String]) -> [String] {
        lines.filter { line in
            guard let space = line.firstIndex(of: " ") else { return false }
            let body = line[line.index(after: space)...]
            return body.hasPrefix("next ")
        }
    }

    /// The coordinator's statuses as a test sees them, in order (each change once).
    final class Statuses {
        private(set) var seen: [PlaybackCoordinator.Status] = []
        func note(_ status: PlaybackCoordinator.Status) { if seen.last != status { seen.append(status) } }
    }

    // MARK: - No container (decision 3)

    @Test func aStreamedOriginalWithNoContainerThatIsntFLACComesBackAsAConvertedSong() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream()
        try await EngineTestRig.withMainRig { rig in
            let tracks = [PlaybackFixtures.track(1, container: nil)]
            // Not FLAC (nor any format: the FLAC reader refuses its first bytes).
            let (original, originalServer) = try await rig.source(Data(repeating: 0x41, count: 20_000), tag: 1)
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            let client = NoContainerClient(original: Location(original.url), converted: converted.url)
            #expect(OwnPlayerEngine.readerKind(for: try client.source(for: tracks[0], startAt: 0, forceTranscode: false)) == .flac)
            let sources = Sources(client)
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, sources)
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = Statuses()

            coordinator.play(tracks, startAt: 0)
            let plays = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .playing
            }
            #expect(plays, "\(statuses.seen)")
            #expect(coordinator.delivery == .transcode(startSeconds: 0))
            #expect(coordinator.current?.track.id == tracks[0].id, "the same song, never a skip")
            #expect(originalServer.requests.count == 1, "one request for the original's first bytes")
            #expect(convertedServer.requests.count == 1)
            #expect(client.forced.value == 1)
            #expect(!statuses.seen.contains { if case .failed = $0 { true } else { false } }, "\(statuses.seen)")
            let lines = try T.logLines(log)
            #expect(lines.contains { $0.hasSuffix(" source direct none") }, "the C8 line: an original with no container")
            #expect(lines.contains { $0.contains("failed: reader(") }, "refused by the FLAC reader")
            #expect(lines.filter { $0.contains("failure unsupportedFormat") }.count == 1, "\(lines)")
            #expect(lines.contains { $0.hasSuffix(" source transcode none") }, "then the converted song")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// A container the own engine has no reader for (the app converts such songs itself, so only a
    /// library without that rule would send one): refused at once without a request, then the
    /// converted song.
    @Test func aStreamedOriginalInAContainerWithoutAReaderIsConvertedWithoutARequest() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream()
        try await EngineTestRig.withMainRig { rig in
            let tracks = [PlaybackFixtures.track(1, container: "ogg")]
            let (original, originalServer) = try await rig.source(Data(repeating: 0x41, count: 20_000), tag: 1, container: "ogg")
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            let client = NoContainerClient(original: Location(original.url), converted: converted.url, container: "ogg")
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, Sources(client))
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            #expect(await T.waitUntil { coordinator.status == .playing })
            #expect(coordinator.delivery == .transcode(startSeconds: 0))
            #expect(coordinator.current?.track.id == tracks[0].id)
            #expect(originalServer.requests.isEmpty, "no request for a container without a reader")
            #expect(convertedServer.requests.count == 1)
            let lines = try T.logLines(log)
            #expect(lines.contains { $0.hasSuffix(" source direct other") })
            #expect(lines.contains { $0.hasSuffix(" has no reader for its format") })
            #expect(lines.filter { $0.contains("failure unsupportedFormat") }.count == 1, "\(lines)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    @Test func aStreamedFLACWithNoContainerPlaysAsTheOriginal() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = [PlaybackFixtures.track(1, container: nil)]
            let (original, originalServer) = try await rig.source(cd.data, tag: 1)
            let (converted, convertedServer) = try await rig.convertedSource(Data(count: 100), tag: 2)
            let client = NoContainerClient(original: Location(original.url), converted: converted.url)
            let sources = Sources(client)
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, sources)
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            #expect(await T.waitUntil { coordinator.status == .playing })
            #expect(coordinator.delivery == .direct)
            #expect(await T.waitUntil { coordinator.duration == Double(cd.totalSamples) / 44_100 }, "the FLAC's own length")
            #expect(client.forced.value == 0)
            let lines = try T.logLines(log)
            #expect(lines.contains { $0.hasSuffix(" source direct none") })
            #expect(!lines.contains { $0.contains("failed:") || $0.contains("failure ") }, "\(lines)")
            #expect(convertedServer.requests.isEmpty)
            #expect(originalServer.requests.count >= 1)
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    // MARK: - Offline (decision 4)

    /// The network goes away as a streamed song opens: the own engine's fetch fails as `.network`
    /// (the server can't be reached), the coordinator waits for the network on the same song
    /// (no retry spent, no failure, no skip), and plays it from the start once the network is back.
    @Test func aStreamedSongWhileOfflineWaitsForTheNetworkAndPlaysWhenItReturns() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            // An address nothing answers on: a server started and stopped.
            let gone = try RangeTestServer(blob: Data(count: 10))
            let goneURL = try await gone.start()
            gone.stop()
            let (back, backServer) = try await rig.source(cd.data, tag: 1)
            let location = Location(goneURL)
            let sources = Sources(NoContainerClient(original: location, converted: nil))
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, sources)
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = Statuses()

            coordinator.play(tracks, startAt: 0)
            // The phone loses its network before the open's failure arrives.
            coordinator.isNetworkAvailable = false
            let waits = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .waitingForNetwork
            }
            #expect(waits, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[0].id, "the same song, never a skip")
            #expect(coordinator.wantsToPlay)
            let failed = try T.logLines(log).filter { $0.contains("failed:") }
            #expect(failed.count == 1 && failed[0].contains("network"), "the own engine's one failure, a network one: \(failed)")
            #expect(sources.client.forced.value == 0)

            // The network returns.
            location.set(back.url)
            coordinator.isNetworkAvailable = true
            coordinator.networkBecameAvailable()
            let playsAgain = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .playing
            }
            #expect(playsAgain, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[0].id)
            #expect(coordinator.delivery == .direct)
            #expect(backServer.requests.count >= 1)
            #expect(!statuses.seen.contains { if case .failed = $0 { true } else { false } }, "\(statuses.seen)")
            let linesAfter = try T.logLines(log)
            #expect(Self.moves(linesAfter).isEmpty, "no move: \(linesAfter)")
            #expect(!linesAfter.contains { $0.contains("failure ") }, "no retry spent")
            #expect(coordinator.queue.currentIndex == 0)
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// Offline with a download playing and a streamed song after it (the case that went to Apple's
    /// player until Phase 36): the own engine opens the next song ahead,
    /// its fetch fails as `.network`, the coordinator drops it from the look-ahead and the download
    /// plays on; at the download's end the streamed song becomes current and waits for the network.
    /// No failure, no skip.
    @Test func offlineAStreamedSongAfterADownloadWaitsForTheNetworkAtItsTurn() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let download = try rig.writeFile(cd.data, name: "first.flac")
            let gone = try RangeTestServer(blob: Data(count: 10))
            let goneURL = try await gone.start()
            gone.stop()
            let sources = Sources(NoContainerClient(original: Location(goneURL), converted: nil, container: "flac"))
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, sources)
            let files = FakeLocalFiles()
            files.files = [tracks[0].id: download]
            coordinator.localFiles = files
            coordinator.isNetworkAvailable = false
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = Statuses()

            coordinator.play(tracks, startAt: 0)
            // (Each wait in a variable: two closures of `waitUntil` in one `#expect`-heavy body
            // crashed the compiler, Xcode 27.1.)
            let started = await T.waitUntil { coordinator.status == .playing }
            #expect(started)
            #expect(coordinator.delivery == .local)
            // The next song was given to the engine (the client came in the background) and failed.
            let nextFailed = await T.waitUntil { Self.saysANetworkFailure(log) }
            let linesThen = try T.logLines(log)
            #expect(nextFailed, "\(linesThen)")
            #expect(coordinator.status == .playing, "the download plays on")
            #expect(coordinator.current?.track.id == tracks[0].id)

            // The download ends.
            let end = cd.totalSamples * T.cdTick
            let enqueued = await T.waitUntil { h.probe.buffers.last?.endTicks == end }
            #expect(enqueued)
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            let waits = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .waitingForNetwork
            }
            #expect(waits, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[1].id, "the streamed song is current: not skipped")
            #expect(coordinator.wantsToPlay)
            #expect(!statuses.seen.contains { if case .failed = $0 { true } else { false } }, "\(statuses.seen)")
            #expect(try !T.logLines(log).contains { $0.contains("failure ") }, "no retry spent")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    // MARK: - Sources no fetcher or reader takes (Phase 36, increment 6)

    /// A streamed source that isn't HTTP(S) (here a file URL; no stream client of the app makes
    /// one, C5): each try fails on the own engine, the coordinator retries it and gives up on the
    /// same song with a failure. Never a skip, never a trap.
    @Test func aStreamedSourceThatIsntHTTPIsRetriedAndGivenUpWithoutASkip() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let file = try rig.writeFile(cd.data, name: "a.flac")
            let h = T.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let policy = RecoveryPolicy(delays: [.milliseconds(1), .milliseconds(1), .milliseconds(1)], stallTimeout: .seconds(30))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: Sources(NoContainerClient(original: Location(file), converted: nil,
                                                                                                         container: "flac")),
                                                  store: store, policy: policy)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            coordinator.eventLog = log
            h.engine.eventLog = log
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = Statuses()

            coordinator.play(tracks, startAt: 0)
            let gaveUp = await T.waitUntil {
                statuses.note(coordinator.status)
                if case .failed = coordinator.status { return true }
                return false
            }
            #expect(gaveUp, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[0].id, "the same song, never a skip")
            #expect(coordinator.queue.currentIndex == 0)
            #expect(!statuses.seen.contains(.playing), "\(statuses.seen)")
            let lines = try T.logLines(log)
            #expect(Self.moves(lines).isEmpty, "no move: \(lines)")
            #expect(lines.filter { $0.contains(" failure server ") }.count == 4, "the first try and three retries: \(lines)")
            h.engine.setItems([])
        }
    }

    /// A download whose extension has no reader (the downloads keep none such): it fails at once as
    /// `.unsupportedFormat`, and the coordinator brings the same song back from the server as a
    /// converted song.
    @Test func aDownloadWhoseExtensionHasNoReaderComesBackAsAConvertedSong() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream()
        try await EngineTestRig.withMainRig { rig in
            // One song: a next song's original would be asked for from the same server.
            let tracks = PlaybackFixtures.tracks(1)
            let download = try rig.writeFile(Data(count: 1_000), name: "first.ogg")
            let (original, originalServer) = try await rig.source(Data(count: 100), tag: 1)
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, Sources(NoContainerClient(original: Location(original.url),
                                                                                       converted: converted.url, container: "flac")))
            let files = FakeLocalFiles()
            files.files = [tracks[0].id: download]
            coordinator.localFiles = files
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let plays = await T.waitUntil { coordinator.status == .playing }
            #expect(plays, "\(coordinator.status)")
            #expect(coordinator.delivery == .transcode(startSeconds: 0))
            #expect(coordinator.current?.track.id == tracks[0].id, "the same song, never a skip")
            #expect(originalServer.requests.isEmpty)
            #expect(convertedServer.requests.count == 1)
            let lines = try T.logLines(log)
            #expect(lines.contains { $0.hasSuffix(" source local other") }, "\(lines)")
            #expect(lines.filter { $0.contains("failure unsupportedFormat") }.count == 1, "\(lines)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// A song opened ahead fails (its server's first answer is an error): the coordinator drops it
    /// from the look-ahead, the current song plays to its end, and the failed song is opened again
    /// at its turn and plays. Never a skip (what the router's test "a failed look-ahead song is
    /// retried after the end" covered until Phase 36's increment 6).
    @Test func aLookAheadSongThatFailsIsOpenedAgainAtItsTurnAndPlays() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(3)
            let download = try rig.writeFile(cd.data, name: "first.flac")
            let (second, secondServer) = try await rig.source(cd.data, tag: 2)
            secondServer.answerNext(.serverError)
            let (third, _) = try await rig.source(cd.data, tag: 3)
            let h = T.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: T.LoopbackSources(urls: [tracks[1].id: second.url,
                                                                                                     tracks[2].id: third.url]),
                                                  store: store)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            coordinator.eventLog = log
            h.engine.eventLog = log
            let files = FakeLocalFiles()
            files.files = [tracks[0].id: download]
            coordinator.localFiles = files
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = Statuses()

            coordinator.play(tracks, startAt: 0)
            let started = await T.waitUntil { coordinator.status == .playing }
            #expect(started)
            // The second song is opened ahead (the download is whole: safe at once) and fails.
            func saysFailedAhead() -> Bool {
                log.flush()
                let text = (try? String(contentsOf: log.fileURL, encoding: .utf8)) ?? ""
                return text.contains(" failed ahead: ")
            }
            let failedAhead = await T.waitUntil { saysFailedAhead() }
            let linesThen = try T.logLines(log)
            #expect(failedAhead, "\(linesThen)")
            #expect(coordinator.current?.track.id == tracks[0].id)
            #expect(coordinator.status == .playing, "the current song plays on")

            // The download plays to its end.
            let end = cd.totalSamples * T.cdTick
            let enqueued = await T.waitUntil { h.probe.buffers.last?.endTicks == end }
            #expect(enqueued, "nothing enqueued after the first song")
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            let plays = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.current?.track.id == tracks[1].id && coordinator.status == .playing
            }
            #expect(plays, "\(statuses.seen)")
            #expect(coordinator.queue.currentIndex == 1, "the failed song at its turn: never a skip")
            #expect(coordinator.delivery == .direct)
            #expect(secondServer.requests.count >= 2, "opened again")
            #expect(!statuses.seen.contains { if case .failed = $0 { true } else { false } }, "\(statuses.seen)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }
}
