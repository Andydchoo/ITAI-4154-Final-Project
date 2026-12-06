import Foundation
@testable import JellyfinMusicCore
import Synchronization
import Testing

/// Phase 34 increment 8, from iPhone run 2: the next song opens only once the current one's
/// buffer is safe or its end is near (`EngineOptions.NextOpen.whenSafe`), and a reload of the same
/// entry goes on from the bytes its last item fetched (`OwnPlayerEngine.kept`).
extension EngineOutputTests {
    /// `longFile()`'s 60 frames behind a 100 kB picture, for the tests of a network error while
    /// a song opens (a body that stops at byte 30,000): the header walk's read after the picture
    /// still waits there. Since Phase 35 (increment 3) the open asks only for the header's bytes,
    /// and `longFile()`'s header (42 bytes) is walked long before byte 30,000. The picture ends
    /// within the walk's read-through reach, so the running request serves that read.
    static func headerPast30000File() -> FLACTestFiles.File {
        EngineOutputFillTests.file(picture: 100_000)
    }

    static func safeOptions(ahead: Double, nearEnd: Double) -> EngineOptions {
        EngineOptions(muted: true, nextOpen: .whenSafe(ahead: ahead, nearEnd: nearEnd))
    }

    /// The current song's bytes stop at 40 % (its fill runs on, waiting): 3 s ahead never
    /// arrive and 5.6 s are left, so the next song isn't opened, and its server asked nothing.
    @Test func aNextSongWaitsWhileTheCurrentSongsFillRuns() async throws {
        let first = await Task.detached { Self.longFile() }.value
        let second = try FLACFixture.shared(FLACFixture.cdName)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1, log: log) {
                $0.answerAll(.stallAfter(bodyBytes: first.data.count * 4 / 10))
            }
            let (songB, serverB) = try await rig.song(second.data, tag: 2, log: log)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: Self.safeOptions(ahead: 3, nearEnd: 1), log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) > 2 * Self.second - 2 * Self.block })
            // Nothing to wait on: the watch looks every half second. Twice that.
            try await Task.sleep(for: .seconds(1))
            await output.lookAgain()
            #expect(serverB.requests.isEmpty, "\(log.text)")
            #expect(await output.snapshot().nextOpens == 0)
            await output.stop()
        }
    }

    /// The current song's file arrives whole at once: the next one opens ("buffer safe"), and
    /// the join is gapless as before.
    @Test func aNextSongOpensOnceTheCurrentFileHasArrivedAndJoinsGaplessly() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = await Task.detached { Self.longFile() }.value
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1, log: log)
            let (songB, serverB) = try await rig.song(second.data, tag: 2, log: log)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: Self.safeOptions(ahead: 30, nearEnd: 0), log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            #expect(await Self.becomes { await output.snapshot().nextOpens == 1 }, "\(log.text)")
            #expect(await output.snapshot().lastNextOpen == .bufferSafe)
            #expect(await serverB.waitUntil { !$0.isEmpty })

            let join = first.totalSamples * Self.cdTick
            probe.setClock(Self.cdTick)
            await output.lookAgain()
            probe.setClock(join - 100 * Self.cdTick)
            await output.lookAgain()
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) >= join + Self.second }, "\(log.text)")
            Self.expectFollowsOn(probe, join: join, log: log)
            await output.stop()
        }
    }

    /// The current song's bytes stop at 80 %: never 30 s ahead, but with the clock 1.9 s before
    /// its end (2 s allowed) the next song opens ("near the end").
    @Test func aNextSongOpensNearTheEndWhileTheCurrentFillStillRuns() async throws {
        let first = await Task.detached { Self.longFile() }.value
        let second = try FLACFixture.shared(FLACFixture.cdName)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1, log: log) {
                $0.answerAll(.stallAfter(bodyBytes: first.data.count * 8 / 10))
            }
            let (songB, serverB) = try await rig.song(second.data, tag: 2, log: log)
            let probe = EngineRendererProbe()
            let output = Self.output(probe, options: Self.safeOptions(ahead: 30, nearEnd: 2), log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Self.start(events, .load), "\(log.text)")
            let end = first.totalSamples * Self.cdTick
            for seconds in [1, 2, 3] {
                #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) > Int64(seconds) * Self.second + Self.second / 2 }, "\(log.text)")
                probe.setClock(Int64(seconds) * Self.second)
                await output.lookAgain()
            }
            #expect(await output.snapshot().nextOpens == 0, "3 s in, 2.6 s left: \(log.text)")
            #expect(serverB.requests.isEmpty)
            #expect(await Self.waitUntil(events, log: log) { (probe.buffers.last?.endTicks ?? 0) > end - 2 * Self.second + Self.second / 4 }, "\(log.text)")
            probe.setClock(end - 19 * Self.second / 10)
            await output.lookAgain()
            #expect(await Self.becomes { await output.snapshot().nextOpens == 1 }, "\(log.text)")
            #expect(await output.snapshot().lastNextOpen == .nearEnd)
            #expect(await serverB.waitUntil { !$0.isEmpty })
            await output.stop()
        }
    }

    /// Phase 35 increment 2: the loaded song's open fails with a network error (the header
    /// read's connection drops once 30,000 bytes have arrived). The output keeps the song's
    /// fetcher open until the stop, and `stop(sparing:)` hands it back open, with its bytes;
    /// a plain `stop()` would close it. (Before the fix the failed open closed it at once.)
    @Test func aNetworkErrorWhileTheSongOpensKeepsItsFetcherForTheStopThatSparesIt() async throws {
        let file = await Task.detached { Self.headerPast30000File() }.value
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(file.data, log: log) { $0.interrupt(atFileByte: 30_000, .hang) }
            let probe = EngineRendererProbe()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            #expect(await Self.becomes { await song.fetcher.snapshot.cachedRanges.first == 0..<30_000 }, "\(log.text)")
            server.endHangs(cutting: true)
            #expect(await Self.failure(events) == .playback(.network), "\(log.text)")
            // A close would come from a task the failed open starts: given time to run, it
            // would have (it did, within milliseconds, before the fix).
            try await Task.sleep(for: .milliseconds(200))
            #expect(await !EngineTrackDriver.isClosed(song.fetcher), "open after the failed open: \(log.text)")
            await output.stop(sparing: song.fetcher)
            try await Task.sleep(for: .milliseconds(200))
            #expect(await !EngineTrackDriver.isClosed(song.fetcher), "open after the stop that spares it")
            #expect(await song.fetcher.snapshot.cachedRanges.first == 0..<30_000, "its bytes kept")
            await song.fetcher.close()
        }
    }

    /// The same failure without the sparing stop: the output's `stop()` closes the fetcher, so
    /// nothing is left open when the owner doesn't take it.
    @Test func aNetworkErrorWhileTheSongOpensLeavesNoFetcherOpenAfterAPlainStop() async throws {
        let file = await Task.detached { Self.headerPast30000File() }.value
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(file.data) { $0.interrupt(atFileByte: 30_000, .hang) }
            let output = Self.output(EngineRendererProbe())
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            #expect(await Self.becomes { await song.fetcher.snapshot.cachedRanges.first == 0..<30_000 })
            server.endHangs(cutting: true)
            #expect(await Self.failure(events) == .playback(.network))
            await output.stop()
            #expect(await Self.closed(song.fetcher))
        }
    }

    /// The same failure, then the next load of another song: the load lets the failed song go
    /// and closes its fetcher (the "next load" half of the rule; its fill would go on otherwise).
    @Test func aNetworkErrorWhileTheSongOpensLeavesNoFetcherOpenAfterTheNextLoad() async throws {
        let file = await Task.detached { Self.headerPast30000File() }.value
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(file.data) { $0.interrupt(atFileByte: 30_000, .hang) }
            let (other, _) = try await rig.song(file.data, tag: 2)
            let output = Self.output(EngineRendererProbe())
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            #expect(await Self.becomes { await song.fetcher.snapshot.cachedRanges.first == 0..<30_000 })
            server.endHangs(cutting: true)
            #expect(await Self.failure(events) == .playback(.network))
            await output.load(other)
            #expect(await Self.closed(song.fetcher), "the failed song's fetcher is closed by the next load")
            await output.stop()
        }
    }
}

