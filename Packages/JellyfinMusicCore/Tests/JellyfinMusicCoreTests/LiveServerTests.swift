import Foundation
import Testing
@testable import JellyfinMusicCore

/// Opt-in checks against a real Jellyfin server, run by `scripts/test-live.sh`.
///
/// Credentials come only from `JF_TEST_URL`, `JF_TEST_USER` and `JF_TEST_PASSWORD`
/// (optional: `JF_TEST_ALIAS_URL`, a second address of the same server). Without them these
/// tests are skipped. They only read, and sign in/out their own session. Nothing printed
/// here contains a token or password.
enum LiveEnvironment {
    static let env = ProcessInfo.processInfo.environment
    static let url = env["JF_TEST_URL"].flatMap { $0.isEmpty ? nil : $0 }
    static let user = env["JF_TEST_USER"].flatMap { $0.isEmpty ? nil : $0 }
    static let password = env["JF_TEST_PASSWORD"]
    static let aliasURL = env["JF_TEST_ALIAS_URL"].flatMap { $0.isEmpty ? nil : $0 }
    static let isConfigured = url != nil && user != nil && password != nil

    static func alias(_ address: String) throws -> ServerAlias {
        let url = try ServerURL.parse(address)
        return ServerAlias(url: url, allowsInsecureHTTP: TransportPolicy.canOptIntoInsecureHTTP(url))
    }

    /// Jellyfin revokes a device's previous token when that `DeviceId` signs in again, so
    /// suites that run concurrently need different device IDs.
    static func api(deviceID: String = "finmusic-live-tests") -> JellyfinAPI {
        JellyfinAPI(
            transport: URLSessionTransport(),
            identity: ClientIdentity(device: "FinMusic live tests", deviceID: deviceID, version: "0.0")
        )
    }
}

@Suite("Live Jellyfin server", .serialized, .enabled(if: LiveEnvironment.url != nil, "JF_TEST_URL not set"))
struct LiveServerTests {
    @Test func publicInfoAndSupportedVersion() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let info = try await LiveEnvironment.api().publicInfo(at: alias)
        #expect(info.id.count == 32)
        print("LIVE: server version \(info.version), product id length \(info.id.count)")
    }

    @Test(.enabled(if: LiveEnvironment.isConfigured, "JF_TEST_USER/JF_TEST_PASSWORD not set"))
    func unknownUserIsRejected() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        await #expect(throws: ConnectionError.invalidCredentials) {
            try await LiveEnvironment.api().authenticate(
                at: alias, username: "finmusic-no-such-user-\(UUID().uuidString.prefix(8))", password: "x"
            )
        }
    }

    /// Signs in, probes, records which legacy auth forms the server still accepts, signs
    /// out, and checks that the token stopped working.
    @Test(.enabled(if: LiveEnvironment.isConfigured, "JF_TEST_USER/JF_TEST_PASSWORD not set"))
    func signInProbeLegacyFormsAndLogout() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api()
        let info = try await api.publicInfo(at: alias)
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        var loggedOut = false
        do {
            #expect(grant.serverID == info.id, "sign-in ServerId matches /System/Info/Public Id")
            let me = try await api.currentUser(at: alias, token: grant.token)
            #expect(me.id == grant.user.id)
            let songs = try await api.songCount(at: alias, token: grant.token, userID: me.id)
            #expect(songs >= 0)

            let results = try await legacyAuthStatuses(alias: alias, token: grant.token)
            #expect(results["Authorization: MediaBrowser Token"] == 200)
            let summary = results.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            print("LIVE: songs=\(songs); /Users/Me status by auth form: \(summary)")

            try await api.logout(at: alias, token: grant.token)
            loggedOut = true
            await #expect(throws: ConnectionError.sessionExpired) {
                try await api.currentUser(at: alias, token: grant.token)
            }
        } catch {
            if !loggedOut { try? await api.logout(at: alias, token: grant.token) }
            throw error
        }
    }

    @Test(.enabled(if: LiveEnvironment.aliasURL != nil, "JF_TEST_ALIAS_URL not set"))
    func secondAliasHasSameServerID() async throws {
        let api = LiveEnvironment.api()
        let primary = try await api.publicInfo(at: try LiveEnvironment.alias(try #require(LiveEnvironment.url)))
        let second = try await api.publicInfo(at: try LiveEnvironment.alias(try #require(LiveEnvironment.aliasURL)))
        #expect(primary.id == second.id)
        print("LIVE: second alias verified (same ServerId)")
    }

    @Test(.enabled(if: LiveEnvironment.isConfigured, "JF_TEST_USER/JF_TEST_PASSWORD not set"))
    func accountsFlowRestoresAndSignsOut() async throws {
        let secrets = InMemorySecretStore()
        let store = InMemoryProfileStore()
        func make() throws -> ServerAccounts {
            try ServerAccounts(transport: URLSessionTransport(), secrets: secrets, profiles: store,
                               device: "FinMusic live tests", appVersion: "0.0")
        }
        let accounts = try make()
        let server = try await accounts.discover(address: try #require(LiveEnvironment.url), allowsInsecureHTTP: true)
        let profile = try await accounts.signIn(
            to: server, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        do {
            let relaunched = try make()
            let connection = try await relaunched.connect(serverID: profile.id)
            #expect(connection.user.id == profile.user?.id)
            try await relaunched.signOut(serverID: profile.id)
            #expect(try secrets.allKeys().filter { $0.hasPrefix(SecretKey.tokenPrefix) }.isEmpty)
        } catch {
            try? await accounts.signOut(serverID: profile.id, evenIfUnreachable: true)
            throw error
        }
    }

    /// `GET /Users/Me` with the token in each historic place. Read-only.
    private func legacyAuthStatuses(alias: ServerAlias, token: String) async throws -> [String: Int] {
        let transport = URLSessionTransport()
        let me = alias.url.appending(path: "Users/Me")
        let identity = #"MediaBrowser Client="FinMusic", Device="FinMusic live tests", DeviceId="finmusic-live-tests", Version="0.0""#
        var forms: [(String, URLRequest)] = []

        var mediaBrowser = URLRequest(url: me)
        mediaBrowser.setValue(identity + #", Token="\#(token)""#, forHTTPHeaderField: "Authorization")
        forms.append(("Authorization: MediaBrowser Token", mediaBrowser))

        var embyAuthorization = URLRequest(url: me)
        embyAuthorization.setValue(identity + #", Token="\#(token)""#, forHTTPHeaderField: "X-Emby-Authorization")
        forms.append(("X-Emby-Authorization", embyAuthorization))

        var embyToken = URLRequest(url: me)
        embyToken.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        forms.append(("X-Emby-Token", embyToken))

        var mediaBrowserToken = URLRequest(url: me)
        mediaBrowserToken.setValue(token, forHTTPHeaderField: "X-MediaBrowser-Token")
        forms.append(("X-MediaBrowser-Token", mediaBrowserToken))

        forms.append(("api_key query", URLRequest(url: me.appending(queryItems: [URLQueryItem(name: "api_key", value: token)]))))
        forms.append(("ApiKey query", URLRequest(url: me.appending(queryItems: [URLQueryItem(name: "ApiKey", value: token)]))))

        var results: [String: Int] = [:]
        for (name, request) in forms {
            try TransportPolicy.check(url: alias.url, allowsInsecureHTTP: alias.allowsInsecureHTTP)
            results[name] = try await transport.send(request).1.statusCode
        }
        return results
    }
}
