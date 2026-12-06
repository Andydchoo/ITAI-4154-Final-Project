import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Read-only probe of the server's converted song (`stream.aac`, Phase 35, increment 6), run by
/// `LIVE_FILTER=LiveTranscodeProbeTests scripts/test-live.sh`: how its body is framed, how fast it
/// comes, how many ADTS frames it has against the library's run time, and what a start in the
/// middle, just before the end and at the end returns. GET requests only (the library's listing
/// and the stream); the token only in the `Authorization` header; redirects refused. It prints
/// only `LIVE:` lines of numbers and fixed words, never a title, an id, a host name or a URL, and
/// signs its own session in and out.
///
/// The second suite (`LiveTranscodeHoldProbeTests`; it takes over a minute, so it runs only with
/// `FINMUSIC_TRANSCODE_HOLD=1` set as well: the filter of the first one matches both) reads a
/// longer song's first 64 KiB, reads nothing for 60 s and then reads on.
@Suite("Live transcode probe", .serialized, .enabled(if: LiveEnvironment.isConfigured, "JF_TEST_* not set"))
struct LiveTranscodeProbeTests {
    @Test func aConvertedSongFromItsStartItsMiddleAndItsEnd() async throws {
        try await LiveTranscodeProbe.withSession(deviceID: "finmusic-live-transcode-probe") { probe in
            // The shortest song of at least 20 s.
            let song = try #require(try await probe.songs().filter { $0.seconds >= 20 }.min { $0.seconds < $1.seconds })
            print("LIVE: transcode song of \(LiveTranscodeProbe.text(song.seconds)) s, container \(song.containerWord)")
            let starts: [(String, Double)] = [
                ("from 0", 0), ("from the middle", (song.seconds / 2).rounded(.down)),
                ("0.5 s before the end", song.seconds - 0.5), ("at the end", song.seconds),
            ]
            for (label, start) in starts {
                let result = try await probe.fetch(song, startAt: start, hold: nil)
                LiveTranscodeProbe.report(label, result, expectedSeconds: song.seconds - start)
            }
        }
    }

    /// Increment 6b's review (the user's "Yes" of 2026-11-25): which precision the server keeps of
    /// `startTimeTicks`. Three conversions of one song: from 10 s, from 10 s plus two frames (a
    /// start with a part of a millisecond: 46.440 ms at 44.1 kHz, 42.667 ms at 48 kHz), and from
    /// that plus 0.4 ms. For each later one: its frames, whether its first two frames are the first
    /// conversion's frames 2 and 3 byte for byte, and the whole-sample offset (searched ±50) at
    /// which its decoded audio best matches the first one's 2,048 samples on (0 for the first: the
    /// start kept to the sample; the printed "cut" value: cut to whole milliseconds). Numbers only.
    /// Run 2026-11-25 at 48 kHz: −32 and +16 samples, both the cut's.
    @Test func whereALaterStartWithAPartOfAMillisecondLands() async throws {
        try await LiveTranscodeProbe.withSession(deviceID: "finmusic-live-transcode-probe") { probe in
            let song = try #require(try await probe.songs().filter { $0.seconds >= 30 }.min { $0.seconds < $1.seconds })
            let base = 10.0
            let first = try await probe.fetch(song, startAt: base, hold: nil)
            let head = try #require(first.data.withUnsafeBytes { EngineFrameHeader.parse(.adts, $0, at: 0) })
            let rate = Double(head.sampleRate)
            let firstFrames = LiveTranscodeProbe.frames(first.data)
            let firstValues = try await LiveTranscodeProbe.decoded(first.data)
            print("LIVE: precision song of \(LiveTranscodeProbe.text(song.seconds)) s at \(head.sampleRate) Hz; from \(LiveTranscodeProbe.text(base)) s: \(firstFrames.count) frames, \(firstValues.count / 2) samples")
            for extra in [0.0, 0.0004] {
                let shift = 2_048 / rate + extra
                let start = base + shift
                let later = try await probe.fetch(song, startAt: start, hold: nil)
                let frames = LiveTranscodeProbe.frames(later.data)
                let equal = (0..<2).map { index -> Bool in
                    guard index < frames.count, index + 2 < firstFrames.count else { return false }
                    return later.data[frames[index]] == first.data[firstFrames[index + 2]]
                }
                let values = try await LiveTranscodeProbe.decoded(later.data)
                // The later conversion's sample j against the first's sample j + 2,048 + offset (left channel).
                let window = 4_096..<min(4_096 + 44_100, values.count / 2 - 60, firstValues.count / 2 - 2_048 - 60)
                func error(_ offset: Int) -> Double {
                    var sum = 0.0
                    for j in window { sum += Double(abs(Int64(values[2 * j]) - Int64(firstValues[2 * (j + 2_048 + offset)]))) }
                    return sum / Double(max(1, window.count))
                }
                let errors = (-50...50).map { (offset: $0, error: error($0)) }
                let best = try #require(errors.min { $0.error < $1.error })
                let ticks = Int64(start * 10_000_000)
                // The offset the search finds if the server cuts the start to whole milliseconds
                // (the search is against 2,048 samples after the first start).
                let cut = (Double(ticks / 10_000) / 1_000 - base) * rate - 2_048
                print("LIVE: precision start \(String(format: "%.7f", start)) s (ticks \(ticks)): \(frames.count) frames, first two frames equal to the first conversion's frames 2 and 3: \(equal.map { $0 ? "yes" : "no" }.joined(separator: " ")); best offset \(best.offset) samples (mean error \(Int(best.error)), at 0: \(Int(error(0)))); cut to whole ms would be \(String(format: "%.2f", cut)) samples")
            }
        }
    }
}

