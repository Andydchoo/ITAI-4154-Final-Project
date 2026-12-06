import Foundation
import os
import Synchronization

/// Sends one HTTP request. The live implementation wraps `URLSession`; tests substitute a fake.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// `URLSession` transport for Jellyfin API calls.
///
/// - No on-disk `URLCache`, cookies or credential storage (ephemeral configuration).
/// - Redirects are never followed: a redirect could carry the `Authorization` header to an
///   unverified host. A 3xx response is returned to the caller as-is.
/// - Every request is logged once, through `Redactor`.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = URLSessionTransport.makeConfiguration()) {
        session = URLSession(configuration: configuration)
    }

    public static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        return configuration
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let start = ContinuousClock.now
        do {
            let (data, response) = try await session.data(for: request, delegate: RefuseRedirects())
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            NetworkLog.response(request, status: http.statusCode, elapsed: ContinuousClock.now - start)
            return (data, http)
        } catch {
            NetworkLog.failure(request, error: error, elapsed: ContinuousClock.now - start)
            throw error
        }
    }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

/// The only place networking code writes logs. URLs and error text are redacted first and
/// still logged with private interpolation, since hosts are personal data too.
enum NetworkLog {
    static let logger = Logger.finMusic("network")
    /// Tests only: gets each line as logged (already redacted).
    static let observer = Mutex<(@Sendable (String) -> Void)?>(nil)

    private static func observe(_ line: @autoclosure () -> String) {
        if let observer = observer.withLock({ $0 }) { observer(line()) }
    }

    /// Error statuses are logged at error level, so they show without debug logging.
    static func response(_ request: URLRequest, status: Int, elapsed: Duration) {
        observe("\(request.httpMethod ?? "GET") \(redactedURL(request)) -> \(status)")
        logger.log(level: status >= 400 ? .error : .debug, """
            \(request.httpMethod ?? "GET", privacy: .public) \
            \(redactedURL(request), privacy: .private) -> \(status, privacy: .public) \
            (\(elapsed.formatted(.units(allowed: [.milliseconds])), privacy: .public))
            """)
    }

    static func failure(_ request: URLRequest, error: any Error, elapsed: Duration) {
        let code = (error as? URLError)?.code.rawValue ?? 0
        observe("\(request.httpMethod ?? "GET") \(redactedURL(request)) failed: URLError \(code) \(Redactor.redact(String(describing: error)))")
        logger.error("""
            \(request.httpMethod ?? "GET", privacy: .public) \
            \(redactedURL(request), privacy: .private) failed: URLError \(code, privacy: .public) \
            \(Redactor.redact(String(describing: error)), privacy: .private) \
            (\(elapsed.formatted(.units(allowed: [.milliseconds])), privacy: .public))
            """)
    }

    /// A request its client gave up before any answer (e.g. the player closed the stream).
    static func cancelled(_ request: URLRequest, elapsed: Duration) {
        observe("\(request.httpMethod ?? "GET") \(redactedURL(request)) cancelled")
        logger.debug("""
            \(request.httpMethod ?? "GET", privacy: .public) \
            \(redactedURL(request), privacy: .private) cancelled \
            (\(elapsed.formatted(.units(allowed: [.milliseconds])), privacy: .public))
            """)
    }

    private static func redactedURL(_ request: URLRequest) -> String {
        request.url.map(Redactor.redact) ?? "<no URL>"
    }
}
