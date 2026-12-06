import Foundation
import Testing
@testable import JellyfinMusicCore

/// Two fictional servers: A has a LAN and an HTTPS alias, B is on another LAN address.
struct AccountsHarness {
    static let serverA = "a1b2c3d4e5f60718293a4b5c6d7e8f90"
    static let serverB = "0f9e8d7c6b5a49382716f5e4d3c2b1a0"
    static let lanA = "http://192.168.1.20:8096"
    static let httpsA = "https://music.example.com"
    static let lanB = "http://10.0.0.9:8096"
    static let password = "correct horse battery"

    let log = EventLog()
    let fake: FakeJellyfin
    let secrets: RecordingSecretStore
    let store = InMemoryProfileStore()

    init() {
        fake = FakeJellyfin(log: log)
        secrets = RecordingSecretStore(log: log)
        fake.addServer("192.168.1.20:8096", .init(id: Self.serverA, name: "Server A"))
        fake.addServer("music.example.com:443", .init(id: Self.serverA, name: "Server A"))
        fake.addServer("10.0.0.9:8096", .init(id: Self.serverB, name: "Server B"))
        fake.addAccount(.init(id: "user-1", name: "listener", password: Self.password))
        fake.addAccount(.init(id: "user-2", name: "other", password: Self.password))
    }

    func makeAccounts(
        localNetworkDenied: Bool = false, aliasPreferenceGrace: Duration = ServerAccounts.defaultAliasPreferenceGrace
    ) throws -> ServerAccounts {
        try ServerAccounts(
            transport: fake, secrets: secrets, profiles: store, device: "Test Device", appVersion: "1.0",
            localNetwork: FixedLocalNetworkProbe(denied: localNetworkDenied), aliasPreferenceGrace: aliasPreferenceGrace
        )
    }

    /// Adds server A through its HTTPS alias and signs in as "listener".
    @discardableResult
    func signInToA(_ accounts: ServerAccounts, address: String = httpsA, insecure: Bool = false) async throws -> ServerProfile {
        let server = try await accounts.discover(address: address, allowsInsecureHTTP: insecure)
        return try await accounts.signIn(to: server, username: "listener", password: Self.password)
    }

    func tokenKeys() throws -> [String] {
        try secrets.allKeys().filter { $0.hasPrefix("token.") }.sorted()
    }
}

@Suite("Server accounts: sign-in and session")
struct ServerAccountsSessionTests {
    @Test func signInStoresTokenOnlyInSecretStore() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        let profile = try await h.signInToA(accounts)

        #expect(profile.id == AccountsHarness.serverA)
        #expect(profile.user == AuthenticatedUser(id: "user-1", name: "listener"))
        #expect(try h.tokenKeys() == [SecretKey.token(serverID: AccountsHarness.serverA, userID: "user-1")])
        let registry = try #require(try h.store.load())
        #expect(registry.activeServerID == AccountsHarness.serverA)

