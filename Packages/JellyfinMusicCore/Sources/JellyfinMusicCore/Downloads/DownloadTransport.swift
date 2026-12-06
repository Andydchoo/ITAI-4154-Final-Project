import Foundation
import os
import Synchronization

/// One transfer the manager asks for. `key` names the job (hex/hashed parts only) and
/// the staging file.
public struct DownloadTransfer: Sendable {
    public let key: String
    public let request: URLRequest
    /// False for Smart Cache downloads on "Wi-Fi only": URLSession then refuses expensive
    /// (cellular, hotspot) and constrained (Low Data Mode) networks by itself.
    public let allowsMeteredNetwork: Bool

    public init(key: String, request: URLRequest, allowsMeteredNetwork: Bool) {
        self.key = key
        self.request = request
        self.allowsMeteredNetwork = allowsMeteredNetwork
    }
}

/// What came back: the body is in `file` (in the staging folder; the manager moves it).
public struct DownloadedResponse: Sendable {
    public let status: Int
    public let contentType: String?
    public let file: URL
    /// The URL that answered, to detect redirects background sessions follow by themselves.
    public let responseURL: URL?

    public init(status: Int, contentType: String?, file: URL, responseURL: URL?) {
        self.status = status
        self.contentType = contentType
        self.file = file
        self.responseURL = responseURL
    }
}

/// Moves bytes. The live implementation wraps `URLSession`; tests use fakes.
public protocol DownloadTransport: Sendable {
    /// Downloads `transfer` into the staging folder. Throws `URLError` (or `CancellationError`)
    /// on failure; an HTTP error status is returned, not thrown.
    func download(_ transfer: DownloadTransfer, progress: @escaping @Sendable (_ received: Int64, _ expected: Int64?) -> Void) async throws -> DownloadedResponse
    /// Stops the transfer of `key`, if one runs.
    func cancel(key: String) async
    /// Keys of transfers the system still runs from an earlier launch (background sessions).
    func runningKeys() async -> Set<String>
}

/// `URLSession` download tasks with a delegate (progress, redirects, background delivery).
///
/// - `.foreground`: an ephemeral configuration like the API transport (no cache, cookies or
///   credential storage). Redirects are refused. Interrupted transfers keep their resume
///   data **in memory only**: it embeds the request with its `Authorization` header, and
///   tokens never go to disk. A relaunch starts such a transfer again.
/// - `.background(identifier:)`: a background session, so transfers continue while the app
///   is suspended and iOS relaunches the app to deliver them. iOS schedules these
///   transfers itself (they may pause in Low Power Mode or wait for a better network), and
///   the system's transfer daemon holds the request, header included, until it finishes.
///   Background sessions follow redirects without asking; a response from another host is
///   discarded (`DownloadedResponse.responseURL`), and the server's direct streams don't
///   redirect (measured on 12.1.0).
///
/// Files land in `<staging>/<key>.download` before the delegate returns, so a transfer that
/// finishes while nobody waits (after a relaunch) is still picked up by the next request
/// for the same key in this process.
public final class URLSessionDownloadTransport: NSObject, DownloadTransport, URLSessionDownloadDelegate, Sendable {
    public enum Mode: Sendable, Equatable {
        case foreground
        case background(identifier: String)
    }

    private struct Waiter {
        var continuation: CheckedContinuation<DownloadedResponse, any Error>?
        var progress: (@Sendable (Int64, Int64?) -> Void)?
    }

    private struct State {
        var waiters: [String: Waiter] = [:]
        /// Files that finished (moved to staging) but whose task hasn't completed yet, or
        /// completed with nobody waiting.
        var finished: [String: DownloadedResponse] = [:]
        var resumeData: [String: Data] = [:]
        var tasks: [String: URLSessionDownloadTask] = [:]
        var backgroundWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
        /// `urlSessionDidFinishEvents` arrived and nobody has waited for it yet.
        var backgroundEventsFinished = false
    }

    public let mode: Mode
    public let stagingDirectory: URL
    private let state = Mutex(State())
    private let sessionBox = Mutex<URLSession?>(nil)
    private let restored = Mutex<Task<Void, Never>?>(nil)
    private static let logger = Logger.finMusic("downloads")