extension OwnPlayerEngineTests {
    static func keepingHarness(
        _ rig: EngineTestRig, keptFetcherLife: Duration = .seconds(60),
        keptFetcherQuiet: Duration = OwnPlayerEngine.defaultKeptFetcherQuiet
    ) -> Harness {
        let factory = EngineRendererFactory()
        let engine = OwnPlayerEngine(
            cacheFolder: rig.folder.appending(path: "own", directoryHint: .isDirectory),
            fetcherOptions: EngineTestRig.fetcherOptions(), timePoll: .milliseconds(50), stuckClockLimit: .seconds(60),
            keptFetcherLife: keptFetcherLife, keptFetcherQuiet: keptFetcherQuiet
        ) {
            EngineOutput(options: EngineOptions(muted: true, maximumAhead: 10, nextOpen: .safe), log: nil) { factory.make() }
        }
        let harness = Harness(engine: engine, factory: factory)
        harness.recorder.attach(engine)
        return harness
    }

    /// The same song for the same entry, from a URL with another query (the address verified
    /// again), under a new item id.
    static func again(_ spec: PlayerItemSpec, url: URL? = nil) -> PlayerItemSpec {
        let old = spec.source
        let moved = url ?? URL(string: old.url.absoluteString + "&again=1")!
        let source = StreamSource(trackID: old.trackID, url: moved, headers: old.headers, delivery: old.delivery, container: old.container)
        return PlayerItemSpec(entryID: spec.entryID, source: source, volume: spec.volume)
    }

