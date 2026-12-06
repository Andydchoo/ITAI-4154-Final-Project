import Foundation
@testable import JellyfinMusicCore
import Testing

extension ConvertedSongSuites {
/// The converted song's byte source (Phase 35, increment 6) against the loopback server: one
/// request from byte 0, what arrives kept, the end told from a cut (by the transport's error and
/// by the ADTS frames), failures kept for good, nothing asked twice.
/// One test at a time: each has loopback servers and sessions of its own, and the suite starts
/// with the whole parallel run's first, busiest seconds.
@Suite("Progressive fetcher", .serialized)
struct ProgressiveFetcherTests {
    static let pace = RangeTestServer.Pace(chunk: 4_096, interval: .milliseconds(1))

    /// Reads on from byte 0 in pieces until the source ends or throws; the bytes it got.
    static func readAll(_ fetcher: ProgressiveFetcher, piece: Int64 = 16_384) async throws -> Data {
        var data = Data()
        while true {
            let bytes = try await fetcher.read(Int64(data.count)..<Int64(data.count) + piece, reachAhead: nil)
            if bytes.isEmpty { return data }
            data.append(bytes)
        }
    }

    /// Waits until the fetcher has exactly `count` bytes (a body the server holds there).
    static func has(_ fetcher: ProgressiveFetcher, _ count: Int) async -> Bool {
        for _ in 0..<4_000 {
            if await fetcher.snapshot.cachedRanges.first?.upperBound == Int64(count) { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    static func failure(_ body: () async throws -> Void) async -> PlaybackFailure? {
        do {
            try await body()
            return nil
        } catch {
            return error as? PlaybackFailure
        }
    }

    @Test(arguments: [true, false])
    func aWholeSongArrivesWithOneRequestAndItsLengthIsKnownAtItsEnd(_ chunked: Bool) async throws {
        let stream = try ConvertedTestStream.make(repeats: 4)
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (_, fetcher, server) = try await rig.convertedSong(stream.data, chunked: chunked, log: log) { $0.setPace(Self.pace) }
            let before = await fetcher.snapshot
            #expect(before.requestCount == 0 && before.totalLength == nil && before.cachedRanges.isEmpty, "nothing is asked before the first read")
            let first = try await fetcher.read(0..<4_096, reachAhead: nil)
            #expect(first == stream.data.prefix(4_096))
            let early = await fetcher.snapshot
            #expect(early.totalLength == nil || early.isComplete, "the length is unknown while the song arrives")
            // Held fill: nothing stops (the one answer can't be asked again).
            await fetcher.setFilling(false)
            let data = try await Self.readAll(fetcher)
            #expect(data == stream.data)
            let snapshot = await fetcher.snapshot
            #expect(snapshot.totalLength == Int64(stream.data.count))
            #expect(snapshot.isComplete && !snapshot.isFetching && snapshot.lastFailure == nil)
            #expect(snapshot.cachedRanges == [0..<Int64(stream.data.count)])
            #expect(snapshot.requestCount == 1 && snapshot.retryCount == 0 && snapshot.pendingRetryDelay == nil)
            #expect(snapshot.lastDataAt != nil)
            let progress = await fetcher.progress
            #expect(progress.isComplete && !progress.hasFailed)
            #expect(abs(progress.seconds - stream.seconds) < 0.000_1)
            // Reads at and past the end are clamped.
            let length = Int64(stream.data.count)
            #expect(try await fetcher.read(length - 100..<length + 5_000, reachAhead: nil).count == 100)
            #expect(try await fetcher.read(length..<length + 10, reachAhead: nil).isEmpty)
            // One request, without a range, with the header.
            let requests = server.requests
            #expect(requests.count == 1)
            #expect(requests.first?.range == nil)
            #expect(requests.first?.authorization == EngineTestRig.token)
            #expect(log.index(of: "fetch #1 start 0 to end") != nil, "\(log.text)")
            #expect(log.index(of: "status 200") != nil && log.index(of: chunked ? ", chunked" : ", close") != nil, "\(log.text)")
            #expect(log.index(of: "fetch #1 done at \(stream.data.count), \(stream.frames) frames") != nil, "\(log.text)")
        }
    }

    /// A read waits for all of its bytes while the length is unknown, also across the song's end.
    @Test func aReadAcrossTheEndWaitsForTheEndAndGetsWhatThereIs() async throws {
        let stream = try ConvertedTestStream.make()
        try await EngineTestRig.withRig { rig in
            let (_, fetcher, _) = try await rig.convertedSong(stream.data) { $0.setPace(Self.pace) }
            let length = Int64(stream.data.count)
            let tail = try await fetcher.read(length - 1_000..<length + 8_192, reachAhead: nil)
            #expect(tail == stream.data.suffix(1_000))
            #expect(await fetcher.snapshot.isComplete)
        }
    }

    /// The transport's error: the connection closed inside a chunk. What arrived stays readable,
    /// the failure is kept, and nothing is asked again.
    @Test func aTransferCutInsideAChunkFailsAsNetworkAndIsNeverAskedAgain() async throws {
        let stream = try ConvertedTestStream.make(repeats: 4)
        let cut = stream.edges[stream.frames / 2]
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (_, fetcher, server) = try await rig.convertedSong(stream.data, log: log) {
                $0.setPace(Self.pace)
                $0.interrupt(atFileByte: cut, .breakOff)
            }
            let failure = await Self.failure { _ = try await Self.readAll(fetcher) }
            #expect(failure == .network, "\(log.text)")
            let snapshot = await fetcher.snapshot
            #expect(snapshot.lastFailure == .network && !snapshot.isComplete && !snapshot.isFetching)
            #expect(snapshot.totalLength == nil, "a cut is never a length")
            #expect(snapshot.pendingRetryDelay == nil && snapshot.retryCount == 0)
            let arrived = snapshot.cachedRanges.first?.upperBound ?? 0
            #expect(arrived <= Int64(cut))
            if arrived > 0 {
                #expect(try await fetcher.read(0..<arrived, reachAhead: nil) == stream.data.prefix(Int(arrived)), "what arrived stays readable")
            }
            // A read past what arrived gets the failure at once, again and again, without a request.
            for _ in 0..<3 {
                let again = await Self.failure { _ = try await fetcher.read(arrived..<arrived + 4_096, reachAhead: nil) }
                #expect(again == .network)
            }
            await fetcher.setFilling(true)
            #expect(server.requests.count == 1)
            #expect(await fetcher.progress.hasFailed)
            #expect(log.index(of: "transport error") != nil, "\(log.text)")
        }
    }

    /// The cut `URLSession` can't see (the connection closed between two chunks, or a body without
    /// a length closed early): on a frame's edge it is the song's end (the user's answer); inside
    /// a frame it is a cut.
    @Test(arguments: [true, false])
    func aTransferThatEndsWithoutAnErrorIsAnEndOnAFramesEdgeAndACutInsideAFrame(_ chunked: Bool) async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let half = stream.frames / 2
        // Each body is held where it is to end until the fetcher has every byte before it, and
        // only then closed (the server's rule for an early end: under load `URLSession` otherwise
        // drops the last bytes it had, or reports the close as an error; once, in a loaded run,
        // the close on a frame's edge right after the bytes came out as `.network`).
        try await EngineTestRig.withRig { rig in
            // On the edge.
            let edgeLog = EngineLogLines()
            let (_, onEdge, edgeServer) = try await rig.convertedSong(stream.data, chunked: chunked, log: edgeLog) {
                $0.interrupt(atFileByte: stream.edges[half], .hang)
            }
            _ = try await onEdge.read(0..<10, reachAhead: nil)
            #expect(await Self.has(onEdge, stream.edges[half]), "\(edgeLog.text)")
            edgeServer.endHangs(cutting: true)
            let edgeFailure = await Self.failure {
                let data = try await Self.readAll(onEdge)
                #expect(data == stream.data.prefix(stream.edges[half]))
            }
            #expect(edgeFailure == nil, "\(edgeLog.text)")
            let ended = await onEdge.snapshot
            #expect(ended.isComplete && ended.totalLength == Int64(stream.edges[half]) && ended.lastFailure == nil, "\(edgeLog.text)")
            // Inside a frame, and inside a frame's header.
            for extra in [30, 3] {
                let log = EngineLogLines()
                let (_, inside, insideServer) = try await rig.convertedSong(stream.data, tag: 2, chunked: chunked, log: log) {
                    $0.interrupt(atFileByte: stream.edges[half] + extra, .hang)
                }
                _ = try await inside.read(0..<10, reachAhead: nil)
                #expect(await Self.has(inside, stream.edges[half] + extra), "\(log.text)")
                insideServer.endHangs(cutting: true)
                let failure = await Self.failure { _ = try await Self.readAll(inside) }
                #expect(failure == .network, "\(extra) bytes into a frame: \(log.text)")
                let snapshot = await inside.snapshot
                #expect(!snapshot.isComplete && snapshot.totalLength == nil && snapshot.lastFailure == .network)
                #expect(snapshot.cachedRanges == [0..<Int64(stream.edges[half] + extra)], "every byte before the cut arrived")
                #expect(try await inside.read(0..<Int64(stream.edges[half]), reachAhead: nil) == stream.data.prefix(stream.edges[half]))
                #expect(log.index(of: "ended inside a frame after \(half) frames") != nil, "\(log.text)")
                #expect(abs(await inside.progress.seconds - Double(half) * 1_024 / 44_100) < 0.000_1)
            }
        }
    }

