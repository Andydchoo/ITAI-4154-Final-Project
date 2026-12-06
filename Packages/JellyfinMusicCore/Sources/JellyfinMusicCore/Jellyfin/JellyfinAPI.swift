import Foundation

/// How this app identifies itself in the `Authorization: MediaBrowser …` header.
struct ClientIdentity: Sendable, Equatable {
    var client: String
    var device: String
    var deviceID: String
    var version: String

    init(client: String = "FinMusic", device: String, deviceID: String, version: String) {
        self.client = client
        self.device = device
        self.deviceID = deviceID
        self.version = version
    }
}

/// What `/System/Info/Public` says about a server.
public struct PublicServerInfo: Equatable, Sendable {
    /// Normalized server `Id` (see `JellyfinID.normalize`).
    public let id: String
    public let name: String
    public let version: String

    /// The server runs a release newer than the one FinMusic was tested with.
    public var isNewerThanTested: Bool { ServerVersion(version)?.isNewerThanTested ?? false }
}

public struct AuthenticatedUser: Codable, Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// The result of a successful sign-in. Holds the token, so it is never persisted or logged.
struct AuthenticationGrant: Sendable {
    let token: String
    let serverID: String
    let user: AuthenticatedUser
}

/// Typed client for the Jellyfin endpoints FinMusic uses. Stateless; every call
/// names the alias it goes to. All methods throw `ConnectionError`.
///
/// Credentials and tokens are attached only after `TransportPolicy` allowed the alias.
/// Checking that the alias belongs to the expected server is the caller's job
/// (`ServerAccounts`), because it needs the stored `ServerId`.
struct JellyfinAPI: Sendable {
    let transport: any HTTPTransport
    let identity: ClientIdentity

    static let probeTimeout: TimeInterval = 8

    /// `GET /System/Info/Public`. Sends no credentials and no device details.
    ///
    /// Jellyfin answers this without signing in, so a 401 or 403 comes from something in
    /// front of it (a proxy login, a router) and counts as "not Jellyfin", like a 404, a web
    /// page, a missing `Id` or version, a product other than Jellyfin (`ProductName` is
    /// "Jellyfin Server" in Jellyfin's source) or a version below 10 (an Emby server).
    func publicInfo(at alias: ServerAlias) async throws -> PublicServerInfo {
        var request = URLRequest(url: alias.url.appending(path: "System/Info/Public"))
        request.timeoutInterval = Self.probeTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await perform(request)
        switch response.statusCode {
        case 200: break
        case 401, 403, 404: throw ConnectionError.notJellyfin
        default: try Self.checkStatus(response.statusCode, unauthorized: .accessDenied)
        }
        guard let dto = try? JellyfinDecoding.makeDecoder().decode(PublicSystemInfoDTO.self, from: data),
              let id = dto.id.map(JellyfinID.normalize), !id.isEmpty,
              dto.productName.map({ $0.localizedCaseInsensitiveContains("Jellyfin") }) ?? true,
              let version = dto.version, let parsed = ServerVersion(version), parsed.isJellyfinNumbering
        else { throw ConnectionError.notJellyfin }
        guard parsed >= .minimumSupported else {
            throw ConnectionError.unsupportedServerVersion(version)
        }
        return PublicServerInfo(id: id, name: dto.serverName ?? "Jellyfin", version: version)
    }

    /// `POST /Users/AuthenticateByName`.
    func authenticate(at alias: ServerAlias, username: String, password: String) async throws -> AuthenticationGrant {
        var request = try authorizedRequest(alias, path: "Users/AuthenticateByName", token: nil)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(AuthenticateByNameDTO(username: username, password: password))
        let (data, response) = try await perform(request)
        try Self.checkStatus(response.statusCode, unauthorized: .invalidCredentials)
        guard let dto = try? JellyfinDecoding.makeDecoder().decode(AuthenticationResultDTO.self, from: data),
              let token = dto.accessToken, !token.isEmpty,
              let serverID = dto.serverID.map(JellyfinID.normalize), !serverID.isEmpty,
              let user = dto.user
        else { throw ConnectionError.invalidResponse }
        return AuthenticationGrant(
            token: token,
            serverID: serverID,
            user: AuthenticatedUser(id: user.id, name: user.name ?? username)
        )
    }

    /// `GET /Users/Me`: the read-only probe that a stored token still works.
    func currentUser(at alias: ServerAlias, token: String) async throws -> AuthenticatedUser {
        let request = try authorizedRequest(alias, path: "Users/Me", token: token)
        let (data, response) = try await perform(request)
        try Self.checkStatus(response.statusCode, unauthorized: .sessionExpired)
        guard let dto = try? JellyfinDecoding.makeDecoder().decode(UserDTO.self, from: data) else {
            throw ConnectionError.invalidResponse
        }
        return AuthenticatedUser(id: dto.id, name: dto.name ?? "")
    }

