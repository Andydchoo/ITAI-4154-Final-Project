import Foundation
import Network
import Synchronization

/// A loopback HTTP/1.1 server on 127.0.0.1 for the range fetcher's tests: one in-memory file
/// served with byte ranges at `/file`, answers a test can choose (404, 500, a redirect, a 200
/// that ignores the range, a cut, a stall, silence, wrong headers, a progressive 200 of unknown
/// length, ended by the close or chunked), pacing, holding the answers back, and a log of every request that a test can wait on
/// instead of sleeping. One per test.
///
/// **Slow networks** (Phase 35, increment 1; `NetworkProfile` builds them from the iPhone's
/// numbers): a `Shape` per request number (a delay before the status line, a pace of its own,
/// pauses and a cut after so many of its body bytes) and `Interruption`s at a byte of the file
/// (a pause that ends by itself, a cut, a hang until the client closes) that every body crossing
/// that byte meets. Loopback has no round trip or bandwidth limit of its own: every delay is the
/// server's, made with `DispatchQueue.asyncAfter`, which fires late on a loaded Mac, so an answer
/// is at most as fast as asked, never faster.
final class RangeTestServer: Sendable {
    enum Answer: Sendable {
        /// 206 for a range, 416 (`bytes */total`) for one past the end, 200 without a range.
        case normal
        case notFound
        case serverError
        /// 302 to this URL.
        case redirect(to: URL)
        /// 200 with the whole file, whatever the range.
        case ignoreRanges
        /// Like `.normal`, but the connection is closed after this many body bytes.
        case cut(afterBodyBytes: Int)
        /// Like `.normal`, but after this many body bytes nothing more is sent, until the client
        /// closes the connection.
        case stallAfter(bodyBytes: Int)
        /// 206 from the asked start to the end of the file, whatever end the range asked for.
        case ignoreRangeEnd
        /// 206 with `Content-Range: bytes a-b` (no total).
        case malformedContentRange
        /// 206 with the asked bytes, but `Content-Range` claims they start at this offset.
        case contentRangeStart(Int)
        /// Reads the request and sends nothing.
        case silent
        /// Like `.normal`, but `Content-Range` claims this total.
        case wrongLength(Int)
        /// A converted song as the server streams it: 200 with the whole file from byte 0,
        /// whatever the range, no `Content-Length` and no `Accept-Ranges`; the body ends where
        /// the server closes the connection (close-delimited, not chunked: the server's half-close
        /// after the last byte is the end).
        case progressive
        /// The same with `Transfer-Encoding: chunked`: each piece the server sends is one chunk, and
        /// the last chunk (`0`) ends the body before the close. An `Interruption.cut` in it closes
        /// the connection after a whole chunk with the last chunk missing, which `URLSession`
        /// completes without an error (measured, Phase 35 increment 6); `Interruption.breakOff`
        /// closes it inside a chunk, which is an error (-1005).
        case progressiveChunked
        /// The same with the body `body` gives for the start the request asks (its
        /// `startTimeTicks` in seconds, nil when it has none), as a conversion from there (Phase 35,
        /// increment 6b: continuations, and a server that ignores a start in a song's last seconds).
        case progressiveChunkedByStart(@Sendable (Double?) -> Data)
        /// 200 with the whole file and `Content-Encoding: gzip` (the body isn't: a client that
        /// refuses an encoded body never reads it).
        case encoded
        /// 206 with `Content-Range` for the whole file, whatever was asked (also without a range).
        case partialUnasked
    }

    /// What happens to a body at one point of it.
    enum Interruption: Sendable, Equatable {
        /// Nothing is sent for this long, then the body goes on by itself.
        case pause(Duration)
        /// The connection is closed there, after every byte before it was handed over to it (a
        /// half-close; `Answer.cut` instead cancels the connection). The server's side is exact,
        /// the client's isn't: under load `URLSession` was seen ending the task with -1005 while
        /// bytes before the cut that it had received were never given to its delegate (a fetcher
        /// with 131,072 of 150,000, another with 39,224 of 262,304). A test that needs the client
        /// to have every byte before the cut hangs the body there first, waits for the client to
        /// have them, and then ends the hang with a cut (`endHangs(cutting:)`).
        case cut
        /// Nothing more is sent, until the client closes the connection or `endHangs(cutting:)`.
        /// Unlike the others, it holds a body that starts at its byte too (at once): a retry
        /// after the client's idle timeout doesn't get past it.
        case hang
        /// A chunked body (`Answer.progressiveChunked`) ends there inside a chunk: the chunk that
        /// ends at this byte says it is one byte longer than what follows, then the connection is
        /// closed. The client has an error, not an end. Any other body: as `.cut`. (As with every
        /// early end, `URLSession` may not hand over the last bytes before it.)
        case breakOff
    }