    @Test func statusesAreFailuresOnPurposeAndARedirectIsNeverFollowed() async throws {
        let stream = try ConvertedTestStream.make()
        try await EngineTestRig.withRig { rig in
            // 401: the session expired.
            let (_, wrongToken, server401) = try await rig.convertedSong(stream.data) { $0.requireAuthorization("someone else's") }
            #expect(await Self.failure { _ = try await wrongToken.read(0..<10, reachAhead: nil) } == .sessionExpired)
            #expect(server401.requests.first?.status == 401)
            // 404 and 500: the server's.
            for answer in [RangeTestServer.Answer.notFound, .serverError] {
                let (_, fetcher, _) = try await rig.convertedSong(stream.data) { $0.answerAll(answer) }
                #expect(await Self.failure { _ = try await fetcher.read(0..<10, reachAhead: nil) } == .server)
                #expect(await fetcher.snapshot.lastFailure == .server)
            }
            // A redirect: refused, its 302 is the answer, and the header goes nowhere else.
            let (other, elsewhere) = try await rig.convertedSource(stream.data, tag: 9)
            let target = other.url
            let (_, redirected, _) = try await rig.convertedSong(stream.data) { $0.answerAll(.redirect(to: target)) }
            #expect(await Self.failure { _ = try await redirected.read(0..<10, reachAhead: nil) } == .server)
            #expect(elsewhere.requests.isEmpty)
            // A body without a byte.
            let (_, empty, _) = try await rig.convertedSong(Data())
            #expect(await Self.failure { _ = try await empty.read(0..<10, reachAhead: nil) } == .server)
        }
    }

