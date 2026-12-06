import Foundation
import Synchronization
@testable import JellyfinMusicCore

/// Ordered log shared by fakes, to assert on the order of server calls and Keychain writes.
final class EventLog: Sendable {
    private let events = Mutex<[String]>([])

    func append(_ event: String) { events.withLock { $0.append(event) } }
    var all: [String] { events.withLock { $0 } }
}

/// An in-process stand-in for one or more Jellyfin servers, keyed by `host:port`.
/// Responses follow the shapes of Jellyfin 10.9+/12.x (PascalCase JSON).
final class FakeJellyfin: HTTPTransport {
    enum Behavior: Sendable {
        case normal
        case fail(URLError.Code)
        case status(Int)
        case body(String)
        case redirect
        /// Answers normally after a while (a slow or distant address).
        case delay(Duration)
    }

    struct Server: Sendable {
        var id: String
        var name = "Test Server"
        var version = "12.1.0"
        /// `ProductName` in `/System/Info/Public`; `nil` leaves the field out.
        var productName: String? = "Jellyfin Server"
        var behavior: Behavior = .normal
        /// Overrides the `ServerId` returned by sign-in, to simulate a misbehaving server.
        var authServerID: String?
    }

    struct Account: Sendable {
        var id: String
        var name: String
        var password: String
    }

    private struct State {
        var servers: [String: Server] = [:]
        var accounts: [String: Account] = [:]
        var validTokens: [String: String] = [:]  // token -> user id
        var requests: [URLRequest] = []
        var issued = 0
        var images: [String: Data] = [:]  // item id -> primary image
        var lyrics: [String: String] = [:]  // song id -> LyricDto JSON
    }

    private let state = Mutex(State())
    let log: EventLog

    init(log: EventLog = EventLog()) {
        self.log = log
    }

    func addServer(_ hostPort: String, _ server: Server) {
        state.withLock { $0.servers[hostPort] = server }
    }

    func setBehavior(_ hostPort: String, _ behavior: Behavior) {
        state.withLock { $0.servers[hostPort]?.behavior = behavior }
    }

    func addAccount(_ account: Account) {
        state.withLock { $0.accounts[account.name] = account }
    }

    func addImage(itemID: String, _ data: Data) {
        state.withLock { $0.images[itemID] = data }
    }

    func addLyrics(trackID: String, json: String) {
        state.withLock { $0.lyrics[trackID] = json }
    }

    func revokeAllTokens() {
        state.withLock { $0.validTokens.removeAll() }
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }
    var validTokens: Set<String> { state.withLock { Set($0.validTokens.keys) } }

    /// Requests that carried an `Authorization` header, by `host:port`.
    func authorizedHosts() -> Set<String> {
        Set(requests.filter { $0.value(forHTTPHeaderField: "Authorization") != nil }.compactMap(Self.hostPort))
    }

    static func hostPort(_ request: URLRequest) -> String? {
        guard let url = request.url, let host = url.host() else { return nil }
        return "\(host):\(url.port ?? (url.scheme == "https" ? 443 : 80))"
    }

    static func token(in request: URLRequest) -> String? {
        guard let header = request.value(forHTTPHeaderField: "Authorization"),
              let range = header.range(of: #"Token="([^"]*)""#, options: .regularExpression)
        else { return nil }
        return String(header[range].dropFirst(7).dropLast())
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        state.withLock { $0.requests.append(request) }
        guard let key = Self.hostPort(request), let url = request.url,
              let server = state.withLock({ $0.servers[key] })
        else { throw URLError(.cannotFindHost) }

        switch server.behavior {
        case .normal: break
        case .fail(let code): throw URLError(code)
        case .status(let status): return respond(url, status, "")
        case .body(let body): return respond(url, 200, body)
        case .redirect: return respond(url, 302, "")
        case .delay(let duration): try await Task.sleep(for: duration)
        }

        let path = url.path()
        if path.hasSuffix("/System/Info/Public") {
            let product = server.productName.map { #""ProductName":"\#($0)","# } ?? ""
            return respond(url, 200, """
                {"LocalAddress":"http://10.0.0.2:8096","ServerName":"\(server.name)","Version":"\(server.version)",\
                \(product)"OperatingSystem":"","Id":"\(server.id)","StartupWizardCompleted":true}
                """)
        }
        if path.hasSuffix("/Users/AuthenticateByName") {
            struct Body: Decodable { let Username: String; let Pw: String }
            guard let data = request.httpBody, let body = try? JSONDecoder().decode(Body.self, from: data),
                  let account = state.withLock({ $0.accounts[body.Username] }), account.password == body.Pw
            else { return respond(url, 401, "Error processing request.") }
            let token = state.withLock { state -> String in
                state.issued += 1
                let token = "tok-\(server.id.prefix(6))-\(state.issued)"
                state.validTokens[token] = account.id
                return token
            }
            log.append("server.signIn \(key)")
            return respond(url, 200, """
                {"User":{"Name":"\(account.name)","ServerId":"\(server.id)","Id":"\(account.id)","HasPassword":true},\
                "SessionInfo":{"Id":"s1"},"AccessToken":"\(token)","ServerId":"\(server.authServerID ?? server.id)"}
                """)
        }

        guard let token = Self.token(in: request),
              let userID = state.withLock({ $0.validTokens[token] })
        else { return respond(url, 401, "") }

        if path.hasSuffix("/Users/Me") {
            let name = state.withLock { $0.accounts.values.first { $0.id == userID }?.name } ?? "?"
            return respond(url, 200, #"{"Name":"\#(name)","Id":"\#(userID)"}"#)
        }
        if path.hasSuffix("/Sessions/Logout") {
            _ = state.withLock { $0.validTokens.removeValue(forKey: token) }
            log.append("server.logout \(token)")
            return respond(url, 204, "")
        }
        if path.hasSuffix("/Items") {
            return respond(url, 200, #"{"Items":[],"TotalRecordCount":4321,"StartIndex":0}"#)
        }
        if path.hasSuffix("/Images/Primary") {
            let components = path.split(separator: "/")
            let itemID = components.count >= 3 ? String(components[components.count - 3]) : ""
            guard let image = state.withLock({ $0.images[itemID] }) else { return respond(url, 404, "") }
            return (image, HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "image/jpeg"])!)
        }
        if path.hasSuffix("/Lyrics") {
            let components = path.split(separator: "/")
            let trackID = components.count >= 2 ? String(components[components.count - 2]) : ""
            guard let json = state.withLock({ $0.lyrics[trackID] }) else { return respond(url, 404, "") }
            return respond(url, 200, json)
        }
        return respond(url, 404, "")
    }

    private func respond(_ url: URL, _ status: Int, _ body: String) -> (Data, HTTPURLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }
}

/// Secret store that records writes and deletions in the shared log.
final class RecordingSecretStore: SecretStore {
    let inner = InMemorySecretStore()
    let log: EventLog

    init(log: EventLog) {
        self.log = log
    }

    func data(forKey key: String) throws -> Data? { try inner.data(forKey: key) }

    func set(_ data: Data, forKey key: String) throws {
        log.append("secrets.set \(key)")
        try inner.set(data, forKey: key)
    }

    func remove(forKey key: String) throws {
        log.append("secrets.remove \(key)")
        try inner.remove(forKey: key)
    }

    func allKeys() throws -> [String] { try inner.allKeys() }
}

struct FixedLocalNetworkProbe: LocalNetworkProbe {
    let denied: Bool
    func isDenied(host: String, port: Int) async -> Bool { denied }
}
