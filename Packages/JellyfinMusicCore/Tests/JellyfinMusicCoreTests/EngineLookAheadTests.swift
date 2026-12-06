import Foundation
@testable import JellyfinMusicCore
import Synchronization
import Testing

/// When the coordinator gives the own engine the song after the current one, through the real
/// coordinator and the real `OwnPlayerEngine` on the fake renderer, from loopback servers with
/// generated audio (Phase 36, increment 6, decision 8: the proof that the own engine's behaviour
/// stays the same as the coordinator's rules made for Apple's player go). The next song comes in
/// the same window as the current one at every moment the coordinator opens one: at a load,
/// while the current song still waits for its bytes, after a scrub that opens the song again, and
/// after a recovery. Read from the engine's own line for each load (`item <tag> open at <s>, next
/// item <tag>`), and when it came against the coordinator's states.
@MainActor
@Suite("The next song opened ahead through the coordinator", .serialized)
struct EngineLookAheadTests {
    typealias T = OwnPlayerEngineTests

    /// Streamed originals (FLAC) by track, and the tracks whose songs are converted ones.
    final class Client: StreamClient {
        let urls: [String: URL]
        let converted: Set<String>
        init(urls: [String: URL], converted: Set<String> = []) {
            self.urls = urls
            self.converted = converted
        }
        var serverID: String? { "server" }

        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
            guard let url = urls[track.id] else { throw PlaybackFailure.server }
            if converted.contains(track.id) {
                return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token],
                                    delivery: .transcode(startSeconds: seconds), bitRate: 256_000)
            }
            return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token], delivery: .direct,
                                container: "flac")
        }
    }

    @MainActor
    final class Sources: PlaybackSourceProvider {
        let client: Client
        init(_ client: Client) { self.client = client }
        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient { client }
    }

    /// The coordinator (quick retries) on the harness's engine, both writing into one event log.
    static func coordinator(_ rig: EngineTestRig, _ h: T.Harness, _ client: Client) -> (PlaybackCoordinator, PlaybackEventLog) {
        let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
        let policy = RecoveryPolicy(delays: [.milliseconds(1), .milliseconds(1), .milliseconds(1)], stallTimeout: .seconds(30))
        let coordinator = PlaybackCoordinator(engine: h.engine, sources: Sources(client), store: store, policy: policy)
        let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
        coordinator.eventLog = log
        h.engine.eventLog = log
        return (coordinator, log)
    }

    /// The event log's lines so far, read without `logLines`' checks (while waiting).
    static func lines(_ log: PlaybackEventLog) -> [String] {
        log.flush()
        guard let text = try? String(contentsOf: log.fileURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    /// The engine's line for each load of a current song, in order.
    static func loads(_ lines: [String]) -> [String] {
        lines.filter { $0.contains(" own engine: item ") && $0.contains(" open at ") }
    }

    /// A load line that gave the next song with the current one.
    static func givesTheNext(_ line: String) -> Bool { line.contains(", next item ") }

    /// Three streamed FLAC originals (the first converted when `convertedFirst`), served from
    /// their own loopback servers; `configure` shapes the first song's server.
    static func threeSongs(
        _ rig: EngineTestRig, first: Data, convertedFirst: Bool = false, configure: @escaping @Sendable (RangeTestServer) -> Void = { _ in }
    ) async throws -> (tracks: [Track], client: Client, firstServer: RangeTestServer) {
        let cd = try await T.cd
        let tracks = PlaybackFixtures.tracks(3)
        let (one, server) = convertedFirst
            ? try await rig.convertedSource(first, tag: 1, configure: configure)
            : try await rig.source(first, tag: 1, configure: configure)
        let two = try await rig.source(cd.data, tag: 2).source
        let three = try await rig.source(cd.data, tag: 3).source
        let client = Client(urls: [tracks[0].id: one.url, tracks[1].id: two.url, tracks[2].id: three.url],
                            converted: convertedFirst ? [tracks[0].id] : [])
        return (tracks, client, server)
    }

    @Test func atALoadTheNextSongIsGivenWithTheCurrentOne() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let (tracks, client, _) = try await Self.threeSongs(rig, first: cd.data)
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, client)
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let plays = await T.waitUntil { coordinator.status == .playing }
            #expect(plays)
            let lines = Self.lines(log)
            let loads = Self.loads(lines)
            #expect(loads.count == 1 && Self.givesTheNext(loads[0]), "\(loads)")
            let load = try #require(lines.firstIndex { Self.loads([$0]).count == 1 })
            let playing = try #require(lines.firstIndex { $0.hasSuffix(" player playing at 0.0") })
            #expect(load < playing, "the next song comes before the current one plays")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// The current song's server holds its answers: the coordinator still waits for the song (it
    /// buffers), and the engine has the next song already.
    @Test func whileTheCurrentSongWaitsForItsBytesTheNextIsGivenAlready() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let (tracks, client, server) = try await Self.threeSongs(rig, first: cd.data) { $0.hold() }
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, client)
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let asked = await server.waitUntil { !$0.isEmpty }
            #expect(asked)
            let given = await T.waitUntil { Self.loads(Self.lines(log)).count == 1 }
            #expect(given)
            // (The engine says `.waiting` at the load: "Loading…" or buffering, never playing.)
            let opening = coordinator.status == .loading || coordinator.status == .buffering
            #expect(opening, "\(coordinator.status)")
            let loads = Self.loads(Self.lines(log))
            #expect(loads.count == 1 && Self.givesTheNext(loads[0]), "\(loads)")

            server.release()
            let plays = await T.waitUntil { coordinator.status == .playing }
            #expect(plays)
            #expect(Self.loads(Self.lines(log)).count == 1, "nothing opened again")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// A converted song scrubbed past what has arrived is opened again at the target: the reload
    /// comes with the next song.
    @Test func afterAScrubThatOpensTheSongAgainTheNextComesWithIt() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream(repeats: 4)
        try await EngineTestRig.withMainRig { rig in
            // The first answer hangs at 12 s of the stream; the second (the reopen) is whole.
            let (tracks, client, server) = try await Self.threeSongs(rig, first: stream.data, convertedFirst: true) {
                $0.shape(fromRequest: 1, RangeTestServer.Shape(events: [
                    RangeTestServer.BodyEvent(afterBodyBytes: stream.edge(atSeconds: 12), interruption: .hang),
                ]))
            }
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, client)
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let plays = await T.waitUntil { coordinator.status == .playing }
            #expect(plays)
            let arrived = await OwnPlayerEngineConvertedTests.waitUntil { h.engine.canSeekInPlace(to: 9) }
            #expect(arrived)
            #expect(!h.engine.canSeekInPlace(to: 14))

            coordinator.seek(to: 14)
            #expect(coordinator.delivery == .transcode(startSeconds: 14))
            let reopened = await server.waitUntil { $0.count == 2 }
            #expect(reopened)
            let playsAgain = await OwnPlayerEngineConvertedTests.waitUntil { coordinator.status == .playing }
            #expect(playsAgain)
            let loads = Self.loads(Self.lines(log))
            let allGiveTheNext = loads.allSatisfy { Self.givesTheNext($0) }
            #expect(loads.count == 2 && allGiveTheNext, "\(loads)")
            #expect(loads.last?.contains(" open at 0.0, next item ") == true, "the new conversion from its own start: \(loads)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// The current song's first answer is a server error: the coordinator's retry opens the song
    /// again, and the next song comes with it.
    @Test func afterARecoveryTheReopenedSongComesWithTheNext() async throws {
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let (tracks, client, server) = try await Self.threeSongs(rig, first: cd.data) { $0.answerNext(.serverError) }
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, client)
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let plays = await T.waitUntil { coordinator.status == .playing }
            #expect(plays, "\(coordinator.status)")
            #expect(coordinator.current?.track.id == tracks[0].id, "the same song, never a skip")
            #expect(server.requests.count >= 2)
            let lines = Self.lines(log)
            let failure = try #require(lines.firstIndex { $0.contains(" failure server ") })
            let loads = Self.loads(lines)
            let allGiveTheNext = loads.allSatisfy { Self.givesTheNext($0) }
            #expect(loads.count == 2 && allGiveTheNext, "\(loads)")
            let reload = try #require(lines.lastIndex { Self.loads([$0]).count == 1 })
            #expect(failure < reload, "the second load is the retry's")
            coordinator.pause()
            h.engine.setItems([])
        }
    }
}