    public init(mode: Mode, stagingDirectory: URL) {
        self.mode = mode
        self.stagingDirectory = stagingDirectory
        super.init()
        let configuration: URLSessionConfiguration
        switch mode {
        case .foreground:
            configuration = URLSessionTransport.makeConfiguration()
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 6 * 3_600
        case .background(let identifier):
            configuration = URLSessionConfiguration.background(withIdentifier: identifier)
            configuration.sessionSendsLaunchEvents = true
            configuration.isDiscretionary = false
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            configuration.timeoutIntervalForResource = 24 * 3_600
        }
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        sessionBox.withLock { $0 = session }
        // Re-attach to transfers a background session still runs from an earlier launch.
        let restore = Task { [weak self] in
            let tasks = await session.allTasks
            guard let self else { return }
            self.state.withLock { state in
                for case let task as URLSessionDownloadTask in tasks {
                    if let key = task.taskDescription, state.tasks[key] == nil { state.tasks[key] = task }
                }
            }
        }
        restored.withLock { $0 = restore }
    }

    private var session: URLSession? { sessionBox.withLock { $0 } }

    /// Ends the session (tests); the transport can't be used afterwards.
    public func invalidate() {
        sessionBox.withLock { $0 }?.invalidateAndCancel()
    }

    public func runningKeys() async -> Set<String> {
        await restored.withLock { $0 }?.value
        return state.withLock { Set($0.tasks.keys) }
    }

    public func cancel(key: String) async {
        await restored.withLock { $0 }?.value
        let task = state.withLock { state -> URLSessionDownloadTask? in
            state.resumeData[key] = nil
            return state.tasks[key]
        }
        task?.cancel()
    }

    public func download(
        _ transfer: DownloadTransfer, progress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> DownloadedResponse {
        await restored.withLock { $0 }?.value
        guard let session else { throw URLError(.cancelled) }
        let key = transfer.key
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<DownloadedResponse, any Error>) in
                let start = state.withLock { state -> (resume: DownloadedResponse?, task: URLSessionDownloadTask?) in
                    if let done = state.finished[key], state.tasks[key] == nil {
                        state.finished[key] = nil
                        return (done, nil)
                    }
                    if let previous = state.waiters[key]?.continuation {
                        previous.resume(throwing: CancellationError())
                    }
                    state.waiters[key] = Waiter(continuation: continuation, progress: progress)
                    if state.tasks[key] != nil {
                        return (nil, nil)  // A transfer from an earlier launch: wait for it.
                    }
                    var request = transfer.request
                    request.allowsExpensiveNetworkAccess = transfer.allowsMeteredNetwork
                    request.allowsConstrainedNetworkAccess = transfer.allowsMeteredNetwork
                    let task: URLSessionDownloadTask
                    if let data = state.resumeData.removeValue(forKey: key), case .foreground = mode {
                        task = session.downloadTask(withResumeData: data)
                    } else {
                        task = session.downloadTask(with: request)
                    }
                    task.taskDescription = key
                    state.tasks[key] = task
                    return (nil, task)
                }
                if let resume = start.resume {
                    continuation.resume(returning: resume)
                }
                start.task?.resume()
            }
        } onCancel: {
            let task = state.withLock { $0.tasks[key] }
            task?.cancel()
        }
    }

    // MARK: - Background session events

    /// For the app's background URL session handler: waits until the session delivered the
    /// events iOS relaunched the app for (`urlSessionDidFinishEvents`), at most `timeout`
    /// (iOS gives the app about 30 s). The files themselves were already moved to staging.
    public func backgroundEventsDelivered(timeout: Duration = .seconds(25)) async {
        let id = UUID()
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            self?.finishWaiting(id)
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let done = state.withLock { state -> Bool in
                if state.backgroundEventsFinished {
                    state.backgroundEventsFinished = false
                    return true
                }
                state.backgroundWaiters[id] = continuation
                return false
            }
            if done { continuation.resume() }
        }
        timer.cancel()
    }

    private func finishWaiting(_ id: UUID) {
        state.withLock { $0.backgroundWaiters.removeValue(forKey: id) }?.resume()
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let waiting = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            defer { state.backgroundWaiters = [:] }
            if state.backgroundWaiters.isEmpty { state.backgroundEventsFinished = true }
            return Array(state.backgroundWaiters.values)
        }
        waiting.forEach { $0.resume() }
    }

    // MARK: - URLSessionDownloadDelegate

    public func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let key = downloadTask.taskDescription else { return }
        let progress = state.withLock { $0.waiters[key]?.progress }
        progress?(totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil)
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let key = downloadTask.taskDescription else { return }
        // The file is deleted when this method returns: move it now.
        let destination = stagingDirectory.appending(path: key + ".download")
        do {
            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            Self.logger.error("Couldn't keep a finished download: \(Redactor.describe(error), privacy: .public)")
            return
        }
        let http = downloadTask.response as? HTTPURLResponse
        let response = DownloadedResponse(
            status: http?.statusCode ?? (downloadTask.response != nil ? 200 : 0),
            contentType: http?.value(forHTTPHeaderField: "Content-Type"),
            file: destination,
            responseURL: downloadTask.response?.url
        )
        state.withLock { $0.finished[key] = response }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let key = task.taskDescription else { return }
        let (continuation, result) = state.withLock { state -> (CheckedContinuation<DownloadedResponse, any Error>?, Result<DownloadedResponse, any Error>) in
            if state.tasks[key] === task { state.tasks[key] = nil }
            let result: Result<DownloadedResponse, any Error>
            if let error {
                if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data, mode == .foreground {
                    state.resumeData[key] = data
                }
                if let stale = state.finished.removeValue(forKey: key) {
                    try? FileManager.default.removeItem(at: stale.file)
                }
                result = .failure(error)
            } else if let finished = state.finished[key] {
                result = .success(finished)
            } else {
                result = .failure(URLError(.cannotWriteToFile))
            }
            guard let waiter = state.waiters.removeValue(forKey: key), let continuation = waiter.continuation else {
                return (nil, result)
            }
            if case .success = result { state.finished[key] = nil }
            return (continuation, result)
        }
        continuation?.resume(with: result)
    }

    /// Foreground sessions never follow a redirect (it could carry the token to another
    /// host); the 3xx response is the result. Background sessions don't call this.
    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// A background-session transport with a foreground safety net. iOS's transfer daemon runs