    /// `GET /Items?IncludeItemTypes=Audio&Recursive=true&Limit=0`: number of songs visible
    /// to the user, without downloading any items.
    func songCount(at alias: ServerAlias, token: String, userID: String) async throws -> Int {
        var request = try authorizedRequest(alias, path: "Items", token: token)
        request.url?.append(queryItems: [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "Limit", value: "0"),
        ])
        let (data, response) = try await perform(request)
        try Self.checkStatus(response.statusCode, unauthorized: .sessionExpired)
        guard let dto = try? JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: data) else {
            throw ConnectionError.invalidResponse
        }
        return dto.totalRecordCount ?? dto.items.count
    }

    /// Authorized read-only `GET` of a JSON endpoint, e.g. `/Items` for library sync. Also
    /// returns the server's clock from the HTTP `Date` header, when present.
    func get(
        at alias: ServerAlias, token: String, path: String, query: [URLQueryItem]
    ) async throws -> (data: Data, serverDate: Date?) {
        var request = try authorizedRequest(alias, path: path, token: token)
        if !query.isEmpty {
            request.url?.append(queryItems: query)
        }
        let (data, response) = try await perform(request)
        try Self.checkStatus(response.statusCode, unauthorized: .sessionExpired)
        return (data, response.value(forHTTPHeaderField: "Date").flatMap(Self.parseHTTPDate))
    }

    /// An authorized request with any method, e.g. a favorite or playlist change. Returns the
    /// body and status of a 2xx answer. 401 is `unauthorized` (the session, unless the caller
    /// knows the endpoint uses 401 for a missing permission), 403 `accessDenied`, others
    /// `serverError(status)`.
    func send(
        _ method: String, at alias: ServerAlias, token: String, path: String, query: [URLQueryItem] = [],
        body: Data? = nil, unauthorized: ConnectionError = .sessionExpired
    ) async throws -> (data: Data, status: Int) {
        var request = try authorizedRequest(alias, path: path, token: token)
        request.httpMethod = method
        if !query.isEmpty {
            request.url?.append(queryItems: query)
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await perform(request)
        try Self.checkStatus(response.statusCode, unauthorized: unauthorized)
        return (data, response.statusCode)
    }

    /// RFC 9110 IMF-fixdate, e.g. `Tue, 21 Oct 2026 18:04:11 GMT`.
    static func parseHTTPDate(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: string)
    }

    /// `POST /Sessions/Logout`: ends this token's session on the server. An already invalid
    /// token (401) counts as signed out.
    func logout(at alias: ServerAlias, token: String) async throws {
        var request = try authorizedRequest(alias, path: "Sessions/Logout", token: token)
        request.httpMethod = "POST"
        let (_, response) = try await perform(request)
        if response.statusCode == 401 { return }
        try Self.checkStatus(response.statusCode, unauthorized: .sessionExpired)
    }

    // MARK: - Request plumbing

    /// Builds a request that carries the MediaBrowser header, after the transport policy
    /// allowed sending credentials to this alias.
    func authorizedRequest(_ alias: ServerAlias, path: String, token: String?) throws -> URLRequest {
        do {
            try TransportPolicy.check(url: alias.url, allowsInsecureHTTP: alias.allowsInsecureHTTP)
        } catch {
            throw ConnectionError.insecureTransport(error)
        }
        var request = URLRequest(url: alias.url.appending(path: path))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(authorizationHeader(token: token), forHTTPHeaderField: "Authorization")
        return request
    }

    func authorizationHeader(token: String?) -> String {
        var fields = [
            ("Client", identity.client),
            ("Device", identity.device),
            ("DeviceId", identity.deviceID),
            ("Version", identity.version),
        ]
        if let token {
            fields.append(("Token", token))
        }
        return "MediaBrowser " + fields.map { "\($0)=\"\(Self.headerValue($1))\"" }.joined(separator: ", ")
    }

    /// Percent-encodes everything except unreserved characters, like jellyfin-web's
    /// `encodeURIComponent`, so quotes and commas can't break the header.
    private static func headerValue(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let result: (Data, HTTPURLResponse)
        do {
            result = try await transport.send(request)
        } catch {
            throw ConnectionError(error)
        }
        if (300..<400).contains(result.1.statusCode) {
            throw ConnectionError.redirected
        }
        return result
    }

    private static func checkStatus(_ status: Int, unauthorized: ConnectionError) throws {
        switch status {
        case 200..<300: return
        case 401: throw unauthorized
        case 403: throw ConnectionError.accessDenied
        default: throw ConnectionError.serverError(status)
        }
    }
}