        let token = try #require(h.fake.validTokens.first)
        let persisted = try JSONEncoder().encode(registry)
        #expect(!String(decoding: persisted, as: UTF8.self).contains(token))
    }

    @Test func publicInfoSendsNoCredentials() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        _ = try await accounts.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        #expect(h.fake.requests.count == 1)
        #expect(h.fake.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func signInSendsMediaBrowserHeaderWithoutToken() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        let signIn = try #require(h.fake.requests.first { $0.url?.path().hasSuffix("AuthenticateByName") == true })
        let header = try #require(signIn.value(forHTTPHeaderField: "Authorization"))
        #expect(header.hasPrefix("MediaBrowser Client=\"FinMusic\", Device=\"Test%20Device\", DeviceId=\""))
        #expect(header.contains("Version=\"1.0\""))
        #expect(!header.contains("Token="))
        #expect(signIn.httpMethod == "POST")
    }

    @Test func wrongPasswordIsInvalidCredentialsAndSavesNothing() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        let server = try await accounts.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        await #expect(throws: ConnectionError.invalidCredentials) {
            try await accounts.signIn(to: server, username: "listener", password: "wrong")
        }
        #expect(try h.tokenKeys().isEmpty)
        #expect(await accounts.registry.profiles.isEmpty)
    }

    @Test func sessionRestoresOnRelaunch() async throws {
        let h = AccountsHarness()
        try await h.signInToA(try h.makeAccounts())

        let relaunched = try h.makeAccounts()
        let connection = try await relaunched.connect(serverID: AccountsHarness.serverA)
        #expect(connection.user.name == "listener")
        #expect(connection.serverName == "Server A")
        #expect(try await relaunched.songCount(for: connection) == 4321)
        let me = try #require(h.fake.requests.last { $0.url?.path().hasSuffix("/Users/Me") == true })
        #expect(FakeJellyfin.token(in: me) != nil)
    }

    @Test func expiredTokenIsSessionExpiredAndKeepsProfile() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        h.fake.revokeAllTokens()

        await #expect(throws: ConnectionError.sessionExpired) {
            try await accounts.connect(serverID: AccountsHarness.serverA)
        }
        #expect(await accounts.registry.profile(AccountsHarness.serverA)?.user?.name == "listener")

        try await accounts.signIn(serverID: AccountsHarness.serverA, username: "listener", password: AccountsHarness.password)
        _ = try await accounts.connect(serverID: AccountsHarness.serverA)
    }

    @Test(arguments: [
        (URLError.Code.timedOut, ConnectionError.timedOut),
        (.notConnectedToInternet, .offline),
        (.cannotConnectToHost, .unreachable),
        (.serverCertificateUntrusted, .tlsFailure),
        (.appTransportSecurityRequiresSecureConnection, .blockedByATS),
    ])
    func mapsNetworkFailures(code: URLError.Code, expected: ConnectionError) async throws {
        let h = AccountsHarness()
        h.fake.setBehavior("music.example.com:443", .fail(code))
        let accounts = try h.makeAccounts()
        await #expect(throws: expected) {
            try await accounts.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        }
    }

    @Test func notJellyfinAndOldVersionsAreRejected() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        h.fake.setBehavior("music.example.com:443", .status(404))
        await #expect(throws: ConnectionError.notJellyfin) {
            try await accounts.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        }
        h.fake.setBehavior("music.example.com:443", .body("<html>router login</html>"))
        await #expect(throws: ConnectionError.notJellyfin) {
            try await accounts.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        }
        h.fake.addServer("old.example.com:443", .init(id: "0123456789abcdef0123456789abcdef", version: "10.8.13"))
        await #expect(throws: ConnectionError.unsupportedServerVersion("10.8.13")) {
            try await accounts.discover(address: "https://old.example.com", allowsInsecureHTTP: false)
        }
    }

    @Test func redirectsAreNotFollowed() async throws {
        let h = AccountsHarness()
        h.fake.setBehavior("music.example.com:443", .redirect)
        let accounts = try h.makeAccounts()
        await #expect(throws: ConnectionError.redirected) {
            try await accounts.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        }
    }

    @Test func localNetworkDenialIsReportedForPrivateHostsOnly() async throws {
        let h = AccountsHarness()
        h.fake.setBehavior("192.168.1.20:8096", .fail(.timedOut))
        h.fake.setBehavior("music.example.com:443", .fail(.timedOut))
        let accounts = try h.makeAccounts(localNetworkDenied: true)
        await #expect(throws: ConnectionError.localNetworkDenied) {
            try await accounts.discover(address: AccountsHarness.lanA, allowsInsecureHTTP: true)
        }
        await #expect(throws: ConnectionError.timedOut) {
            try await accounts.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        }
    }

    @Test func deviceIDIsCreatedOnceAndReused() throws {
        let h = AccountsHarness()
        _ = try h.makeAccounts()
        let first = try #require(try h.secrets.string(forKey: SecretKey.deviceID))
        _ = try h.makeAccounts()
        #expect(try h.secrets.string(forKey: SecretKey.deviceID) == first)
        #expect(first.count == 32)
    }
}

