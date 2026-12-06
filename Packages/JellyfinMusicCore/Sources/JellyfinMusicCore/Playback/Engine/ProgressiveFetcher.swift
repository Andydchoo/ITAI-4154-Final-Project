import Foundation

/// Fetches one converted song (the server's progressive ADTS AAC: status 200, no length, `Range`
/// ignored, a new conversion per request) with **one request from its first byte**, and keeps
/// what arrives in a cache file, so that a scrub into the part that has arrived needs no request.
/// The byte source (`EngineByteSource`) of a converted song (Phase 35, increment 6; the user's
/// decision 3, "Keep what arrives").
///
/// **The request.** One: `GET` to the exact URL of the `StreamSource` with its headers (the
/// token travels only in its `Authorization` header), `Accept-Encoding: identity`, no `Range`. It
/// starts with the first `read`. Redirects are refused, there is no URL cache, no cookies and no
/// stored credentials (`RangeFetcher`'s session setup), and the session's request timeout is the
/// idle timeout. There is no retry: the server can't go on from a byte (it answers from 0 again,
/// and the same URL would replay the same conversion), so nothing that starts at 0:00 can ever be
/// spliced in. A transfer that ends early stays ended, unless the player asks for a continuation
/// (a conversion from a later start, below).
///
/// **Answers and failures** (`PlaybackFailure`), each kept for good as `lastFailure` and thrown to
/// every read that reaches past what has arrived:
/// - `200`: the body is kept. A `Content-Length`, when there is one, is the length at once (one
///   of 0 → `.server`: an answer without a song).
/// - `200` with a `Content-Encoding` other than `identity` → `.server`.
/// - `401` → `.sessionExpired`; `206`, a refused redirect (its `3xx`), any other status → `.server`.
/// - A transport error goes through `PlaybackFailure.classify` (authentication required is
///   `.sessionExpired`); every other one, and the idle timeout → `.network`.
/// - The cache file can't be written or read → `.other`.
///
/// **The end.** The length is unknown until the transfer has ended. `URLSession` reports a body
/// cut inside a chunk as an error, but one that ends with the connection, and a chunked one closed
/// between two chunks, complete without one (measured). So the fetcher counts the ADTS frames as
/// they arrive (`EngineFrameRun`): a transfer that ends without an error **on a frame's edge** is
/// the song's end (the user's answer of 2026-11-24: also when that is earlier than the library's
/// length), and one that ends **inside a frame or a frame's header** was cut → `.network`. A body
/// without a byte → `.server`. ID3v2 tags before the first frame are skipped by their sizes (as
/// the reader skips them). A body whose frames can't be counted (it doesn't start with an ADTS
/// frame after them, more than `tagLimit` tags, a tag with an invalid size) has no checked end:
/// one without a length that ends without an error fails → `.network` (a cut is never an end);
/// its reader says what it is from the bytes that arrived. Only the frames' number is kept, not
/// where each starts.
///
/// **Reads.** Bytes that have arrived are always served, also after a failure (what arrived
/// plays). While the length is unknown a read waits for all of its bytes; once it is known the
/// read is clamped to it (empty at or past the end). The look ahead of a fetch
/// (`read(_:aheadTo:)`, the bytes after what the reader needs) stops at the last whole frame
/// (increment 6b: a reader then holds a part of a frame that a continuation would replace only
/// when its own need reached into it, at the edge of what arrived; such a fetcher refuses a
/// continuation). A read that reaches past what a **failed**
/// transfer brought is handed the bytes up to the last whole frame that arrived, when it starts
/// before that (so every whole frame of a cut transfer can be played; never a part of a frame: a
/// reader handed the same cut frame twice would call the song truncated), and throws the failure
/// when it starts at or past it. `setFilling` does nothing: the one answer
/// can't be held back and asked again, so a song opened ahead is fetched whole from its open on
/// (only the next converted song is given to the output ahead, and the output opens it only once
/// the current one is safe).
///
/// **After a suspension.** `noteAppActive()` looks at a transfer that has been silent for longer
/// than the idle timeout (iOS may have suspended the app with the connection dead, and the
/// session's own timer with it). Silence then proves nothing yet: the app didn't run, and bytes
/// may wait in the socket or in the session's queue (the user's server kept a conversion for a
/// client that read nothing for a minute). So the transfer gets `Self.appActiveGrace` to bring a
/// byte, and is ended as `.network` only if none comes: the failure is then there when playback
/// reaches the end of what arrived.
///
/// **A continuation** (Phase 35, increment 6b; the user's answer of 2026-11-25, "Join inside the
/// fetcher"): after the transfer failed as `.network` (a suspension in a long pause, say),
/// `continueTransfer(with:)` makes one new request, a conversion from a later start (its own
/// `playSessionId`), and joins it to what arrived, so the rest of the engine sees one song. Only
/// when no transfer runs, no read has been thrown the failure yet (the output then plays out and
/// the song is opened again: 6a's way), the frames are counted, no byte past the last whole frame
/// has been read, and the start lies 1 to `continuationOverlapLimit` frames before the last whole
/// frame's end. The cache is cut back to that end (the frames' count goes on from there; the
/// bytes past it are written over); the continuation's frames that repeat what arrived are
/// dropped, the rest appended. **The rule:** a conversion's frame `i` holds the song's samples from
/// its start + (i − 1) × 1,024 on (the encoder's priming of 1,024 samples is the same in every
/// conversion), so with `k` frames between the two starts, the continuation's frame `j` repeats
/// frame `j + k` of the first: of the `W` whole frames, the continuation's first `W − k` are
/// dropped (2 to 16: `continuationStart`). Measured with `ffmpeg` 9.0.2's AAC encoder
/// (256 kbit/s, pink noise and a tone, 44.1 and 48 kHz, joins after 431, 600 and 1,000 frames):
/// a start on a frame's edge lands exactly (0 samples off, the length the same as one
/// conversion's); the decoded values differ from one conversion's by at most 965 to 1,478 of
/// 32,768 in the 2,048 samples before and the 4,096 after the join (the two encodings' overlap),
/// and by 78 to 158 after that; a start cut to a whole millisecond lands 16 to 32 samples early
/// (errors to 4,550). **The server keeps whole milliseconds** of `startTimeTicks` (measured
/// 2026-11-25, `serverStart`), so the continuation is asked from a whole millisecond (plus 0.05 ms)
/// at the overlap of 2 to 16 frames whose edge lies closest to one: exactly at 48 kHz, within a
/// sample or two at 44.1 kHz; `k` is counted between the two kept starts. While the
/// continuation hasn't joined, reads at the edge wait instead of throwing, and the failure is
/// kept: it is cleared only when the continuation's first frame after the dropped ones is there.
/// Its frames have to be the first's profile, sample rate and channels (`Fields.stream`), else
/// `.server`; a continuation that fails or ends before its join replaces the failure with its own
/// (`.network` for a cut or an answer that repeats the stream's start, `.server` for another
/// format or a bad answer, `.sessionExpired`).
/// The dropped frames are compared byte for byte with the stream's first frames: equal to them
/// and not to the frames before the edge, the answer starts where the stream does (a replayed
/// job, or a start ignored when the stream began at 0:00) and is refused as `.network` (the user's
/// answer of 2026-11-25, "Cheap check is enough"). A start ignored for a stream that began
/// later, or a later start than asked, isn't caught; the asked start has to lie inside what
/// arrived, and the coordinator never asks for one in a song's last 10 s, where the server was
/// measured ignoring it.
///
/// **Storage:** one file named `<UUID>.rangecache` in the folder given (`SparseCacheFile`, the
/// range fetcher's: no name from the server, emptied with that folder at launch); deleted by
/// `close()` and when the fetcher is released. No cap (the user's answer: keep all of it).
/// **Logging:** numbers and words only, never a URL or header.
public actor ProgressiveFetcher: EngineByteSource {
    /// How far the song has arrived, for the player's "can this seek be made in place".
    public struct Progress: Equatable, Sendable {
        /// Seconds of audio in the whole frames that have arrived (0 for a body that isn't ADTS).
        public let seconds: Double
        /// The transfer ended whole.
        public let isComplete: Bool
        /// The transfer ended with a failure: no more will arrive (unless a continuation joins).
        public let hasFailed: Bool
        /// The stream second a continuation would be asked from (`continuationStart`: 2 to 16
        /// frames before the end of the whole frames that arrived, where the start the server keeps
        /// lands on a frame's edge or closest), when one can be made now; else nil.
        public let continuesFrom: Double?
    }

    /// What a continuation is before its join: its frames that repeat what arrived are dropped.
    private struct Join {
        /// The first stream's `Fields.stream`: the continuation's frames have to have it.
        let stream: UInt32
        /// Frames still to drop.
        var drop: Int
        /// The continuation's bytes not yet dropped or appended (a few frames at most).
        var buffer = Data()
        var tags = 0
        /// The dropped frames' bytes, compared with the stream's start at the join.
        var dropped = Data()
    }

    private struct Waiter {
        let id: UInt64
        let continuation: CheckedContinuation<Void, any Error>
    }

    /// The cache file (`<UUID>.rangecache` in the given folder). It is deleted by `close()`.
    public nonisolated let cacheFileURL: URL

    private let url: URL
    private let headers: [String: String]
    private let idleTimeout: Duration
    private let log: (@Sendable (String) -> Void)?
    private let session: URLSession
    private let delegate: RangeFetchDelegate
    private let cache: SparseCacheFile

    private var task: URLSessionDataTask?
    /// Where the stream's time 0 is in the song (its conversion's start).
    private let startSeconds: Double
    /// The requests made: 1 the first, more for continuations. Each request's events carry it.
    private var requests = 0
    /// The continuation under way before its join.
    private var join: Join?
    /// A read has been thrown the failure (the output plays out then): no continuation.
    private var failureMet = false
    /// The end of the bytes handed to reads: a continuation never replaces bytes a reader has.
    private var servedEnd: Int64 = 0
    /// The grace checks `noteAppActive()` started, and the one that ended the transfer.
    private var graces = 0
    private var lostToGrace = 0
    /// The first answer had a `Content-Length` (not the server's converted song): no continuation.
    private var hadLength = false
    private var answered = false
    private var startedAt = ContinuousClock.now
    private var arrived: Int64 = 0
    /// The `Content-Length`, when the answer had one.
    private var announcedLength: Int64?
    private var isComplete = false
    private var failure: PlaybackFailure?
    private var closed = false
    private var waiters: [Waiter] = []
    private var nextWaiterID: UInt64 = 0
    private var lastDataAt: ContinuousClock.Instant?
    /// The request's start or its last data: what the idle time counts from.
    private var lastProgress = ContinuousClock.now
    /// Body bytes the request handed over, those past a `Content-Length` included.
    private var bytesFromNetwork: Int64 = 0
    private let appActiveGrace: Duration
    /// The wait for a byte after `noteAppActive()` found the transfer silent.
    private var graceTask: Task<Void, Never>?

    /// How long a transfer found silent when the app runs again has to bring a byte: bytes that
    /// waited in the socket or the session's queue come within milliseconds of the app running,
    /// and a live connection's next packet within a round trip or a retransmission (under a
    /// second); the song plays from what arrived meanwhile, so the wait only delays the failure.
    public static let defaultAppActiveGrace: Duration = .seconds(1)

    /// The frames counted as the bytes arrive (their number only); nil before the first frame's
    /// header is there, and for a body that doesn't start with an ADTS frame (`checksFrames`
    /// false then).
    private var frames: EngineFrameRun?
    private var checksFrames = true
    /// The frames can't be counted (`stopChecking`): a clean end
    /// without a length can't be told from a cut, so it fails (`finish`).
    private var endUnchecked = false
    private var samplesPerFrame = 0
    private var frameRate = 0
    /// Where the first frame's header is looked for: 0, or after the ID3v2 tags found so far.
    private var audioSearch: Int64 = 0
    private var tagsSkipped = 0
    /// The bytes from the run's next header to where the body has got to, when a header is split
    /// across two deliveries (fewer than a header's).
    private var pending = Data()

    /// Only `source.url` and `source.headers` are used; of `options` the idle timeout. Creates
    /// `cacheFolder` if it is missing and the cache file in it; throws when that fails.
    public init(
        source: StreamSource, cacheFolder: URL, options: RangeFetcher.Options = RangeFetcher.Options(),
        appActiveGrace: Duration = ProgressiveFetcher.defaultAppActiveGrace, log: (@Sendable (String) -> Void)? = nil
    ) throws {
        url = source.url
        headers = source.headers
        startSeconds = source.delivery.startOffset
        idleTimeout = options.idleTimeout
        self.appActiveGrace = appActiveGrace
        self.log = log
        let cache = try SparseCacheFile(in: cacheFolder)
        cacheFileURL = cache.url
        self.cache = cache
        let delegate = RangeFetchDelegate()
        self.delegate = delegate
        let queue = OperationQueue()
        // One at a time, so the request's events reach its stream in order.
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: RangeFetcher.makeConfiguration(options), delegate: delegate, delegateQueue: queue)
    }

    /// Released without `close()`: the file goes, then the request (its consumer holds the
    /// fetcher weakly, so it ends with it).
    deinit {
        try? FileManager.default.removeItem(at: cacheFileURL)
        graceTask?.cancel()
        delegate.unregisterAll()
        session.invalidateAndCancel()
    }

    // MARK: - EngineByteSource

    public func read(_ range: Range<Int64>, reachAhead: Int64? = nil) async throws -> Data {
        while true {
            // Re-checked after every wait: closed, ended, failed, or more arrived.
            guard !closed else { throw CancellationError() }
            try Task.checkCancellation()
            let wanted = clamped(range)
            if wanted.upperBound <= arrived { return try served(wanted) }
            if let failure {
                // What a cut transfer brought, up to its last whole frame (see the type's notes).
                if let whole = wholeFramesEnd, wanted.lowerBound < whole { return try served(wanted.lowerBound..<min(wanted.upperBound, whole)) }
                // A continuation under way: the read waits for its bytes (the failure comes if it fails).
                if join == nil {
                    failureMet = true
                    throw failure
                }
            } else {
                start()
            }
            try await wait()
        }
    }

    public var snapshot: EngineByteSnapshot {
        EngineByteSnapshot(
            totalLength: knownLength, cachedRanges: arrived > 0 ? [0..<arrived] : [], bytesReceived: arrived,
            bytesFromNetwork: bytesFromNetwork, requestCount: requests, isFetching: task != nil, isComplete: isComplete,
            lastFailure: failure, retryCount: 0, pendingRetryDelay: nil, lastDataAt: lastDataAt
        )
    }

    /// Nothing: the one answer can't be held back (see the type's notes).
    public func setFilling(_ enabled: Bool) {}

    /// One answer whose end the fetcher checks and whose failure is final.
    public nonisolated var isProgressive: Bool { true }

    /// Cancels the request, ends every waiting read with `CancellationError`, invalidates the
    /// session and deletes the cache file. The fetcher can't be used afterwards.
    public func close() {
        guard !closed else { return }
        closed = true
        graceTask?.cancel()
        graceTask = nil
        join = nil
        stopTask(cancelling: true)
        resumeWaiters(throwing: CancellationError())
        delegate.unregisterAll()
        session.invalidateAndCancel()
        cache.remove()
        note("closed after \(requests) requests, \(arrived) bytes")
    }

    // MARK: - For the player

    public var progress: Progress {
        let plan = continuationRefusal == nil ? Self.continuationStart(after: startSeconds, wholeFrames: wholeFrames,
                                                                     samplesPerFrame: samplesPerFrame, rate: frameRate) : nil
        return Progress(seconds: secondsArrived, isComplete: isComplete, hasFailed: failure != nil, continuesFrom: plan.map { $0.start - startSeconds })
    }

    /// The fewest frames a continuation repeats (`continuationStart`).
    public static let continuationOverlap = 2
    /// The most frames a continuation may repeat (about 0.37 s at 44.1 kHz).
    static let continuationOverlapLimit = 16

    /// The start the server keeps of one asked (`startTimeTicks`): whole milliseconds, the rest cut
    /// (measured on the user's server, 2026-11-25: a start asked at 10.0426667 s landed at 10.042 s,
    /// one at 10.0430667 s at 10.043 s, to the sample at 48 kHz).
    static func serverStart(_ seconds: Double) -> Double {
        Double(Int64(seconds * 10_000_000) / 10_000) / 1_000
    }

    /// Where to ask a continuation from, of a stream asked from `first` with `wholeFrames` whole
    /// frames arrived: of the overlaps from `continuationOverlap` to `continuationOverlapLimit`
    /// frames, the one whose frame edge (counted from the start the server kept of `first`) lies
    /// closest to a whole millisecond (exactly at every third frame at 48 kHz; within a sample or
    /// two at 44.1 kHz), the fewer frames first. The start is that millisecond plus 0.05 ms, so that
    /// the ticks' own truncation can't take it to the millisecond before. `error`: in samples, how
    /// far the kept start lies after the frame edge (negative: before it). Nil with too few frames.
    static func continuationStart(after first: Double, wholeFrames: Int, samplesPerFrame: Int, rate: Int)
        -> (start: Double, overlap: Int, error: Double)? {
        guard rate > 0, samplesPerFrame > 0 else { return nil }
        let kept = serverStart(first)
        var best: (start: Double, overlap: Int, error: Double)?
        for overlap in continuationOverlap...continuationOverlapLimit where wholeFrames - overlap >= 1 {
            let edge = kept + Double((wholeFrames - overlap) * samplesPerFrame) / Double(rate)
            let millisecond = (edge * 1_000).rounded() / 1_000
            let error = (millisecond - edge) * Double(rate)
            if best.map({ abs(error) < abs($0.error) - 1e-6 }) ?? true { best = (millisecond + 0.000_05, overlap, error) }
        }
        return best
    }

    /// Why no continuation can be made now (the log's words), nil when one can.
    private var continuationRefusal: String? {
        if closed { return "closed" }
        if task != nil { return "a transfer runs" }
        if isComplete { return "the song has arrived whole" }
        guard failure == .network else { return failure == nil ? "no failure" : "the failure isn't the network's" }
        if hadLength { return "the answer had a length" }
        if failureMet { return "playback has met the failure" }
        guard checksFrames, !endUnchecked, frames != nil, frameRate > 0, samplesPerFrame > 0, let end = wholeFramesEnd else {
            return "the frames aren't counted"
        }
        if servedEnd > end { return "bytes past the last whole frame were read" }
        if wholeFrames <= Self.continuationOverlap { return "too little arrived" }
        return nil
    }

    /// Makes a continuation (see the type's notes) from `source`: a conversion of the same song
    /// from a later start (`.transcode(startSeconds:)`, its URL and headers used as the first's).
    /// False, with the reason logged, when none can be made now or the start doesn't lie 1 to
    /// `continuationOverlapLimit` frames before the end of the whole frames that arrived.
    @discardableResult
    public func continueTransfer(with source: StreamSource) -> Bool {
        if let refusal = continuationRefusal {
            note("continuation refused: \(refusal)")
            return false
        }
        guard case .transcode(let start) = source.delivery, let run = frames, let end = wholeFramesEnd else {
            note("continuation refused: not a conversion")
            return false
        }
        let whole = wholeFrames
        // Frames between the two starts the server keeps.
        let between = Int(((Self.serverStart(start) - Self.serverStart(startSeconds)) * Double(frameRate) / Double(samplesPerFrame)).rounded())
        let drop = whole - between
        guard between >= 1, drop >= 1, drop <= Self.continuationOverlapLimit else {
            note("continuation refused: its start is \(drop) frames before the end of what arrived")
            return false
        }
        // Cut back to the last whole frame: the count goes on from there, its frames counted.
        arrived = end
        frames = EngineFrameRun(format: .adts, stream: run.stream, firstIndex: whole, offset: end, fileLength: nil, tagEnds: nil,
                                limit: nil, countsOnly: true)
        pending = Data()
        announcedLength = nil
        join = Join(stream: run.stream, drop: drop)
        startRequest(url: source.url, headers: source.headers)
        note("#\(requests) continues after frame \(whole) at \(end), dropping \(drop) frames")
        return true
    }

    /// The app runs again, perhaps after iOS had suspended it (a scene came forward, Play or a
    /// move to another song was asked). A transfer that has been silent for longer than the idle
    /// timeout gets `appActiveGrace` to bring a byte and is ended as `.network` if none comes
    /// (see the type's notes). It ends nothing the session's own timer wouldn't end; it only
    /// doesn't wait for that timer, which stood still with the app. Logged with the silence's
    /// length when a transfer runs (a number), so an export shows how the transfer stood at Play.
    public func noteAppActive() {
        noteAppActive(at: .now)
    }

    /// The same at `now` (the tests': the idle time needn't pass for real).
    func noteAppActive(at now: ContinuousClock.Instant) {
        guard !closed, task != nil else { return }
        let silent = now - lastProgress
        note("#\(requests) app active after \(Self.milliseconds(silent)) ms without a byte")
        guard silent > idleTimeout, graceTask == nil else { return }
        let seen = bytesFromNetwork
        let grace = appActiveGrace
        graces += 1
        let number = graces
        let request = requests
        // Weak, like the request's consumer: a released fetcher doesn't wait for it.
        graceTask = Task.detached { [weak self] in
            do { try await Task.sleep(for: grace) } catch { return }
            await self?.graceEnded(bytesSeen: seen, number: number, request: request)
        }
    }

    /// After `noteAppActive()`: waits for the grace it gave the transfer, if it gave one; true when
    /// that grace ended the transfer (the player then says so, for a continuation).
    func appActiveGraceEnded() async -> Bool {
        guard let grace = graceTask else { return false }
        let number = graces
        await grace.value
        return lostToGrace == number
    }

    /// Re-checked on the actor: a byte may have come, the transfer ended, or the fetcher closed.
    private func graceEnded(bytesSeen: Int64, number: Int, request: Int) {
        graceTask = nil
        // Only for the transfer it was given to (a continuation has a grace of its own).
        guard !closed, task != nil, request == requests else { return }
        guard bytesFromNetwork == bytesSeen else {
            note("#\(requests) alive: \(bytesFromNetwork - bytesSeen) bytes since the app is active")
            return
        }
        fail(.network, "silent past the idle timeout")
        lostToGrace = number
    }

    // MARK: - Reads

    /// The length once it is known: the transfer's end, or the answer's `Content-Length`.
    private var knownLength: Int64? { isComplete ? arrived : announcedLength }

    private func clamped(_ range: Range<Int64>) -> Range<Int64> {
        var lower = max(range.lowerBound, 0)
        var upper = max(range.upperBound, lower)
        if let total = knownLength {
            upper = min(upper, total)
            lower = min(lower, upper)
        }
        return lower..<upper
    }

    /// `need` as a read gives it, and the look ahead after it up to `end` only as far as the
    /// whole frames that arrived reach (see the type's notes).
    public func read(_ need: Range<Int64>, aheadTo end: Int64) async throws -> Data {
        let bytes = try await read(need, reachAhead: nil)
        // Re-checked after the wait: more may have arrived, or the fetcher closed.
        let from = need.lowerBound + Int64(bytes.count)
        guard !closed, bytes.count == Int(need.upperBound - need.lowerBound), from < end else { return bytes }
        let limit = min(end, arrived, wholeFramesEnd ?? arrived)
        guard from < limit else { return bytes }
        return try bytes + served(from..<limit)
    }

    /// The bytes of `range` for a read, which a continuation then never replaces (`servedEnd`).
    private func served(_ range: Range<Int64>) throws -> Data {
        let bytes = try cachedBytes(range)
        servedEnd = max(servedEnd, range.upperBound)
        return bytes
    }

    private func cachedBytes(_ range: Range<Int64>) throws -> Data {
        guard !range.isEmpty else { return Data() }
        do {
            return try cache.read(range)
        } catch {
            note("cache read failed at \(range.lowerBound)")
            throw PlaybackFailure.other
        }
    }

    /// Waits until something changed (bytes arrived, the transfer ended or failed, the fetcher
    /// closed): the read looks again.
    private func wait() async throws {
        nextWaiterID += 1
        let id = nextWaiterID
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if closed || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append(Waiter(id: id, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func resumeWaiters(throwing error: (any Error)? = nil) {
        let waking = waiters
        waiters.removeAll()
        for waiter in waking {
            if let error { waiter.continuation.resume(throwing: error) } else { waiter.continuation.resume() }
        }
    }

    // MARK: - The request

    private func start() {
        guard requests == 0, !closed else { return }
        startRequest(url: url, headers: headers)
        note("#1 start 0 to end")
    }

    /// One `GET` of `url` (the first request, or a continuation's), its events numbered.
    private func startRequest(url: URL, headers: [String: String]) {
        requests += 1
        let number = requests
        answered = false
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: idleTimeout.timeInterval)
        request.httpMethod = "GET"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        // The bytes kept are the song's own: not compressed on the way.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = session.dataTask(with: request)
        let events = AsyncStream<RangeFetchEvent>.makeStream()
        let stream = events.stream
        // Registered before `resume()`, so no event of the task can come before it.
        delegate.register(task.taskIdentifier, events.continuation)
        self.task = task
        startedAt = .now
        lastProgress = startedAt
        // The consumer holds the fetcher weakly and takes it again for each event, so a fetcher
        // released without `close()` ends here.
        Task.detached { [weak self] in
            for await event in stream {
                guard let self, await self.handle(event, request: number) else { return }
            }
        }
        task.resume()
    }

    private func stopTask(cancelling: Bool) {
        // A grace belongs to the transfer that stops.
        graceTask?.cancel()
        graceTask = nil
        guard let task else { return }
        self.task = nil
        delegate.unregister(task.taskIdentifier)
        if cancelling { task.cancel() }
    }

    private func fail(_ failure: PlaybackFailure, _ reason: String) {
        note("#\(requests) failed at \(arrived): \(reason), \(lived)")
        stopTask(cancelling: true)
        // A continuation that fails before its join replaces the first transfer's `.network` with
        // its own: `.network`, `.sessionExpired`, or `.server` (another format, a bad answer).
        self.failure = failure
        join = nil
        // Every waiting read looks again: one inside what arrived is served, the others get the failure.
        resumeWaiters()
    }

    /// One event of request `request`, on the actor; false ends its consumer (the request is over,
    /// or a later one runs).
    private func handle(_ event: RangeFetchEvent, request: Int) -> Bool {
        guard !closed, task != nil, request == requests else { return false }
        switch event {
        case .response(let response): answer(response)
        case .data(let data): receive(data)
        case .finished(let error): finish(error)
        }
        return true
    }

    private func answer(_ response: RangeFetchResponse) {
        guard !answered else { return }
        answered = true
        let status = response.status
        guard status == 200 else {
            return fail(status == 401 ? .sessionExpired : .server, "status \(status)")
        }
        if let encoding = response.contentEncoding, encoding.trimmingCharacters(in: .whitespaces).lowercased() != "identity" {
            return fail(.server, "status 200 with an encoded body")
        }
        if let text = response.contentLength {
            guard let length = RangeFetcher.parseDigits(text) else { return fail(.server, "status 200 with an unusable length") }
            // An answer that says it has nothing: not a song (and a read would be clamped to
            // nothing before the transfer's end could say so).
            guard length > 0 else { return fail(.server, "status 200 with a length of 0") }
            // A continuation's length isn't the song's (its first frames are dropped): its end
            // is told by its frames.
            if requests == 1 {
                announcedLength = length
                hadLength = true
            }
        }
        // How the body's end will show: by its length, by its last chunk, or only by the close.
        let framing = if announcedLength != nil {
            "length"
        } else if response.transferEncoding?.trimmingCharacters(in: .whitespaces).lowercased() == "identity" {
            "chunked"
        } else if response.transferEncoding == nil {
            "close"
        } else {
            "other"
        }
        note("#\(requests) status 200 after \(Self.milliseconds(since: startedAt)) ms, length \(announcedLength.map { "\($0)" } ?? "unknown"), \(framing)")
        // A known length may end reads that asked past it.
        resumeWaiters()
    }

    private func receive(_ data: Data) {
        guard answered, !data.isEmpty else { return }
        bytesFromNetwork += Int64(data.count)
        lastProgress = .now
        if join != nil { return joining(data) }
        store(data)
    }

    /// The continuation's bytes before its join: its ID3v2 tags (if any) skipped by their sizes,
    /// the frames that repeat what arrived dropped (each checked to be the first stream's), and
    /// from the first frame after them on, appended as the song's (the failure cleared then).
    private func joining(_ data: Data) {
        guard var state = join else { return }
        state.buffer.append(data)
        join = state
        while var state = join {
            let buffer = state.buffer
            guard buffer.count >= 3 else { return }
            if buffer.prefix(3) == Data("ID3".utf8) {
                guard buffer.count >= 10 else { return }
                guard state.tags < Self.tagLimit, let length = EngineID3.tagLength(buffer) else {
                    return fail(.server, "continuation's tags can't be skipped")
                }
                guard Int64(buffer.count) >= length else { return }
                state.buffer = Data(buffer.dropFirst(Int(length)))
                state.tags += 1
                join = state
                continue
            }
            guard buffer.count >= EngineFrameHeader.headerLength(.adts) else { return }
            guard let fields = buffer.withUnsafeBytes({ EngineFrameHeader.parse(.adts, $0, at: 0) }) else {
                return fail(.server, "continuation is not ADTS")
            }
            guard fields.stream == state.stream else { return fail(.server, "continuation in another format") }
            if state.drop > 0 {
                guard buffer.count >= fields.length else { return }
                state.buffer = Data(buffer.dropFirst(fields.length))
                state.drop -= 1
                state.dropped.append(buffer.prefix(fields.length))
                join = state
                continue
            }
            if repeatsTheStart(state.dropped) { return fail(.network, "continuation repeats the stream's start") }
            join = nil
            failure = nil
            failureMet = false
            note("#\(requests) joined at \(arrived) after \(state.dropped.count) bytes dropped, \(Self.milliseconds(since: startedAt)) ms")
            return store(buffer)
        }
    }

    /// Whether the continuation's dropped frames are the stream's first frames byte for byte where
    /// they aren't the frames before the edge (which they repeat): an answer that starts where the
    /// stream does (a replayed job, a start ignored), the review's check of 2026-11-25. Equal to
    /// both (digital silence encoded the same at the start and at the edge) can't be told and is
    /// taken: the frames it would join are the ones asked for as far as the bytes show.
    private func repeatsTheStart(_ dropped: Data) -> Bool {
        let count = Int64(dropped.count)
        guard count > 0, audioSearch + count <= arrived, count <= arrived,
              let start = try? cache.read(audioSearch..<audioSearch + count), start == dropped else { return false }
        let before = try? cache.read(arrived - count..<arrived)
        return before != dropped
    }

    /// Appends body bytes to what arrived and counts their frames.
    private func store(_ data: Data) {
        var data = data
        if let announcedLength, arrived + Int64(data.count) > announcedLength {
            data = data.prefix(Int(max(0, announcedLength - arrived)))
            guard !data.isEmpty else { return }
        }
        if arrived == 0 { note("#1 first byte after \(Self.milliseconds(since: startedAt)) ms at 0") }
        do {
            try cache.write(data, at: arrived)
        } catch {
            return fail(.other, "cache write failed")
        }
        let offset = arrived
        arrived += Int64(data.count)
        lastDataAt = .now
        count(data, at: offset)
        // A body with a length is whole at its last byte (its request ends by itself).
        if let announcedLength, arrived >= announcedLength { return finish(nil) }
        resumeWaiters()
    }

    private func finish(_ error: RangeFetchError?) {
        if let error {
            // `classify` knows URL errors (authentication required → sessionExpired, the rest
            // network); anything else from the transport is a network failure too.
            let classified = PlaybackFailure.classify(NSError(domain: error.domain, code: error.code))
            return fail(classified == .sessionExpired ? .sessionExpired : .network, "transport error \(error.code)")
        }
        guard answered else { return fail(.network, "ended without an answer") }
        // A continuation that ended before its join brought nothing to play: as cut.
        guard join == nil else { return fail(.network, "continuation ended before its join") }
        guard arrived > 0 else { return fail(.server, "ended without a byte") }
        if let announcedLength, arrived < announcedLength { return fail(.network, "body ended early") }
        // The second signal: a transfer that ended without an error inside a frame was cut.
        if checksFrames, frames != nil {
            frames?.setFileLength(arrived)
            if let run = frames, run.endsInsideAFrame || (run.state == .open && run.next != arrived) {
                return fail(.network, "ended inside a frame after \(run.endIndex) frames")
            }
        } else if checksFrames {
            // The body ended before a first frame's header was whole (inside a tag, or with
            // fewer bytes than a header): not a song's end.
            return fail(.network, "ended inside a frame after 0 frames")
        } else if endUnchecked, announcedLength == nil {
            // Nothing tells this end from a cut: never the song's end.
            return fail(.network, "ended with its end unchecked")
        }
        isComplete = true
        note("#\(requests) done at \(arrived), \(wholeFrames) frames, \(Self.thousandths(secondsArrived)) s, \(lived)")
        stopTask(cancelling: false)
        resumeWaiters()
    }

    // MARK: - Frames

    /// Counts the frames in `data`, which was written at `offset` (`arrived` is past it already).
    /// The run is changed in place: a copy of it each time would copy what it has counted.
    private func count(_ data: Data, at offset: Int64) {
        guard checksFrames else { return }
        guard frames != nil else { return findFirstFrame() }
        guard let next = frames?.next else { return }
        if next < offset {
            // A header split across two deliveries: its first bytes were kept.
            let bytes = pending + data
            frames?.extend(bytes, at: offset - Int64(pending.count))
        } else if next < arrived {
            frames?.extend(data, at: offset)
        }
        // (Else the frame counted last reaches past this delivery.)
        keepPending(from: data, at: offset)
    }

    /// The most ID3v2 tags skipped before the first frame (the reader's number).
    static let tagLimit = 8

    /// Looks for the first frame's header at `audioSearch`, past any ID3v2 tags (skipped by their
    /// sizes; their bytes are read back from the cache file, a few at a time), once its bytes are
    /// there, and counts what has arrived from it.
    private func findFirstFrame() {
        let headerLength = Int64(EngineFrameHeader.headerLength(.adts))
        while frames == nil, checksFrames {
            // An ID3v2 tag's head is 10 bytes, a frame's 7: with fewer than 10 only a frame can be told.
            guard arrived >= audioSearch + headerLength else { return }
            let have = min(arrived, audioSearch + 10)
            guard let head = try? cache.read(audioSearch..<have) else { return stopChecking() }
            if head.count >= 3, head.prefix(3) == Data("ID3".utf8) {
                guard head.count == 10 else { return }
                guard tagsSkipped < Self.tagLimit, let tagLength = EngineID3.tagLength(head) else { return stopChecking() }
                tagsSkipped += 1
                audioSearch += tagLength
                continue
            }
            guard let first = head.withUnsafeBytes({ EngineFrameHeader.parse(.adts, $0, at: 0) }) else { return stopChecking() }
            samplesPerFrame = first.samplesPerFrame
            frameRate = first.sampleRate
            frames = EngineFrameRun(format: .adts, stream: first.stream, firstIndex: 0, offset: audioSearch, fileLength: nil, tagEnds: nil,
                                    limit: nil, countsOnly: true)
            // What has arrived from there on, read back in pieces.
            var position = audioSearch
            while position < arrived, frames?.state == .open, let next = frames?.next, next < arrived {
                position = next
                let end = min(arrived, position + 512 * 1_024)
                guard let bytes = try? cache.read(position..<end) else { return stopChecking() }
                frames?.extend(bytes, at: position)
                if frames?.next == next {
                    // No whole header in what is left: kept for the next delivery.
                    pending = bytes
                    break
                }
                if end == arrived { keepPending(from: bytes, at: position) }
            }
            if frames?.state != .open { checksFrames = frames?.isEnded == true }
        }
    }

    private func stopChecking() {
        checksFrames = false
        endUnchecked = true
        pending = Data()
        note("#1 body's frames can't be counted: a clean end without a length fails")
    }

    /// Keeps what of `bytes` (which start at `offset` and end where the body has got to) lies past
    /// the run's next header: the start of a header split across two deliveries.
    private func keepPending(from bytes: Data, at offset: Int64) {
        guard let run = frames else { return }
        if run.state != .open {
            // Damage (the reader fails the song when it gets there): nothing more is counted.
            checksFrames = run.isEnded
            pending = Data()
        } else if run.next < arrived {
            let from = max(run.next, offset - Int64(pending.count))
            let whole = pending + bytes
            let start = offset - Int64(pending.count)
            pending = Data(whole.suffix(from: whole.startIndex + Int(from - start)))
        } else {
            pending = Data()
        }
    }

    /// The frames whose bytes have all arrived.
    private var wholeFrames: Int {
        guard let run = frames else { return 0 }
        return run.next <= arrived ? run.endIndex : max(0, run.endIndex - 1)
    }

    /// Where the last whole frame that arrived ends; nil when no frames are counted.
    private var wholeFramesEnd: Int64? {
        guard let run = frames, run.endIndex > 0 else { return nil }
        return run.next <= arrived ? run.next : run.lastFrameStart
    }

    private var secondsArrived: Double {
        guard frameRate > 0 else { return 0 }
        return Double(wholeFrames) * Double(samplesPerFrame) / Double(frameRate)
    }

    // MARK: - Log

    private func note(_ text: String) {
        log?("fetch \(text)")
    }

    /// The request's age and what it brought, for the log: numbers only.
    private var lived: String { "\(Self.milliseconds(since: startedAt)) ms, \(arrived) bytes" }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        milliseconds(ContinuousClock.now - start)
    }

    private static func milliseconds(_ elapsed: Duration) -> Int {
        Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    private static func thousandths(_ seconds: Double) -> String { String(format: "%.3f", seconds) }
}
