import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 17 (N4): what someone sees when adding a server FinMusic can't use. Every answer is
/// mocked by `FakeJellyfin`; no real server is contacted.
@Suite("Unknown-server errors")
struct UnknownServerErrorTests {
    static let other = "other.example.com:443"
    static let otherAddress = "https://other.example.com"

    private func discover(_ h: AccountsHarness, _ address: String, insecure: Bool = false) async throws -> DiscoveredServer {
        try await h.makeAccounts().discover(address: address, allowsInsecureHTTP: insecure)
    }

    @Test func publicPlainHTTPAsksForHTTPSWithoutSendingAnything() async throws {
        let h = AccountsHarness()
        await #expect(throws: ConnectionError.insecureTransport(.insecurePublicHost)) {
            try await discover(h, "http://music.example.com:8096", insecure: true)
        }
        #expect(h.fake.requests.isEmpty)
        let error = ConnectionError.insecureTransport(.insecurePublicHost)
        #expect(error.errorDescription == "This address needs HTTPS.")
        #expect(error.recoverySuggestion?.contains("only on your local network") == true)
        #expect(error.recoverySuggestion?.contains("https://") == true)
    }

    @Test func plainHTTPBlockedByIOSExplainsTheLocalNetworkRule() async throws {
        let h = AccountsHarness()
        h.fake.setBehavior("music.example.com:443", .fail(.appTransportSecurityRequiresSecureConnection))
        await #expect(throws: ConnectionError.blockedByATS) {
            try await discover(h, AccountsHarness.httpsA)
        }
        let error = ConnectionError.blockedByATS
        #expect(error.errorDescription == "iOS allows unencrypted http:// only on your local network.")
        #expect(error.recoverySuggestion?.contains("Tailscale Serve") == true)
    }

    /// A proxy login, a router page, a missing `Id` or version, another product and an Emby
    /// version are all "not Jellyfin" (an Emby server used to read "Jellyfin 4.8 is too old").
    @Test(arguments: [
        FakeJellyfin.Behavior.status(401),
        .status(403),
        .status(404),
        .body("<html>sign in to continue</html>"),
        .body(#"{"ServerName":"x","Version":"12.1.0","ProductName":"Jellyfin Server"}"#),
        .body(#"{"Id":"0123456789abcdef0123456789abcdef","ServerName":"x","ProductName":"Jellyfin Server"}"#),
        .body(#"{"Id":"0123456789abcdef0123456789abcdef","Version":"4.8.10.0","ProductName":"Emby Server"}"#),
        .body(#"{"Id":"0123456789abcdef0123456789abcdef","Version":"4.8.10.0"}"#),
        .body(#"{"Id":"0123456789abcdef0123456789abcdef","Version":"12.1.0","ProductName":"Other Server"}"#),
    ])
    func addressesThatArentJellyfin(_ behavior: FakeJellyfin.Behavior) async throws {
        let h = AccountsHarness()
        h.fake.setBehavior("music.example.com:443", behavior)
        await #expect(throws: ConnectionError.notJellyfin) {
            try await discover(h, AccountsHarness.httpsA)
        }
    }

    @Test func notJellyfinPointsAtTheAddressAndPort() throws {
        let error = ConnectionError.notJellyfin
        #expect(error.errorDescription == "No Jellyfin server answered at this address.")
        let suggestion = try #require(error.recoverySuggestion)
        #expect(suggestion.contains("8096"))
        #expect(suggestion.contains("8920"))
        #expect(suggestion.contains("subfolder"))
    }

    @Test func serverErrorsDuringTheCheckStayServerErrors() async throws {
        let h = AccountsHarness()
        h.fake.setBehavior("music.example.com:443", .status(503))
        await #expect(throws: ConnectionError.serverError(503)) {
            try await discover(h, AccountsHarness.httpsA)
        }
    }

    @Test(arguments: [URLError.Code.cannotConnectToHost, .cannotFindHost, .timedOut])
    func wrongPortOrNoAnswerMentionsThePort(_ code: URLError.Code) async throws {
        let h = AccountsHarness()
        h.fake.setBehavior("music.example.com:443", .fail(code))
        let error = await #expect(throws: ConnectionError.self) {
            try await discover(h, AccountsHarness.httpsA)
        }
        #expect(error?.recoverySuggestion?.contains("address and port") == true)
    }

    @Test func httpsOnAPlainPortSuggestsCheckingThePort() async throws {
        let h = AccountsHarness()
        h.fake.setBehavior("music.example.com:443", .fail(.secureConnectionFailed))
        await #expect(throws: ConnectionError.tlsFailure) {
            try await discover(h, AccountsHarness.httpsA)
        }
        #expect(ConnectionError.tlsFailure.recoverySuggestion == "Check that this port uses HTTPS and that iOS trusts its certificate.")
    }

    @Test func tooOldJellyfinNamesBothVersions() async throws {
        let h = AccountsHarness()
        h.fake.addServer(Self.other, .init(id: "0123456789abcdef0123456789abcdef", version: "10.8.13"))
        await #expect(throws: ConnectionError.unsupportedServerVersion("10.8.13")) {
            try await discover(h, Self.otherAddress)
        }
        let error = ConnectionError.unsupportedServerVersion("10.8.13")
        #expect(error.errorDescription == "This server runs Jellyfin 10.8.13. FinMusic needs 10.9.0 or newer.")
        #expect(error.recoverySuggestion == "Update Jellyfin to 10.9.0 or newer.")
    }

    @Test(arguments: ["12.1.0-rc1", "10.11.0", "12.1.0"])
    func versionsWithSuffixesAreAccepted(_ version: String) async throws {
        let h = AccountsHarness()
        h.fake.addServer(Self.other, .init(id: "0123456789abcdef0123456789abcdef", version: version))
        let server = try await discover(h, Self.otherAddress)
        #expect(server.info.version == version)
        #expect(server.info.isNewerThanTested == false)
    }

    @Test func newerReleasesAreFlaggedButAccepted() async throws {
        let h = AccountsHarness()
        h.fake.addServer(Self.other, .init(id: "0123456789abcdef0123456789abcdef", version: "13.0.0"))
        let server = try await discover(h, Self.otherAddress)
        #expect(server.info.isNewerThanTested)
    }

    @Test func versionParsingAndTheTestedRelease() throws {
        #expect(ServerVersion("12.1.0-rc1") == ServerVersion("12.1.0"))
        #expect(ServerVersion("10.9.") == nil)
        #expect(ServerVersion("") == nil)
        #expect(ServerVersion("v12") == nil)
        for newer in ["12.2.0", "13.0.0", "13"] {
            #expect(try #require(ServerVersion(newer)).isNewerThanTested, "\(newer)")
        }
        for tested in ["12.1.0", "12.1.9", "12.0.3", "10.9.0", "12"] {
            #expect(try #require(ServerVersion(tested)).isNewerThanTested == false, "\(tested)")
        }
    }

    @Test func wrongPasswordMentionsQuickConnect() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        let server = try await accounts.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        await #expect(throws: ConnectionError.invalidCredentials) {
            try await accounts.signIn(to: server, username: "listener", password: "123456")
        }
        let error = ConnectionError.invalidCredentials
        #expect(error.errorDescription == "Incorrect user name or password.")
        #expect(error.recoverySuggestion?.contains("Quick Connect") == true)
        #expect(error.recoverySuggestion?.contains("single sign-on") == true)
    }
}