@Suite("Server accounts: aliases and identity")
struct ServerAccountsAliasTests {
    @Test func addingAliasOfAnotherServerFails() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        await #expect(throws: ConnectionError.serverMismatch) {
            try await accounts.addAlias(address: AccountsHarness.lanB, allowsInsecureHTTP: true, to: AccountsHarness.serverA)
        }
        #expect(await accounts.registry.profile(AccountsHarness.serverA)?.aliases.count == 1)
    }

    @Test func aServerThatIsntSetUpIsAnUnknownServer() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        await #expect(throws: ConnectionError.unknownServer) {
            try await accounts.signIn(serverID: AccountsHarness.serverA, username: "listener", password: AccountsHarness.password)
        }
        // The address answers as server A, which was never added (or was removed meanwhile).
        await #expect(throws: ConnectionError.unknownServer) {
            try await accounts.addAlias(address: AccountsHarness.httpsA, allowsInsecureHTTP: false, to: AccountsHarness.serverA)
        }
        #expect(await accounts.registry.profiles.isEmpty)
    }

    @Test func addingAliasOfSameServerSucceeds() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        let profile = try await accounts.addAlias(
            address: AccountsHarness.lanA, allowsInsecureHTTP: true, to: AccountsHarness.serverA
        )
        #expect(profile.aliases.map(\.url.absoluteString) == [AccountsHarness.httpsA, AccountsHarness.lanA])
        #expect(profile.aliases[1].allowsInsecureHTTP)
    }

    @Test func mismatchedAliasNeverReceivesToken() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts, address: AccountsHarness.lanA, insecure: true)
        try await accounts.addAlias(address: AccountsHarness.httpsA, allowsInsecureHTTP: false, to: AccountsHarness.serverA)

        // The LAN address now points at a different server (e.g. DHCP handed it to another box).
        h.fake.addServer("192.168.1.20:8096", .init(id: AccountsHarness.serverB))
        let before = h.fake.requests.count
        let connection = try await accounts.connect(serverID: AccountsHarness.serverA)
        #expect(connection.alias.url.absoluteString == AccountsHarness.httpsA)
        let authorizedAfter = h.fake.requests.dropFirst(before)
            .filter { $0.value(forHTTPHeaderField: "Authorization") != nil }
            .compactMap(FakeJellyfin.hostPort)
        #expect(Set(authorizedAfter) == ["music.example.com:443"])

        // With the HTTPS alias down too, nothing is sent and the mismatch is reported.
        h.fake.setBehavior("music.example.com:443", .fail(.timedOut))
        let before2 = h.fake.requests.count
        await #expect(throws: ConnectionError.serverMismatch) {
            try await accounts.connect(serverID: AccountsHarness.serverA)
        }
        #expect(h.fake.requests.dropFirst(before2).allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    @Test func signInAnsweringWithOtherServerIDIsRejected() async throws {
        let h = AccountsHarness()
        h.fake.addServer("music.example.com:443", .init(id: AccountsHarness.serverA, authServerID: AccountsHarness.serverB))
        let accounts = try h.makeAccounts()
        await #expect(throws: ConnectionError.serverMismatch) {
            try await h.signInToA(accounts)
        }
        #expect(try h.tokenKeys().isEmpty)
        #expect(h.fake.validTokens.isEmpty, "the stray token is logged out")
    }

    @Test func serverIDsCompareNormalized() {
        #expect(JellyfinID.normalize("A1B2C3D4-E5F6-0718-293A-4B5C6D7E8F90") == AccountsHarness.serverA)
    }
}

@Suite("Server accounts: HTTP token policy")
struct ServerAccountsPolicyTests {
    @Test func plainHTTPToPublicHostIsRefusedBeforeAnyRequest() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        await #expect(throws: ConnectionError.insecureTransport(.insecurePublicHost)) {
            try await accounts.discover(address: "http://music.example.com", allowsInsecureHTTP: true)
        }
        await #expect(throws: ConnectionError.insecureTransport(.insecurePublicHost)) {
            try await accounts.discover(address: "http://host.tailnet.ts.net:8096", allowsInsecureHTTP: true)
        }
        #expect(h.fake.requests.isEmpty)
    }

    @Test func plainHTTPToPrivateHostNeedsOptIn() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        await #expect(throws: ConnectionError.insecureTransport(.insecureNotAllowed)) {
            try await accounts.discover(address: AccountsHarness.lanA, allowsInsecureHTTP: false)
        }
        #expect(h.fake.requests.isEmpty)
        try await h.signInToA(accounts, address: AccountsHarness.lanA, insecure: true)
    }

    @Test func apiRefusesTokenOverDisallowedHTTP() throws {
        let api = JellyfinAPI(
            transport: FakeJellyfin(),
            identity: ClientIdentity(device: "d", deviceID: "id", version: "1")
        )
        let publicHTTP = ServerAlias(url: URL(string: "http://music.example.com")!, allowsInsecureHTTP: true)
        let privateNoOptIn = ServerAlias(url: URL(string: AccountsHarness.lanA)!, allowsInsecureHTTP: false)
        #expect(throws: ConnectionError.insecureTransport(.insecurePublicHost)) {
            try api.authorizedRequest(publicHTTP, path: "Users/Me", token: "t")
        }
        #expect(throws: ConnectionError.insecureTransport(.insecureNotAllowed)) {
            try api.authorizedRequest(privateNoOptIn, path: "Users/Me", token: "t")
        }
    }

    @Test func storedAliasThatLosesEligibilityIsSkipped() async throws {
        // A profile saved with an opted-in LAN alias plus HTTPS; turning the opt-in off
        // (simulated by a stored registry) must keep tokens off the LAN alias.
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        try await accounts.addAlias(address: AccountsHarness.lanA, allowsInsecureHTTP: true, to: AccountsHarness.serverA)
        var registry = try #require(try h.store.load())
        registry.profiles[0].aliases[1].allowsInsecureHTTP = false
        try h.store.save(registry)

        let relaunched = try h.makeAccounts()
        let before = h.fake.requests.count
        _ = try await relaunched.connect(serverID: AccountsHarness.serverA)
        #expect(!h.fake.requests.dropFirst(before).contains { FakeJellyfin.hostPort($0) == "192.168.1.20:8096" })
    }
}