@Suite(
    "Live transcode hold probe", .serialized,
    .enabled(if: LiveEnvironment.isConfigured && LiveEnvironment.env["FINMUSIC_TRANSCODE_HOLD"] == "1", "JF_TEST_* or FINMUSIC_TRANSCODE_HOLD=1 not set")
)
struct LiveTranscodeHoldProbeTests {
    @Test func aConvertedSongNotReadForAMinute() async throws {
        try await LiveTranscodeProbe.withSession(deviceID: "finmusic-live-transcode-hold-probe") { probe in
            // A song near ten minutes (5 to 20), so that what the connection holds by itself is a
            // small part of it; else the longest there is.
            let songs = try await probe.songs()
            let long = songs.filter { $0.seconds >= 300 && $0.seconds <= 1_200 }.min { abs($0.seconds - 600) < abs($1.seconds - 600) }
            let song = try #require(long ?? songs.max { $0.seconds < $1.seconds })
            print("LIVE: transcode held: song of \(LiveTranscodeProbe.text(song.seconds)) s, container \(song.containerWord)")
            let result = try await probe.fetch(song, startAt: 0, hold: (afterBytes: 64 * 1024, seconds: 60))
            LiveTranscodeProbe.report("held", result, expectedSeconds: song.seconds)
        }
    }
}

/// The probe's session and its one kind of request.
struct LiveTranscodeProbe: Sendable {
    struct Song: Sendable {
        let track: Track
        let seconds: Double
        /// The library's container word when it is one the app knows, else `other`.
        let containerWord: String
    }

    struct Result: Sendable {
        var status = 0
        var transferEncoding: String?
        var contentLength: String?
        var contentEncoding: String?
        var acceptRanges: String?
        var contentType: String?
        var protocolName: String?
        var answerMilliseconds: Int?
        var firstByteMilliseconds: Int?
        var totalMilliseconds = 0
        var errorCode: Int?
        var data = Data()
        /// Bytes arrived by the end of each second since the request started.
        var bytesBySecond: [Int] = []
        /// The hold: bytes when reading stopped, bytes that still came while it was stopped, the
        /// bytes that came within half a second of reading again, and how long it was stopped.
        var heldAt: Int?
        var arrivedWhileHeld = 0
        var arrivedAtOnceAfter = 0
        var heldMilliseconds: Int?
    }

    /// Fixed words only.
    enum ProbeError: Error { case listing }

    let api: JellyfinAPI
    let alias: ServerAlias
    let token: String
    let userID: String

