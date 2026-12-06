import Foundation
import Synchronization

/// Fetches one remote file (an original FLAC, typically 20 to 200 MB) by byte ranges into a
/// sparse cache file: the bytes a read waits for first, then the rest of the file as fast as the
/// connection gives it, so a scrub into a part that has arrived needs no request.
///
/// Part of the playback engine proof (Phase 33); since Phase 34 the own engine's source of a
/// streamed original, and since Phase 35 the first `EngineByteSource`.
///
/// **Requests.** One at a time, `GET` to the exact URL of the `StreamSource` with its headers (the
/// token travels only in its `Authorization` header) and `Range: bytes=<offset>-`. When a cached
/// part follows the hole the request starts in, the range ends where that part starts
/// (`bytes=<offset>-<end>`), so nothing cached is downloaded again. Redirects are refused, there
/// is no URL cache, no cookies and no stored credentials, and the session's request timeout is
/// the idle timeout (how long the server may send nothing). Nothing is fetched before the first
/// `read` or `setFilling(true)`.
///
/// **The current need** is the latest read that still waits. The running request keeps going
/// when the need's first missing byte is at or after where the request writes, at most
/// `Options.reachAhead` bytes ahead of it (2 MiB: a new connection over a tailnet costs about as
/// long as 2 MB take on Wi-Fi, and the bytes in between are wanted by the fill anyway), or the
/// read's own `reachAhead` when it gives one (a header probe's jump over a picture it doesn't
/// need), and inside the range it asked for. Otherwise it is cancelled at once and a new one
/// starts at that byte.
///
/// **Filling.** Once no read waits, the request goes on to the end of its range; then the next
/// request starts at the first missing byte after where the last one ended, or the first one in
/// the file, until everything is cached. With filling held (`setFilling(false)`), a request
/// ends as soon as no read waits for it and none starts on its own.
///
/// **Answers and failures** (`PlaybackFailure`):
/// - `206` with `Content-Range: bytes a-b/total`, `a` the asked offset, and a `Content-Length`
///   (when there is one) of `b - a + 1`: the bytes are kept and `total` is the file's length. A
///   `total` other than the one learned before, or another `Content-Length` → `.server`.
/// - `200` (the server ignored the range): accepted only for a request from offset 0; the length
///   is its `Content-Length`, or where the body ends. From any other offset → `.server`.
/// - A `200` or `206` with a `Content-Encoding` other than `identity` (the offsets would be of
///   the encoded body) → `.server`.
/// - `416` with `Content-Range: bytes */total` for a request at or past `total` (a read past an
///   end that wasn't known yet): the length is learned, no failure.
/// - `401` → `.sessionExpired`.
/// - `403`, `404`, any other `4xx`, `5xx`, a refused redirect (its `3xx` answer), any other
///   status, a `206` with a missing or malformed `Content-Range` or one from another offset → `.server`.
/// - A transport error goes through `PlaybackFailure.classify` (so `-1013`, authentication
///   required, is `.sessionExpired`); every other transport error, the idle timeout, and a body
///   that ends before its range does → `.network`.
/// - The cache file can't be written or read → `.other`.
/// - A read whose task is cancelled, and every read waiting when `close()` is called, throw
///   `CancellationError`, which is not a failure.
///
/// A failure is thrown to every read waiting at that moment and kept as `Snapshot.lastFailure`
/// until bytes arrive again. What arrived stays cached and the fetcher stays usable.
///
/// **Retries.** After a `.network` failure while filling is on, the fetcher tries again by itself
/// after `Options.retryDelays` (1, 2, 4, 8, 16 s), then every `Options.maximumRetryDelay` (30 s),
/// from the first missing byte; no wait is shorter than 100 ms. The waits start over only after
/// real progress: 64 KiB written by one request, or bytes written by a request that has lived 5 s
/// (so a server that drops every connection after a few bytes still backs off). By default it
/// retries for as long as the fetcher lives; `Options.maximumConsecutiveRetries` stops it after
/// that many retries without progress. Waiting reads still get the failure at once (the caller
/// decides whether to read again); the retry is for the fill and for later reads.
/// `waitUntilComplete()` waits through network failures while retries are pending; any other
/// failure, and giving up, throws. A read of uncached bytes or `setFilling(true)` starts a request
/// at once instead of waiting for the retry. `close()`, `setFilling(false)` and the fetcher's
/// release cancel a pending retry.
///
/// Never retried, so there is no loop against a broken server, an expired session or an address
/// that can't work: `.server`, `.sessionExpired`, `.other`, and the URL errors that no retry can
/// fix (see `permanentURLErrors`), which still fail as `.network`. After those, the fill stays
/// paused until a read of uncached bytes (a read of cached bytes doesn't resume it) or
/// `setFilling(true)`.
///
/// **Reads past the end** are clamped to the file's length once it is known: a read that starts
/// at or past the end returns empty `Data`, one that runs over it returns the bytes up to it. A
/// negative start is read from 0.
///
/// **Storage:** one file named `<UUID>.rangecache` in the folder given; deleted by `close()`. A
/// fetcher released without `close()` ends its request and deletes the file too: its request
/// tasks hold it weakly, so nothing keeps it downloading. **Logging:** numbers and words only,
/// never a URL or header.
public actor RangeFetcher {
    public struct Options: Sendable {
        /// How long the server may send nothing before the request fails with `.network`.
        public var idleTimeout: Duration
        /// How far ahead of the running request a read may start and still be served by it.
        /// 2 MiB: a new connection over a tailnet costs about as long as 2 MB take on Wi-Fi, and
        /// the bytes skipped over are wanted by the fill anyway.
        public var reachAhead: Int64
        /// Whether the rest of the file is fetched once no read waits. `setFilling` changes it.
        public var fillsInBackground: Bool
        /// The waits before the first, second, … retry after consecutive `.network` failures.
        public var retryDelays: [Duration]
        /// The wait for every retry after those, and the most any one waits.
        public var maximumRetryDelay: Duration
        /// Retries in a row without progress before the fetcher gives up; nil retries for as long
        /// as it lives (the default).
        public var maximumConsecutiveRetries: Int?

        /// The shortest retry wait: a smaller value (or 0) would hammer the server.
        public static let minimumRetryDelay = Duration.milliseconds(100)

        /// Every retry wait and `maximumRetryDelay` are raised to `minimumRetryDelay` if shorter.
        public init(
            idleTimeout: Duration = .seconds(15), reachAhead: Int64 = 2 * 1024 * 1024, fillsInBackground: Bool = true,
            retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16)],
            maximumRetryDelay: Duration = .seconds(30), maximumConsecutiveRetries: Int? = nil
        ) {
            self.idleTimeout = idleTimeout
            self.reachAhead = reachAhead
            self.fillsInBackground = fillsInBackground
            self.retryDelays = retryDelays.map { max($0, Self.minimumRetryDelay) }
            self.maximumRetryDelay = max(maximumRetryDelay, Self.minimumRetryDelay)
            self.maximumConsecutiveRetries = maximumConsecutiveRetries
        }
    }

    /// What the proof screen draws and the measurements log: the byte sources' shared snapshot
    /// (`EngineByteSnapshot`). For a fetcher, `totalLength` is nil until the first answer says it,
    /// and `lastDataAt` is when bytes were last written to the cache from the network.
    public typealias Snapshot = EngineByteSnapshot

    /// The cache file (`<UUID>.rangecache` in the given folder). It is deleted by `close()`.
    public nonisolated let cacheFileURL: URL

    private struct Transfer {
        let id: UInt64
        let task: URLSessionDataTask
        let start: Int64
        /// The first byte this request isn't to write: where the hole it fills ends, or the end
        /// of the range the server announced; nil for "to the end of the file".
        var limit: Int64?
        /// Where its next byte goes.
        var position: Int64
        var answered = false
        /// Where the body the server announced ends, when it said.
        var answeredEnd: Int64?
        /// Bytes this request wrote to the cache, and when it started: real progress resets the backoff.
        var written: Int64 = 0
        let startedAt: ContinuousClock.Instant
    }

    private struct Waiter {
        enum Kind: Sendable {
            /// A read's bytes, and how far ahead of the running request they may be and still be
            /// served by it (nil: `Options.reachAhead`).
            case range(Range<Int64>, reachAhead: Int64?)
            case everything
        }

        let id: UInt64
        let kind: Kind
        let continuation: CheckedContinuation<Void, any Error>
    }

    /// The source's; `adopt(_:log:)` changes them.
    private var url: URL
    private var headers: [String: String]
    private let options: Options
    private var log: (@Sendable (String) -> Void)?
    private let session: URLSession
    private let delegate: RangeFetchDelegate
    private let cache: SparseCacheFile

    private var cached = ByteRangeSet()
    private var totalLength: Int64?
    private var current: Transfer?
    private var waiters: [Waiter] = []
    private var filling: Bool
    /// Set by a failure: the fill waits for a read of uncached bytes, `setFilling(true)` or (after
    /// a network failure) the retry, so a server that keeps failing isn't asked again and again.
    private var stalled = false
    private var lastFailure: PlaybackFailure?
    private var closed = false
    private var announcedComplete = false
    /// Where the last request stopped; the fill continues from there.
    private var lastEnd: Int64 = 0
    private var nextWaiterID: UInt64 = 0
    private var bytesReceived: Int64 = 0
    private var lastDataAt: ContinuousClock.Instant?
    private var bytesFromNetwork: Int64 = 0
    private var requestCount = 0
    /// `.network` failures since bytes last arrived; picks the next retry's wait.
    private var consecutiveNetworkFailures = 0
    private var retryCount = 0
    private var retryTask: Task<Void, Never>?
    /// Tells a retry that fires from one that was cancelled or replaced meanwhile.
    private var retryGeneration: UInt64 = 0
    private var pendingRetryDelay: Duration?
    /// Every retry wait scheduled, in order (for the tests).
    /// Every retry wait scheduled, in order, the last 32 (for the tests).
    private(set) var retryHistory: [Duration] = []

    /// For the tests: the pending retry's task, so a test can await its end after cancelling it
    /// (a cancelled sleep ends at once; a broken cancel would hang visibly).
    var pendingRetryTaskForTests: Task<Void, Never>? { retryTask }

    /// What counts as real progress for the backoff.
    static let progressBytes: Int64 = 64 * 1024
    static let progressTime = Duration.seconds(5)

    /// URL errors no retry can fix (codes in `NSURLErrorDomain`): a bad or unsupported URL, an
    /// unknown host, App Transport Security, and TLS and certificate errors. They fail as
    /// `.network` but aren't retried.
    static let permanentURLErrors: Set<Int> = [
        -1000, // bad URL
        -1002, // unsupported URL
        -1003, // cannot find host
        -1022, // App Transport Security requires a secure connection
        -1200, // secure connection failed
        -1201, // certificate has a bad date
        -1202, // certificate untrusted
        -1203, // certificate has an unknown root
        -1204, // certificate not yet valid
        -1205, // client certificate rejected
        -1206, // client certificate required
    ]

    /// Only `source.url` and `source.headers` are used. Creates `cacheFolder` if it is missing
    /// and the cache file in it; throws when that fails.
    public init(source: StreamSource, cacheFolder: URL, options: Options = Options(), log: (@Sendable (String) -> Void)? = nil) throws {
        url = source.url
        headers = source.headers
        self.options = options
        self.log = log
        filling = options.fillsInBackground
        let cache = try SparseCacheFile(in: cacheFolder)
        cacheFileURL = cache.url
        self.cache = cache
        let delegate = RangeFetchDelegate()
        self.delegate = delegate
        let queue = OperationQueue()
        // One at a time, so each request's events reach its stream in order.
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: RangeFetcher.makeConfiguration(options), delegate: delegate, delegateQueue: queue)
    }

    /// Released without `close()`: the file goes first, then the request (its consumer holds the
    /// fetcher weakly, so it ends with it).
    deinit {
        try? FileManager.default.removeItem(at: cacheFileURL)
        // The retry holds the fetcher weakly too; cancelled so its sleep ends now.
        retryTask?.cancel()
        delegate.unregisterAll()
        session.invalidateAndCancel()
    }

    /// The app's transport settings (ephemeral, no cache, cookies or stored credentials, no
    /// waiting for connectivity) with the idle timeout as the request timeout and room for a
    /// song that takes minutes.
    static func makeConfiguration(_ options: Options) -> URLSessionConfiguration {
        let configuration = URLSessionTransport.makeConfiguration()
        configuration.timeoutIntervalForRequest = options.idleTimeout.timeInterval
        configuration.timeoutIntervalForResource = 6 * 3_600
        return configuration
    }

    /// Deletes the cache files in `folder`: regular files named exactly `<UUID>.rangecache`, so
    /// nothing else in a wrong folder is touched. The proof screen calls it when it opens and closes.
    public static func emptyCacheFolder(_ folder: URL) throws {
        try SparseCacheFile.removeAll(in: folder)
    }

    // MARK: - Public interface

    /// The bytes of `range` once all of them are cached (clamped to the file's length, see the
    /// type's notes). A fully cached range makes no request; otherwise it becomes the current need.
    /// Throws a `PlaybackFailure` or `CancellationError`.
    ///
    /// For the player: after a `.network` failure, don't read again at once in a loop. A read of
    /// uncached bytes starts a request right away and skips the backoff; the fetcher's own retry is
    /// the backoff (`Snapshot.pendingRetryDelay` says when it comes).
    /// `reachAhead`, when given, replaces `Options.reachAhead` for this read: a header probe
    /// gives a short one, so that a block it doesn't need (a picture) ending more than that past
    /// where the running request has got to is jumped with a new request instead of read through.
    public func read(_ range: Range<Int64>, reachAhead: Int64? = nil) async throws -> Data {
        guard !closed else { throw CancellationError() }
        try Task.checkCancellation()
        let wanted = clamped(range)
        if cached.contains(wanted) { return try cachedBytes(wanted) }
        stalled = false
        try await wait(for: .range(range, reachAhead: reachAhead.map { max(0, $0) }))
        // Re-checked after the wait: the fetcher may have closed, and the length may be known now.
        guard !closed else { throw CancellationError() }
        return try cachedBytes(clamped(range))
    }

    /// Returns once every byte of the file is cached. It waits through network failures while
    /// retries are pending; any other failure, and giving up on retries, throws. Called while
    /// the fill is paused by a failure (no request, no retry pending), it throws that failure at
    /// once instead of waiting. It doesn't start or hold a request itself: with filling held and
    /// no failure, it waits until a fill or `close()`.
    public func waitUntilComplete() async throws {
        guard !closed else { throw CancellationError() }
        try Task.checkCancellation()
        if isComplete { return }
        if stalled, current == nil, retryTask == nil, let lastFailure { throw lastFailure }
        try await wait(for: .everything)
        guard !closed else { throw CancellationError() }
    }

    /// Holds back (`false`) or starts (`true`) fetching the rest of the file once no read waits:
    /// held while a song that doesn't play yet has its header read (the engine's next song),
    /// started for the song that plays (the engine switches it on before the header walk of the
    /// song it loads, so that request keeps reading into the audio).
    /// `true` also resumes a fill that a failure paused, at once (a pending retry isn't waited
    /// for); `false` cancels a pending retry.
    public func setFilling(_ enabled: Bool) {
        guard !closed else { return }
        filling = enabled
        if enabled {
            stalled = false
        } else {
            // A pending retry and a waiting read never meet (a read starts a request, which
            // cancels the retry), so with filling held a retry has nothing left to do.
            cancelRetry()
        }
        schedule()
    }

    /// Goes on with `source` (the same file at a new URL or with new headers: the player's
    /// reload of a song after a failure) and `log`, keeping every cached byte and the length.
    /// A request under way to another URL or with other headers is stopped, the failure state
    /// and its retry are dropped, and the backoff starts over; the next request goes to the new
    /// URL. The cached bytes are trusted until an answer says otherwise: a total length other
    /// than the one learned fails as `.server` ("length changed", the rule for any answer), so
    /// the file is never mixed with another one.
    public func adopt(_ source: StreamSource, log: (@Sendable (String) -> Void)?) {
        guard !closed else { return }
        self.log = log
        let moved = source.url != url || source.headers != headers
        if moved {
            if let transfer = current { note("#\(transfer.id) stopped at \(transfer.position) for a new source, \(Self.lived(transfer))") }
            stopCurrent()
            url = source.url
            headers = source.headers
        }
        cancelRetry()
        stalled = false
        lastFailure = nil
        consecutiveNetworkFailures = 0
        note("adopted \(moved ? "a new source" : "the same source") with \(bytesReceived) bytes cached, length \(totalLength.map { "\($0)" } ?? "unknown")")
        schedule()
    }

    public var snapshot: Snapshot {
        Snapshot(
            totalLength: totalLength, cachedRanges: cached.ranges, bytesReceived: bytesReceived,
            bytesFromNetwork: bytesFromNetwork, requestCount: requestCount, isFetching: current != nil,
            isComplete: isComplete, lastFailure: lastFailure, retryCount: retryCount,
            pendingRetryDelay: pendingRetryDelay, lastDataAt: lastDataAt
        )
    }

    /// Cancels the request, ends every waiting read with `CancellationError`, invalidates the
    /// session and deletes the cache file. The fetcher can't be used afterwards.
    public func close() {
        guard !closed else { return }
        closed = true
        cancelRetry()
        stopCurrent()
        let ending = waiters
        waiters.removeAll()
        for waiter in ending { waiter.continuation.resume(throwing: CancellationError()) }
        delegate.unregisterAll()
        session.invalidateAndCancel()
        cache.remove()
        note("closed after \(requestCount) requests, \(bytesReceived) bytes")
    }

    // MARK: - Waiting

    private var isComplete: Bool {
        guard let total = totalLength else { return false }
        return cached.contains(0..<total)
    }

    private func wait(for kind: Waiter.Kind) async throws {
        nextWaiterID += 1
        let id = nextWaiterID
        try await withTaskCancellationHandler {
            try await self.suspend(id: id, kind: kind)
        } onCancel: {
            // Runs on the cancelling thread; the waiter is removed on the actor. If the task was
            // cancelled before the waiter was added, `suspend` sees it and never adds it.
            Task { await self.cancelWaiter(id) }
        }
    }

    private func suspend(id: UInt64, kind: Waiter.Kind) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            if closed || Task.isCancelled {
                continuation.resume(throwing: CancellationError())
                return
            }
            waiters.append(Waiter(id: id, kind: kind, continuation: continuation))
            schedule()
        }
    }

    private func cancelWaiter(_ id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
        schedule()
    }

    /// Resumes every waiter whose bytes are all cached (or, for `everything`, the whole file).
    private func resolveWaiters() {
        let complete = isComplete
        var kept: [Waiter] = []
        var ready: [Waiter] = []
        for waiter in waiters {
            let done: Bool
            switch waiter.kind {
            case .range(let range, _): done = cached.contains(clamped(range))
            case .everything: done = complete
            }
            if done { ready.append(waiter) } else { kept.append(waiter) }
        }
        waiters = kept
        for waiter in ready { waiter.continuation.resume() }
        if complete, !announcedComplete {
            announcedComplete = true
            note("complete \(totalLength ?? 0) bytes, \(bytesReceived) received in \(requestCount) requests")
        }
    }

    private func clamped(_ range: Range<Int64>) -> Range<Int64> {
        var lower = max(range.lowerBound, 0)
        var upper = max(range.upperBound, lower)
        if let total = totalLength {
            upper = min(upper, total)
            lower = min(lower, upper)
        }
        return lower..<upper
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

    // MARK: - Scheduling

    /// Decides after every change which request should run: the one serving the current need,
    /// else the fill, else none.
    private func schedule() {
        guard !closed else { return }
        resolveWaiters()
        if let (need, reach) = currentNeed() {
            if let transfer = current {
                if serves(transfer, need, reach: reach) { return }
                note("#\(transfer.id) stopped at \(transfer.position) for a read at \(need), \(Self.lived(transfer))")
                stopCurrent()
            }
            start(at: need)
            return
        }
        if let transfer = current {
            if !filling {
                note("#\(transfer.id) stopped at \(transfer.position), filling held, \(Self.lived(transfer))")
                stopCurrent()
            }
            return
        }
        guard filling, !stalled, let hole = nextHole() else { return }
        start(at: hole)
    }

    /// The first missing byte of the latest read that still waits, and that read's reach-ahead.
    private func currentNeed() -> (need: Int64, reach: Int64)? {
        for waiter in waiters.reversed() {
            guard case .range(let range, let reachAhead) = waiter.kind else { continue }
            let wanted = clamped(range)
            if let missing = cached.firstMissing(from: wanted.lowerBound, below: wanted.upperBound) {
                return (missing, reachAhead ?? options.reachAhead)
            }
        }
        return nil
    }

    /// Whether `transfer` reaches `need` soon enough (the rule in the type's notes; `reach` is
    /// the waiting read's reach-ahead).
    private func serves(_ transfer: Transfer, _ need: Int64, reach: Int64) -> Bool {
        guard need >= transfer.position, need - transfer.position <= reach else { return false }
        if let limit = transfer.limit, need >= limit { return false }
        return true
    }

    /// The first missing byte after where the last request stopped, else the first in the file.
    private func nextHole() -> Int64? {
        guard let total = totalLength else { return cached.firstMissing(from: 0, below: .max) }
        return cached.firstMissing(from: lastEnd, below: total) ?? cached.firstMissing(from: 0, below: total)
    }

    private func start(at offset: Int64) {
        let limit = cached.nextStart(after: offset)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: options.idleTimeout.timeInterval)
        request.httpMethod = "GET"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(limit.map { "bytes=\(offset)-\($0 - 1)" } ?? "bytes=\(offset)-", forHTTPHeaderField: "Range")
        // Offsets are of the file itself, so the body must not be compressed on the way.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        // A request now makes a pending retry moot.
        cancelRetry()
        let task = session.dataTask(with: request)
        // Unbounded, without back-pressure: the delegate can't wait, and what piles up is at most
        // what the connection delivers while the actor is busy, a few chunks of a file of at most
        // a few hundred MB. Each chunk goes to the cache file at once.
        let events = AsyncStream<RangeFetchEvent>.makeStream()
        let stream = events.stream
        // Registered before `resume()`, so no event of the task can come before it.
        delegate.register(task.taskIdentifier, events.continuation)
        requestCount += 1
        let id = UInt64(requestCount)
        current = Transfer(id: id, task: task, start: offset, limit: limit, position: offset, startedAt: .now)
        // One consumer per request keeps its events in order. It holds the fetcher weakly and takes
        // it again for each event, so a fetcher released without `close()` ends here.
        Task.detached { [weak self] in
            for await event in stream {
                guard let self, await self.handle(event, transfer: id) else { return }
            }
        }
        task.resume()
        note("#\(id) start \(offset) to \(limit.map { "\($0)" } ?? "end")")
    }

    /// Ends the running request: whatever it still delivers is ignored, and unless it is about
    /// to finish by itself it is cancelled.
    private func stopCurrent(cancelling: Bool = true) {
        guard let transfer = current else { return }
        current = nil
        lastEnd = transfer.position
        delegate.unregister(transfer.task.taskIdentifier)
        if cancelling { transfer.task.cancel() }
    }

    /// `retryable: false` for a network failure no retry can fix.
    private func fail(_ failure: PlaybackFailure, _ reason: String, retryable: Bool = true) {
        if let transfer = current { note("#\(transfer.id) failed at \(transfer.position): \(reason), \(Self.lived(transfer))") }
        stopCurrent()
        stalled = true
        lastFailure = failure
        // Only the fill is retried, and only after a network failure that a retry may fix.
        var retrying = failure == .network && filling && retryable
        if retrying, let limit = options.maximumConsecutiveRetries, consecutiveNetworkFailures >= limit {
            retrying = false
            note("retries given up after \(consecutiveNetworkFailures) in a row")
        }
        var kept: [Waiter] = []
        var failed: [Waiter] = []
        for waiter in waiters {
            // `waitUntilComplete` waits through a retry; reads get the failure at once.
            if retrying, case .everything = waiter.kind { kept.append(waiter) } else { failed.append(waiter) }
        }
        waiters = kept
        for waiter in failed { waiter.continuation.resume(throwing: failure) }
        if retrying { scheduleRetry() }
    }

    // MARK: - Retries

    private func scheduleRetry() {
        let index = consecutiveNetworkFailures
        consecutiveNetworkFailures += 1
        // Clamped here too: `Options`' fields can be set after its init.
        let shortest = Options.minimumRetryDelay
        let maximum = max(options.maximumRetryDelay, shortest)
        let delay = max(min(index < options.retryDelays.count ? options.retryDelays[index] : maximum, maximum), shortest)
        retryTask?.cancel()
        retryGeneration += 1
        let generation = retryGeneration
        pendingRetryDelay = delay
        retryHistory.append(delay)
        if retryHistory.count > 32 { retryHistory.removeFirst(retryHistory.count - 32) }
        // Holds the fetcher weakly, like a request's consumer: a released fetcher doesn't wait for it.
        retryTask = Task.detached { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            await self?.retryFired(generation)
        }
        note("retry \(retryCount + 1) in \(Int(delay.timeInterval * 1_000)) ms after \(consecutiveNetworkFailures) failures")
    }

    /// Re-checked on the actor: the retry may have been cancelled, replaced, or the fetcher closed.
    private func retryFired(_ generation: UInt64) {
        guard !closed, generation == retryGeneration, retryTask != nil else { return }
        retryTask = nil
        pendingRetryDelay = nil
        retryCount += 1
        stalled = false
        note("retry \(retryCount) now")
        schedule()
    }

    private func cancelRetry() {
        guard let retryTask else { return }
        retryTask.cancel()
        self.retryTask = nil
        pendingRetryDelay = nil
    }

    // MARK: - A request's events

    /// One event of request `id`, on the actor. Checked against the running request first: a
    /// request that was stopped or replaced meanwhile is over, and false ends its consumer.
    private func handle(_ event: RangeFetchEvent, transfer id: UInt64) -> Bool {
        guard !closed, current?.id == id else { return false }
        switch event {
        case .response(let response):
            answer(response)
        case .data(let data):
            receive(data)
        case .finished(let error):
            finish(error)
        }
        return true
    }

    private func answer(_ response: RangeFetchResponse) {
        guard var transfer = current, !transfer.answered else { return }
        transfer.answered = true
        let status = response.status
        if status == 200 || status == 206, let encoding = response.contentEncoding,
           encoding.trimmingCharacters(in: .whitespaces).lowercased() != "identity" {
            return fail(.server, "status \(status) with an encoded body")
        }
        switch status {
        case 206:
            guard let header = response.contentRange, let parsed = Self.parseContentRange(header), let range = parsed.range,
                  range.lowerBound == transfer.start
            else { return fail(.server, "status 206 without a usable range") }
            if let text = response.contentLength {
                guard Self.parseDigits(text) == range.upperBound - range.lowerBound else {
                    return fail(.server, "status 206 with a length that isn't its range's")
                }
            }
            guard totalLength == nil || totalLength == parsed.total else { return fail(.server, "length changed to \(parsed.total)") }
            totalLength = parsed.total
            transfer.limit = min(transfer.limit ?? range.upperBound, range.upperBound)
            transfer.answeredEnd = range.upperBound
        case 200:
            guard transfer.start == 0 else { return fail(.server, "status 200 for a range from \(transfer.start)") }
            if let text = response.contentLength {
                guard let length = Self.parseDigits(text) else { return fail(.server, "status 200 with an unusable length") }
                guard totalLength == nil || totalLength == length else { return fail(.server, "length changed to \(length)") }
                totalLength = length
            }
            transfer.answeredEnd = totalLength
        case 416:
            guard let header = response.contentRange, let parsed = Self.parseContentRange(header), parsed.range == nil,
                  transfer.start >= parsed.total, totalLength == nil || totalLength == parsed.total
            else { return fail(.server, "status 416") }
            totalLength = parsed.total
            note("#\(transfer.id) asked past the end, length \(parsed.total)")
            stopCurrent()
            schedule()
            return
        case 401:
            return fail(.sessionExpired, "status 401")
        default:
            return fail(.server, "status \(status)")
        }
        current = transfer
        note("#\(transfer.id) status \(status) after \(Self.milliseconds(since: transfer.startedAt)) ms, length \(totalLength.map { "\($0)" } ?? "unknown")")
        // A length learned now may end reads that asked past it.
        schedule()
    }

    private func receive(_ data: Data) {
        guard var transfer = current, transfer.answered else { return }
        bytesFromNetwork += Int64(data.count)
        var bound = transfer.limit
        if let total = totalLength { bound = min(bound ?? total, total) }
        var end = transfer.position + Int64(data.count)
        if let bound { end = min(end, bound) }
        let count = Int(end - transfer.position)
        if count > 0 {
            if transfer.written == 0 {
                note("#\(transfer.id) first byte after \(Self.milliseconds(since: transfer.startedAt)) ms at \(transfer.position)")
            }
            do {
                try cache.write(count == data.count ? data : data.prefix(count), at: transfer.position)
            } catch {
                return fail(.other, "cache write failed")
            }
            cached.insert(transfer.position..<end)
            bytesReceived += Int64(count)
            lastDataAt = .now
            lastFailure = nil
            transfer.written += Int64(count)
            if transfer.written >= Self.progressBytes || ContinuousClock.now - transfer.startedAt >= Self.progressTime {
                consecutiveNetworkFailures = 0
            }
            transfer.position = end
            current = transfer
        }
        if let bound, transfer.position >= bound {
            note("#\(transfer.id) done at \(transfer.position), \(Self.lived(transfer))")
            // At the end of the body the server announced, the request finishes by itself (the
            // server sees a normal end); only a body that goes on past what is wanted is cancelled.
            stopCurrent(cancelling: transfer.position != transfer.answeredEnd)
        }
        schedule()
    }

    private func finish(_ error: RangeFetchError?) {
        guard let transfer = current else { return }
        if let error {
            // `classify` knows URL errors (authentication required → sessionExpired, the rest
            // network); anything else from the transport is a network failure too.
            let classified = PlaybackFailure.classify(NSError(domain: error.domain, code: error.code))
            let permanent = error.domain == NSURLErrorDomain && Self.permanentURLErrors.contains(error.code)
            return fail(
                classified == .sessionExpired ? .sessionExpired : .network, "transport error \(error.code)",
                retryable: !permanent
            )
        }
        guard transfer.answered else { return fail(.network, "ended without an answer") }
        // A 200 without a length ends where the file does.
        let total = totalLength ?? transfer.position
        totalLength = total
        guard transfer.position >= min(transfer.limit ?? total, total) else {
            return fail(.network, "body ended early")
        }
        note("#\(transfer.id) done at \(transfer.position), \(Self.lived(transfer))")
        stopCurrent()
        schedule()
    }

    // MARK: - Content-Range

    struct ContentRange: Equatable {
        /// The bytes the body holds; nil for `bytes */total` (the answer to a range past the end).
        let range: Range<Int64>?
        let total: Int64
    }

    /// `bytes a-b/total` or `bytes */total`, the numbers digits only; nil for anything else (an
    /// unknown total, a sign, spaces inside included).
    static func parseContentRange(_ value: String) -> ContentRange? {
        let text = value.trimmingCharacters(in: .whitespaces)
        guard text.lowercased().hasPrefix("bytes ") else { return nil }
        let parts = text.dropFirst(6).trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let total = parseDigits(parts[1]) else { return nil }
        if parts[0] == "*" { return ContentRange(range: nil, total: total) }
        let bounds = parts[0].split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, let first = parseDigits(bounds[0]), let last = parseDigits(bounds[1]),
              first <= last, last < total
        else { return nil }
        return ContentRange(range: first..<(last + 1), total: total)
    }

    /// A number of ASCII digits only (no sign, no spaces); nil when it is empty or too large.
    static func parseDigits<S: StringProtocol>(_ text: S) -> Int64? {
        guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        return Int64(text)
    }

    private func note(_ text: String) {
        log?("fetch \(text)")
    }

    /// A request's age and what it wrote, for the log: numbers only.
    private static func lived(_ transfer: Transfer) -> String {
        "\(milliseconds(since: transfer.startedAt)) ms, \(transfer.written) bytes"
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// What the session tells about one request, in the order it happened.
enum RangeFetchEvent: Sendable {
    case response(RangeFetchResponse)
    case data(Data)
    /// nil when the body ended normally.
    case finished(RangeFetchError?)
}

/// The parts of an answer the fetcher decides on.
struct RangeFetchResponse: Sendable {
    let status: Int
    let contentRange: String?
    let contentLength: String?
    let contentEncoding: String?
    /// As `URLSession` leaves it: `Identity` for a body that came chunked (the chunking is taken
    /// off), absent for one that ends with the connection (measured, Phase 35 increment 6). Read
    /// by `ProgressiveFetcher` for its log; the range fetcher doesn't look at it.
    var transferEncoding: String?
}

/// A transport error as domain and code: enough for `PlaybackFailure.classify` and the log.
struct RangeFetchError: Sendable {
    let domain: String
    let code: Int
}

/// The session's delegate: refuses redirects (the 3xx answer then arrives as the response) and
/// passes each task's events to the stream its request registered. A task without a stream (one
/// that was stopped) is ignored. No authentication-challenge handling: the system's default.
final class RangeFetchDelegate: NSObject, URLSessionDataDelegate, Sendable {
    private let streams = Mutex<[Int: AsyncStream<RangeFetchEvent>.Continuation]>([:])

    func register(_ task: Int, _ continuation: AsyncStream<RangeFetchEvent>.Continuation) {
        streams.withLock { $0[task] = continuation }
    }

    func unregister(_ task: Int) {
        streams.withLock { $0.removeValue(forKey: task) }?.finish()
    }

    func unregisterAll() {
        let all = streams.withLock { streams -> [AsyncStream<RangeFetchEvent>.Continuation] in
            let all = Array(streams.values)
            streams.removeAll()
            return all
        }
        for continuation in all { continuation.finish() }
    }

    private func send(_ event: RangeFetchEvent, task: Int) {
        streams.withLock { $0[task] }?.yield(event)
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
        send(
            .response(RangeFetchResponse(
                status: http?.statusCode ?? 0,
                contentRange: http?.value(forHTTPHeaderField: "Content-Range"),
                contentLength: http?.value(forHTTPHeaderField: "Content-Length"),
                contentEncoding: http?.value(forHTTPHeaderField: "Content-Encoding"),
                transferEncoding: http?.value(forHTTPHeaderField: "Transfer-Encoding")
            )),
            task: dataTask.taskIdentifier
        )
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        send(.data(data), task: dataTask.taskIdentifier)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let continuation = streams.withLock { $0.removeValue(forKey: task.taskIdentifier) }
        continuation?.yield(.finished(error.map { RangeFetchError(domain: ($0 as NSError).domain, code: ($0 as NSError).code) }))
        continuation?.finish()
    }
}