@Suite("Server accounts: choosing between verified addresses")
struct ServerAccountsAliasPreferenceTests {
    static let tailscaleA = "http://100.101.102.103:8096"

    /// Server A with its HTTPS, LAN and Tailscale addresses, signed in.
    private func threeAddresses() async throws -> (AccountsHarness, ServerAccounts) {
        let h = AccountsHarness()
        h.fake.addServer("100.101.102.103:8096", .init(id: AccountsHarness.serverA, name: "Server A"))
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        try await accounts.addAlias(address: AccountsHarness.lanA, allowsInsecureHTTP: true, to: AccountsHarness.serverA)
        try await accounts.addAlias(address: Self.tailscaleA, allowsInsecureHTTP: true, to: AccountsHarness.serverA)
        return (h, accounts)
    }

    @Test func theLocalAddressIsPreferredWhenSeveralAnswer() async throws {
        let (_, accounts) = try await threeAddresses()
        for _ in 0..<5 {
            let connection = try await accounts.connect(serverID: AccountsHarness.serverA)
            #expect(connection.alias.route == .localNetwork, "stable, not whichever answered first")
        }
    }

    @Test func aSlightlySlowerLocalAddressStillWins() async throws {
        let (h, accounts) = try await threeAddresses()
        h.fake.setBehavior("192.168.1.20:8096", .delay(.milliseconds(200)))
        let connection = try await accounts.connect(serverID: AccountsHarness.serverA)
        #expect(connection.alias.route == .localNetwork)
    }

    @Test func awayFromHomeTailscaleIsUsedWithoutWaitingForTheLocalAddress() async throws {
        let (h, accounts) = try await threeAddresses()
        // Away from home: the LAN answers only after 60 s, far longer than the bound below (if
        // the code waited for it, it would also win on preference). The bound only has to tell
        // "the grace period" (1.5 s, about 1.6 s alone) from "waited for the LAN" (60 s): inside
        // the whole package suite this took 4.6 to 5.0 s, and once more than 5 s (Phase 34).
        h.fake.setBehavior("192.168.1.20:8096", .delay(.seconds(60)))
        let started = ContinuousClock.now
        let connection = try await accounts.connect(serverID: AccountsHarness.serverA)
        #expect(connection.alias.route == .tailscale, "preferred over the public HTTPS address")
        #expect(ContinuousClock.now - started < .seconds(20), "waits only the grace period for the LAN, not for its answer")
    }

    // MARK: An address the user chose (Phase 30)

    /// Server A's saved address of that kind.
    private func address(_ route: NetworkRoute, of accounts: ServerAccounts) async throws -> ServerAlias {
        let profile = try #require(await accounts.registry.profile(AccountsHarness.serverA))
        return try #require(profile.aliases.first { $0.route == route })
    }

