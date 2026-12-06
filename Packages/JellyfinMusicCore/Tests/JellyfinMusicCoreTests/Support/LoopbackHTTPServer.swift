import Foundation
import Network
import Synchronization

/// A tiny HTTP/1.1 file server on 127.0.0.1 (the download tests' server): byte ranges, an
/// optional required header (401 without it), 404s, and a request log.
final class LoopbackHTTPServer: Sendable {
    enum Behavior: Sendable {
        case normal
        case notFound
    }

    struct File: Sendable {
        var data: Data
        var contentType: String
        var behavior: Behavior = .normal
    }

    struct LoggedRequest: Sendable {
        let path: String
        let range: String?
        let authorization: String?
        let status: Int
    }

    private struct State {
        var files: [String: File] = [:]
        var log: [LoggedRequest] = []
        var requiredAuthorization: String?
    }

    private let state = Mutex(State())
    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopbackHTTPServer")

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the base URL.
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
        return URL(string: "http://127.0.0.1:\(port.rawValue)")!
    }

    func stop() { listener.cancel() }

    func serve(_ path: String, _ file: File) { state.withLock { $0.files[path] = file } }
    func requireAuthorization(_ value: String?) { state.withLock { $0.requiredAuthorization = value } }
    var log: [LoggedRequest] { state.withLock { $0.log } }

    // MARK: - Connection handling

    private func handle(_ connection: NWConnection) {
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
        let requestLine = lines.first?.split(separator: " ") ?? []
        let rawPath = requestLine.count > 1 ? String(requestLine[1]) : "/"
        let path = String(rawPath.split(separator: "?").first ?? "")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let isHead = requestLine.first == "HEAD"
        let (file, required) = state.withLock { ($0.files[path], $0.requiredAuthorization) }

        var status = 200
        var body = Data()
        var extra: [String] = []
        if let required, headers["authorization"] != required {
            status = 401
        } else if let file, case .normal = file.behavior {
            let total = file.data.count
            var range = 0..<total
            if let spec = headers["range"], let parsed = Self.parseRange(spec, total: total) {
                range = parsed
                status = 206
                extra.append("Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(total)")
            }
            body = file.data.subdata(in: range)
            extra.append("Content-Type: \(file.contentType)")
            extra.append("Accept-Ranges: bytes")
        } else {
            status = 404
        }
        state.withLock {
            $0.log.append(LoggedRequest(path: path, range: headers["range"], authorization: headers["authorization"], status: status))
        }
        let reason = [200: "OK", 206: "Partial Content", 401: "Unauthorized", 404: "Not Found"][status] ?? "Error"
        var head = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        head += extra.map { $0 + "\r\n" }.joined() + "\r\n"
        var payload = Data(head.utf8)
        if !isHead { payload.append(body) }
        connection.send(content: payload, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// `bytes=a-b`, `bytes=a-` or `bytes=-n`.
    static func parseRange(_ spec: String, total: Int) -> Range<Int>? {
        guard spec.hasPrefix("bytes="), total > 0 else { return nil }
        let parts = spec.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty, let suffix = Int(parts[1]) {
            return max(total - suffix, 0)..<total
        }
        guard let start = Int(parts[0]), start < total else { return nil }
        let end = parts[1].isEmpty ? total - 1 : min(Int(parts[1]) ?? total - 1, total - 1)
        return start..<(end + 1)
    }
}
