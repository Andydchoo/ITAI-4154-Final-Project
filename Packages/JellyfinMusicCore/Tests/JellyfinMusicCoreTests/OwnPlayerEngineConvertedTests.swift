import Foundation
import Synchronization
@testable import JellyfinMusicCore
import Testing

extension OwnPlayerEngineTests {
/// `OwnPlayerEngine` with converted songs (Phase 35, increment 6) against the loopback server
/// (chunked, as the user's server sends them) and fake renderers: the stream's times, no
/// duration, the seek in place, a cut, the next song kept across a reopen, and the real
/// coordinator driving it.
@MainActor
@Suite("Own player engine with converted songs", .serialized)
struct OwnPlayerEngineConvertedTests {
    typealias T = OwnPlayerEngineTests
    static let cdTick = EngineOutputTests.cdTick
    nonisolated static let pace = RangeTestServer.Pace(chunk: 4_096, interval: .milliseconds(1))

    static func tick(_ seconds: Double) -> Int64 { Int64(seconds * 44_100) * cdTick }

    /// The test's converted song, made off the main actor (reading the fixture and walking its
    /// frames would hold the main actor up for milliseconds, more under load, while the
    /// coordinator's own tests time their stall watch on it; as `OwnPlayerEngineTests.cd`).
    static func stream(repeats: Int = 1) async throws -> ConvertedTestStream {
        try await Task.detached { try ConvertedTestStream.make(repeats: repeats) }.value
    }

    /// The engine tests' wait with room for a loaded parallel run (a hop to the main actor can
    /// take seconds there).
    static func waitUntil(_ condition: () -> Bool) async -> Bool {
        await T.waitUntil(timeout: .seconds(20), condition)
    }