    /// An answer with a length (not the server's converted song, but possible): the length is
    /// known at once, and a body shorter than it is the transport's error.
    @Test func anAnswerWithALengthIsKnownAtOnce() async throws {
        let stream = try ConvertedTestStream.make()
        try await EngineTestRig.withRig { rig in
            let (_, fetcher, server) = try await rig.convertedSong(stream.data) {
                $0.answerAll(.normal)
                $0.setPace(Self.pace)
                $0.interrupt(atFileByte: 30_000, .hang)
            }
            _ = try await fetcher.read(0..<4_096, reachAhead: nil)
            let snapshot = await fetcher.snapshot
            #expect(snapshot.totalLength == Int64(stream.data.count))
            #expect(!snapshot.isComplete)
            server.endHangs(cutting: false)
            #expect(try await Self.readAll(fetcher) == stream.data)
            #expect(await fetcher.snapshot.isComplete)
        }
    }

    /// The server's silence: no answer, and nothing more after some bytes, both end as `.network`
    /// once the idle timeout has passed, and what arrived stays readable.
    @Test func silenceEndsAsNetworkAfterTheIdleTimeout() async throws {
        let stream = try ConvertedTestStream.make()
        var options = EngineTestRig.fetcherOptions()
        options.idleTimeout = .seconds(1)
        try await EngineTestRig.withRig { rig in
            let (_, silent, _) = try await rig.convertedSong(stream.data, options: options) { $0.answerAll(.silent) }
            let began = ContinuousClock.now
            #expect(await Self.failure { _ = try await silent.read(0..<10, reachAhead: nil) } == .network)
            #expect(ContinuousClock.now - began >= .milliseconds(900))
            // Nothing more after 20,000 bytes: the read past them ends as `.network` (the first
            // bytes have no deadline of their own here: under load they may take the second too,
            // and the answer is the same failure).
            let (_, stalled, _) = try await rig.convertedSong(stream.data, tag: 2, options: options) { $0.interrupt(atFileByte: 20_000, .hang) }
            #expect(await Self.failure { _ = try await stalled.read(20_000..<40_000, reachAhead: nil) } == .network)
            let arrived = await stalled.snapshot.cachedRanges.first?.upperBound ?? 0
            #expect(arrived <= 20_000)
            if arrived > 0 {
                #expect(try await stalled.read(0..<arrived, reachAhead: nil) == stream.data.prefix(Int(arrived)), "what arrived stays readable")
            }
        }
    }