    /// Signs in, runs `body` and signs out, whatever `body` does.
    static func withSession(deviceID: String, _ body: (LiveTranscodeProbe) async throws -> Void) async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: deviceID)
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let probe = LiveTranscodeProbe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        do {
            try await body(probe)
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    /// Every audio item with a run time, by the library's own listing (`GET /Items`).
    func songs() async throws -> [Song] {
        var request = try api.authorizedRequest(alias, path: "Items", token: token)
        request.url?.append(queryItems: [
            URLQueryItem(name: "IncludeItemTypes", value: "Audio"), URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "EnableUserData", value: "false"), URLQueryItem(name: "EnableImages", value: "false"),
            URLQueryItem(name: "userId", value: userID),
        ])
        let (data, response) = try await api.transport.send(request)
        guard response.statusCode == 200 else { throw ProbeError.listing }
        // Bound first, and a fixed error on a wrong shape: nothing of the listing can reach an
        // issue's text (an expectation's failure prints what it compared).
        let parsed = try? JSONSerialization.jsonObject(with: data)
        guard let object = parsed as? [String: Any] else { throw ProbeError.listing }
        let items = object["Items"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let id = item["Id"] as? String, let ticks = (item["RunTimeTicks"] as? NSNumber)?.int64Value, ticks > 0 else { return nil }
            let container = (item["Container"] as? String)?.lowercased()
            let word = container.map { DirectPlayPolicy.containers.contains($0) || $0 == "ogg" ? $0 : "other" } ?? "none"
            let track = Track(id: id, title: "", artistName: "", albumID: nil, albumTitle: nil, trackNumber: nil, discNumber: nil,
                              duration: nil, container: container)
            return Song(track: track, seconds: Double(ticks) / 10_000_000, containerWord: word)
        }
    }

    /// One conversion as the app asks for it (`JellyfinStreamClient`: `audioCodec=aac`,
    /// `audioBitRate=256000`, a new `playSessionId`, `startTimeTicks` for a start after 0), with
    /// `Accept-Encoding: identity` and no `Range`, read to its end. `hold`: after so many bytes the
    /// task is suspended (`URLSessionTask.suspend()`: the delegate gets no more data and the
    /// connection's buffers fill) for so many seconds, then resumed.
    func fetch(_ song: Song, startAt start: Double, hold: (afterBytes: Int, seconds: Int)?) async throws -> Result {
        let client = JellyfinStreamClient(api: api, alias: alias, token: token, serverIdentifier: "probe")
        let source = try client.source(for: song.track, startAt: start, forceTranscode: true)
        var request = URLRequest(url: source.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "GET"
        for (name, value) in source.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let configuration = URLSessionTransport.makeConfiguration()
        // The request timeout is an idle timer that also runs while a task is suspended.
        configuration.timeoutIntervalForRequest = hold == nil ? 30 : Double(hold?.seconds ?? 0) + 120
        configuration.timeoutIntervalForResource = 900
        if hold != nil { request.timeoutInterval = configuration.timeoutIntervalForRequest }
        let delegate = LiveTranscodeProbeDelegate(hold: hold)
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: queue)
        defer { session.invalidateAndCancel() }
        return await delegate.run(session.dataTask(with: request))
    }

    static func text(_ seconds: Double) -> String { String(format: "%.3f", seconds) }

    /// The byte ranges of the ADTS frames from byte 0 on, as far as they are whole.
    static func frames(_ data: Data) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var at = 0
        data.withUnsafeBytes { raw in
            while let header = EngineFrameHeader.parse(.adts, raw, at: at), at + header.length <= raw.count {
                ranges.append(at..<at + header.length)
                at += header.length
            }
        }
        return ranges
    }

    /// The stream decoded by the ADTS reader (left and right in turn).
    static func decoded(_ data: Data) async throws -> [Int32] {
        var values: [Int32] = []
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "probe.aac")
            try data.write(to: url)
            values = try await AudioStreamTestFiles.decode(url, kind: .adts).values
        }
        return values
    }

    /// The lines for one conversion. `expectedSeconds`: the library's run time left from the start asked.
    static func report(_ label: String, _ result: Result, expectedSeconds: Double) {
        let name = "LIVE: transcode \(label):"
        let framing: String
        if let encoding = result.transferEncoding {
            // `URLSession` takes the chunking off and leaves `Identity` (measured, macOS 27.2).
            framing = encoding.lowercased() == "identity" ? "chunked" : "transfer-encoding other"
        } else if result.contentLength != nil {
            framing = "length"
        } else {
            framing = "close"
        }
        let type = result.contentType.map { ["audio/aac", "audio/aacp", "audio/x-aac", "audio/mpeg", "audio/mp4"].contains($0.lowercased()) ? $0.lowercased() : "other" } ?? "none"
        let ranges = result.acceptRanges.map { ["none", "bytes"].contains($0.lowercased()) ? $0.lowercased() : "other" } ?? "absent"
        let version = result.protocolName.map { $0.count <= 10 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "/" || $0 == ".") } ? $0 : "other" } ?? "unknown"
        func ms(_ value: Int?) -> String { value.map { "\($0) ms" } ?? "never" }
        print("\(name) status \(result.status), framing \(framing), http \(version), type \(type), accept-ranges \(ranges), encoded \(result.contentEncoding == nil ? "no" : "yes"), answer after \(ms(result.answerMilliseconds)), first byte after \(ms(result.firstByteMilliseconds))")
        let completion = result.errorCode.map { "error \($0)" } ?? "no error"
        print("\(name) \(result.data.count) bytes in \(result.totalMilliseconds) ms, completion \(completion), bytes by second \(result.bytesBySecond.prefix(12).map(String.init).joined(separator: " "))")
        if let heldAt = result.heldAt {
            print("\(name) reading stopped at \(heldAt) bytes for \(ms(result.heldMilliseconds)); \(result.arrivedWhileHeld) bytes still came while stopped, \(result.arrivedAtOnceAfter) within 0.5 s of reading again, \(result.data.count - heldAt - result.arrivedWhileHeld - result.arrivedAtOnceAfter) after that")
        }
        // The frames, counted as the engine counts them.
        let data = result.data
        guard let first = data.withUnsafeBytes({ EngineFrameHeader.parse(.adts, $0, at: 0) }) else {
            print("\(name) no ADTS frame at byte 0 (\(data.count) bytes), expected \(text(expectedSeconds)) s")
            return
        }
        var run = EngineFrameRun(format: .adts, stream: first.stream, firstIndex: 0, offset: 0, fileLength: Int64(data.count),
                                 tagEnds: [Int64(data.count)], limit: nil)
        run.extend(data, at: 0)
        let frames = run.endIndex
        let seconds = Double(frames) * Double(first.samplesPerFrame) / Double(first.sampleRate)
        let after = data.count - Int(run.next)
        let state = run.isDamaged ? "damaged" : run.isEnded ? "ended" : "open"
        print("\(name) \(frames) frames at \(first.sampleRate) Hz = \(text(seconds)) s, expected \(text(expectedSeconds)) s, difference \(Int(((seconds - expectedSeconds) * 1_000).rounded())) ms, last frame whole \(after == 0 ? "yes" : "no") (\(after) bytes after it, count \(state)), first frame \(first.length) bytes (silence-sized \(first.length < 100 ? "yes" : "no")), \(first.isMono ? "mono" : "not mono"), \(seconds > 0 ? Int(Double(data.count) * 8 / seconds / 1_000) : 0) kbit/s")
    }
}