    /// How a request is answered on a slow network, chosen by its number (`shape(fromRequest:_:)`).
    struct Shape: Sendable, Equatable {
        /// The wait before the status line (the server's first byte).
        var firstByteDelay: Duration
        /// The body's pace; nil: the server's (`setPace`), or full speed.
        var pace: Pace?
        /// What happens after so many of this request's body bytes, in any order.
        var events: [BodyEvent]

        init(firstByteDelay: Duration = .zero, pace: Pace? = nil, events: [BodyEvent] = []) {
            self.firstByteDelay = firstByteDelay
            self.pace = pace
            self.events = events
        }
    }

    struct BodyEvent: Sendable, Equatable {
        let afterBodyBytes: Int
        let interruption: Interruption
    }

    struct LoggedRequest: Sendable {
        let method: String
        /// The request target as it arrived: path and query.
        let target: String
        let path: String
        let range: String?
        let authorization: String?
        /// 0 for `.silent`.
        let status: Int
        var bodyBytesSent = 0
        /// The client closed the connection before the server was done with it.
        var clientClosedEarly = false
        /// The server sent all it meant to (or cut it as told).
        var serverDone = false
        /// The byte of the file the body starts at (0 for a 200).
        var bodyStart = 0
    }

    struct Pace: Sendable, Equatable {
        let chunk: Int
        let interval: Duration
    }

    static let filePath = "/file"

    /// The `startTimeTicks` of a request target, in seconds; nil when it has none.
    static func startSeconds(in target: String) -> Double? {
        guard let query = target.split(separator: "?", maxSplits: 1).dropFirst().first else { return nil }
        for item in query.split(separator: "&") where item.hasPrefix("startTimeTicks=") {
            return Int64(item.dropFirst("startTimeTicks=".count)).map { Double($0) / 10_000_000 }
        }
        return nil
    }

    let blob: Data

    private struct Watcher {
        let id: Int
        let condition: @Sendable ([LoggedRequest]) -> Bool
        let continuation: CheckedContinuation<Bool, Never>
        /// Ends the wait after the timeout; cancelled when the condition is met first.
        let timeout: Task<Void, Never>
    }

    private struct State {
        var requiredAuthorization: String?
        /// Paths ending with this are served the blob like `/file` (Phase 38: an API path); nil: only `/file`.
        var blobPathSuffix: String?
        var queued: [Answer] = []
        var standing: Answer = .normal
        var pace: Pace?
        /// By the first request number they are for, sorted.
        var shapes: [(first: Int, shape: Shape)] = []
        var interruptions: [(fileByte: Int, interruption: Interruption)] = []
        /// The bodies held at a hang now, and how a hang ends once `endHangs` was called.
        var hung: [Hung] = []
        var hangsEnded: HangEnd?
        var holding = false
        var held: [@Sendable () -> Void] = []
        var log: [LoggedRequest] = []
        var watchers: [Watcher] = []
        var nextWatcher = 0
        var connections: [NWConnection] = []

        /// Removes the watchers whose condition now holds, cancels their timeouts and returns
        /// their continuations (resumed by the caller, outside the lock).
        mutating func takeSatisfied() -> [CheckedContinuation<Bool, Never>] {
            let log = self.log
            var kept: [Watcher] = []
            var ready: [CheckedContinuation<Bool, Never>] = []
            for watcher in watchers {
                if watcher.condition(log) {
                    watcher.timeout.cancel()
                    ready.append(watcher.continuation)
                } else {
                    kept.append(watcher)
                }
            }
            watchers = kept
            return ready
        }
    }

    private let state = Mutex(State())
    private let listener: NWListener
    private let queue = DispatchQueue(label: "RangeTestServer")

    init(blob: Data) throws {
        self.blob = blob
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the file's URL (with a query, like a real stream URL).
    func start() async throws -> URL {
        let ready = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { ready.continuation.yield($0) }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: queue)
        for await update in ready.stream {
            if case .ready = update { break }
            if case .failed(let error) = update { throw error }
        }
        listener.stateUpdateHandler = nil
        guard let port = listener.port else { throw URLError(.cannotConnectToHost) }
        return URL(string: "http://127.0.0.1:\(port.rawValue)\(Self.filePath)?static=true")!
    }