    @Test func aChosenAddressIsUsedAlthoughAMorePreferredOneAnswers() async throws {
        let (_, accounts) = try await threeAddresses()
        let tailscale = try await address(.tailscale, of: accounts)
        try await accounts.setPreferredAlias(tailscale.id, for: AccountsHarness.serverA)
        for _ in 0..<5 {
            let connection = try await accounts.connect(serverID: AccountsHarness.serverA)
            #expect(connection.alias.id == tailscale.id, "at home with Tailscale on: the choice, not the local network")
        }
    }

    @Test func aSlightlySlowerChosenAddressStillWins() async throws {
        let (h, accounts) = try await threeAddresses()
        let tailscale = try await address(.tailscale, of: accounts)
        try await accounts.setPreferredAlias(tailscale.id, for: AccountsHarness.serverA)
        h.fake.setBehavior("100.101.102.103:8096", .delay(.milliseconds(200)))
        let connection = try await accounts.connect(serverID: AccountsHarness.serverA)
        #expect(connection.alias.id == tailscale.id)
    }

    @Test func aChosenAddressThatAnswersIsntKeptWaitingForTheOthers() async throws {
        let (h, accounts) = try await threeAddresses()
        let tailscale = try await address(.tailscale, of: accounts)
        try await accounts.setPreferredAlias(tailscale.id, for: AccountsHarness.serverA)
        // On cellular the home address never answers. With a grace this long, waiting for
        // it would show.
        let patient = try h.makeAccounts(aliasPreferenceGrace: .seconds(20))
        h.fake.setBehavior("192.168.1.20:8096", .delay(.seconds(30)))
        let started = ContinuousClock.now
        let connection = try await patient.connect(serverID: AccountsHarness.serverA)
        #expect(connection.alias.id == tailscale.id)
        #expect(ContinuousClock.now - started < .seconds(10), "no grace period for a less preferred address")
    }

    @Test func aChosenAddressThatDoesntAnswerGivesWayToTheUsualOrder() async throws {
        let (h, accounts) = try await threeAddresses()
        let tailscale = try await address(.tailscale, of: accounts)
        try await accounts.setPreferredAlias(tailscale.id, for: AccountsHarness.serverA)

        h.fake.setBehavior("100.101.102.103:8096", .fail(.cannotConnectToHost))
        #expect(try await accounts.connect(serverID: AccountsHarness.serverA).alias.route == .localNetwork)
        h.fake.setBehavior("192.168.1.20:8096", .fail(.cannotConnectToHost))
        #expect(try await accounts.connect(serverID: AccountsHarness.serverA).alias.route == .internet)

        // The choice is kept: it is used again as soon as it answers.
        h.fake.setBehavior("100.101.102.103:8096", .normal)
        h.fake.setBehavior("192.168.1.20:8096", .normal)
        #expect(try await accounts.connect(serverID: AccountsHarness.serverA).alias.id == tailscale.id)
        #expect(await accounts.registry.profile(AccountsHarness.serverA)?.preferredAliasID == tailscale.id)
    }