    /// The app came back after a suspension: a transfer silent for longer than the idle timeout gets
    /// a short grace to bring a byte (silence proves nothing while the app didn't run) and is ended
    /// only if none comes, without waiting for the session's timer; one that isn't silent that
    /// long is left alone.
    @Test func aTransferSilentPastTheIdleTimeoutIsEndedAfterAGraceWhenTheAppIsActiveAgain() async throws {
        let stream = try ConvertedTestStream.make()
        var options = EngineTestRig.fetcherOptions()
        options.idleTimeout = .seconds(60)
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (source, server) = try await rig.convertedSource(stream.data) { $0.interrupt(atFileByte: 20_000, .hang) }
            let fetcher = try ProgressiveFetcher(source: source, cacheFolder: rig.folder, options: options, appActiveGrace: .milliseconds(300), log: log.sink)
            _ = try await fetcher.read(0..<8_192, reachAhead: nil)
            #expect(await Self.has(fetcher, 20_000))
            await fetcher.noteAppActive()
            try await Task.sleep(for: .milliseconds(500))
            #expect(await fetcher.snapshot.lastFailure == nil, "silent for a moment only")
            #expect(await fetcher.snapshot.isFetching)
            let noted = ContinuousClock.now
            await fetcher.noteAppActive(at: .now + .seconds(61))
            #expect(await fetcher.snapshot.lastFailure == nil, "not at once: the grace first")
            var snapshot = await fetcher.snapshot
            for _ in 0..<4_000 where snapshot.lastFailure == nil {
                try await Task.sleep(for: .milliseconds(5))
                snapshot = await fetcher.snapshot
            }
            #expect(ContinuousClock.now - noted >= .milliseconds(290))
            #expect(snapshot.lastFailure == .network && !snapshot.isFetching && !snapshot.isComplete)
            #expect(await Self.failure { _ = try await fetcher.read(20_000..<40_000, reachAhead: nil) } == .network)
            #expect(try await fetcher.read(0..<8_192, reachAhead: nil) == stream.data.prefix(8_192))
            #expect(await server.waitUntil { $0.first?.clientClosedEarly == true }, "the request was cancelled")
            #expect(log.index(of: "silent past the idle timeout") != nil, "\(log.text)")
            #expect(log.index(of: "app active after") != nil, "\(log.text)")
            #expect(server.requests.count == 1)
            await fetcher.close()
        }
    }