    /// Stops listening and closes every connection; held answers are dropped.
    func stop() {
        listener.cancel()
        let connections = state.withLock { state -> [NWConnection] in
            state.held.removeAll()
            state.holding = false
            // Hung bodies are let go (their connections are cancelled below), and none hangs later.
            state.hung.removeAll()
            state.hangsEnded = .cut
            state.interruptions.removeAll()
            let connections = state.connections
            state.connections.removeAll()
            return connections
        }
        for connection in connections { connection.cancel() }
    }

    // MARK: - What the test sets

    func requireAuthorization(_ value: String?) { state.withLock { $0.requiredAuthorization = value } }

    /// Also serves the blob (with every answer, pace and shape of `/file`) for a path that ends with
    /// `suffix`, e.g. `/InstantMix`: a JSON body for a client that builds its own path. Additive: the
    /// default is `/file` alone.
    func serveBlob(atPathsEndingWith suffix: String?) { state.withLock { $0.blobPathSuffix = suffix } }

    /// The answers for the next requests, in order; afterwards the standing answer.
    func answerNext(_ answers: Answer...) { state.withLock { $0.queued.append(contentsOf: answers) } }

    /// The answer for every request without a queued one.
    func answerAll(_ answer: Answer) { state.withLock { $0.standing = answer } }

    /// A chunk every `interval` instead of as fast as possible; nil goes back to full speed,
    /// also for a body being sent.
    func setPace(_ pace: Pace?) { state.withLock { $0.pace = pace } }

    /// Requests from number `first` on (1-based, in the order they arrive, every path counted)
    /// are answered with `shape`, until a later `first` given. Also for a request already waiting.
    func shape(fromRequest first: Int, _ shape: Shape) {
        state.withLock { state in
            state.shapes.removeAll { $0.first == first }
            state.shapes.append((first, shape))
            state.shapes.sort { $0.first < $1.first }
        }
    }

    /// Every body that crosses byte `fileByte` of the file (starts before it and reaches it) meets
    /// `interruption` there; a body that starts at it doesn't (a retry from there goes on), except
    /// for `.hang`. Applied to the bodies whose sending starts afterwards.
    func interrupt(atFileByte fileByte: Int, _ interruption: Interruption) {
        state.withLock { $0.interruptions.append((fileByte, interruption)) }
    }

    /// Ends every hang: the bodies held at one are cut there (a half-close) or go on, and no
    /// body hangs any more (the `.hang` interruptions are dropped). A body whose client has
    /// closed meanwhile is no longer held (`watchForClose`).
    func endHangs(cutting: Bool) {
        let held = state.withLock { state -> [Hung] in
            state.interruptions.removeAll { $0.interruption == .hang }
            state.hangsEnded = cutting ? .cut : .goOn
            defer { state.hung = [] }
            return state.hung
        }
        for body in held { cutting ? body.cut() : body.goOn() }
    }

    /// How many bodies are held at a hang now (those whose client is still there).
    var hungBodies: Int { state.withLock { $0.hung.count } }

    /// Answers wait until `release()`.
    func hold() { state.withLock { $0.holding = true } }

    func release() {
        let held = state.withLock { state -> [@Sendable () -> Void] in
            state.holding = false
            let held = state.held
            state.held.removeAll()
            return held
        }
        for answer in held { answer() }
    }

    // MARK: - What the test reads

    var requests: [LoggedRequest] { state.withLock { $0.log } }

    /// Body bytes the server handed to the connection, over all requests.
    var bodyBytesSent: Int { state.withLock { $0.log.reduce(0) { $0 + $1.bodyBytesSent } } }

