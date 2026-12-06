import Foundation
import Synchronization
@testable import JellyfinMusicCore
import Testing

extension ConvertedSongSuites {
/// A converted song whose transfer died is continued (Phase 35, increment 6b; the user's answer of
/// 2026-11-25, "Join inside the fetcher"), and one reopened in its last seconds starts before them
/// ("Fix it"). The loopback server answers each request as a conversion from the start it asks
/// (`startTimeTicks`): the test stream from the frame at that start, so a continuation that joins
/// right gives the stream's bytes exactly.
@Suite("Converted song continuations", .serialized)
struct ConvertedContinuationTests {
    static let rate = Double(ConvertedTestStream.sampleRate)
    static let pace = RangeTestServer.Pace(chunk: 4_096, interval: .milliseconds(1))

    /// The stream second of frame `frame`.
    static func seconds(ofFrame frame: Int) -> Double { Double(frame) * 1_024 / rate }

    /// Answers each request from the frame nearest to its start as the user's server keeps it
    /// (cut to whole milliseconds, `ProgressiveFetcher.serverStart`), the whole stream without one.
    /// A continuation's start isn't on a frame's edge (nor on a whole sample at 44.1 kHz): it joins
    /// right only if the fetcher counts the frames between the kept starts.
    static func byStart(_ stream: ConvertedTestStream) -> RangeTestServer.Answer {
        .progressiveChunkedByStart { start in
            let kept = start.map { ProgressiveFetcher.serverStart($0) } ?? 0
            let frame = min(stream.frames, Int((kept * rate / 1_024).rounded()))
            return Data(stream.data[stream.edges[frame]...])
        }
    }

