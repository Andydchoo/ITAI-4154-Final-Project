import Foundation
@testable import JellyfinMusicCore
import Testing

/// The test server's slow-network modes (Phase 35, increment 1) on their own, read by a plain
/// `URLSession` or a `RangeFetcher`: the progressive answer of a converted song, a first byte
/// late by request number, a pause that ends by itself, a cut after which the client has every
/// byte before it, a hang. Waits are lower bounds only (a loaded Mac makes them longer, never
/// shorter).
@Suite("Range test server")
struct RangeTestServerTests {
    static func blob(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
    }

    /// Refuses every redirect (none is expected): the token goes nowhere else.
    final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }

    static func get(_ url: URL, range: String? = nil) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(EngineTestRig.token, forHTTPHeaderField: "Authorization")
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let (data, response) = try await session.data(for: request, delegate: NoRedirects())
        return (data, try #require(response as? HTTPURLResponse))
    }

    static func withServer(_ blob: Data, _ body: (RangeTestServer, URL) async throws -> Void) async throws {
        let server = try RangeTestServer(blob: blob)
        let url = try await server.start()
        do {
            try await body(server, url)
        } catch {
            server.stop()
            throw error
        }
        server.stop()
    }

    @Test func aProgressiveAnswerIsTheWholeFileFromZeroWithoutALengthEndedByTheClose() async throws {
        let blob = Self.blob(300_000)
        try await Self.withServer(blob) { server, url in
            server.answerAll(.progressive)
            // Paced, so the body goes out in many chunks before the close ends it.
            server.setPace(RangeTestServer.Pace(chunk: 16_384, interval: .milliseconds(1)))
            let (data, response) = try await Self.get(url, range: "bytes=100000-")
            #expect(response.statusCode == 200)
            #expect(response.value(forHTTPHeaderField: "Content-Length") == nil)
            #expect(response.value(forHTTPHeaderField: "Accept-Ranges") == nil)
            #expect(response.expectedContentLength == -1)
            #expect(data.count == blob.count)
            #expect(data == blob, "from byte 0, the range ignored")
            let logged = try #require(server.requests.first)
            #expect(logged.range == "bytes=100000-")
            #expect(logged.bodyStart == 0)
            #expect(logged.authorization == EngineTestRig.token)
            #expect(logged.bodyBytesSent == blob.count)
        }
    }

    /// A converted song chunked: the chunking is taken off by `URLSession`, which leaves
    /// `Transfer-Encoding: Identity` on the response (how a source tells the framing).
    @Test func aChunkedProgressiveAnswerIsTheWholeFileEndedByItsLastChunk() async throws {
        let blob = Self.blob(300_000)
        try await Self.withServer(blob) { server, url in
            server.answerAll(.progressiveChunked)
            server.setPace(RangeTestServer.Pace(chunk: 16_384, interval: .milliseconds(1)))
            let (data, response) = try await Self.get(url, range: "bytes=100000-")
            #expect(response.statusCode == 200)
            #expect(response.value(forHTTPHeaderField: "Content-Length") == nil)
            #expect(response.value(forHTTPHeaderField: "Transfer-Encoding")?.lowercased() == "identity")
            #expect(response.expectedContentLength == -1)
            #expect(data == blob, "from byte 0, the range ignored, the chunking taken off")
            #expect(server.requests.first?.bodyBytesSent == blob.count)
        }
    }

    /// A chunked answer is paced like any other: one chunk per interval, so a body of 25 pieces
    /// 20 ms apart takes at least 24 of them (a lower bound only: a loaded Mac makes it longer),
    /// and it can be held at a byte and let go on.
    @Test func aChunkedAnswerIsPacedAndCanBeHeld() async throws {
        let blob = Self.blob(100_000)
        try await Self.withServer(blob) { server, url in
            server.answerAll(.progressiveChunked)
            server.setPace(RangeTestServer.Pace(chunk: 4_096, interval: .milliseconds(20)))
            let began = ContinuousClock.now
            let (data, _) = try await Self.get(url)
            #expect(data == blob)
            #expect(ContinuousClock.now - began >= .milliseconds(480), "\(ContinuousClock.now - began)")
            // Held at 30,000 bytes until the test lets it go.
            server.setPace(nil)
            server.interrupt(atFileByte: 30_000, .hang)
            async let held = Self.get(url)
            #expect(await server.waitUntil { $0.count == 2 && $0[1].bodyBytesSent == 30_000 })
            try await Task.sleep(for: .milliseconds(100))
            #expect(server.requests[1].bodyBytesSent == 30_000, "nothing more while it hangs")
            server.endHangs(cutting: false)
            #expect(try await held.0 == blob)
        }
    }

    /// The cut `URLSession` can't see (measured, Phase 35 increment 6): the connection closed
    /// after a whole chunk, the last chunk missing, completes without an error.
    @Test func aChunkedAnswerCutBetweenTwoChunksEndsWithoutAnError() async throws {
        let blob = Self.blob(300_000)
        try await Self.withServer(blob) { server, url in
            server.answerAll(.progressiveChunked)
            // Held at the byte until every chunk before it has gone out and had time to arrive,
            // then closed there (the server's rule for an early end: a close right after the
            // bytes may cost the client the last of them under load).
            server.interrupt(atFileByte: 120_000, .hang)
            async let answer = Self.get(url)
            #expect(await server.waitUntil { $0.first?.bodyBytesSent == 120_000 })
            try await Task.sleep(for: .milliseconds(300))
            server.endHangs(cutting: true)
            let (data, response) = try await answer
            #expect(response.statusCode == 200)
            #expect(data == blob.prefix(120_000), "every byte before the cut, and no error")
        }
    }

    /// The cut it does see: the connection closed inside a chunk.
    @Test func aChunkedAnswerBrokenOffInsideAChunkIsAnError() async throws {
        let blob = Self.blob(300_000)
        try await Self.withServer(blob) { server, url in
            server.answerAll(.progressiveChunked)
            server.setPace(RangeTestServer.Pace(chunk: 16_384, interval: .milliseconds(1)))
            server.interrupt(atFileByte: 120_000, .breakOff)
            var code: URLError.Code?
            do {
                _ = try await Self.get(url)
            } catch let error as URLError {
                code = error.code
            }
            #expect(code == .networkConnectionLost)
            #expect(server.requests.first?.bodyBytesSent == 120_000)
        }
    }

    @Test func aShapeIsForTheRequestsItsNumberSays() async throws {
        let blob = Self.blob(10_000)
        try await Self.withServer(blob) { server, url in
            // Request 2 and later: 400 ms before the status line, and a pause of 200 ms after
            // 2,000 body bytes of each.
            let pause = RangeTestServer.BodyEvent(afterBodyBytes: 2_000, interruption: .pause(.milliseconds(200)))
            server.shape(fromRequest: 2, RangeTestServer.Shape(firstByteDelay: .milliseconds(400), events: [pause]))
            // Request 1's own time isn't compared: under load a loopback answer was seen taking
            // 363 ms, so only the lower bound of request 2's is asserted.
            _ = try await Self.get(url, range: "bytes=0-")
            let second = ContinuousClock.now
            let (data, response) = try await Self.get(url, range: "bytes=5000-")
            let secondTook = ContinuousClock.now - second
            #expect(response.statusCode == 206)
            #expect(data == blob.subdata(in: 5_000..<10_000))
            #expect(secondTook >= .milliseconds(600), "the delay and the pause: \(secondTook)")
            let starts = server.requests.map(\.bodyStart)
            #expect(starts == [0, 5_000])
        }
    }

    @Test func aPauseInTheBodyEndsByItselfAndEveryByteArrives() async throws {
        let blob = Self.blob(200_000)
        try await Self.withServer(blob) { server, url in
            server.interrupt(atFileByte: 120_000, .pause(.milliseconds(400)))
            let began = ContinuousClock.now
            let (data, _) = try await Self.get(url, range: "bytes=50000-")
            #expect(ContinuousClock.now - began >= .milliseconds(400))
            #expect(data == blob.subdata(in: 50_000..<200_000))
            // A body that starts at the byte doesn't cross it (its time isn't asserted: a loaded
            // Mac may take that long anyway).
            let (rest, _) = try await Self.get(url, range: "bytes=120000-")
            #expect(rest == blob.subdata(in: 120_000..<200_000))
        }
    }

    static func fetcher(_ url: URL, folder: URL, log: EngineLogLines) throws -> RangeFetcher {
        let source = StreamSource(trackID: "track-1", url: url, headers: ["Authorization": EngineTestRig.token], delivery: .direct, container: "flac")
        return try RangeFetcher(source: source, cacheFolder: folder, options: EngineTestRig.fetcherOptions(retries: true), log: log.sink)
    }

    static func describe(_ requests: [RangeTestServer.LoggedRequest], _ log: EngineLogLines) -> String {
        let seen = requests.map { "\($0.range ?? "none") status \($0.status) sent \($0.bodyBytesSent) done \($0.serverDone) closed \($0.clientClosedEarly)" }
        return "\(seen)\n\(log.text)"
    }

    /// Every body that crosses the cut is cut exactly there by the server. The client may still
    /// lose bytes before it (see `Interruption.cut`: under load a full run gave `bytes=0-`,
    /// `bytes=131072-`, `bytes=150000-`), so its retries start at or before the cut, and only one
    /// that starts at the cut gets past it.
    @Test func aCutEndsEveryBodyThatCrossesItExactlyThereAndOnlyARetryFromItGetsPast() async throws {
        let blob = Self.blob(400_000)
        try await Self.withServer(blob) { server, url in
            server.interrupt(atFileByte: 150_000, .cut)
            let folder = FileManager.default.temporaryDirectory.appending(path: "RangeTestServer-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: folder) }
            let log = EngineLogLines()
            let fetcher = try Self.fetcher(url, folder: folder, log: log)
            await fetcher.setFilling(true)
            try await fetcher.waitUntilComplete()
            let requests = server.requests
            let said = Self.describe(requests, log)
            #expect(try Data(contentsOf: fetcher.cacheFileURL) == blob)
            #expect(requests.first?.range == "bytes=0-", "\(said)")
            #expect(requests.last?.range == "bytes=150000-", "\(said)")
            let beforeCut = requests.filter { $0.bodyStart < 150_000 }
            let cutExactly = beforeCut.filter { $0.bodyStart + $0.bodyBytesSent == 150_000 && $0.serverDone }
            #expect(cutExactly.count == beforeCut.count, "every body before the cut ends exactly at it: \(said)")
            // From what arrived: under load even 0 bytes of request 1 may reach the fetcher (seen
            // in a full parallel run: `bytes=0-` twice, then `bytes=147404-`, then the cut), so a
            // retry may start at 0, but never past the cut and never before an earlier one.
            let starts = requests.map(\.bodyStart)
            let inRange = starts.filter { $0 <= 150_000 }
            #expect(inRange.count == starts.count, "retries never past the cut: \(said)")
            let backwards = zip(starts, starts.dropFirst()).filter { $0.1 < $0.0 }
            #expect(backwards.isEmpty, "retries never go back: \(said)")
            await fetcher.close()
        }
    }

    /// The exact cut: the body hangs at the byte, the client has every byte before it, then the
    /// hang ends with a cut; the one retry starts at the cut.
    @Test func aHangEndedWithACutOnceTheClientHasTheBytesIsRetriedExactlyFromIt() async throws {
        let blob = Self.blob(400_000)
        try await Self.withServer(blob) { server, url in
            server.interrupt(atFileByte: 150_000, .hang)
            let folder = FileManager.default.temporaryDirectory.appending(path: "RangeTestServer-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: folder) }
            let log = EngineLogLines()
            let fetcher = try Self.fetcher(url, folder: folder, log: log)
            await fetcher.setFilling(true)
            let deadline = ContinuousClock.now + .seconds(10)
            var arrived = false
            while !arrived, ContinuousClock.now < deadline {
                arrived = await fetcher.snapshot.cachedRanges.first == 0..<150_000
                if !arrived { try await Task.sleep(for: .milliseconds(10)) }
            }
            #expect(arrived, "\(Self.describe(server.requests, log))")
            #expect(server.hungBodies == 1)
            server.endHangs(cutting: true)
            try await fetcher.waitUntilComplete()
            let said = Self.describe(server.requests, log)
            #expect(try Data(contentsOf: fetcher.cacheFileURL) == blob)
            let ranges = server.requests.map(\.range)
            #expect(ranges == ["bytes=0-", "bytes=150000-"], "\(said)")
            #expect(server.requests.first?.bodyBytesSent == 150_000, "\(said)")
            #expect(server.hungBodies == 0)
            await fetcher.close()
        }
    }

    @Test func aHangSendsNothingMoreUntilTheClientCloses() async throws {
        let blob = Self.blob(200_000)
        try await Self.withServer(blob) { server, url in
            server.interrupt(atFileByte: 70_000, .hang)
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            request.setValue(EngineTestRig.token, forHTTPHeaderField: "Authorization")
            let task = session.dataTask(with: request)
            task.resume()
            #expect(await server.waitUntil { $0.first?.bodyBytesSent == 70_000 })
            try await Task.sleep(for: .milliseconds(200))
            #expect(server.requests.first?.bodyBytesSent == 70_000)
            #expect(server.requests.first?.serverDone == false)
            task.cancel()
            #expect(await server.waitUntil { $0.first?.clientClosedEarly == true })
        }
    }
}