    /// Bytes that come within the grace (they waited in the connection while the app didn't run):
    /// the transfer lives and goes on to its end.
    @Test func aTransferThatBringsBytesWithinTheGraceLives() async throws {
        let stream = try ConvertedTestStream.make()
        var options = EngineTestRig.fetcherOptions()
        options.idleTimeout = .seconds(60)
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (source, server) = try await rig.convertedSource(stream.data) { $0.interrupt(atFileByte: 20_000, .hang) }
            let fetcher = try ProgressiveFetcher(source: source, cacheFolder: rig.folder, options: options, appActiveGrace: .seconds(20), log: log.sink)
            _ = try await fetcher.read(0..<8_192, reachAhead: nil)
            #expect(await Self.has(fetcher, 20_000))
            await fetcher.noteAppActive(at: .now + .seconds(61))
            // The bytes come now, long before the grace is over.
            server.endHangs(cutting: false)
            #expect(try await Self.readAll(fetcher) == stream.data)
            let snapshot = await fetcher.snapshot
            #expect(snapshot.isComplete && snapshot.lastFailure == nil, "\(log.text)")
            #expect(log.index(of: "silent past the idle timeout") == nil, "\(log.text)")
            await fetcher.close()
        }
    }

    @Test func closingCancelsTheTransferEndsWaitingReadsAndDeletesTheFile() async throws {
        let stream = try ConvertedTestStream.make()
        try await EngineTestRig.withRig { rig in
            let (_, fetcher, server) = try await rig.convertedSong(stream.data) { $0.interrupt(atFileByte: 20_000, .hang) }
            _ = try await fetcher.read(0..<4_096, reachAhead: nil)
            #expect(FileManager.default.fileExists(atPath: fetcher.cacheFileURL.path(percentEncoded: false)))
            #expect(SparseCacheFile.isCacheFileName(fetcher.cacheFileURL.lastPathComponent), "a name of the app's own, cleaned with the folder")
            let waiting = Task { try await fetcher.read(0..<40_000, reachAhead: nil) }
            // (Past what the hung body brought: it waits.)
            try await Task.sleep(for: .milliseconds(50))
            await fetcher.close()
            await #expect(throws: CancellationError.self) { _ = try await waiting.value }
            await #expect(throws: CancellationError.self) { _ = try await fetcher.read(0..<10, reachAhead: nil) }
            #expect(await server.waitUntil { $0.first?.clientClosedEarly == true }, "the transfer of a removed song is cancelled at once")
            #expect(!FileManager.default.fileExists(atPath: fetcher.cacheFileURL.path(percentEncoded: false)))
        }
    }

    /// A body that isn't ADTS is kept as it is (its reader says what it is from the bytes), but
    /// nothing checks its end: one that ends without an error is never a song's end (`.network`).
    @Test func aBodyThatIsNotADTSIsKeptAndNeverEndsCleanly() async throws {
        let blob = RangeTestServerTests.blob(50_000)
        try await EngineTestRig.withRig { rig in
            let (_, fetcher, _) = try await rig.convertedSong(blob)
            #expect(try await fetcher.read(0..<Int64(blob.count), reachAhead: nil) == blob)
            #expect(await Self.failure { _ = try await Self.readAll(fetcher) } == .network)
            #expect(await !fetcher.snapshot.isComplete)
            #expect(await fetcher.progress.seconds == 0)
        }
    }

    /// The review of increment 6a: more ID3v2 tags than the fetcher skips (nine), or a tag whose
    /// size is invalid, leave the frames uncounted: a transfer that then ends without an error
    /// (here the whole body, sent and closed cleanly) is never a song's end.
    @Test func nineTagsOrATagWithAnInvalidSizeNeverEndCleanly() async throws {
        let stream = try ConvertedTestStream.make()
        func tag(_ size: Int) -> Data {
            Data([0x49, 0x44, 0x33, 0x04, 0x00, 0x00, UInt8((size >> 21) & 0x7F), UInt8((size >> 14) & 0x7F), UInt8((size >> 7) & 0x7F), UInt8(size & 0x7F)])
                + Data(repeating: 0, count: size)
        }
        var nine = Data()
        for _ in 0..<9 { nine.append(tag(10)) }
        var invalid = tag(20)
        invalid[6] = 0x80
        try await EngineTestRig.withRig { rig in
            for (index, head) in [nine, invalid].enumerated() {
                let body = head + stream.data
                let log = EngineLogLines()
                let (_, fetcher, _) = try await rig.convertedSong(body, tag: index + 1, log: log)
                let failure = await Self.failure { _ = try await Self.readAll(fetcher) }
                #expect(failure == .network, "body \(index): \(log.text)")
                #expect(await !fetcher.snapshot.isComplete, "body \(index): \(log.text)")
                #expect(log.index(of: "ended with its end unchecked") != nil, "body \(index): \(log.text)")
            }
        }
    }

    /// The frames are counted whatever the pieces: one byte at a time across the first headers,
    /// then larger ones.
    @Test func theFramesAreCountedWhateverThePiecesTheBytesComeIn() async throws {
        let stream = try ConvertedTestStream.make()
        try await EngineTestRig.withRig { rig in
            for chunk in [1, 7, 613, 65_536] {
                let short = chunk == 1 ? Data(stream.data.prefix(stream.edges[6])) : stream.data
                let frames = chunk == 1 ? 6 : stream.frames
                let log = EngineLogLines()
                let (_, fetcher, _) = try await rig.convertedSong(short, tag: chunk, log: log) {
                    $0.setPace(RangeTestServer.Pace(chunk: chunk, interval: .zero))
                }
                #expect(try await Self.readAll(fetcher) == short)
                #expect(await fetcher.snapshot.isComplete, "pieces of \(chunk): \(log.text)")
                #expect(abs(await fetcher.progress.seconds - Double(frames) * 1_024 / 44_100) < 0.000_1, "pieces of \(chunk)")
            }
        }
    }

    /// An answer that isn't a song is the server's failure at the answer: a length of 0 (a read
    /// would be clamped to nothing and the reader would call the nothing an unsupported format),
    /// an encoded body, and a 206 nobody asked for.
    @Test func answersThatAreNotASongFailAsServerAtOnce() async throws {
        let stream = try ConvertedTestStream.make()
        try await EngineTestRig.withRig { rig in
            let (_, empty, _) = try await rig.convertedSong(Data()) { $0.answerAll(.normal) }
            #expect(await Self.failure { _ = try await empty.read(0..<10, reachAhead: nil) } == .server, "200 with Content-Length: 0")
            #expect(await empty.snapshot.totalLength == nil)
            let log = EngineLogLines()
            let (_, encoded, _) = try await rig.convertedSong(stream.data, tag: 2, log: log) { $0.answerAll(.encoded) }
            #expect(await Self.failure { _ = try await encoded.read(0..<10, reachAhead: nil) } == .server)
            #expect(log.index(of: "encoded body") != nil, "\(log.text)")
            let (_, partial, _) = try await rig.convertedSong(stream.data, tag: 3) { $0.answerAll(.partialUnasked) }
            #expect(await Self.failure { _ = try await partial.read(0..<10, reachAhead: nil) } == .server)
            #expect(await partial.snapshot.cachedRanges.isEmpty)
        }
    }

    /// ID3v2 tags before the first frame are skipped by their sizes, and the frames after them are
    /// counted and checked as without a tag: a clean close inside a frame is a cut there too.
    @Test func aBodyThatStartsWithID3TagsHasItsFramesCountedAfterThem() async throws {
        let stream = try ConvertedTestStream.make()
        let tags = AudioStreamTestFiles.id3([("TIT2", AudioStreamTestFiles.text("x"))]) + AudioStreamTestFiles.id3([("APIC", AudioStreamTestFiles.picture(70_000))])
        let body = tags + stream.data
        try await EngineTestRig.withRig { rig in
            let log = EngineLogLines()
            let (_, whole, _) = try await rig.convertedSong(body, log: log) { $0.setPace(RangeTestServer.Pace(chunk: 5_000, interval: .zero)) }
            #expect(try await Self.readAll(whole) == body)
            #expect(await whole.snapshot.isComplete, "\(log.text)")
            #expect(abs(await whole.progress.seconds - stream.seconds) < 0.000_1, "\(log.text)")
            #expect(log.index(of: "done at \(body.count), \(stream.frames) frames") != nil, "\(log.text)")
            // Closed 30 bytes into a frame, once the fetcher has every byte before it.
            let cut = tags.count + stream.edges[stream.frames / 2] + 30
            let cutLog = EngineLogLines()
            let (_, inside, server) = try await rig.convertedSong(body, tag: 2, log: cutLog) { $0.interrupt(atFileByte: cut, .hang) }
            _ = try await inside.read(0..<10, reachAhead: nil)
            #expect(await Self.has(inside, cut), "\(cutLog.text)")
            server.endHangs(cutting: true)
            #expect(await Self.failure { _ = try await Self.readAll(inside) } == .network, "\(cutLog.text)")
            #expect(cutLog.index(of: "ended inside a frame after \(stream.frames / 2) frames") != nil, "\(cutLog.text)")
        }
    }

    /// A read that reaches past what a cut transfer brought is handed the bytes up to the last whole
    /// frame (so every whole frame that arrived can be played), never a part of a frame, and the
    /// failure when it starts at or past that edge.
    @Test func aReadOfACutTransferIsHandedTheWholeFramesThatArrived() async throws {
        let stream = try ConvertedTestStream.make()
        let half = stream.frames / 2
        let edge = stream.edges[half]
        try await EngineTestRig.withRig { rig in
            let (_, fetcher, server) = try await rig.convertedSong(stream.data) { $0.interrupt(atFileByte: edge + 30, .hang) }
            _ = try await fetcher.read(0..<10, reachAhead: nil)
            #expect(await Self.has(fetcher, edge + 30))
            server.endHangs(cutting: true)
            #expect(await Self.failure { _ = try await fetcher.read(Int64(edge + 30)..<Int64(edge + 40), reachAhead: nil) } == .network)
            // Across the edge: the bytes up to it. From inside the last whole frame: the same.
            let across = try await fetcher.read(Int64(edge - 5_000)..<Int64(edge + 8_192), reachAhead: nil)
            #expect(across == stream.data.subdata(in: edge - 5_000..<edge))
            let tail = try await fetcher.read(Int64(edge - 10)..<Int64(edge + 8_192), reachAhead: nil)
            #expect(tail == stream.data.subdata(in: edge - 10..<edge))
            // At the edge, and in the cut frame's bytes: nothing to hand over.
            #expect(await Self.failure { _ = try await fetcher.read(Int64(edge)..<Int64(edge + 8_192), reachAhead: nil) } == .network)
            #expect(await Self.failure { _ = try await fetcher.read(Int64(edge + 5)..<Int64(edge + 8_192), reachAhead: nil) } == .network)
            // What arrived is still read as it is when the read ends inside it.
            #expect(try await fetcher.read(Int64(edge)..<Int64(edge + 30), reachAhead: nil) == stream.data.subdata(in: edge..<edge + 30))
        }
    }

    /// A read whose task is cancelled while it waits throws `CancellationError`; the transfer and
    /// the fetcher go on.
    @Test func aWaitingReadCancelledByItsTaskLeavesTheFetcherAsItWas() async throws {
        let stream = try ConvertedTestStream.make()
        try await EngineTestRig.withRig { rig in
            let (_, fetcher, server) = try await rig.convertedSong(stream.data) { $0.interrupt(atFileByte: 20_000, .hang) }
            _ = try await fetcher.read(0..<10, reachAhead: nil)
            #expect(await Self.has(fetcher, 20_000))
            let waiting = Task { try await fetcher.read(20_000..<40_000, reachAhead: nil) }
            try await Task.sleep(for: .milliseconds(50))
            waiting.cancel()
            await #expect(throws: CancellationError.self) { _ = try await waiting.value }
            #expect(await fetcher.snapshot.isFetching && server.requests.first?.clientClosedEarly == false)
            server.endHangs(cutting: false)
            #expect(try await Self.readAll(fetcher) == stream.data)
            #expect(server.requests.count == 1)
        }
    }

    /// A fetcher released without `close()` ends its request and deletes its file.
    @Test func aFetcherReleasedWithoutACloseEndsItsRequestAndDeletesItsFile() async throws {
        let stream = try ConvertedTestStream.make()
        try await EngineTestRig.withRig { rig in
            let (source, server) = try await rig.convertedSource(stream.data) { $0.interrupt(atFileByte: 20_000, .hang) }
            var fetcher: ProgressiveFetcher? = try ProgressiveFetcher(source: source, cacheFolder: rig.folder, options: EngineTestRig.fetcherOptions())
            let file = try #require(fetcher?.cacheFileURL)
            _ = try await fetcher?.read(0..<4_096, reachAhead: nil)
            #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
            fetcher = nil
            #expect(await server.waitUntil { $0.first?.clientClosedEarly == true })
            var gone = false
            for _ in 0..<2_000 where !gone {
                gone = !FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
                if !gone { try await Task.sleep(for: .milliseconds(5)) }
            }
            #expect(gone)
        }
    }
}
}