    /// Returns true as soon as `condition` holds for the request log, false after `timeout`.
    func waitUntil(timeout: Duration = .seconds(10), _ condition: @escaping @Sendable ([LoggedRequest]) -> Bool) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let waiting = state.withLock { state -> Bool in
                if condition(state.log) { return false }
                state.nextWatcher += 1
                let id = state.nextWatcher
                // Made under the lock, so it is in the watcher before anything can take it.
                let timer = Task {
                    do { try await Task.sleep(for: timeout) } catch { return }
                    self.expire(id)
                }
                state.watchers.append(Watcher(id: id, condition: condition, continuation: continuation, timeout: timer))
                return true
            }
            if !waiting { continuation.resume(returning: true) }
        }
    }

    private func expire(_ id: Int) {
        let continuation = state.withLock { state -> CheckedContinuation<Bool, Never>? in
            guard let index = state.watchers.firstIndex(where: { $0.id == id }) else { return nil }
            return state.watchers.remove(at: index).continuation
        }
        continuation?.resume(returning: false)
    }

    private func update(_ index: Int, _ change: (inout LoggedRequest) -> Void) {
        let ready = state.withLock { state -> [CheckedContinuation<Bool, Never>] in
            change(&state.log[index])
            return state.takeSatisfied()
        }
        for continuation in ready { continuation.resume(returning: true) }
    }

    // MARK: - Connection handling

    private func handle(_ connection: NWConnection) {
        state.withLock { $0.connections.append(connection) }
        connection.start(queue: queue)
        receiveHeader(connection, buffer: Data())
    }

    private func receiveHeader(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(connection, header: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receiveHeader(connection, buffer: buffer)
            }
        }
    }

    private func respond(_ connection: NWConnection, header: String) {
        let lines = header.components(separatedBy: "\r\n")
        let requestLine = (lines.first ?? "").split(separator: " ")
        let method = requestLine.first.map { String($0) } ?? ""
        let target = requestLine.count > 1 ? String(requestLine[1]) : "/"
        let path = String(target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let (answer, required, blobSuffix) = state.withLock { state -> (Answer, String?, String?) in
            let answer = state.queued.isEmpty ? state.standing : state.queued.removeFirst()
            return (answer, state.requiredAuthorization, state.blobPathSuffix)
        }

        let total = blob.count
        let status: Int
        var extra: [String] = []
        var body = Data()
        var cut: Int?
        var stall: Int?
        if let required, headers["authorization"] != required {
            status = 401
        } else if path != Self.filePath, !(blobSuffix.map { path.hasSuffix($0) } ?? false) {
            status = 404
        } else {
            switch answer {
            case .notFound:
                status = 404
            case .serverError:
                status = 500
            case .redirect(let url):
                status = 302
                extra.append("Location: \(url.absoluteString)")
            case .silent:
                status = 0
            case .ignoreRanges, .progressive, .progressiveChunked:
                status = 200
                body = blob
            case .progressiveChunkedByStart(let make):
                status = 200
                body = make(Self.startSeconds(in: target))
            case .encoded:
                status = 200
                body = blob
                extra.append("Content-Encoding: gzip")
            case .partialUnasked:
                status = 206
                body = blob
                extra.append("Content-Range: bytes 0-\(max(0, total - 1))/\(total)")
            case .normal, .cut, .stallAfter, .wrongLength, .ignoreRangeEnd, .malformedContentRange, .contentRangeStart:
                if let spec = headers["range"] {
                    if var range = Self.parseRange(spec, total: total) {
                        status = 206
                        if case .ignoreRangeEnd = answer { range = range.lowerBound..<total }
                        var claimedTotal = total
                        if case .wrongLength(let length) = answer { claimedTotal = length }
                        var claimedStart = range.lowerBound
                        if case .contentRangeStart(let start) = answer { claimedStart = start }
                        let claimedLast = claimedStart + range.count - 1
                        if case .malformedContentRange = answer {
                            extra.append("Content-Range: bytes \(claimedStart)-\(claimedLast)")
                        } else {
                            extra.append("Content-Range: bytes \(claimedStart)-\(claimedLast)/\(claimedTotal)")
                        }
                        body = blob.subdata(in: range)
                    } else {
                        status = 416
                        extra.append("Content-Range: bytes */\(total)")
                    }
                } else {
                    status = 200
                    body = blob
                }
                if case .cut(let bytes) = answer { cut = bytes }
                if case .stallAfter(let bytes) = answer { stall = bytes }
            }
        }
        var isProgressive = false
        var isChunked = false
        if case .progressive = answer { isProgressive = status == 200 }
        switch answer {
        case .progressiveChunked, .progressiveChunkedByStart:
            isProgressive = status == 200
            isChunked = status == 200
        default:
            break
        }
        if status == 200 || status == 206 {
            extra.append("Content-Type: application/octet-stream")
            if !isProgressive { extra.append("Accept-Ranges: bytes") }
        }
        let bodyStart = status == 206 ? (headers["range"].flatMap { Self.parseRange($0, total: total)?.lowerBound } ?? 0) : 0

        let logged = LoggedRequest(
            method: method, target: target, path: path, range: headers["range"],
            authorization: headers["authorization"], status: status, bodyStart: bodyStart
        )
        let (index, ready, shape, interruptions) = state.withLock { state in
            state.log.append(logged)
            let number = state.log.count
            let shape = state.shapes.last { $0.first <= number }?.shape ?? Shape()
            return (state.log.count - 1, state.takeSatisfied(), shape, state.interruptions)
        }
        for continuation in ready { continuation.resume(returning: true) }
        watchForClose(connection, index: index)
        // Silent: the connection stays open until the client gives up.
        guard status != 0 else { return }

        let reason = [200: "OK", 206: "Partial Content", 302: "Found", 401: "Unauthorized", 404: "Not Found",
                      416: "Range Not Satisfiable", 500: "Internal Server Error"][status] ?? "Error"
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        if !isProgressive { head += "Content-Length: \(body.count)\r\n" }
        if isChunked { head += "Transfer-Encoding: chunked\r\n" }
        head += "Connection: close\r\n"
        head += extra.map { $0 + "\r\n" }.joined() + "\r\n"
        let headData = Data(head.utf8)
        // The shape's events and the interruptions this body crosses, as offsets in the body.
        var events = shape.events.filter { $0.afterBodyBytes <= body.count }
        for (fileByte, interruption) in interruptions
        where (bodyStart < fileByte || (interruption == .hang && bodyStart == fileByte)) && fileByte <= bodyStart + body.count {
            events.append(BodyEvent(afterBodyBytes: fileByte - bodyStart, interruption: interruption))
        }
        events.sort { $0.afterBodyBytes < $1.afterBodyBytes }
        let plan = BodyPlan(
            body: body, cut: cut, stall: stall, pace: shape.pace, events: events, endsWithClose: isProgressive, isChunked: isChunked
        )
        let answerNow: @Sendable () -> Void = { [self] in
            connection.send(content: headData, completion: .contentProcessed { error in
                guard error == nil else {
                    self.update(index) { if !$0.serverDone { $0.clientClosedEarly = true } }
                    connection.cancel()
                    return
                }
                self.sendBody(connection, index: index, plan: plan, offset: 0)
            })
        }
        let delay = shape.firstByteDelay
        let delayedAnswer: @Sendable () -> Void = { [self] in
            guard delay > .zero else { return answerNow() }
            queue.asyncAfter(deadline: .now() + Self.dispatchInterval(delay)) {
                // The client may have given up meanwhile (its idle timeout, a cancel).
                guard !self.state.withLock({ $0.log[index].clientClosedEarly }) else {
                    connection.cancel()
                    return
                }
                answerNow()
            }
        }
        let isHeld = state.withLock { state -> Bool in
            guard state.holding else { return false }
            state.held.append(delayedAnswer)
            return true
        }
        if !isHeld { delayedAnswer() }
    }

    private struct Hung: Sendable {
        /// The request's index in the log.
        let index: Int
        let cut: @Sendable () -> Void
        let goOn: @Sendable () -> Void
    }

    private enum HangEnd { case cut, goOn }

    /// A body to send and what happens on the way.
    private struct BodyPlan: Sendable {
        let body: Data
        /// `Answer.cut` (the connection cancelled) and `Answer.stallAfter`.
        let cut: Int?
        let stall: Int?
        /// The shape's own pace; nil: the server's, read before each chunk.
        let pace: Pace?
        /// Sorted by offset; each is taken off once it has happened.
        var events: [BodyEvent]
        /// Progressive: the body's end is a half-close, not a length.
        let endsWithClose: Bool
        /// Each piece goes out as one chunk, and the last chunk ends the body.
        let isChunked: Bool
    }

    /// Sends the body chunk by chunk (each after the previous one was taken by the connection),
    /// stops when the client is gone, and closes the connection when done or cut. At a stall or a
    /// hang it sends nothing more and leaves the connection to the client; at a pause it goes on
    /// after the pause.
    private func sendBody(_ connection: NWConnection, index: Int, plan: BodyPlan, offset: Int) {
        let (closed, serverPace) = state.withLock { ($0.log[index].clientClosedEarly, $0.pace) }
        if closed {
            connection.cancel()
            return
        }
        let body = plan.body
        if let stall = plan.stall, offset >= stall { return }
        var plan = plan
        if let event = plan.events.first, offset >= event.afterBodyBytes {
            plan.events.removeFirst()
            switch event.interruption {
            case .pause(let duration):
                queue.asyncAfter(deadline: .now() + Self.dispatchInterval(duration)) { [plan] in
                    self.sendBody(connection, index: index, plan: plan, offset: offset)
                }
            case .cut, .breakOff:
                // (A chunked body's `.breakOff` was prepared by the chunk before it: `sendBody`.)
                update(index) { $0.serverDone = true }
                halfClose(connection)
            case .hang:
                // Weak: the server keeps these until the hang ends, and a server whose hang never
                // ends must still go away.
                let cut: @Sendable () -> Void = { [weak self] in
                    guard let self else { return }
                    let closed = state.withLock { $0.log[index].clientClosedEarly }
                    guard !closed else { return }
                    update(index) { $0.serverDone = true }
                    halfClose(connection)
                }
                let goOn: @Sendable () -> Void = { [weak self, plan] in
                    self?.sendBody(connection, index: index, plan: plan, offset: offset)
                }
                let ended = state.withLock { state -> HangEnd? in
                    guard let ended = state.hangsEnded else {
                        state.hung.append(Hung(index: index, cut: cut, goOn: goOn))
                        return nil
                    }
                    return ended
                }
                switch ended {
                case .cut: cut()
                case .goOn: goOn()
                case nil: break
                }
            }
            return
        }
        let stop = min(body.count, plan.cut ?? body.count, plan.stall ?? body.count)
        if offset >= stop {
            update(index) { $0.serverDone = true }
            if plan.isChunked {
                // The last chunk, then the close.
                connection.send(content: Data("0\r\n\r\n".utf8), completion: .contentProcessed { [self] _ in self.halfClose(connection) })
            } else if plan.endsWithClose {
                halfClose(connection)
            } else {
                connection.cancel()
            }
            return
        }
        let pace = plan.pace ?? serverPace
        let end = min(offset + (pace?.chunk ?? 65_536), stop, plan.events.first?.afterBodyBytes ?? stop)
        var piece = body.subdata(in: offset..<end)
        if plan.isChunked {
            // A chunk that a `.breakOff` follows says it is a byte longer than it is and has no end.
            let breaksOff = plan.events.first.map { $0.afterBodyBytes == end && $0.interruption == .breakOff } ?? false
            var chunk = Data(String(piece.count + (breaksOff ? 1 : 0), radix: 16).utf8) + Data("\r\n".utf8) + piece
            if !breaksOff { chunk.append(Data("\r\n".utf8)) }
            piece = chunk
        }
        connection.send(content: piece, completion: .contentProcessed { [self, plan] error in
            guard error == nil else {
                self.update(index) { if !$0.serverDone { $0.clientClosedEarly = true } }
                connection.cancel()
                return
            }
            self.update(index) { $0.bodyBytesSent += end - offset }
            if let pace {
                self.queue.asyncAfter(deadline: .now() + Self.dispatchInterval(pace.interval)) {
                    self.sendBody(connection, index: index, plan: plan, offset: end)
                }
            } else {
                self.sendBody(connection, index: index, plan: plan, offset: end)
            }
        })
    }

    /// Ends the server's side after what was sent: the client reads every byte, then the end.
    /// The connection is cancelled when the client closes its side (`watchForClose`) or at `stop()`.
    private func halfClose(_ connection: NWConnection) {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
    }

    /// Notices the client closing the connection (a cancelled request, a timeout).
    private func watchForClose(_ connection: NWConnection, index: Int) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] _, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                self.update(index) { if !$0.serverDone { $0.clientClosedEarly = true } }
                // A body held at a hang whose client left is no longer held.
                self.state.withLock { $0.hung.removeAll { $0.index == index } }
                connection.cancel()
            } else {
                self.watchForClose(connection, index: index)
            }
        }
    }

    private static func dispatchInterval(_ duration: Duration) -> DispatchTimeInterval {
        let (seconds, attoseconds) = duration.components
        return .nanoseconds(Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000))
    }

    /// `bytes=a-b` or `bytes=a-`; nil when it starts at or past the end (or can't be read).
    static func parseRange(_ spec: String, total: Int) -> Range<Int>? {
        guard spec.hasPrefix("bytes=") else { return nil }
        let parts = spec.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int(parts[0]), start >= 0, start < total else { return nil }
        let last = parts[1].isEmpty ? total - 1 : min(Int(parts[1]) ?? total - 1, total - 1)
        guard last >= start else { return nil }
        return start..<(last + 1)
    }
}
