import Foundation

/// A server found at an address the user typed, before signing in.
public struct DiscoveredServer: Equatable, Sendable {
    public let alias: ServerAlias
    public let info: PublicServerInfo
    /// Set when this server is already configured (one account per server).
    public let existingProfileID: String?
}

/// A verified, authenticated route to one server for the current account.
public struct ActiveConnection: Equatable, Sendable {
    public let serverID: String
    public let serverName: String
    public let serverVersion: String
    public let user: AuthenticatedUser
    public let alias: ServerAlias

    /// The account this connection belongs to.
    public var scope: LibraryScope { LibraryScope(serverID: serverID, userID: user.id) }
}

/// Owns server profiles and their tokens: adding servers, signing in and out, aliases,
/// and finding a verified alias before any credential leaves the device.
///
/// Invariants:
/// - Credentials or a token go only to an alias that passed `TransportPolicy` and, for an
///   existing profile, answered `/System/Info/Public` with the profile's `ServerId`.
/// - Tokens live only in the `SecretStore` (and in memory here), one per server, keyed by
///   server and user. Removing a server deletes only that server's token.
/// - Sign-out ends the session on the server before the local token is deleted.
public actor ServerAccounts {
    public private(set) var registry: ServerRegistry
    /// The registry as saved at launch (read in `init`), so the app knows the signed-in
    /// account from its first frame, before any `await`.
    public nonisolated let savedRegistry: ServerRegistry

    private let api: JellyfinAPI
    private let secrets: any SecretStore
    private let profiles: any ProfileStore
    private let localNetwork: any LocalNetworkProbe
    private var tokenCache: [String: String] = [:]

    public init(
        transport: any HTTPTransport,
        secrets: any SecretStore,
        profiles: any ProfileStore,
        device: String,
        appVersion: String,
        localNetwork: any LocalNetworkProbe = NoLocalNetworkProbe(),
        aliasPreferenceGrace: Duration = ServerAccounts.defaultAliasPreferenceGrace
    ) throws {
        self.aliasPreferenceGrace = aliasPreferenceGrace
        let deviceID = try Self.loadOrCreateDeviceID(in: secrets)
        let registry = try profiles.load() ?? ServerRegistry()
        try Self.removeOrphanTokens(in: secrets, keeping: registry)
        self.registry = registry
        self.savedRegistry = registry
        self.api = JellyfinAPI(
            transport: transport,
            identity: ClientIdentity(device: device, deviceID: deviceID, version: appVersion)
        )
        self.secrets = secrets
        self.profiles = profiles
        self.localNetwork = localNetwork
    }

    // MARK: - Adding a server

    /// Checks an address the user typed: valid URL, allowed transport, and a Jellyfin server
    /// that answers. Sends no credentials.
    public func discover(address: String, allowsInsecureHTTP: Bool) async throws -> DiscoveredServer {
        let alias = try Self.makeAlias(address: address, allowsInsecureHTTP: allowsInsecureHTTP)
        let info = try await probe(alias)
        return DiscoveredServer(alias: alias, info: info, existingProfileID: registry.profile(info.id)?.id)
    }

    /// Signs in at a discovered address and makes that server active. If the server already
    /// has a profile, its account is replaced (one account per server).
    @discardableResult
    public func signIn(to server: DiscoveredServer, username: String, password: String) async throws -> ServerProfile {
        let grant = try await authenticate(
            at: server.alias, expectedServerID: server.info.id, username: username, password: password
        )
        // Re-read after the await: the profile may have been added or removed meanwhile.
        var profile = registry.profile(server.info.id)
            ?? ServerProfile(id: server.info.id, name: server.info.name, version: server.info.version,
                             aliases: [], user: nil)
        if !profile.aliases.contains(where: { $0.url == server.alias.url }) {
            profile.aliases.append(server.alias)
        }
        profile.name = server.info.name
        profile.version = server.info.version
        try store(grant, in: &profile)
        registry.activeServerID = profile.id
        try persist()
        return profile
    }

    /// Signs in again to a configured server (expired session or after sign-out), through
    /// a verified alias.
    @discardableResult
    public func signIn(serverID: String, username: String, password: String) async throws -> ServerProfile {
        guard let profile = registry.profile(serverID) else { throw ConnectionError.unknownServer }
        let (alias, _) = try await resolveAlias(for: profile)
        let grant = try await authenticate(
            at: alias, expectedServerID: serverID, username: username, password: password
        )
        guard var latest = registry.profile(serverID) else {
            try? await api.logout(at: alias, token: grant.token)
            throw ConnectionError.unknownServer
        }
        try store(grant, in: &latest)
        try persist()
        return latest
    }

    // MARK: - Session

    /// Finds a verified alias and checks the stored token with `GET /Users/Me`.
    public func connect(serverID: String) async throws -> ActiveConnection {
        guard let profile = registry.profile(serverID), let user = profile.user, let key = profile.tokenKey,
              let token = try token(forKey: key)
        else { throw ConnectionError.sessionExpired }

        let (alias, info) = try await resolveAlias(for: profile)
        let current = try await api.currentUser(at: alias, token: token)
        guard JellyfinID.normalize(current.id) == JellyfinID.normalize(user.id) else {
            throw ConnectionError.invalidResponse
        }

        guard var latest = registry.profile(serverID), latest.tokenKey == key else {
            throw ConnectionError.notCurrentAccount
        }
        let refreshedUser = AuthenticatedUser(id: user.id, name: current.name.isEmpty ? user.name : current.name)
        if latest.user != refreshedUser || latest.name != info.name || latest.version != info.version {
            latest.user = refreshedUser
            latest.name = info.name
            latest.version = info.version
            upsert(latest)
            try persist()
        }
        return ActiveConnection(
            serverID: serverID, serverName: latest.name, serverVersion: latest.version,
            user: refreshedUser, alias: alias
        )
    }

    /// The alias and token for a connection, and the server's profile: the account must still
    /// be signed in and the alias must still belong to the server. Every client of a
    /// connection starts here, so a token never leaves for an alias the profile dropped.
    private func credentials(for connection: ActiveConnection) throws -> (alias: ServerAlias, token: String, profile: ServerProfile) {
        guard let profile = registry.profile(connection.serverID),
              profile.user?.id == connection.user.id,
              let alias = profile.aliases.first(where: { $0.id == connection.alias.id }),
              let key = profile.tokenKey, let token = try token(forKey: key)
        else { throw ConnectionError.sessionExpired }
        return (alias, token, profile)
    }

    /// Read-only probe: number of songs the account can see.
    public func songCount(for connection: ActiveConnection) async throws -> Int {
        let (alias, token, _) = try credentials(for: connection)
        return try await api.songCount(at: alias, token: token, userID: connection.user.id)
    }

    /// A library client for this connection's verified alias. The token stays in memory
    /// (inside the returned client) and is never written anywhere else.
    public func libraryClient(for connection: ActiveConnection) throws -> any LibraryClient {
        let (alias, token, _) = try credentials(for: connection)
        return JellyfinLibraryClient(api: api, alias: alias, token: token, userID: connection.user.id)
    }

    /// The Instant Mix client of this connection's verified alias (Phase 38), with the same checks
    /// as `libraryClient(for:)`. The token stays in memory inside the client.
    public func instantMixClient(for connection: ActiveConnection) throws -> any InstantMixClient {
        let (alias, token, _) = try credentials(for: connection)
        return JellyfinLibraryClient(api: api, alias: alias, token: token, userID: connection.user.id)
    }

    /// A stream client for this connection's verified alias, with the same checks as
    /// `libraryClient(for:)`: the alias must belong to the server's profile and the account
    /// must still be signed in. The token stays in memory inside the client.
    public func streamClient(for connection: ActiveConnection) throws -> any StreamClient {
        let (alias, token, profile) = try credentials(for: connection)
        return JellyfinStreamClient(api: api, alias: alias, token: token, serverIdentifier: profile.id)
    }

    /// A download source for this connection's verified alias, with the same checks as
    /// `streamClient(for:)`. The token stays in memory inside the source.
    public func downloadSource(for connection: ActiveConnection) throws -> any DownloadSource {
        let (alias, token, profile) = try credentials(for: connection)
        return JellyfinDownloadSource(api: api, alias: alias, token: token, userID: connection.user.id, serverID: profile.id)
    }

    /// A client for favorites, play reports and playlist edits on this connection's verified
    /// alias, with the same checks as `streamClient(for:)`. The token stays in memory inside it.
    public func personalClient(for connection: ActiveConnection) throws -> any PersonalClient {
        let (alias, token, profile) = try credentials(for: connection)
        return JellyfinPersonalClient(api: api, alias: alias, token: token,
                                      scope: LibraryScope(serverID: profile.id, userID: connection.user.id))
    }

    public func setActive(serverID: String) throws {
        guard registry.profile(serverID) != nil else { return }
        registry.activeServerID = serverID
        try persist()
    }

    /// Ends the session on the server, then deletes the local token. If the server can't be
    /// reached the error is thrown and nothing changes, unless `evenIfUnreachable` is set.
    public func signOut(serverID: String, evenIfUnreachable: Bool = false) async throws {
        guard let profile = registry.profile(serverID), let key = profile.tokenKey else { return }
        if let token = try token(forKey: key) {
            do {
                let (alias, _) = try await resolveAlias(for: profile)
                try await api.logout(at: alias, token: token)
            } catch {
                guard evenIfUnreachable else { throw ConnectionError(error) }
            }
        }
        try secrets.remove(forKey: key)
        tokenCache[key] = nil
        if var latest = registry.profile(serverID), latest.tokenKey == key {
            latest.user = nil
            upsert(latest)
            try persist()
        }
    }

    /// Signs out (see `signOut`) and deletes the profile. Other servers are untouched.
    public func remove(serverID: String, evenIfUnreachable: Bool = false) async throws {
        try await signOut(serverID: serverID, evenIfUnreachable: evenIfUnreachable)
        let prefix = SecretKey.token(serverID: serverID, userID: "")
        for key in try secrets.allKeys() where key.hasPrefix(prefix) {
            try secrets.remove(forKey: key)
            tokenCache[key] = nil
        }
        registry.profiles.removeAll { $0.id == serverID }
        if registry.activeServerID == serverID {
            registry.activeServerID = registry.profiles.first?.id
        }
        try persist()
    }

    // MARK: - Aliases

    /// Adds another address for a configured server. It must answer with the same `ServerId`.
    @discardableResult
    public func addAlias(address: String, allowsInsecureHTTP: Bool, to serverID: String) async throws -> ServerProfile {
        let alias = try Self.makeAlias(address: address, allowsInsecureHTTP: allowsInsecureHTTP)
        let info = try await probe(alias)
        guard info.id == serverID else { throw ConnectionError.serverMismatch }
        guard var profile = registry.profile(serverID) else { throw ConnectionError.unknownServer }
        if let index = profile.aliases.firstIndex(where: { $0.url == alias.url }) {
            profile.aliases[index].allowsInsecureHTTP = alias.allowsInsecureHTTP
        } else {
            profile.aliases.append(alias)
        }
        upsert(profile)
        try persist()
        return profile
    }

    /// The user's choice under "Connect Via": one of the server's own addresses, or nil for
    /// Automatic. An ID that isn't one of its addresses changes nothing.
    public func setPreferredAlias(_ aliasID: UUID?, for serverID: String) throws {
        guard var profile = registry.profile(serverID) else { throw ConnectionError.unknownServer }
        if let aliasID, !profile.aliases.contains(where: { $0.id == aliasID }) { return }
        guard profile.preferredAliasID != aliasID else { return }
        profile.preferredAliasID = aliasID
        upsert(profile)
        try persist()
    }

    /// Removes an address. The last address of a server can't be removed.
    public func removeAlias(_ aliasID: UUID, from serverID: String) throws {
        guard var profile = registry.profile(serverID), profile.aliases.count > 1 else { return }
        profile.aliases.removeAll { $0.id == aliasID }
        // A chosen address that is removed takes the choice with it: Automatic again.
        if profile.preferredAliasID == aliasID { profile.preferredAliasID = nil }
        upsert(profile)
        try persist()
    }

    // MARK: - Internals

    private static func makeAlias(address: String, allowsInsecureHTTP: Bool) throws -> ServerAlias {
        let url: URL
        do {
            url = try ServerURL.parse(address)
        } catch {
            throw ConnectionError.invalidURL(error)
        }
        let alias = ServerAlias(url: url, allowsInsecureHTTP: allowsInsecureHTTP && TransportPolicy.canOptIntoInsecureHTTP(url))
        // Refuse up front an address that could never receive credentials.
        do {
            try TransportPolicy.check(url: url, allowsInsecureHTTP: alias.allowsInsecureHTTP)
        } catch {
            throw ConnectionError.insecureTransport(error)
        }
        return alias
    }

    private func authenticate(
        at alias: ServerAlias, expectedServerID: String, username: String, password: String
    ) async throws -> AuthenticationGrant {
        let grant: AuthenticationGrant
        do {
            grant = try await api.authenticate(at: alias, username: username, password: password)
        } catch let error as ConnectionError {
            throw await diagnose(error, at: alias)
        }
        guard grant.serverID == expectedServerID else {
            try? await api.logout(at: alias, token: grant.token)
            throw ConnectionError.serverMismatch
        }
        return grant
    }

    private func probe(_ alias: ServerAlias) async throws -> PublicServerInfo {
        do {
            return try await api.publicInfo(at: alias)
        } catch let error as ConnectionError {
            throw await diagnose(error, at: alias)
        }
    }

    private enum AliasOutcome: Sendable {
        case verified(ServerAlias, PublicServerInfo)
        case failed([(index: Int, error: ConnectionError)])
    }

    /// After a verified alias, how long a more preferred one still being probed may take
    /// (e.g. the LAN address at home, when the Tailscale one answered first).
    public static let defaultAliasPreferenceGrace: Duration = .milliseconds(1_500)
    private let aliasPreferenceGrace: Duration

    /// Probes every eligible alias concurrently and returns a verified one (answering with the
    /// profile's `ServerId`): the most preferred one that answers within `aliasPreferenceGrace`
    /// of the first. Most preferred is the address the user chose (`preferredAliasID`), then
    /// the automatic order (`NetworkRoute.preference`: local network, then Tailscale, then
    /// internet). So a chosen address is used whenever it answers, at once and without the
    /// grace period; when it doesn't, the automatic order stands in for it, and the next
    /// call tries it again. Automatic is stable at home and moves to Tailscale away from it.
    /// A mismatching alias is never used, chosen or not.
    private func resolveAlias(for profile: ServerProfile) async throws -> (ServerAlias, PublicServerInfo) {
        var eligible: [ServerAlias] = []
        var policyError: ConnectionError?
        for alias in profile.aliases {
            do {
                try TransportPolicy.check(url: alias.url, allowsInsecureHTTP: alias.allowsInsecureHTTP)
                eligible.append(alias)
            } catch {
                policyError = policyError ?? .insecureTransport(error)
            }
        }
        guard !eligible.isEmpty else { throw policyError ?? ConnectionError.unreachable }

        let api = self.api
        let expectedID = profile.id
        let grace = aliasPreferenceGrace
        // Lower is preferred; the user's choice comes before every route.
        let preferences = eligible.map { $0.id == profile.preferredAliasID ? -1 : $0.route.preference }
        let outcome = await withTaskGroup(of: (Int, Result<PublicServerInfo, ConnectionError>).self) { group in
            for (index, alias) in eligible.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await api.publicInfo(at: alias)))
                    } catch {
                        return (index, .failure(ConnectionError(error)))
                    }
                }
            }
            var failures: [(index: Int, error: ConnectionError)] = []
            var best: (preference: Int, alias: ServerAlias, info: PublicServerInfo)?
            var remaining = Set(eligible.indices)
            var graceStarted = false
            results: for await (index, result) in group {
                guard index >= 0 else { break }  // The grace period ended.
                remaining.remove(index)
                switch result {
                case .success(let info) where info.id == expectedID:
                    let preference = preferences[index]
                    if best.map({ preference < $0.preference }) ?? true {
                        best = (preference, eligible[index], info)
                    }
                case .success:
                    failures.append((index, .serverMismatch))
                case .failure(let error):
                    failures.append((index, error))
                }
                guard let best else { continue }
                let pending = remaining.map { preferences[$0] }.min() ?? .max
                if best.preference <= pending { break results }
                if !graceStarted {
                    graceStarted = true
                    group.addTask {
                        try? await Task.sleep(for: grace)
                        return (-1, .failure(.cancelled))
                    }
                }
            }
            group.cancelAll()
            if let best { return AliasOutcome.verified(best.alias, best.info) }
            return .failed(failures)
        }

        switch outcome {
        case .verified(let alias, let info):
            return (alias, info)
        case .failed(let failures):
            let ordered = failures.sorted { $0.index < $1.index }
            if ordered.contains(where: { $0.error == .serverMismatch }) {
                throw ConnectionError.serverMismatch
            }
            guard let first = ordered.first else { throw ConnectionError.unreachable }
            throw await diagnose(first.error, at: eligible[first.index])
        }
    }

    /// Replaces a connectivity failure on a local-network host by `.localNetworkDenied` when
    /// iOS reports that permission as the cause.
    private func diagnose(_ error: ConnectionError, at alias: ServerAlias) async -> ConnectionError {
        guard error.isConnectivityFailure, let host = alias.url.host() else { return error }
        let kind = HostKind.classify(host)
        guard kind.isPrivate, kind != .loopback else { return error }
        let port = alias.url.port ?? (alias.isEncrypted ? 443 : 80)
        return await localNetwork.isDenied(host: host, port: port) ? .localNetworkDenied : error
    }

    private func store(_ grant: AuthenticationGrant, in profile: inout ServerProfile) throws {
        let previousKey = profile.tokenKey
        profile.user = grant.user
        guard let key = profile.tokenKey else { return }
        try secrets.set(grant.token, forKey: key)
        tokenCache[key] = grant.token
        if let previousKey, previousKey != key {
            try secrets.remove(forKey: previousKey)
            tokenCache[previousKey] = nil
        }
        upsert(profile)
    }

    private func token(forKey key: String) throws -> String? {
        if let cached = tokenCache[key] { return cached }
        let stored = try secrets.string(forKey: key)
        tokenCache[key] = stored
        return stored
    }

    private func upsert(_ profile: ServerProfile) {
        if let index = registry.profiles.firstIndex(where: { $0.id == profile.id }) {
            registry.profiles[index] = profile
        } else {
            registry.profiles.append(profile)
        }
    }

    private func persist() throws {
        try profiles.save(registry)
    }

    private static func loadOrCreateDeviceID(in secrets: any SecretStore) throws -> String {
        if let existing = try secrets.string(forKey: SecretKey.deviceID), !existing.isEmpty {
            return existing
        }
        let id = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        try secrets.set(id, forKey: SecretKey.deviceID)
        return id
    }

    /// Deletes tokens no profile refers to, e.g. left over from a reinstall (Keychain items
    /// outlive the app's files) or an interrupted removal.
    private static func removeOrphanTokens(in secrets: any SecretStore, keeping registry: ServerRegistry) throws {
        let valid = Set(registry.profiles.compactMap(\.tokenKey))
        for key in try secrets.allKeys() where key.hasPrefix(SecretKey.tokenPrefix) && !valid.contains(key) {
            try secrets.remove(forKey: key)
        }
    }
}