    /// Where the fetcher asks a continuation from after `frame` whole frames of a stream from 0,
    /// and how many frames it repeats.
    static func continuation(afterFrame frame: Int) throws -> (start: Double, overlap: Int) {
        let plan = try #require(ProgressiveFetcher.continuationStart(after: 0, wholeFrames: frame, samplesPerFrame: 1_024,
                                                                     rate: ConvertedTestStream.sampleRate))
        return (plan.start, plan.overlap)
    }

    /// `source` from `seconds` on, as the stream client makes one (`startTimeTicks` in the URL).
    static func source(_ source: StreamSource, from seconds: Double) -> StreamSource {
        var url = source.url
        url.append(queryItems: [URLQueryItem(name: "startTimeTicks", value: String(Int64(seconds * 10_000_000)))])
        return StreamSource(trackID: source.trackID, url: url, headers: source.headers, delivery: .transcode(startSeconds: seconds),
                            bitRate: source.bitRate)
    }

    /// A fetcher of the stream whose first answer hangs 30 bytes into frame `frame`, read until
    /// the hang (one read of its first bytes: nothing past them is handed to a reader).
    static func hungFetcher(
        _ rig: EngineTestRig, _ stream: ConvertedTestStream, atFrame frame: Int, log: EngineLogLines,
        configure: @escaping @Sendable (RangeTestServer) -> Void = { _ in }
    ) async throws -> (fetcher: ProgressiveFetcher, source: StreamSource, server: RangeTestServer) {
        let hang = stream.edges[frame] + 30
        let (source, server) = try await rig.convertedSource(stream.data) {
            $0.answerAll(Self.byStart(stream))
            $0.shape(fromRequest: 1, RangeTestServer.Shape(events: [RangeTestServer.BodyEvent(afterBodyBytes: hang, interruption: .hang)]))
            // The later requests without the first one's hang (a shape holds from its request on).
            $0.shape(fromRequest: 2, RangeTestServer.Shape())
            configure($0)
        }
        let fetcher = try ProgressiveFetcher(source: source, cacheFolder: rig.folder, options: EngineTestRig.fetcherOptions(), log: log.sink)
        let first = try await fetcher.read(0..<4_096, reachAhead: nil)
        #expect(first == stream.data.prefix(4_096))
        #expect(await ProgressiveFetcherTests.has(fetcher, hang))
        return (fetcher, source, server)
    }

    /// Cuts the hung answer (a clean close inside a frame: the frames tell the cut) and waits
    /// until the fetcher has failed.
    static func cut(_ fetcher: ProgressiveFetcher, _ server: RangeTestServer) async -> Bool {
        server.endHangs(cutting: true)
        for _ in 0..<4_000 {
            if await fetcher.progress.hasFailed { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    // MARK: - The fetcher

    /// The join: the cache cut back to the last whole frame, the continuation's first two frames
    /// (what arrived already) dropped, the rest appended; a read at the edge waits for it (the
    /// continuation's answer is late) instead of throwing; the song ends whole, its bytes exactly
    /// the stream's, the failure gone.
    @Test func aContinuationJoinsWhatArrivedAndTheSongEndsWhole() async throws {
        let stream = try ConvertedTestStream.make(repeats: 4)
        let frame = stream.frames / 2
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (fetcher, source, server) = try await Self.hungFetcher(rig, stream, atFrame: frame, log: log) {
                $0.shape(fromRequest: 2, RangeTestServer.Shape(firstByteDelay: .milliseconds(300), pace: Self.pace))
            }
            #expect(await fetcher.progress.continuesFrom == nil, "alive: no continuation")
            #expect(await !fetcher.continueTransfer(with: Self.source(source, from: Self.seconds(ofFrame: frame - 2))))
            #expect(await Self.cut(fetcher, server))
            let point = try #require(await fetcher.progress.continuesFrom)
            let plan = try Self.continuation(afterFrame: frame)
            #expect(point == plan.start, "a whole millisecond (and 0.05 ms) at 2 to 16 frames before the edge: \(point)")
            #expect(plan.overlap >= 2 && plan.overlap <= 16)
            #expect(await fetcher.continueTransfer(with: Self.source(source, from: point)))
            #expect(await fetcher.progress.continuesFrom == nil, "one at a time")
            #expect(await !fetcher.continueTransfer(with: Self.source(source, from: point)))
            // At the edge before the continuation has answered: the read waits, then gets the stream's bytes.
            let edge = Int64(stream.edges[frame])
            let atEdge = try await fetcher.read(edge..<edge + 4_096, reachAhead: nil)
            #expect(atEdge == stream.data[Int(edge)..<Int(edge) + 4_096])
            let data = try await ProgressiveFetcherTests.readAll(fetcher)
            #expect(data == stream.data, "\(data.count) of \(stream.data.count): \(log.text)")
            let snapshot = await fetcher.snapshot
            #expect(snapshot.isComplete && snapshot.lastFailure == nil)
            #expect(snapshot.totalLength == Int64(stream.data.count))
            #expect(snapshot.requestCount == 2)
            #expect(server.requests.count == 2)
            let asked = try #require(server.requests.last.flatMap { RangeTestServer.startSeconds(in: $0.target) })
            #expect(abs(asked - point) < 1e-6)
            let dropped = stream.edges[frame] - stream.edges[frame - plan.overlap]
            #expect(log.all.contains { $0.contains("joined at \(stream.edges[frame]) after \(dropped) bytes dropped") }, "\(log.text)")
            #expect(log.all.contains { $0.contains("#2 done at \(stream.data.count), \(stream.frames) frames") }, "the count goes on across the join: \(log.text)")
            await fetcher.close()
        }
    }

    /// A continuation whose frames aren't the first's (another sample rate) fails as `.server`;
    /// nothing of it is kept, and what arrived before is still served.
    @Test func aContinuationInAnotherFormatFailsAsServer() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let frame = stream.frames / 2
        try await EngineTestRig.withRig { rig in
            try FileManager.default.createDirectory(at: rig.folder, withIntermediateDirectories: true)
            let other = try ADTSTone.write(seconds: 1, to: rig.folder.appending(path: "other.aac"), sampleRate: 48_000)
            let log = EngineLogLines()
            let (fetcher, source, server) = try await Self.hungFetcher(rig, stream, atFrame: frame, log: log)
            #expect(await Self.cut(fetcher, server))
            server.answerNext(.progressiveChunkedByStart { _ in other })
            let point = try #require(await fetcher.progress.continuesFrom)
            #expect(await fetcher.continueTransfer(with: Self.source(source, from: point)))
            let edge = Int64(stream.edges[frame])
            let failure = await ProgressiveFetcherTests.failure { _ = try await fetcher.read(edge..<edge + 100, reachAhead: nil) }
            #expect(failure == .server, "\(log.text)")
            #expect(await fetcher.snapshot.cachedRanges == [0..<edge], "nothing of it kept")
            #expect(try await fetcher.read(edge - 100..<edge, reachAhead: nil) == stream.data[Int(edge) - 100..<Int(edge)])
            #expect(log.all.contains { $0.contains("continuation in another format") })
            await fetcher.close()
        }
    }

    /// A continuation that ends before its join (inside the first frame it drops) leaves the
    /// network failure: a read at the edge gets it, and then no continuation can be made.
    @Test func aContinuationThatEndsBeforeItsJoinLeavesTheNetworkFailure() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let frame = stream.frames / 2
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (fetcher, source, server) = try await Self.hungFetcher(rig, stream, atFrame: frame, log: log)
            #expect(await Self.cut(fetcher, server))
            let short = Data(stream.data[stream.edges[frame - 2]..<stream.edges[frame - 2] + 100])
            server.answerNext(.progressiveChunkedByStart { _ in short })
            let point = try #require(await fetcher.progress.continuesFrom)
            #expect(await fetcher.continueTransfer(with: Self.source(source, from: point)))
            let edge = Int64(stream.edges[frame])
            let failure = await ProgressiveFetcherTests.failure { _ = try await fetcher.read(edge..<edge + 100, reachAhead: nil) }
            #expect(failure == .network, "\(log.text)")
            #expect(log.all.contains { $0.contains("continuation ended before its join") })
            #expect(await fetcher.progress.continuesFrom == nil, "a read has met the failure: the output plays out")
            #expect(await !fetcher.continueTransfer(with: Self.source(source, from: point)))
            #expect(server.requests.count == 2)
            await fetcher.close()
        }
    }

    /// Starts that don't lie 1 to 16 frames before the end of what arrived are refused, and
    /// `close()` cancels a continuation under way.
    @Test func aStartOutsideWhatArrivedIsRefusedAndCloseCancelsAContinuation() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let frame = stream.frames / 2
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (fetcher, source, server) = try await Self.hungFetcher(rig, stream, atFrame: frame, log: log)
            #expect(await Self.cut(fetcher, server))
            // The continuation's answer is held.
            server.hold()
            #expect(await !fetcher.continueTransfer(with: Self.source(source, from: Self.seconds(ofFrame: frame + 1))), "past the edge")
            #expect(await !fetcher.continueTransfer(with: Self.source(source, from: Self.seconds(ofFrame: frame - 17))), "too far before it")
            #expect(await !fetcher.continueTransfer(with: Self.source(source, from: 0)), "the stream's own start")
            #expect(server.requests.count == 1)
            #expect(await fetcher.continueTransfer(with: Self.source(source, from: Self.seconds(ofFrame: frame - 16))))
            #expect(await server.waitUntil { $0.count == 2 })
            await fetcher.close()
            #expect(await server.waitUntil { $0.last?.clientClosedEarly == true }, "the continuation's request is cancelled")
        }
    }

    /// The review's check: an answer that starts where the stream does (a replayed job, a start
    /// ignored) has the stream's first frames where the overlap is: refused as `.network`, nothing
    /// of it kept.
    @Test func aContinuationThatRepeatsTheStreamsStartIsRefused() async throws {
        let stream = try ConvertedTestStream.make(repeats: 4)
        let frame = stream.frames / 2
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (fetcher, source, server) = try await Self.hungFetcher(rig, stream, atFrame: frame, log: log)
            #expect(await Self.cut(fetcher, server))
            let whole = stream.data
            server.answerNext(.progressiveChunkedByStart { _ in whole })
            let point = try #require(await fetcher.progress.continuesFrom)
            #expect(await fetcher.continueTransfer(with: Self.source(source, from: point)))
            let edge = Int64(stream.edges[frame])
            let failure = await ProgressiveFetcherTests.failure { _ = try await fetcher.read(edge..<edge + 100, reachAhead: nil) }
            #expect(failure == .network, "\(log.text)")
            #expect(log.all.contains { $0.contains("continuation repeats the stream's start") }, "\(log.text)")
            #expect(await fetcher.snapshot.cachedRanges == [0..<edge], "nothing of it kept")
            await fetcher.close()
        }
    }

    /// A correct continuation whose overlap frames are byte for byte the stream's first frames
    /// (digital silence encoded the same at both places, made here by copying the first frames to
    /// where the overlap is) is taken: they are the frames before the edge too.
    @Test func aCorrectContinuationOverFramesLikeTheStartsJoins() async throws {
        let plain = try ConvertedTestStream.make(repeats: 4)
        let frame = plain.frames / 2
        let overlap = try Self.continuation(afterFrame: frame).overlap
        func bytes(_ index: Int) -> Data { plain.data[plain.edges[index]..<plain.edges[index + 1]] }
        let order = Array(0..<frame - overlap) + Array(0..<overlap) + Array(frame..<plain.frames)
        var data = Data()
        var edges: [Int] = []
        for index in order {
            edges.append(data.count)
            data.append(bytes(index))
        }
        let stream = ConvertedTestStream(data: data, edges: edges + [data.count])
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (fetcher, source, server) = try await Self.hungFetcher(rig, stream, atFrame: frame, log: log)
            #expect(await Self.cut(fetcher, server))
            let point = try #require(await fetcher.progress.continuesFrom)
            #expect(await fetcher.continueTransfer(with: Self.source(source, from: point)))
            let all = await Result { try await ProgressiveFetcherTests.readAll(fetcher) }
            #expect((try? all.get()) == stream.data, "\(log.text)")
            #expect(await fetcher.snapshot.isComplete)
            await fetcher.close()
        }
    }

    /// The review's probe: a grace given to the first transfer at the app's return doesn't end the
    /// continuation made after that transfer was cut (its answer comes 3 s later).
    @Test func aGraceGivenToTheFirstTransferDoesntEndTheContinuation() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let frame = stream.frames / 2
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let hang = stream.edges[frame] + 30
            let (source, server) = try await rig.convertedSource(stream.data) {
                $0.answerAll(Self.byStart(stream))
                $0.shape(fromRequest: 1, RangeTestServer.Shape(events: [RangeTestServer.BodyEvent(afterBodyBytes: hang, interruption: .hang)]))
                $0.shape(fromRequest: 2, RangeTestServer.Shape(firstByteDelay: .seconds(3)))
            }
            let fetcher = try ProgressiveFetcher(source: source, cacheFolder: rig.folder, options: EngineTestRig.fetcherOptions(),
                                                 appActiveGrace: .milliseconds(800), log: log.sink)
            _ = try await fetcher.read(0..<4_096, reachAhead: nil)
            #expect(await ProgressiveFetcherTests.has(fetcher, hang))
            await fetcher.noteAppActive(at: .now + .seconds(60))
            #expect(await Self.cut(fetcher, server))
            let point = try #require(await fetcher.progress.continuesFrom)
            #expect(await fetcher.continueTransfer(with: Self.source(source, from: point)))
            try await Task.sleep(for: .milliseconds(1_500))
            #expect(!log.all.contains { $0.contains("silent past the idle timeout") }, "\(log.text)")
            let all = try await ProgressiveFetcherTests.readAll(fetcher)
            #expect(all == stream.data, "\(log.text)")
            await fetcher.close()
        }
    }

    /// The fetch's look ahead (`read(_:aheadTo:)`) stops at the last whole frame; a byte past it
    /// handed to a read (here a read inside the cut frame's bytes) refuses a continuation; and so
    /// does a first answer that had a `Content-Length` (not the server's converted song).
    @Test func theLookAheadStopsAtWholeFramesAndBytesPastThemOrALengthRefuseAContinuation() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let frame = stream.frames / 2
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (fetcher, source, server) = try await Self.hungFetcher(rig, stream, atFrame: frame, log: log)
            let edge = stream.edges[frame]
            let ahead = try await fetcher.read(0..<100, aheadTo: Int64(edge + 30))
            #expect(ahead == stream.data.prefix(edge), "the need, then whole frames only: \(ahead.count) of \(edge)")
            let need = try await fetcher.read(Int64(edge - 10)..<Int64(edge + 20), aheadTo: Int64(edge + 30))
            #expect(need == stream.data[edge - 10..<edge + 20], "the need itself is always handed over whole")
            #expect(await Self.cut(fetcher, server))
            #expect(await fetcher.progress.continuesFrom == nil)
            #expect(await !fetcher.continueTransfer(with: Self.source(source, from: Self.seconds(ofFrame: frame - 2))))
            #expect(log.all.contains { $0.contains("bytes past the last whole frame were read") }, "\(log.text)")
            await fetcher.close()

            let lengthLog = EngineLogLines()
            let (sized, _) = try await rig.source(stream.data, tag: 2) { $0.answerAll(.cut(afterBodyBytes: edge + 30)) }
            let withLength = try ProgressiveFetcher(source: StreamSource(trackID: sized.trackID, url: sized.url, headers: sized.headers,
                                                                         delivery: .transcode(startSeconds: 0), bitRate: 256_000),
                                                    cacheFolder: rig.folder, options: EngineTestRig.fetcherOptions(), log: lengthLog.sink)
            #expect(await ProgressiveFetcherTests.failure { _ = try await ProgressiveFetcherTests.readAll(withLength) } == .network)
            #expect(await withLength.progress.continuesFrom == nil)
            #expect(await !withLength.continueTransfer(with: Self.source(sized, from: Self.seconds(ofFrame: frame - 2))))
            #expect(lengthLog.all.contains { $0.contains("the answer had a length") }, "\(lengthLog.text)")
            await withLength.close()
        }
    }

    // MARK: - The coordinator and the engine

    /// The stream client's converted sources for the tests: the server's URL with a
    /// `playSessionId` and, from a start, `startTimeTicks`, as `JellyfinStreamClient` makes them.
    final class TickedClient: StreamClient {
        let url: URL
        let starts = Mutex<[Double]>([])
        init(url: URL) { self.url = url }
        var serverID: String? { "server" }

        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
            starts.withLock { $0.append(seconds) }
            var url = url
            url.append(queryItems: [URLQueryItem(name: "playSessionId", value: "0123456789abcdef0123456789abcdef")])
            if seconds > 0 { url.append(queryItems: [URLQueryItem(name: "startTimeTicks", value: String(Int64(seconds * 10_000_000)))]) }
            return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token],
                                delivery: .transcode(startSeconds: seconds), bitRate: 256_000)
        }
    }

    @MainActor
    final class TickedSources: PlaybackSourceProvider {
        let client: TickedClient
        init(url: URL) { client = TickedClient(url: url) }
        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient { client }
    }

    typealias E = OwnPlayerEngineTests
    typealias C = OwnPlayerEngineTests.OwnPlayerEngineConvertedTests

    /// The real coordinator and engine on a converted song whose first answer hangs at `frame`.
    @MainActor
    struct Playing {
        let h: E.Harness
        let coordinator: PlaybackCoordinator
        let sources: TickedSources
        let server: RangeTestServer
    }

    @MainActor
    static func playing(
        _ rig: EngineTestRig, _ stream: ConvertedTestStream, hangAtFrame frame: Int, track: Track = PlaybackFixtures.track(1),
        answer: RangeTestServer.Answer? = nil, waitsForTheHang: Bool = true, configure: @escaping @Sendable (RangeTestServer) -> Void = { _ in }
    ) async throws -> Playing {
        let hang = stream.edges[frame] + 30
        let standing = answer ?? byStart(stream)
        let (source, server) = try await rig.convertedSource(stream.data) {
            $0.answerAll(standing)
            $0.shape(fromRequest: 1, RangeTestServer.Shape(events: [RangeTestServer.BodyEvent(afterBodyBytes: hang, interruption: .hang)]))
            $0.shape(fromRequest: 2, RangeTestServer.Shape(pace: Self.pace))
            configure($0)
        }
        let sources = TickedSources(url: source.url)
        let h = E.harness(rig)
        let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
        let policy = RecoveryPolicy(delays: Array(repeating: .milliseconds(1), count: 5), stallTimeout: .seconds(30))
        let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store, policy: policy)
        await coordinator.activate(scope: CoordinatorHarness.scope)
        coordinator.play([track])
        #expect(await C.waitUntil { coordinator.status == .playing })
        if waitsForTheHang { #expect(await C.waitUntil { server.hungBodies == 1 }) }
        return Playing(h: h, coordinator: coordinator, sources: sources, server: server)
    }

    /// `OwnPlayerEngineConvertedTests.playOut` for the item that plays now only (the coordinator's
    /// current engine item): the fake clock to a tenth of a second before the enqueued end, then to it, again
    /// while more is enqueued. Without `streamEnd` it stops at the first moment the song doesn't
    /// play; with it, a song that waits for data (a paced answer) is waited for and driven on until
    /// the enqueued end reaches `streamEnd` (stream seconds). It never moves the clock once another
    /// item is current (that one's ticks start where its own stream does: under load the old
    /// helper played a reopened song out too). Returns the stream seconds enqueued.
    @MainActor
    static func playOut(_ h: E.Harness, _ coordinator: PlaybackCoordinator, toStreamEnd streamEnd: Double? = nil) async -> Double {
        let item = coordinator.currentItemID
        var seconds = 0.0
        func same() -> Bool { coordinator.currentItemID == item }
        for _ in 0..<400 {
            guard same() else { break }
            if coordinator.status != .playing {
                guard let streamEnd, seconds < streamEnd - 0.001, coordinator.status == .buffering || coordinator.status == .loading else { break }
                guard await E.waitUntil(timeout: .seconds(20), { coordinator.status == .playing || !same() }), same() else { break }
            }
            let end = h.probe.buffersSinceFlush.last?.endTicks ?? 0
            seconds = Double(end / C.cdTick) / rate
            let offset = coordinator.delivery?.startOffset ?? 0
            guard same() else { break }
            h.probe.setClock(max(0, end - C.tick(0.1)))
            await h.engine.output?.lookAgain()
            _ = await E.waitUntil(timeout: .seconds(2)) { coordinator.elapsed >= offset + seconds - 0.11 || coordinator.status != .playing || !same() }
            guard same() else { break }
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            _ = await E.waitUntil(timeout: .milliseconds(300)) { coordinator.status != .playing || !same() }
        }
        return seconds
    }

    /// Paused, the transfer cut (a clean close inside a frame): the engine says so, one more
    /// request from 2 to 16 frames before the end of what arrived is made at once, Play sounds at
    /// once from what arrived (asking nothing more), and the song plays to its end: no failure, no
    /// reopen, every sample of the stream enqueued once.
    @MainActor
    @Test func playAfterATransferCutWhilePausedPlaysAtOnceAndJoinsAContinuation() async throws {
        let stream = try await C.stream(repeats: 5)
        let frame = Int(15 * Self.rate / 1_024)
        try await EngineTestRig.withMainRig { rig in
            let p = try await Self.playing(rig, stream, hangAtFrame: frame)
            p.coordinator.pause()
            // Alive (held, not cut): Play makes no continuation.
            p.coordinator.play()
            p.coordinator.pause()
            #expect(p.h.engine.continuationPoint() == nil)
            #expect(p.server.requests.count == 1)

            p.server.endHangs(cutting: true)
            #expect(await C.waitUntil { p.h.engine.continuationPoint() != nil }, "\(rig.engineLog.text)")
            let point = try #require(p.h.engine.continuationPoint())
            #expect(point == (try Self.continuation(afterFrame: frame)).start)
            #expect(await p.server.waitUntil { $0.count == 2 }, "continued when the engine saw the transfer dead")
            p.coordinator.play()
            let asked = try #require(p.server.requests.last.flatMap { RangeTestServer.startSeconds(in: $0.target) })
            #expect(abs(asked - point) < 1e-6, "startTimeTicks before the edge: \(asked)")
            #expect(p.server.requests.first?.target != p.server.requests.last?.target, "a fresh playSessionId")
            #expect(await C.waitUntil { p.coordinator.status == .playing })

            let enqueued = await Self.playOut(p.h, p.coordinator, toStreamEnd: stream.seconds)
            #expect(abs(enqueued - stream.seconds) < 0.001, "the whole stream: \(enqueued) of \(stream.seconds)")
            #expect(p.server.requests.count == 2, "Play asked nothing more")
            #expect(await C.waitUntil { p.coordinator.status == .paused }, "the queue's only song ended: \(p.coordinator.status)")
            #expect(p.sources.client.starts.withLock { $0 } == [0, point], "no failure, no reopen")
            #expect(p.server.requests.count == 2)
            let buffers = p.h.probe.buffersSinceFlush
            let gaps = zip(buffers, buffers.dropFirst()).filter { $0.endTicks != $1.ticks }.count
            #expect(gaps == 0, "one run of samples, none twice")
            p.h.engine.setItems([])
        }
    }

    /// The transfer is found dead only after the app's return (the grace), and the continuation
    /// is slower than playback: the engine tells the coordinator, the song waits at the edge
    /// without a failure, then goes on to its end.
    @MainActor
    @Test func aTransferFoundDeadAtTheAppsReturnIsContinuedAndASlowContinuationIsWaitedFor() async throws {
        let stream = try await C.stream(repeats: 5)
        let frame = Int(15 * Self.rate / 1_024)
        try await EngineTestRig.withMainRig { rig in
            let p = try await Self.playing(rig, stream, hangAtFrame: frame)
            p.coordinator.pause()
            p.coordinator.play()
            #expect(p.server.requests.count == 1, "alive at Play")
            p.server.hold()
            // As if the app ran again after a minute's suspension: the fetcher's grace ends it, and
            // the engine's event makes the coordinator ask for the continuation.
            p.h.engine.checkStreams(at: .now + .seconds(60))
            #expect(await p.server.waitUntil(timeout: .seconds(20)) { $0.count == 2 }, "\(rig.engineLog.text)")
            #expect(rig.engineLog.all.contains { $0.contains("#1 failed") && $0.contains("silent past the idle timeout") })
            #expect(rig.engineLog.all.contains { $0.contains("#2 continues after frame \(frame)") }, "\(rig.engineLog.text)")
            #expect(await C.waitUntil { p.coordinator.status == .playing })

            // Sound from what arrived while the continuation's answer is held.
            let first = await Self.playOut(p.h, p.coordinator)
            #expect(first <= Self.seconds(ofFrame: frame) + 0.001, "played what arrived: \(first)")
            #expect(first > 10, "\(first)")
            #expect(await C.waitUntil { p.coordinator.status == .buffering }, "waits at the edge: \(p.coordinator.status)")
            p.server.release()
            #expect(await C.waitUntil { p.coordinator.status == .playing }, "\(p.coordinator.status)")
            let enqueued = await Self.playOut(p.h, p.coordinator, toStreamEnd: stream.seconds)
            #expect(abs(enqueued - stream.seconds) < 0.001, "\(enqueued) of \(stream.seconds)")
            #expect(await C.waitUntil { p.coordinator.status == .paused })
            #expect(p.sources.client.starts.withLock { $0.count } == 2, "no failure, no reopen")
            p.h.engine.setItems([])
        }
    }

    /// A continuation that fails: what arrived plays out, the song fails and is opened again
    /// where that ended (increment 6a's way), and plays to its end.
    @MainActor
    @Test func aContinuationThatFailsPlaysOutAndTheSongIsOpenedAgain() async throws {
        let stream = try await C.stream(repeats: 5)
        let frame = Int(15 * Self.rate / 1_024)
        try await EngineTestRig.withMainRig { rig in
            let p = try await Self.playing(rig, stream, hangAtFrame: frame)
            p.coordinator.pause()
            // The continuation's answer ends inside the first frame it would drop.
            let short = Data(stream.data[stream.edges[frame - 2]..<stream.edges[frame - 2] + 100])
            p.server.answerNext(.progressiveChunkedByStart { _ in short })
            p.server.endHangs(cutting: true)
            #expect(await p.server.waitUntil { $0.count == 2 })
            p.coordinator.play()
            #expect(await C.waitUntil { rig.engineLog.all.contains { $0.contains("continuation ended before its join") } })
            let played = await Self.playOut(p.h, p.coordinator)
            #expect(await C.waitUntil { p.sources.client.starts.withLock { $0.count } == 3 }, "opened again: \(rig.engineLog.text)")
            let reopen = try #require(p.sources.client.starts.withLock { $0.last })
            #expect(reopen <= played + 0.001 && reopen >= played - 0.4, "where what arrived ended: \(reopen) after \(played)")
            #expect(await C.waitUntil { p.coordinator.status == .playing })
            p.coordinator.pause()
            p.h.engine.setItems([])
        }
    }

    /// A song cut in its last 10 s: no continuation (the server ignores a start in the last 5 s);
    /// what arrived plays out, and the reopen asks for a conversion 10 s before the library's end
    /// and starts inside it at the position. The server here answers any start in the last 5 s with
    /// the last 5.056 s, as the user's does: had the reopen asked at the position, up to 5 s would
    /// have played twice.
    @MainActor
    @Test func aReopenInTheLastSecondsStartsBeforeThemAndPlaysNothingTwice() async throws {
        let stream = try await C.stream(repeats: 5)
        // The library's length: the stream's less about 60 ms, 10 s after a frame's edge.
        let before = Int((stream.seconds - 0.06 - 10) * Self.rate / 1_024)
        let runTime = 10 + Self.seconds(ofFrame: before)
        let lastSeconds = Int(5.056 * Self.rate / 1_024)
        let answer = RangeTestServer.Answer.progressiveChunkedByStart { start in
            let kept = start.map { ProgressiveFetcher.serverStart($0) } ?? 0
            var frame = min(stream.frames, Int((kept * Self.rate / 1_024).rounded()))
            if kept >= runTime - 5 { frame = stream.frames - lastSeconds }
            return Data(stream.data[stream.edges[frame]...])
        }
        let song = PlaybackFixtures.track(1)
        let track = Track(id: song.id, title: song.title, artistName: song.artistName, albumID: song.albumID, albumTitle: song.albumTitle,
                          trackNumber: 1, discNumber: 1, duration: .seconds(runTime), imageTag: nil, container: "flac")
        let frame = Int((runTime - 3) * Self.rate / 1_024)
        try await EngineTestRig.withMainRig { rig in
            let p = try await Self.playing(rig, stream, hangAtFrame: frame, track: track, answer: answer)
            p.coordinator.pause()
            p.server.endHangs(cutting: true)
            #expect(await C.waitUntil { p.h.engine.continuationPoint() != nil })
            p.coordinator.play()
            #expect(await C.waitUntil { p.coordinator.status == .playing })
            #expect(p.server.requests.count == 1, "no continuation from the last 10 s")
            #expect(await C.waitUntil { p.coordinator.status == .playing })
            let played = await Self.playOut(p.h, p.coordinator)
            #expect(await C.waitUntil { p.sources.client.starts.withLock { $0.count } == 3 }, "opened again: \(rig.engineLog.text)")
            let earlier = runTime - 10
            // A source at the position first (the engine is asked with it), then 10 s before the end.
            let starts = p.sources.client.starts.withLock { $0 }
            #expect(starts.count == 3 && starts.last == earlier, "10 s before the end: \(starts)")
            #expect(await C.waitUntil { p.coordinator.status == .playing }, "\(p.coordinator.status)")
            let position = p.coordinator.elapsed
            #expect(position <= played + 0.001 && position >= played - 0.4, "where what arrived ended: \(position) after \(played)")
            // The feed starts at the position inside the new conversion, not at its start.
            let first = try #require(p.h.probe.buffersSinceFlush.first?.ticks)
            let inStream = Double(first / C.cdTick) / Self.rate
            #expect(abs(earlier + inStream - position) < 0.03, "the song's time where it goes on: \(earlier + inStream) for \(position)")
            // Paced (4 KiB a millisecond): the feed may wait for it on the way.
            let enqueued = await Self.playOut(p.h, p.coordinator, toStreamEnd: stream.seconds - earlier)
            #expect(abs(earlier + enqueued - stream.seconds) < 0.001, "to the stream's end: \(earlier + enqueued), \(p.coordinator.status)")
            #expect(await C.waitUntil { p.coordinator.status == .paused })
            p.h.engine.setItems([])
        }
    }

    /// The user's "Yes, also while playing": a transfer cut while the song plays is continued at
    /// once, and the song goes on through the join: no failure, no reopen.
    @MainActor
    @Test func aTransferCutWhileTheSongPlaysIsContinuedWithoutAFailure() async throws {
        let stream = try await C.stream(repeats: 5)
        let frame = Int(15 * Self.rate / 1_024)
        try await EngineTestRig.withMainRig { rig in
            let p = try await Self.playing(rig, stream, hangAtFrame: frame)
            p.server.endHangs(cutting: true)
            #expect(await p.server.waitUntil { $0.count == 2 }, "\(rig.engineLog.text)")
            #expect(p.coordinator.status == .playing)
            let enqueued = await Self.playOut(p.h, p.coordinator, toStreamEnd: stream.seconds)
            #expect(abs(enqueued - stream.seconds) < 0.001, "\(enqueued) of \(stream.seconds)")
            #expect(await C.waitUntil { p.coordinator.status == .paused })
            #expect(p.sources.client.starts.withLock { $0.count } == 2, "no failure, no reopen")
            p.h.engine.setItems([])
        }
    }

    /// A socket error that comes only after the app's return (the check at the return found the
    /// transfer alive): the engine says so when it sees it, and the transfer is continued.
    @MainActor
    @Test func aSocketErrorFoundAfterTheAppsReturnIsContinued() async throws {
        let stream = try await C.stream(repeats: 5)
        let frame = Int(15 * Self.rate / 1_024)
        let at = stream.edges[frame]
        try await EngineTestRig.withMainRig { rig in
            let p = try await Self.playing(rig, stream, hangAtFrame: frame, waitsForTheHang: false) {
                // A pause, then the connection breaks inside a chunk (-1005).
                $0.shape(fromRequest: 1, RangeTestServer.Shape(events: [
                    RangeTestServer.BodyEvent(afterBodyBytes: at, interruption: .pause(.seconds(2))),
                    RangeTestServer.BodyEvent(afterBodyBytes: at + 2_000, interruption: .breakOff),
                ]))
            }
            p.coordinator.pause()
            p.coordinator.appBecameActive()
            #expect(p.server.requests.count == 1, "alive at the return")
            #expect(await p.server.waitUntil(timeout: .seconds(20)) { $0.count == 2 }, "\(rig.engineLog.text)")
            #expect(rig.engineLog.all.contains { $0.contains("#1 failed") && $0.contains("transport error") }, "\(rig.engineLog.text)")
            p.coordinator.play()
            #expect(await C.waitUntil { p.coordinator.status == .playing })
            let enqueued = await Self.playOut(p.h, p.coordinator, toStreamEnd: stream.seconds)
            #expect(abs(enqueued - stream.seconds) < 0.001, "\(enqueued) of \(stream.seconds)")
            #expect(p.sources.client.starts.withLock { $0.count } == 2, "no failure, no reopen")
            p.h.engine.setItems([])
        }
    }

    /// The review's second round: a song whose transfer was cut while it was still the next one
    /// is said lost once it plays (the engine had kept its progress as the next song's), is
    /// continued then, and plays to its end: no failure, nothing opened again.
    @MainActor
    @Test func aNextSongsTransferCutBeforeItPlaysIsContinuedOnceItDoes() async throws {
        // 20 s songs, the second cut at 15 s: the feed (10 s ahead of the clock in the harness)
        // doesn't reach the cut before the continuation.
        let stream = try await C.stream(repeats: 5)
        let frame = Int(15 * Self.rate / 1_024)
        try await EngineTestRig.withMainRig { rig in
            let (first, _) = try await rig.convertedSource(stream.data, tag: 1)
            let (second, server) = try await rig.convertedSource(stream.data, tag: 2) {
                $0.answerAll(Self.byStart(stream))
                $0.shape(fromRequest: 1, RangeTestServer.Shape(events: [
                    RangeTestServer.BodyEvent(afterBodyBytes: stream.edges[frame] + 30, interruption: .hang),
                ]))
                $0.shape(fromRequest: 2, RangeTestServer.Shape())
            }
            let h = E.harness(rig)
            let a = E.spec(first)
            let b = E.spec(second)
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await C.waitUntil { h.recorder.states.contains(.playing) })
            #expect(await C.waitUntil { server.hungBodies == 1 })
            server.endHangs(cutting: true)
            #expect(await C.waitUntil { rig.engineLog.all.contains { $0.contains("#1 failed") } }, "\(rig.engineLog.text)")
            // Give the time poll a few turns while the cut song is still the next one.
            try await Task.sleep(for: .milliseconds(300))
            #expect(h.recorder.count(of: .transferLost(b.id)) == 0, "not said while it is the next song")

            h.probe.setClock(C.tick(stream.seconds + 0.5))
            await h.engine.output?.lookAgain()
            #expect(await C.waitUntil { h.recorder.advances.contains(b.id) })
            #expect(await C.waitUntil { h.recorder.count(of: .transferLost(b.id)) == 1 }, "said once it plays: \(rig.engineLog.text)")
            let point = try #require(h.engine.continuationPoint())
            h.engine.continueCurrent(with: Self.source(second, from: point))
            #expect(await server.waitUntil { $0.count == 2 })
            // The clock to the enqueued end until the queue has ended.
            let recorder = h.recorder
            var ended = false
            for _ in 0..<200 {
                ended = recorder.advances.contains(nil)
                if ended { break }
                if let end = h.probe.buffersSinceFlush.last?.endTicks { h.probe.setClock(end) }
                await h.engine.output?.lookAgain()
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(ended, "b played to its end: \(rig.engineLog.text)")
            #expect(h.recorder.failures.isEmpty, "\(h.recorder.failures)")
            #expect(h.recorder.count(of: .transferLost(b.id)) == 1)
            h.engine.setItems([])
        }
    }
}
}