    @Test func aConvertedSongPlaysWithItsStreamsTimesNoDurationAndItsLogLines() async throws {
        let stream = try await Self.stream()
        try await EngineTestRig.withMainRig { rig in
            // The body hangs at its middle until the song plays: opened without a total, which is
            // learnt from the frames once the rest has arrived.
            let (source, server) = try await rig.convertedSource(stream.data, startSeconds: 30) {
                $0.interrupt(atFileByte: stream.edges[stream.frames / 2], .hang)
            }
            let h = T.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            let a = T.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            // The time is the stream's (the coordinator adds the conversion's start).
            h.probe.setClock(11_025 * Self.cdTick)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains(0.25) })
            let tag = PlaybackEventLog.tag(a.id)
            // The rest arrives; the whole stream is enqueued (10 s ahead allowed), so its total is learnt.
            server.endHangs(cutting: false)
            var lines: [String] = []
            #expect(await Self.waitUntil {
                lines = (try? T.logLines(log)) ?? []
                return lines.contains { $0.contains("own engine: item \(tag) stream ") && $0.hasSuffix("learnt from its frames") }
            }, "\(lines)")
            // No duration is ever said for it: the stream's length is the rest of the song.
            let ready = h.recorder.events.filter { if case .ready(a.id, _) = $0 { true } else { false } }
            #expect(!ready.isEmpty)
            #expect(ready.allSatisfy { $0 == .ready(a.id, duration: nil) }, "\(ready)")
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) source transcode none") }, "\(lines)")
            #expect(lines.contains { $0.contains("own engine: item \(tag) fetch #1 start 0 to end") }, "\(lines)")
            #expect(lines.contains { $0.contains("own engine: item \(tag) fetch #1 status 200") && $0.hasSuffix(", chunked") }, "\(lines)")
            #expect(lines.contains { $0.contains("own engine: item \(tag) fetch #1 done at \(stream.data.count), \(stream.frames) frames") }, "\(lines)")
            #expect(server.requests.count == 1)
            #expect(h.recorder.failures.isEmpty)
            h.engine.setItems([])
        }
    }

    /// C3: the engine says whether a seek can be made in place, from what has arrived, and makes
    /// it without a request.
    @Test func aSeekIntoWhatHasArrivedIsMadeInPlaceAndTheEngineSaysWhereItCan() async throws {
        let stream = try await Self.stream(repeats: 4)
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            // 16 s; the body hangs at 12 s.
            let (source, server) = try await rig.convertedSource(stream.data) { $0.interrupt(atFileByte: stream.edge(atSeconds: 12), .hang) }
            let h = T.harness(rig)
            #expect(!h.engine.canSeekInPlace(to: 1), "nothing open")
            let a = T.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            #expect(await Self.waitUntil { h.engine.canSeekInPlace(to: 9.5) }, "about 12 s have arrived; the last 2 are left as a margin")
            #expect(!h.engine.canSeekInPlace(to: 11))
            #expect(!h.engine.canSeekInPlace(to: 14))
            #expect(!h.engine.canSeekInPlace(to: -1))
            #expect(!h.engine.canSeekInPlace(to: .nan))

            let sought = await h.engine.seek(to: 5)
            #expect(sought)
            let returned = h.recorder.events.count
            #expect(await Self.waitUntil { !h.recorder.times(of: a.id, after: returned).isEmpty })
            #expect(h.recorder.times(of: a.id, after: returned).first == 5)
            #expect(server.requests.count == 1, "no request for the seek")

            // Arrived whole: every place in it, and past its end (the song then ends).
            server.endHangs(cutting: false)
            #expect(await Self.waitUntil { h.engine.canSeekInPlace(to: 15.9) })
            #expect(h.engine.canSeekInPlace(to: 100))
            #expect(server.requests.count == 1)
            h.engine.setItems([])

            // An original is never one the engine answers yes for (the coordinator doesn't ask).
            let (direct, _) = try await rig.source(cd.data, tag: 2)
            let b = T.spec(direct)
            h.engine.play()
            h.engine.setItems([b])
            #expect(await Self.waitUntil { h.recorder.index(of: .ready(b.id, duration: Double(cd.totalSamples) / 44_100)) != nil })
            try await Task.sleep(for: .milliseconds(120))
            #expect(!h.engine.canSeekInPlace(to: 0.5))
            h.engine.setItems([])
        }
    }

    /// C2: a transfer cut inside a frame plays what arrived, then fails once as `.network`; the
    /// engine is empty, nothing is kept, nothing was asked again.
    @Test func aCutConvertedSongFailsAsNetworkOnceAndKeepsNothing() async throws {
        let stream = try await Self.stream(repeats: 2)
        try await EngineTestRig.withMainRig { rig in
            // The body is held at the cut until the fetcher has every byte before it, then closed
            // there (right after the bytes, under load, `URLSession` may drop some of them).
            let cut = stream.edges[stream.frames / 2] + 30
            let (source, server) = try await rig.convertedSource(stream.data) { $0.interrupt(atFileByte: cut, .hang) }
            let h = T.harness(rig)
            let a = T.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            let fetcher = try #require(h.engine.song(for: a.id)?.source as? ProgressiveFetcher)
            #expect(await ProgressiveFetcherTests.has(fetcher, cut))
            #expect(h.recorder.failures.isEmpty)
            server.endHangs(cutting: true)
            // What arrived plays first: the song fails only once the clock has played what is enqueued.
            let whole = Int64(stream.frames / 2) * 1_024
            #expect(await Self.waitUntil { EngineOutputTests.samples(h.probe.buffers) >= whole - 2 * 1_024 }, "every whole frame but the last is enqueued")
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            try await Task.sleep(for: .milliseconds(150))
            #expect(h.recorder.failures.isEmpty, "no failure while what arrived still plays")
            h.probe.setClock(h.probe.buffers.last?.endTicks ?? 0)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            #expect(h.recorder.failures == [.failed(a.id, .network)])
            #expect(h.recorder.advances.isEmpty, "a cut is never an end")
            #expect(h.engine.keptFetcher == nil)
            #expect(await h.snapshot()?.state == .idle)
            #expect(server.requests.count == 1)
            #expect(EngineOutputTests.samples(h.probe.buffers) <= whole)
        }
    }

    /// The next converted song, arrived whole, is kept across the current song's reopen and played
    /// from its file without asking the server again; one that hasn't arrived whole, and one the
    /// next window doesn't want, is let go.
    @Test func theNextConvertedSongArrivedWholeIsKeptAcrossAReopen() async throws {
        let stream = try await Self.stream()
        try await EngineTestRig.withMainRig { rig in
            let hang = stream.edges[stream.frames / 2]
            let (first, firstServer) = try await rig.convertedSource(stream.data, tag: 1) { $0.interrupt(atFileByte: hang, .hang) }
            let (second, secondServer) = try await rig.convertedSource(stream.data, tag: 2) { $0.setPace(Self.pace) }
            let h = T.harness(rig)
            let a = T.spec(first)
            let b = T.spec(second)
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            #expect(await Self.waitUntil { h.engine.nextHasArrivedWhole }, "the next song was fetched ahead whole")
            let kept = try #require(h.engine.song(for: b.id)?.source as? ProgressiveFetcher)

            // The coordinator's reopen of the current song (after a failure, or for a seek past what arrived).
            let keptOnce = h.engine.removeItems(keepingDownloadOf: b.id)
            #expect(keptOnce)
            #expect(await firstServer.waitUntil { $0.first?.clientClosedEarly == true }, "the current song's transfer is cancelled")
            await h.engine.commandsDone()
            #expect(FileManager.default.fileExists(atPath: kept.cacheFileURL.path(percentEncoded: false)))

            let (again, againServer) = try await rig.convertedSource(stream.data, tag: 3, startSeconds: 2) { $0.setPace(Self.pace) }
            let a2 = PlayerItemSpec(entryID: a.entryID, source: again, volume: 1)
            h.engine.setItems([a2, b])
            h.engine.play()
            // Both songs enqueued back to back on the new timeline, the second from its file.
            let end = 2 * stream.samples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.buffersSinceFlush.last?.endTicks == end })
            #expect(EngineOutputTests.areContiguous(h.probe.buffersSinceFlush))
            #expect(secondServer.requests.count == 1, "not asked again")
            #expect(againServer.requests.count == 1)
            #expect(h.engine.song(for: b.id)?.source === kept)
            #expect(h.recorder.failures.isEmpty)

            // Kept again, then a window that doesn't want it: let go, its file deleted.
            #expect(await Self.waitUntil { h.engine.nextHasArrivedWhole })
            let keptAgain = h.engine.removeItems(keepingDownloadOf: b.id)
            #expect(keptAgain)
            let (other, _) = try await rig.convertedSource(stream.data, tag: 4) { $0.setPace(Self.pace) }
            h.engine.setItems([T.spec(again), T.spec(other)])
            #expect(await Self.waitUntil { !FileManager.default.fileExists(atPath: kept.cacheFileURL.path(percentEncoded: false)) })
            h.engine.setItems([])
        }
    }

    @Test func aNextSongStillArrivingIsNotKeptAndItsTransferIsCancelled() async throws {
        let stream = try await Self.stream()
        try await EngineTestRig.withMainRig { rig in
            let hang = stream.edges[stream.frames / 2]
            let (first, _) = try await rig.convertedSource(stream.data, tag: 1) { $0.setPace(Self.pace) }
            let (second, secondServer) = try await rig.convertedSource(stream.data, tag: 2) { $0.interrupt(atFileByte: hang, .hang) }
            let h = T.harness(rig)
            let a = T.spec(first)
            let b = T.spec(second)
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await secondServer.waitUntil { $0.count == 1 }, "the next song was opened ahead")
            let kept = h.engine.removeItems(keepingDownloadOf: b.id)
            #expect(!kept)
            #expect(await secondServer.waitUntil { $0.first?.clientClosedEarly == true })
            let keptNothing = h.engine.removeItems(keepingDownloadOf: nil)
            #expect(!keptNothing)
        }
    }

    /// Play, a move to another song and a scene coming forward tell the converted songs' fetchers
    /// that the app runs again (a transfer that died in a suspension is ended there).
    @Test func theFetchersAreToldWhenTheAppRunsAgain() async throws {
        let stream = try await Self.stream()
        try await EngineTestRig.withMainRig { rig in
            let (first, _) = try await rig.convertedSource(stream.data, tag: 1) { $0.interrupt(atFileByte: 20_000, .hang) }
            let (second, _) = try await rig.convertedSource(stream.data, tag: 2) { $0.interrupt(atFileByte: 20_000, .hang) }
            let h = T.harness(rig)
            let a = T.spec(first)
            let b = T.spec(second)
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let current = try #require(h.engine.song(for: a.id)?.source as? ProgressiveFetcher)
            let next = try #require(h.engine.song(for: b.id)?.source as? ProgressiveFetcher)
            // The next song's transfer runs too (it was opened ahead): both say so in their lines.
            #expect(await Self.waitUntil { rig.engineLog.all.filter { $0.contains("fetch #1 start") }.count == 2 })
            func notes() -> Int { rig.engineLog.all.filter { $0.contains("app active after") }.count }
            h.engine.checkStreams()
            await h.engine.commandsDone()
            #expect(notes() == 2, "the current and the next song's fetcher: \(rig.engineLog.text)")
            h.engine.appBecameActive()
            await h.engine.commandsDone()
            #expect(notes() == 4)
            #expect(await current.snapshot.lastFailure == nil, "silent for a moment only: left alone")
            #expect(await next.snapshot.lastFailure == nil)
            h.engine.setItems([])
        }
    }

    // MARK: - The coordinator driving the engine

    /// Converted songs from loopback servers: one URL per song, whatever start is asked (the
    /// servers' blobs are the test's).
    @MainActor
    final class ConvertedSources: PlaybackSourceProvider {
        let client: ConvertedClient
        init(urls: [String: URL]) { client = ConvertedClient(urls: urls) }
        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient { client }
    }

    final class ConvertedClient: StreamClient {
        let urls: [String: URL]
        /// The start asked for each source made, in order.
        let starts = Mutex<[Double]>([])
        init(urls: [String: URL]) { self.urls = urls }
        var serverID: String? { "server" }

        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
            guard let url = urls[track.id] else { throw PlaybackFailure.server }
            starts.withLock { $0.append(seconds) }
            return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token],
                                delivery: .transcode(startSeconds: seconds), bitRate: 256_000)
        }
    }

    /// The listen tracker keeps the library's length for a converted song: 16 s heard of a song
    /// of 180 s is no listen. (With the stream's own 16 s as its duration it would be a whole one.)
    @Test func theCoordinatorKeepsTheLibrarysLengthForAConvertedSongPlayedToItsEnd() async throws {
        let stream = try await Self.stream(repeats: 4)
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            let (source, server) = try await rig.convertedSource(stream.data) { $0.setPace(Self.pace) }
            let sources = ConvertedSources(urls: [tracks[0].id: source.url])
            let h = T.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store)
            var listens: [ListenEvent] = []
            coordinator.onListen = { listens.append($0) }
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            #expect(await Self.waitUntil { coordinator.status == .playing })
            #expect(coordinator.delivery == .transcode(startSeconds: 0))
            #expect(coordinator.duration == 180)
            // The clock in steps of 2 s to the stream's end (each step is heard: under 3 s).
            let end = stream.seconds
            var at = 2.0
            while at < end {
                h.probe.setClock(Self.tick(at))
                await h.engine.output?.lookAgain()
                let reached = at
                #expect(await Self.waitUntil { coordinator.elapsed >= reached - 0.01 }, "at \(reached): \(coordinator.elapsed)")
                #expect(coordinator.duration == 180, "never the stream's own length")
                at += 2
            }
            h.probe.setClock(stream.samples * Self.cdTick)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { coordinator.status == .paused }, "the queue's only song ended: \(coordinator.status)")
            #expect(listens.isEmpty, "\(listens)")
            #expect(server.requests.count == 1)
        }
    }

    /// The whole path of decision 3: a scrub into what has arrived asks the server nothing and
    /// keeps the item; a scrub past it opens a new conversion at the target.
    @Test func theCoordinatorScrubsInPlaceInsideWhatArrivedAndOpensAgainBeyondIt() async throws {
        let stream = try await Self.stream(repeats: 4)
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            // The first answer hangs at 12 s of the stream; the second (the reopen) is whole.
            let (source, server) = try await rig.convertedSource(stream.data) {
                $0.shape(fromRequest: 1, RangeTestServer.Shape(events: [
                    RangeTestServer.BodyEvent(afterBodyBytes: stream.edge(atSeconds: 12), interruption: .hang),
                ]))
                $0.shape(fromRequest: 2, RangeTestServer.Shape(pace: Self.pace))
            }
            let sources = ConvertedSources(urls: [tracks[0].id: source.url])
            let h = T.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store)
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            #expect(await Self.waitUntil { coordinator.status == .playing })
            #expect(await Self.waitUntil { h.engine.canSeekInPlace(to: 9) })

            coordinator.seek(to: 6)
            #expect(coordinator.elapsed == 6)
            #expect(await Self.waitUntil { h.probe.buffersSinceFlush.first?.ticks == Self.tick(6) }, "the feed starts again at 6 s of the same stream")
            #expect(coordinator.delivery == .transcode(startSeconds: 0), "the same conversion")
            #expect(sources.client.starts.withLock { $0 } == [0])
            #expect(server.requests.count == 1)
            #expect(await Self.waitUntil { h.probe.rate == 1 && coordinator.status == .playing }, "the clock runs again after the seek")
            h.probe.setClock(Self.tick(6.5))
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { coordinator.elapsed == 6.5 }, "\(coordinator.elapsed)")
            #expect(coordinator.status == .playing)

            // Past what has arrived (the body hangs at 12 s): a new conversion from there.
            #expect(!h.engine.canSeekInPlace(to: 14), "sent so far: \(server.requests.map(\.bodyBytesSent)) of \(stream.data.count)")
            coordinator.seek(to: 14)
            #expect(coordinator.delivery == .transcode(startSeconds: 14))
            #expect(sources.client.starts.withLock { $0 } == [0, 14])
            #expect(await server.waitUntil { $0.count == 2 })
            #expect(await server.waitUntil { $0.first?.clientClosedEarly == true }, "the first conversion's transfer is cancelled")
            #expect(await Self.waitUntil { coordinator.status == .playing })
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// A song set aside for a reopen is let go when the player is emptied instead (the coordinator
    /// gave up).
    @Test func aNextSongSetAsideIsLetGoWhenThePlayerIsEmptied() async throws {
        let stream = try await Self.stream()
        try await EngineTestRig.withMainRig { rig in
            let hang = stream.edges[stream.frames / 2]
            let (first, _) = try await rig.convertedSource(stream.data, tag: 1) { $0.interrupt(atFileByte: hang, .hang) }
            let (second, _) = try await rig.convertedSource(stream.data, tag: 2)
            let h = T.harness(rig)
            let a = T.spec(first)
            let b = T.spec(second)
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await Self.waitUntil { h.engine.nextHasArrivedWhole })
            let kept = try #require(h.engine.song(for: b.id)?.source as? ProgressiveFetcher)
            let wasKept = h.engine.removeItems(keepingDownloadOf: b.id)
            #expect(wasKept)
            await h.engine.commandsDone()
            #expect(FileManager.default.fileExists(atPath: kept.cacheFileURL.path(percentEncoded: false)))
            h.engine.setItems([])
            #expect(await Self.waitUntil { !FileManager.default.fileExists(atPath: kept.cacheFileURL.path(percentEncoded: false)) })
        }
    }

    /// Plays what is enqueued to its end: the clock a tenth of a second before the end until the
    /// coordinator's time is there, then at the end, again if more was enqueued meanwhile, until
    /// the song is no longer playing. Returns the seconds of the stream that were enqueued.
    static func playOut(_ h: T.Harness, _ coordinator: PlaybackCoordinator) async -> Double {
        var seconds = 0.0
        for _ in 0..<200 where coordinator.status == .playing {
            let end = h.probe.buffersSinceFlush.last?.endTicks ?? 0
            seconds = Double(end / Self.cdTick) / 44_100
            let offset = coordinator.delivery?.startOffset ?? 0
            h.probe.setClock(max(0, end - Self.tick(0.1)))
            await h.engine.output?.lookAgain()
            _ = await T.waitUntil(timeout: .seconds(2)) { coordinator.elapsed >= offset + seconds - 0.11 || coordinator.status != .playing }
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            _ = await T.waitUntil(timeout: .milliseconds(300)) { coordinator.status != .playing }
        }
        return seconds
    }

    /// The review's first finding through the real coordinator and engine: every conversion is
    /// cut 1.5 s into its audio. Each time the song plays what arrived and is opened again where
    /// that ended (nothing skipped, a fraction of a second at most fetched again): the starts
    /// move on, never the same position without end.
    @Test func aSongCutSoonAfterEveryStartGoesOnFromFurtherInEachTime() async throws {
        let stream = try await Self.stream(repeats: 4)
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            let cut = stream.edge(atSeconds: 1.5) + 30
            // Closed cleanly inside a frame, every time: the frames tell the cut.
            let (source, server) = try await rig.convertedSource(stream.data) { $0.interrupt(atFileByte: cut, .cut) }
            let sources = ConvertedSources(urls: [tracks[0].id: source.url])
            let h = T.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let policy = RecoveryPolicy(delays: Array(repeating: .milliseconds(1), count: 5), stallTimeout: .seconds(30))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store, policy: policy)
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            var enqueued: [Double] = []
            for cycle in 0..<3 {
                #expect(await Self.waitUntil { coordinator.status == .playing || coordinator.status == .failed(.network) }, "cycle \(cycle): \(coordinator.status)")
                guard coordinator.status == .playing else { break }
                // The transfer of this cycle has been cut (its fetcher's line), then what arrived plays out.
                #expect(await Self.waitUntil { rig.engineLog.all.filter { $0.contains("ended inside a frame") || $0.contains("transport error") }.count > cycle })
                enqueued.append(await Self.playOut(h, coordinator))
                #expect(await Self.waitUntil { sources.client.starts.withLock { $0.count } > cycle + 1 || coordinator.status == .failed(.network) }, "opened again")
            }
            let starts = sources.client.starts.withLock { $0 }
            #expect(starts.count >= 3, "the song went on at least twice: \(starts)")
            for (index, pair) in zip(starts, starts.dropFirst()).enumerated() where index < enqueued.count {
                let played = enqueued[index]
                // Opened again where the enqueued audio ended: nothing skipped, at most a few tenths again.
                #expect(pair.1 <= pair.0 + played + 0.001, "nothing skipped: \(starts) after \(enqueued)")
                #expect(pair.1 >= pair.0 + played - 0.4, "only a fraction of a second again: \(starts) after \(enqueued)")
                #expect(pair.1 > pair.0 + 0.5, "further in each time: \(starts)")
            }
            #expect(server.requests.count == starts.count)
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// Conversions that bring less than a start needs (0.2 s) never say they play, so the
    /// coordinator's attempts aren't started over and it gives up after them: no loop.
    @Test func aSongThatNeverBringsEnoughForAStartIsGivenUp() async throws {
        let stream = try await Self.stream()
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            let (source, server) = try await rig.convertedSource(stream.data) { $0.interrupt(atFileByte: stream.edges[8] + 30, .cut) }
            let sources = ConvertedSources(urls: [tracks[0].id: source.url])
            let h = T.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let policy = RecoveryPolicy(delays: Array(repeating: .milliseconds(1), count: 5), stallTimeout: .seconds(30))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store, policy: policy)
            var statuses: [PlaybackCoordinator.Status] = []
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            #expect(await Self.waitUntil {
                if statuses.last != coordinator.status { statuses.append(coordinator.status) }
                return coordinator.status == .failed(.network)
            }, "\(statuses)")
            #expect(!statuses.contains(.playing), "\(statuses)")
            let starts = sources.client.starts.withLock { $0 }
            #expect(starts.allSatisfy { $0 == 0 })
            #expect(starts.count == policy.maxAttempts + 1, "the first open and five tries: \(starts)")
            #expect(server.requests.count == starts.count)
            #expect(!coordinator.wantsToPlay)
        }
    }

    /// A converted song and a streamed original in one queue, both through the own engine and the
    /// real coordinator: joined on the timeline, the move said, each with its own delivery and time.
    @Test func aConvertedSongAndAnOriginalPlayInOneQueue() async throws {
        let stream = try await Self.stream()
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 1)
            let (original, _) = try await rig.source(cd.data, tag: 2)
            let sources = MixedSources(converted: [tracks[0].id: converted.url], direct: [tracks[1].id: original.url])
            let h = T.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store)
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            #expect(await Self.waitUntil { coordinator.status == .playing })
            #expect(coordinator.delivery == .transcode(startSeconds: 0))
            let join = stream.samples * Self.cdTick
            let end = join + cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end }, "the original was joined onto the converted song")
            #expect(EngineOutputTests.areContiguous(h.probe.buffersSinceFlush))
            h.probe.setClock(join + 22_050 * Self.cdTick)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { coordinator.current?.track.id == tracks[1].id })
            #expect(coordinator.delivery == .direct)
            #expect(await Self.waitUntil { coordinator.elapsed == 0.5 })
            #expect(await Self.waitUntil { coordinator.duration == Double(cd.totalSamples) / 44_100 }, "the original's own length from its header")
            #expect(coordinator.status == .playing)
            #expect(convertedServer.requests.count == 1)
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    @MainActor
    final class MixedSources: PlaybackSourceProvider {
        let client: MixedClient
        init(converted: [String: URL], direct: [String: URL]) { client = MixedClient(converted: converted, direct: direct) }
        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient { client }
    }

    struct MixedClient: StreamClient {
        let converted: [String: URL]
        let direct: [String: URL]
        var serverID: String? { "server" }

        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
            if let url = converted[track.id] {
                return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token],
                                    delivery: .transcode(startSeconds: seconds), bitRate: 256_000)
            }
            guard let url = direct[track.id], !forceTranscode else { throw PlaybackFailure.server }
            return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token], delivery: .direct, container: "flac")
        }
    }

    /// The review of increment 6a: a converted song's spec made into a fetcher a second time (the
    /// engine emptied, then given the same spec again) asks the server with a new `playSessionId`
    /// each time (the server replays the job of a repeated one), every other query item and the
    /// authorization as the spec has them.
    @Test func eachRequestForAConvertedSongHasAFreshPlaySession() async throws {
        let stream = try await Self.stream()
        try await EngineTestRig.withMainRig { rig in
            let (base, server) = try await rig.convertedSource(stream.data)
            var parts = try #require(URLComponents(url: base.url, resolvingAgainstBaseURL: false))
            let given = "0123456789abcdef0123456789abcdef"
            let kept = [
                URLQueryItem(name: "audioCodec", value: "aac"),
                URLQueryItem(name: "audioBitRate", value: "256000"),
                URLQueryItem(name: "startTimeTicks", value: "300000000"),
            ]
            parts.queryItems = Array(kept[0...1]) + [URLQueryItem(name: "playSessionId", value: given)] + [kept[2]]
            let url = try #require(parts.url)
            let source = StreamSource(trackID: base.trackID, url: url, headers: base.headers, delivery: base.delivery, bitRate: base.bitRate)
            let h = T.harness(rig)
            let a = T.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { server.requests.count == 1 })
            h.engine.setItems([])
            h.engine.setItems([a])
            #expect(await Self.waitUntil { server.requests.count == 2 })
            h.engine.setItems([])
            let requests = server.requests
            try #require(requests.count == 2)
            let queries = requests.map { URLComponents(string: "http://loopback\($0.target)")?.queryItems ?? [] }
            let sessions = queries.map { query in query.first { $0.name == "playSessionId" }?.value ?? "" }
            let others = queries.map { query in query.filter { $0.name != "playSessionId" } }
            let hex = Set("0123456789abcdef")
            let wellFormed = sessions.map { $0.count == 32 && Set($0).isSubset(of: hex) }
            let authorizations = requests.map { $0.authorization }
            #expect(sessions[0] != sessions[1], "\(sessions)")
            #expect(!sessions.contains(given), "\(sessions)")
            #expect(wellFormed == [true, true], "\(sessions)")
            #expect(others == [kept, kept], "\(others)")
            #expect(authorizations == [base.headers["Authorization"], base.headers["Authorization"]])
        }
    }
}
}
