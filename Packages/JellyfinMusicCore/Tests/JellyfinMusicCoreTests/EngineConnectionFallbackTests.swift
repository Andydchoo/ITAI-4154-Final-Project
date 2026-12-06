import Foundation
@testable import JellyfinMusicCore
import Testing

/// Phase 36, increment 5: the AAC 128 fallback (decision 6) through the real coordinator and the
/// real `OwnPlayerEngine` on the fake renderer, from loopback servers: an original that gets no
/// bytes (a body cut at 0 bytes, a body that stalls after its status line), the server's AAC 128
/// conversion served. The coordinator's retries are 10 ms apart (`RecoveryPolicy(delays:)`), its
/// stall watch 2 s.
@MainActor
@Suite("Connection fallback on the own engine", .serialized)
struct EngineConnectionFallbackTests {
    typealias T = OwnPlayerEngineTests
    typealias C = OwnPlayerEngineConvertedTests

    static let policy = RecoveryPolicy(delays: Array(repeating: .milliseconds(10), count: 5), stallTimeout: .seconds(2))

    static func coordinator(
        _ rig: EngineTestRig, _ h: T.Harness, _ sources: FallbackSources, policy: RecoveryPolicy = Self.policy
    ) -> (PlaybackCoordinator, PlaybackEventLog) {
        let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
        let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store, policy: policy)
        let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
        coordinator.eventLog = log
        h.engine.eventLog = log
        return (coordinator, log)
    }

    /// The log's fallback lines without their times.
    static func fallbackLines(_ log: PlaybackEventLog) throws -> [String] {
        try T.logLines(log).compactMap { line in
            guard let space = line.firstIndex(of: " ") else { return nil }
            let body = String(line[line.index(after: space)...])
            return body.hasPrefix("fallback ") ? body : nil
        }
    }

    static func qualities(_ client: FallbackClient, _ track: Track) -> [AudioQuality] {
        client.asks(of: track).map { $0.quality }
    }

    static func failed(_ statuses: [PlaybackCoordinator.Status]) -> Bool {
        statuses.contains { if case .failed = $0 { true } else { false } }
    }

    @Test func anOriginalThatGetsNoBytesPlaysItsThirdTryAtAAC128AndTheNextSongAtTheNormalQuality() async throws {
        let stream = try await C.stream()
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            // The first try's body ends at 0 bytes; the second's stalls after its status line.
            let (original, originalServer) = try await rig.source(cd.data, tag: 1)
            originalServer.answerNext(.cut(afterBodyBytes: 0))
            originalServer.answerAll(.stallAfter(bodyBytes: 0))
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            let (next, nextServer) = try await rig.source(cd.data, tag: 3)
            let client = FallbackClient(originals: [tracks[0].id: original.url, tracks[1].id: next.url],
                                        conversions: [tracks[0].id: converted.url])
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, FallbackSources(client))
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = EngineHomesTests.Statuses()

            coordinator.play(tracks, startAt: 0)
            let plays = await C.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .playing
            }
            #expect(plays, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[0].id, "the same song, never a skip")
            #expect(Self.qualities(client, tracks[0]) == [.original, .original, .aac128])
            #expect(client.asks(of: tracks[0]).last == .init(trackID: tracks[0].id, start: 0, forced: true, quality: .aac128))
            #expect(coordinator.playsAtFallbackQuality)
            #expect(coordinator.delivery == .transcode(startSeconds: 0))
            #expect(coordinator.transcodeBitRate == 128_000)
            #expect(originalServer.requests.count == 2)
            #expect(convertedServer.requests.count == 1)
            #expect(statuses.seen.contains(.recovering(attempt: 2, maxAttempts: 5)), "\(statuses.seen)")
            #expect(!Self.failed(statuses.seen), "\(statuses.seen)")
            let lines = try T.logLines(log)
            #expect(lines.filter { $0.contains("failure network") }.count == 2, "\(lines)")
            #expect(lines.contains { $0.contains(" transcode(startSeconds: 0.0) at 0.0 quality aac128") }, "the open line says the quality asked")
            let fallback = try Self.fallbackLines(log)
            #expect(fallback.count == 2, "\(fallback)")
            #expect(fallback.first == "fallback aac128 chosen (connection), try 3, network failures 2")
            #expect(fallback.last?.hasPrefix("fallback aac128 plays ") == true)

            // The next song: opened ahead at the normal quality, joined, and current.
            let join = stream.samples * C.cdTick
            let end = join + cd.totalSamples * C.cdTick
            let joined = await C.waitUntil { h.probe.buffers.last?.endTicks == end }
            #expect(joined, "the next song was joined onto the fallback song")
            // Opened ahead with each try of the first (the own engine keeps it from competing).
            let nextAsked = Self.qualities(client, tracks[1])
            #expect(!nextAsked.isEmpty && nextAsked.allSatisfy { $0 == .original }, "\(nextAsked)")
            h.probe.setClock(join + 22_050 * C.cdTick)
            await h.engine.output?.lookAgain()
            let moved = await C.waitUntil { coordinator.current?.track.id == tracks[1].id }
            #expect(moved)
            #expect(!coordinator.playsAtFallbackQuality, "this song only")
            #expect(coordinator.delivery == .direct)
            #expect(Self.qualities(client, tracks[1]) == nextAsked, "the joined item, not asked again")
            #expect(nextServer.requests.count >= 1)
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// A scrub past what has arrived of the fallback song opens a new conversion there, at AAC 128;
    /// a scrub inside what arrived asks nothing. The song stays at the fallback.
    @Test func aScrubInsideTheFallbackSongStaysAtAAC128() async throws {
        let stream = try await C.stream()
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            let (original, originalServer) = try await rig.source(Data(count: 10), tag: 1)
            originalServer.answerAll(.cut(afterBodyBytes: 0))
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            // The first conversion hangs at 3.5 s of its stream (a song's conversion is longer than
            // the test's); the second (the scrub's) is whole.
            convertedServer.shape(fromRequest: 1, RangeTestServer.Shape(events: [
                RangeTestServer.BodyEvent(afterBodyBytes: stream.edge(atSeconds: 3.5), interruption: .hang),
            ]))
            let client = FallbackClient(originals: [tracks[0].id: original.url], conversions: [tracks[0].id: converted.url])
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, FallbackSources(client))
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let plays = await C.waitUntil { coordinator.status == .playing }
            #expect(plays, "\(coordinator.status)")
            #expect(coordinator.playsAtFallbackQuality)
            let arrived = await C.waitUntil { h.engine.canSeekInPlace(to: 1) }
            #expect(arrived)

            coordinator.seek(to: 1)
            await h.engine.commandsDone()
            #expect(client.asks(of: tracks[0]).count == 3, "inside what arrived: nothing asked")
            #expect(coordinator.delivery == .transcode(startSeconds: 0))

            coordinator.seek(to: 30)
            let reopened = await C.waitUntil { client.asks(of: tracks[0]).count == 4 }
            #expect(reopened, "\(client.asks(of: tracks[0]))")
            #expect(client.asks(of: tracks[0]).last == .init(trackID: tracks[0].id, start: 30, forced: true, quality: .aac128))
            let playsAgain = await C.waitUntil { coordinator.status == .playing && coordinator.delivery == .transcode(startSeconds: 30) }
            #expect(playsAgain, "\(coordinator.status)")
            #expect(coordinator.playsAtFallbackQuality)
            #expect(coordinator.transcodeBitRate == 128_000)
            #expect(convertedServer.requests.count == 2)
            let fallback = try Self.fallbackLines(log)
            #expect(fallback.filter { $0.contains(" chosen ") }.count == 1, "\(fallback)")
            #expect(fallback.filter { $0.contains(" plays ") }.count == 1, "the song's first sound once: \(fallback)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// The conversion fails too: the song gives up as today, after the same tries (the first open
    /// and five retries), on the same song, with today's failure.
    @Test func everyTryFailingGivesUpAfterTodaysTries() async throws {
        let stream = try await C.stream()
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let (original, originalServer) = try await rig.source(Data(count: 10), tag: 1)
            originalServer.answerAll(.cut(afterBodyBytes: 0))
            // Less than a start needs, then the connection is closed.
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2) {
                $0.interrupt(atFileByte: stream.edges[8] + 30, .cut)
            }
            let client = FallbackClient(originals: [tracks[0].id: original.url], conversions: [tracks[0].id: converted.url])
            let h = T.harness(rig)
            let (coordinator, log) = Self.coordinator(rig, h, FallbackSources(client))
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = EngineHomesTests.Statuses()

            coordinator.play(tracks, startAt: 0)
            let gaveUp = await C.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .failed(.network)
            }
            #expect(gaveUp, "\(statuses.seen)")
            #expect(!statuses.seen.contains(.playing), "\(statuses.seen)")
            #expect(Self.qualities(client, tracks[0]) == [.original, .original] + Array(repeating: .aac128, count: 4))
            #expect(originalServer.requests.count == 2)
            #expect(convertedServer.requests.count == 4)
            #expect(coordinator.current?.track.id == tracks[0].id, "never a skip")
            #expect(!coordinator.wantsToPlay)
            let fallback = try Self.fallbackLines(log)
            #expect(fallback == ["fallback aac128 chosen (connection), try 3, network failures 2",
                                 "fallback aac128 gave up (network), try 6"], "\(fallback)")
            h.engine.setItems([])
        }
    }

    /// The phone goes offline before the third try: it waits for the network, spends no try and
    /// asks for no conversion; when the network returns the tries start again at the normal quality.
    @Test func offlineBeforeTheThirdTryWaitsForTheNetworkWithoutAFallback() async throws {
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            let (original, originalServer) = try await rig.source(Data(count: 10), tag: 1)
            originalServer.answerAll(.cut(afterBodyBytes: 0))
            let (converted, convertedServer) = try await rig.convertedSource(Data(count: 100), tag: 2)
            let client = FallbackClient(originals: [tracks[0].id: original.url], conversions: [tracks[0].id: converted.url])
            let h = T.harness(rig)
            // The third try waits 2 s: time for the test to take the network away first.
            let policy = RecoveryPolicy(delays: [.milliseconds(10), .seconds(2), .milliseconds(10), .milliseconds(10), .milliseconds(10)],
                                        stallTimeout: .seconds(2))
            let (coordinator, log) = Self.coordinator(rig, h, FallbackSources(client), policy: policy)
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let secondFailed = await C.waitUntil { coordinator.status == .recovering(attempt: 2, maxAttempts: 5) }
            #expect(secondFailed, "\(coordinator.status)")
            coordinator.isNetworkAvailable = false
            let waits = await C.waitUntil { coordinator.status == .waitingForNetwork }
            #expect(waits, "\(coordinator.status)")
            #expect(Self.qualities(client, tracks[0]) == [.original, .original])
            #expect(!coordinator.playsAtFallbackQuality)
            #expect(coordinator.wantsToPlay)
            #expect(coordinator.current?.track.id == tracks[0].id)

            coordinator.isNetworkAvailable = true
            coordinator.networkBecameAvailable()
            let triedAgain = await C.waitUntil { originalServer.requests.count >= 3 }
            #expect(triedAgain)
            let firstThree = Array(Self.qualities(client, tracks[0]).prefix(3))
            #expect(firstThree == [.original, .original, .original], "the first try since the network returned")
            #expect(convertedServer.requests.isEmpty)
            let fallback = try Self.fallbackLines(log)
            #expect(fallback.isEmpty)
            coordinator.pause()
            h.engine.setItems([])
        }
    }
}