    @Test func aChosenAddressThatIsAnotherServerGetsNoTokenAndGivesWay() async throws {
        let (h, accounts) = try await threeAddresses()
        let tailscale = try await address(.tailscale, of: accounts)
        try await accounts.setPreferredAlias(tailscale.id, for: AccountsHarness.serverA)
        // The address now belongs to another machine.
        h.fake.addServer("100.101.102.103:8096", .init(id: AccountsHarness.serverB, name: "Server B"))
        let before = h.fake.requests.count
        let connection = try await accounts.connect(serverID: AccountsHarness.serverA)
        #expect(connection.alias.route == .localNetwork)
        #expect(!h.fake.requests.dropFirst(before).contains {
            FakeJellyfin.hostPort($0) == "100.101.102.103:8096" && $0.value(forHTTPHeaderField: "Authorization") != nil
        }, "a choice doesn't replace the ServerId check")
    }

    @Test func theChoiceIsSavedWithTheServerAndGoesWithItsAddress() async throws {
        let (h, accounts) = try await threeAddresses()
        let tailscale = try await address(.tailscale, of: accounts)
        try await accounts.setPreferredAlias(tailscale.id, for: AccountsHarness.serverA)

        let relaunched = try h.makeAccounts()
        #expect(await relaunched.registry.profile(AccountsHarness.serverA)?.preferredAliasID == tailscale.id)
        #expect(try await relaunched.connect(serverID: AccountsHarness.serverA).alias.id == tailscale.id)

        // Only one of the server's own addresses can be chosen.
        try await relaunched.setPreferredAlias(UUID(), for: AccountsHarness.serverA)
        #expect(await relaunched.registry.profile(AccountsHarness.serverA)?.preferredAliasID == tailscale.id)
        await #expect(throws: ConnectionError.unknownServer) {
            try await relaunched.setPreferredAlias(tailscale.id, for: AccountsHarness.serverB)
        }

        // Back to Automatic: the usual order again.
        try await relaunched.setPreferredAlias(nil, for: AccountsHarness.serverA)
        #expect(try await relaunched.connect(serverID: AccountsHarness.serverA).alias.route == .localNetwork)

        // A chosen address that is removed takes the choice with it.
        try await relaunched.setPreferredAlias(tailscale.id, for: AccountsHarness.serverA)
        try await relaunched.removeAlias(tailscale.id, from: AccountsHarness.serverA)
        #expect(await relaunched.registry.profile(AccountsHarness.serverA)?.preferredAliasID == nil)
        #expect(try h.makeAccounts().savedRegistry.profile(AccountsHarness.serverA)?.preferredAliasID == nil, "saved")
    }

    @Test func routesComeFromTheHost() {
        func route(_ address: String) -> NetworkRoute { ServerAlias(url: URL(string: address)!).route }
        #expect(route("http://192.168.1.20:8096") == .localNetwork)
        #expect(route("http://10.0.0.9") == .localNetwork)
        #expect(route("http://nas.local:8096") == .localNetwork)
        #expect(route("http://100.101.102.103:8096") == .tailscale)
        #expect(route("https://music.tailnet-name.ts.net") == .tailscale)
        #expect(route("https://music.example.com") == .internet)
    }
}

@Suite("Server accounts: sign-out, removal and isolation")
struct ServerAccountsIsolationTests {
    @Test func signOutEndsServerSessionBeforeDeletingToken() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        let key = SecretKey.token(serverID: AccountsHarness.serverA, userID: "user-1")

        try await accounts.signOut(serverID: AccountsHarness.serverA)

        let events = h.log.all
        let logout = try #require(events.firstIndex { $0.hasPrefix("server.logout") })
        let removal = try #require(events.firstIndex(of: "secrets.remove \(key)"))
        #expect(logout < removal)
        #expect(h.fake.validTokens.isEmpty)
        #expect(try h.tokenKeys().isEmpty)
        #expect(await accounts.registry.profile(AccountsHarness.serverA)?.user == nil)
    }

    @Test func signOutWhileUnreachableKeepsTokenUnlessForced() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        h.fake.setBehavior("music.example.com:443", .fail(.notConnectedToInternet))

        await #expect(throws: ConnectionError.offline) {
            try await accounts.signOut(serverID: AccountsHarness.serverA)
        }
        #expect(try h.tokenKeys().count == 1)

        try await accounts.signOut(serverID: AccountsHarness.serverA, evenIfUnreachable: true)
        #expect(try h.tokenKeys().isEmpty)
    }

    @Test func removingOneServerKeepsTheOther() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        let serverB = try await accounts.discover(address: AccountsHarness.lanB, allowsInsecureHTTP: true)
        try await accounts.signIn(to: serverB, username: "other", password: AccountsHarness.password)
        #expect(await accounts.registry.activeServerID == AccountsHarness.serverB)
        #expect(try h.tokenKeys().count == 2)

        try await accounts.remove(serverID: AccountsHarness.serverB)

        #expect(try h.tokenKeys() == [SecretKey.token(serverID: AccountsHarness.serverA, userID: "user-1")])
        let registry = await accounts.registry
        #expect(registry.profiles.map(\.id) == [AccountsHarness.serverA])
        #expect(registry.activeServerID == AccountsHarness.serverA)
        _ = try await accounts.connect(serverID: AccountsHarness.serverA)
        #expect(try h.secrets.string(forKey: SecretKey.deviceID) != nil)
    }

    @Test func switchingServersUsesEachServersOwnToken() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        let serverB = try await accounts.discover(address: AccountsHarness.lanB, allowsInsecureHTTP: true)
        try await accounts.signIn(to: serverB, username: "other", password: AccountsHarness.password)

        try await accounts.setActive(serverID: AccountsHarness.serverA)
        let a = try await accounts.connect(serverID: AccountsHarness.serverA)
        let b = try await accounts.connect(serverID: AccountsHarness.serverB)
        #expect(a.user.id == "user-1")
        #expect(b.user.id == "user-2")
        #expect(await accounts.registry.activeServerID == AccountsHarness.serverA)

        let tokensByHost = Dictionary(grouping: h.fake.requests.filter { $0.url?.path().hasSuffix("/Users/Me") == true },
                                      by: { FakeJellyfin.hostPort($0) ?? "" })
            .mapValues { Set($0.compactMap(FakeJellyfin.token)) }
        #expect(tokensByHost["music.example.com:443"]?.isDisjoint(with: tokensByHost["10.0.0.9:8096"] ?? []) == true)
    }

    @Test func signingInAsAnotherUserReplacesTheAccount() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        try await h.signInToA(accounts)
        try await accounts.signIn(serverID: AccountsHarness.serverA, username: "other", password: AccountsHarness.password)
        #expect(try h.tokenKeys() == [SecretKey.token(serverID: AccountsHarness.serverA, userID: "user-2")])
        #expect(await accounts.registry.profiles.count == 1)
    }

    @Test func orphanTokensAreRemovedAtStartup() throws {
        let h = AccountsHarness()
        try h.secrets.set("stale", forKey: "token.deadbeef.user-9")
        _ = try h.makeAccounts()
        #expect(try h.tokenKeys().isEmpty)
    }
}