/// background transfers, and whether it can reach a server that is only on the local
/// network (Local Network privacy) isn't verified on a device; a background task that can't
/// connect also doesn't fail, it waits. So: if the primary transfer delivers no byte within
/// `firstByteTimeout`, or fails with a connectivity error, the same transfer is done once
/// with the fallback (foreground) session while the app runs.
public final class FallbackDownloadTransport: DownloadTransport {
    public let primary: any DownloadTransport
    public let fallback: any DownloadTransport
    public let firstByteTimeout: Duration
    private static let logger = Logger.finMusic("downloads")

    private struct Stalled: Error {}

    public init(primary: any DownloadTransport, fallback: any DownloadTransport, firstByteTimeout: Duration = .seconds(20)) {
        self.primary = primary
        self.fallback = fallback
        self.firstByteTimeout = firstByteTimeout
    }

    public func download(
        _ transfer: DownloadTransfer, progress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> DownloadedResponse {
        let started = Mutex(false)
        do {
            return try await withThrowingTaskGroup(of: DownloadedResponse?.self) { group in
                group.addTask { [primary] in
                    try await primary.download(transfer) { received, expected in
                        if received > 0 { started.withLock { $0 = true } }
                        progress(received, expected)
                    }
                }
                group.addTask { [firstByteTimeout] in
                    try await Task.sleep(for: firstByteTimeout)
                    if !started.withLock({ $0 }) { throw Stalled() }
                    return nil  // Bytes are flowing: let the primary finish.
                }
                while let result = try await group.next() {
                    if let response = result {
                        group.cancelAll()
                        return response
                    }
                }
                throw URLError(.unknown)
            }
        } catch is Stalled {
            Self.logger.notice("Background transfer sent nothing in time; downloading in the foreground")
            await primary.cancel(key: transfer.key)
        } catch let error as URLError where Self.isConnectivity(error) {
            Self.logger.notice("Background transfer failed (URLError \(error.code.rawValue, privacy: .public)); downloading in the foreground")
        }
        try Task.checkCancellation()
        return try await fallback.download(transfer, progress: progress)
    }

    static func isConnectivity(_ error: URLError) -> Bool {
        [.cannotConnectToHost, .cannotFindHost, .timedOut, .networkConnectionLost, .dnsLookupFailed,
         .secureConnectionFailed, .notConnectedToInternet].contains(error.code) && error.networkUnavailableReason == nil
    }

    public func cancel(key: String) async {
        await primary.cancel(key: key)
        await fallback.cancel(key: key)
    }

    public func runningKeys() async -> Set<String> {
        let a = await primary.runningKeys()
        let b = await fallback.runningKeys()
        return a.union(b)
    }
}