/// Collects one request's answer, data and end; refuses redirects.
private final class LiveTranscodeProbeDelegate: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var result = LiveTranscodeProbe.Result()
        var started = ContinuousClock.now
        var continuation: CheckedContinuation<LiveTranscodeProbe.Result, Never>?
        var heldSince: ContinuousClock.Instant?
        var resumedAt: ContinuousClock.Instant?
    }

    private let state = Mutex(State())
    private let hold: (afterBytes: Int, seconds: Int)?

    init(hold: (afterBytes: Int, seconds: Int)?) {
        self.hold = hold
    }

    func run(_ task: URLSessionDataTask) async -> LiveTranscodeProbe.Result {
        await withCheckedContinuation { continuation in
            state.withLock {
                $0.continuation = continuation
                $0.started = .now
            }
            task.resume()
        }
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1_000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        state.withLock {
            $0.result.status = http?.statusCode ?? 0
            $0.result.transferEncoding = http?.value(forHTTPHeaderField: "Transfer-Encoding")
            $0.result.contentLength = http?.value(forHTTPHeaderField: "Content-Length")
            $0.result.contentEncoding = http?.value(forHTTPHeaderField: "Content-Encoding")
            $0.result.acceptRanges = http?.value(forHTTPHeaderField: "Accept-Ranges")
            $0.result.contentType = http?.value(forHTTPHeaderField: "Content-Type")
            $0.result.answerMilliseconds = Self.milliseconds(.now - $0.started)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let suspend = state.withLock { state -> Bool in
            let now = ContinuousClock.now
            if state.result.firstByteMilliseconds == nil { state.result.firstByteMilliseconds = Self.milliseconds(now - state.started) }
            // Bytes by the end of each whole second so far.
            let second = Int((now - state.started).components.seconds)
            while state.result.bytesBySecond.count < second { state.result.bytesBySecond.append(state.result.data.count) }
            state.result.data.append(data)
            if state.heldSince != nil, state.resumedAt == nil {
                state.result.arrivedWhileHeld += data.count
            } else if let resumed = state.resumedAt, now - resumed <= .milliseconds(500) {
                state.result.arrivedAtOnceAfter += data.count
            }
            guard let hold, state.heldSince == nil, state.result.data.count >= hold.afterBytes else { return false }
            state.heldSince = now
            state.result.heldAt = state.result.data.count
            return true
        }
        guard suspend, let hold else { return }
        dataTask.suspend()
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(hold.seconds)) { [self] in
            readAgain()
            dataTask.resume()
        }
    }

    private func readAgain() {
        state.withLock {
            let now = ContinuousClock.now
            $0.resumedAt = now
            $0.result.heldMilliseconds = $0.heldSince.map { Self.milliseconds(now - $0) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let name = metrics.transactionMetrics.last?.networkProtocolName
        state.withLock { $0.result.protocolName = name }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, result) = state.withLock { state -> (CheckedContinuation<LiveTranscodeProbe.Result, Never>?, LiveTranscodeProbe.Result) in
            state.result.totalMilliseconds = Self.milliseconds(.now - state.started)
            state.result.errorCode = error.map { ($0 as NSError).code }
            state.result.bytesBySecond.append(state.result.data.count)
            let continuation = state.continuation
            state.continuation = nil
            return (continuation, state.result)
        }
        continuation?.resume(returning: result)
    }
}