@Suite("Persistence")
struct PersistenceTests {
    @Test func fileProfileStoreRoundTrips() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "FinMusicTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileProfileStore(fileURL: directory.appending(path: "JellyfinMusic/servers.json"))
        #expect(try store.load() == nil)

        let registry = ServerRegistry(
            profiles: [ServerProfile(id: AccountsHarness.serverA, name: "A", version: "12.1.0",
                                     aliases: [ServerAlias(url: URL(string: AccountsHarness.httpsA)!)],
                                     user: AuthenticatedUser(id: "user-1", name: "listener"))],
            activeServerID: AccountsHarness.serverA
        )
        try store.save(registry)
        #expect(try store.load() == registry)
    }

    @Test func aServerListSavedBeforeTheAddressChoiceReadsAsAutomatic() throws {
        // What Phase 29's build wrote: no `preferredAliasID`.
        let saved = """
            {"activeServerID":"\(AccountsHarness.serverA)","profiles":[{"id":"\(AccountsHarness.serverA)","name":"A",\
            "version":"12.1.0","user":{"id":"user-1","name":"listener"},"aliases":[\
            {"id":"6F1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D","url":"https://music.example.com","allowsInsecureHTTP":false}]}]}
            """
        let directory = FileManager.default.temporaryDirectory.appending(path: "FinMusicTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "JellyfinMusic/servers.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(saved.utf8).write(to: file)
        let store = FileProfileStore(fileURL: file)

        var registry = try #require(try store.load())
        #expect(registry.profiles[0].preferredAliasID == nil)
        #expect(registry.profiles[0].user?.name == "listener")

        registry.profiles[0].preferredAliasID = registry.profiles[0].aliases[0].id
        try store.save(registry)
        #expect(try store.load() == registry)
    }

    @Test func keychainItemsAreDeviceOnlyAfterFirstUnlockAndNotSynchronizable() throws {
        let store = KeychainSecretStore(service: "test")
        let attributes = store.addAttributes(forKey: "k", data: Data("v".utf8))
        let accessible = try #require(attributes[kSecAttrAccessible as String])
        #expect(CFEqual(accessible as CFTypeRef, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly))
        #expect(attributes[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(attributes[kSecUseDataProtectionKeychain as String] as? Bool == true)
        #expect(attributes[kSecAttrService as String] as? String == "test")
        #expect(store.baseQuery(forKey: "k")[kSecAttrSynchronizable as String] as? Bool == false)
    }

    @Test func serverVersionsCompareNumerically() throws {
        #expect(try #require(ServerVersion("10.10.0")) > ServerVersion.minimumSupported)
        #expect(try #require(ServerVersion("12.1.0")) > ServerVersion.minimumSupported)
        #expect(try #require(ServerVersion("10.8.13")) < ServerVersion.minimumSupported)
        #expect(ServerVersion("10.9") == ServerVersion("10.9.0"))
        #expect(ServerVersion("unknown") == nil)
    }
}