    @Test func aReloadOfTheSameEntryUnderANewIDGoesOnFromItsCachedBytes() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, server) = try await rig.source(cd.data, tag: 1)
            let a = Self.spec(source)
            let h = Self.keepingHarness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let fetcher = try #require(h.engine.song(for: a.id)?.fetcher)
            try await fetcher.waitUntilComplete()
            let requests = server.requests.count

            // The coordinator's reopen after a failure, then its retry.
            h.engine.removeItems(keepingDownloadOf: nil)
            #expect(h.engine.keptFetcher === fetcher)
            let retry = Self.again(a)
            let played = h.recorder.events.count
            h.engine.play()
            h.engine.setItems([retry])
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: played) != nil })
            #expect(h.engine.song(for: retry.id)?.fetcher === fetcher)
            #expect(server.requests.count == requests, "no request for cached bytes")
            #expect(h.engine.keptFetcher == nil)
            #expect(await !EngineTrackDriver.isClosed(fetcher))
            h.engine.setItems([])
        }
    }

    /// The file behind the entry changed (another length): the first answer fails the reload as
    /// `.server`, nothing is kept from it, and the next reload fetches from 0.
    @Test func aReloadWhoseFileHasAnotherLengthStartsFresh() async throws {
        let cd = try await Self.cd
        let long = await Task.detached { EngineOutputTests.longFile() }.value
        try await EngineTestRig.withMainRig { rig in
            let (source, server) = try await rig.source(long.data, tag: 1)
            // 40 % of the file arrives, then nothing: the cache stays partial.
            server.answerAll(.stallAfter(bodyBytes: long.data.count * 4 / 10))
            let (changed, changedServer) = try await rig.source(cd.data, tag: 1)
            let a = Self.spec(source)
            let h = Self.keepingHarness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let fetcher = try #require(h.engine.song(for: a.id)?.fetcher)
            h.engine.removeItems(keepingDownloadOf: nil)
            #expect(h.engine.keptFetcher === fetcher)

            let retry = Self.again(a, url: changed.url)
            h.engine.play()
            h.engine.setItems([retry])
            #expect(await Self.waitUntil { h.recorder.failures.contains(.failed(retry.id, .server)) }, "\(h.recorder.events)")
            #expect(h.engine.keptFetcher == nil)
            // The engine closes it from a task: the close can come after the failure's event.
            #expect(await EngineOutputTests.closed(fetcher))

            let fresh = Self.again(a, url: changed.url)
            let before = changedServer.requests.count
            let played = h.recorder.events.count
            h.engine.removeItems(keepingDownloadOf: nil)
            h.engine.play()
            h.engine.setItems([fresh])
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: played) != nil })
            #expect(h.engine.song(for: fresh.id)?.fetcher !== fetcher)
            let first = changedServer.requests.dropFirst(before).first?.range
            #expect(first?.hasPrefix("bytes=0-") == true, "\(String(describing: first))")
            h.engine.setItems([])
        }
    }

    @Test func anotherEntryDoesntTakeTheKeptFetcherAndItsLoadClosesIt() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, _) = try await rig.source(cd.data, tag: 1)
            let a = Self.spec(source)
            let h = Self.keepingHarness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let fetcher = try #require(h.engine.song(for: a.id)?.fetcher)
            h.engine.removeItems(keepingDownloadOf: nil)
            #expect(h.engine.keptFetcher === fetcher)

            let other = Self.spec(source)
            h.engine.play()
            h.engine.setItems([other])
            #expect(h.engine.song(for: other.id)?.fetcher !== fetcher)
            #expect(h.engine.keptFetcher == nil)
            #expect(await EngineOutputTests.closed(fetcher))
            h.engine.setItems([])
        }
    }

    @Test func theKeptFetcherIsClosedAfterItsTimeAndOnARebuild() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, _) = try await rig.source(cd.data, tag: 1)
            let a = Self.spec(source)
            let h = Self.keepingHarness(rig, keptFetcherLife: .milliseconds(300))
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let timed = try #require(h.engine.song(for: a.id)?.fetcher)
            h.engine.removeItems(keepingDownloadOf: nil)
            #expect(h.engine.keptFetcher === timed)
            #expect(await EngineOutputTests.closed(timed), "after its time")
            #expect(h.engine.keptFetcher == nil)

            let b = Self.spec(source)
            h.engine.play()
            h.engine.setItems([b])
            #expect(await Self.waitUntil { h.engine.song(for: b.id) != nil })
            let rebuilt = try #require(h.engine.song(for: b.id)?.fetcher)
            h.engine.removeItems(keepingDownloadOf: nil)
            #expect(h.engine.keptFetcher === rebuilt)
            h.engine.rebuild()
            #expect(h.engine.keptFetcher == nil)
            #expect(await EngineOutputTests.closed(rebuilt), "on a rebuild")
        }
    }

    /// Waits up to `timeout` for an actor's state.
    static func waitUntil(timeout: Duration, _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// No reload within the quiet time (the coordinator waits for the network, or stays paused):
    /// the kept fetcher's running request stops; the reload that comes later fills again.
    @Test func aKeptFetchersFillIsHeldWhenNoReloadComesAndGoesOnWithTheReload() async throws {
        let long = await Task.detached { EngineOutputTests.longFile() }.value
        try await EngineTestRig.withMainRig { rig in
            let (source, server) = try await rig.source(long.data, tag: 1)
            server.answerAll(.stallAfter(bodyBytes: long.data.count * 4 / 10))
            let a = Self.spec(source)
            let h = Self.keepingHarness(rig, keptFetcherQuiet: .milliseconds(300))
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let fetcher = try #require(h.engine.song(for: a.id)?.fetcher)
            h.engine.removeItems(keepingDownloadOf: nil)
            let runningWhenKept = await fetcher.snapshot.isFetching
            #expect(runningWhenKept, "the stalled request goes on for a quick retry")
            // Well inside the fetcher's 30 s idle timeout.
            #expect(await Self.waitUntil(timeout: .seconds(2)) { await !fetcher.snapshot.isFetching }, "held")
            #expect(h.engine.keptFetcher === fetcher)
            #expect(await !EngineTrackDriver.isClosed(fetcher))

            server.answerAll(.normal)
            let retry = Self.again(a)
            let played = h.recorder.events.count
            h.engine.play()
            h.engine.setItems([retry])
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: played) != nil })
            #expect(h.engine.song(for: retry.id)?.fetcher === fetcher)
            try await fetcher.waitUntilComplete()
            let starts = server.requests.compactMap(\.range)
            #expect(starts.filter { $0.hasPrefix("bytes=0-") }.count == 1, "\(starts)")
            h.engine.setItems([])
        }
    }

    /// The reviewer's path through the real coordinator: the song fails `.network`, the
    /// coordinator reopens (`removeItems`) and reloads it after its delay, from another address;
    /// the reload asks the new address only for the bytes the fetcher hasn't got.
    @Test func theCoordinatorsRetryAfterANetworkFailureGoesOnFromTheCachedBytes() async throws {
        let long = await Task.detached { EngineOutputTests.longFile() }.value
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            let cut = long.data.count * 4 / 10
            let (first, lost) = try await rig.source(long.data, tag: 1)
            lost.answerAll(.stallAfter(bodyBytes: cut))
            let (second, server) = try await rig.source(long.data, tag: 1)
            let address = MovingAddress(first.url)
            let h = Self.keepingHarness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let policy = RecoveryPolicy(delays: [.milliseconds(1), .milliseconds(1)], stallTimeout: .seconds(60))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: MovingSources(address), store: store, policy: policy)
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            #expect(await Self.waitUntil { coordinator.status == .playing })
            #expect(await lost.waitUntil { $0.first?.bodyBytesSent == cut })

            // The address is lost: the waiting read fails `.network`.
            address.url.withLock { $0 = second.url }
            lost.stop()
            // (The coordinator has the engine's events: only the reload at the new address tells.)
            #expect(await server.waitUntil { !$0.isEmpty }, "reloaded")
            #expect(await Self.waitUntil { coordinator.status == .playing })
            let ranges = server.requests.compactMap(\.range)
            #expect(ranges.first?.hasPrefix("bytes=\(cut)-") == true, "no request for cached bytes: \(ranges)")
            #expect(!ranges.contains { $0.hasPrefix("bytes=0-") }, "\(ranges)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// Phase 35 increment 2: a network error while the song opens (the header read's
    /// connection drops once 30,000 bytes have arrived) fails the item `.network`; the fetcher
    /// kept for the reload is open, and the reload of the same entry adopts it and goes on from
    /// byte 30,000. Before the fix it adopted a fetcher the failed open had closed and failed at
    /// once with `.other` (`.cancelled`).
    @Test func aReloadAfterANetworkErrorInTheOpenGoesOnFromTheKeptBytes() async throws {
        let long = await Task.detached { EngineOutputTests.headerPast30000File() }.value
        try await EngineTestRig.withMainRig { rig in
            let (source, server) = try await rig.source(long.data, tag: 1)
            server.interrupt(atFileByte: 30_000, .hang)
            let a = Self.spec(source)
            let h = Self.keepingHarness(rig)
            h.engine.play()
            h.engine.setItems([a])
            let fetcher = try #require(h.engine.song(for: a.id)?.fetcher)
            #expect(await Self.waitUntil(timeout: .seconds(5)) { await fetcher.snapshot.cachedRanges.first == 0..<30_000 })
            server.endHangs(cutting: true)
            #expect(await Self.waitUntil { h.recorder.failures.contains(.failed(a.id, .network)) }, "\(h.recorder.events)")
            #expect(h.recorder.states.contains(.playing) == false, "it failed in the open")
            #expect(h.engine.keptFetcher === fetcher)
            #expect(await !EngineTrackDriver.isClosed(fetcher), "the kept fetcher is open")
            let before = server.requests.count

            let retry = Self.again(a)
            let played = h.recorder.events.count
            h.engine.removeItems(keepingDownloadOf: nil)
            h.engine.play()
            h.engine.setItems([retry])
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: played) != nil }, "\(h.recorder.events)")
            #expect(h.engine.song(for: retry.id)?.fetcher === fetcher)
            let failures = h.recorder.failures
            #expect(failures == [.failed(a.id, .network)], "\(failures)")
            let ranges = server.requests.dropFirst(before).map { $0.range ?? "none" }
            #expect(ranges.first?.hasPrefix("bytes=30000-") == true, "goes on from the kept bytes: \(ranges)")
            #expect(!ranges.contains { $0.hasPrefix("bytes=0-") }, "\(ranges)")
            h.engine.setItems([])
            #expect(await EngineOutputTests.closed(fetcher), "closed by the emptying")
        }
    }

    /// An address the test moves, read by every source the client makes.
    final class MovingAddress: Sendable {
        let url: Mutex<URL>
        init(_ url: URL) { self.url = Mutex(url) }
    }

    final class MovingSources: PlaybackSourceProvider {
        let address: MovingAddress
        init(_ address: MovingAddress) { self.address = address }
        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient { MovingClient(address: address) }
    }

    struct MovingClient: StreamClient {
        let address: MovingAddress
        var serverID: String? { "server" }

        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
            guard !forceTranscode else { throw PlaybackFailure.server }
            return StreamSource(trackID: track.id, url: address.url.withLock { $0 }, headers: ["Authorization": EngineTestRig.token],
                                delivery: .direct, container: track.container)
        }
    }

    @Test func theStuckClockLimitIsTwoSecondsAndTheProofsStaysOne() {
        #expect(OwnPlayerEngine.defaultStuckClockLimit == .seconds(2))
        #expect(EngineProofWatchdog.limit == .seconds(1))
    }
}
