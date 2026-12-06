import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Accounts model")
@MainActor
struct AccountsModelTests {
    @Test func startsWithNoServer() async throws {
        let h = AccountsHarness()
        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        #expect(model.status == .noServer)
        #expect(model.activeProfile == nil)
    }

    @Test func signInConnectsAndProbesSongCount() async throws {
        let h = AccountsHarness()
        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        let server = try await model.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        try await model.signIn(to: server, username: "listener", password: AccountsHarness.password)

        guard case .connected(let connection, let songs) = model.status else {
            Issue.record("expected connected, got \(model.status)")
            return
        }
        #expect(connection.serverName == "Server A")
        #expect(songs == 4321)
        #expect(model.registry.profiles.count == 1)
    }

    /// The saved account is known from the first frame, before `start()`: the app shows it
    /// connecting and opens its saved library, instead of "No Server" and "Signed Out".
    @Test func relaunchKnowsTheSavedAccountBeforeStarting() async throws {
        let h = AccountsHarness()
        let profile = try await h.signInToA(try h.makeAccounts())

        let model = AccountsModel(accounts: try h.makeAccounts())
        #expect(model.status == .connecting(profile))
        #expect(model.activeProfile?.id == profile.id)
        #expect(model.libraryScope != nil)
        #expect(!model.isConnected)

        await model.start()
        #expect(model.connection != nil)
        #expect(model.libraryScope == LibraryScope(serverID: profile.id, userID: try #require(profile.user).id))
    }

    @Test func relaunchWithExpiredTokenShowsExpired() async throws {
        let h = AccountsHarness()
        try await h.signInToA(try h.makeAccounts())
        h.fake.revokeAllTokens()

        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        guard case .expired(let profile) = model.status else {
            Issue.record("expected expired, got \(model.status)")
            return
        }
        #expect(profile.user?.name == "listener")
    }

    @Test func unreachableServerShowsFailureAndKeepsSession() async throws {
        let h = AccountsHarness()
        try await h.signInToA(try h.makeAccounts())
        h.fake.setBehavior("music.example.com:443", .fail(.timedOut))

        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        guard case .failed(_, .timedOut) = model.status else {
            Issue.record("expected timed out, got \(model.status)")
            return
        }
        #expect(try h.tokenKeys().count == 1)

        h.fake.setBehavior("music.example.com:443", .normal)
        await model.connectActive()
        #expect(model.connection != nil)
    }

    /// Signed in at home (LAN) with a Tailscale address too.
    private func homeAndTailscale() async throws -> (AccountsHarness, AccountsModel) {
        let h = AccountsHarness()
        h.fake.addServer("100.101.102.103:8096", .init(id: AccountsHarness.serverA, name: "Server A"))
        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        let server = try await model.discover(address: AccountsHarness.lanA, allowsInsecureHTTP: true)
        try await model.signIn(to: server, username: "listener", password: AccountsHarness.password)
        try await model.addAlias(address: ServerAccountsAliasPreferenceTests.tailscaleA, allowsInsecureHTTP: true,
                                 to: AccountsHarness.serverA)
        return (h, model)
    }

    @Test func leavingHomeMovesToTailscaleAndSaysSo() async throws {
        let (h, model) = try await homeAndTailscale()
        #expect(model.connection?.alias.route == .localNetwork)
        #expect(model.addressChange == nil, "the first connection isn't a change")

        h.fake.setBehavior("192.168.1.20:8096", .fail(.cannotConnectToHost))
        await model.networkChanged()
        #expect(model.connection?.alias.route == .tailscale)
        #expect(model.addressChange?.alias.route == .tailscale)
        #expect(model.isConnected, "still connected: the library doesn't sync again")

        h.fake.setBehavior("192.168.1.20:8096", .normal)
        let away = model.addressChange
        await model.networkChanged()
        #expect(model.connection?.alias.route == .localNetwork, "back home: the LAN again")
        #expect(model.addressChange != away)
    }

    @Test func aNetworkChangeOnTheSameAddressChangesNothing() async throws {
        let (_, model) = try await homeAndTailscale()
        let before = model.connection
        await model.networkChanged()
        #expect(model.connection == before)
        #expect(model.addressChange == nil)
    }

    @Test func whenNothingAnswersTheConnectionIsKept() async throws {
        let (h, model) = try await homeAndTailscale()
        let before = model.connection
        h.fake.setBehavior("192.168.1.20:8096", .fail(.cannotConnectToHost))
        h.fake.setBehavior("100.101.102.103:8096", .fail(.cannotConnectToHost))
        await model.networkChanged()
        #expect(model.connection == before)
        #expect(model.addressChange == nil)
    }

    @Test func theNetworkReturningConnectsAfterAStartWithoutOne() async throws {
        let h = AccountsHarness()
        try await h.signInToA(try h.makeAccounts())
        h.fake.setBehavior("music.example.com:443", .fail(.timedOut))
        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        #expect(model.connection == nil)

        h.fake.setBehavior("music.example.com:443", .normal)
        await model.networkChanged()
        #expect(model.connection != nil)
        #expect(model.addressChange?.alias.route == .internet)
    }

    @Test func aStreamClientNamesTheKindOfItsAddressForTheLog() async throws {
        let (h, model) = try await homeAndTailscale()
        let scope = try #require(model.libraryScope)
        #expect(try await model.streamClient(for: scope, reverify: false).route == .localNetwork)
        h.fake.setBehavior("192.168.1.20:8096", .fail(.cannotConnectToHost))
        #expect(try await model.streamClient(for: scope, reverify: true).route == .tailscale)
    }

    // MARK: An address the user chose (Phase 30)

    private func tailscaleAddress(_ model: AccountsModel) throws -> ServerAlias {
        try #require(model.activeProfile?.aliases.first { $0.route == .tailscale })
    }

    @Test func choosingAnAddressMovesToItAndSaysSo() async throws {
        let (_, model) = try await homeAndTailscale()
        #expect(model.addressChoice == .automatic)
        let tailscale = try tailscaleAddress(model)

        try await model.setPreferredAddress(tailscale.id, for: AccountsHarness.serverA)
        #expect(model.connection?.alias.id == tailscale.id)
        #expect(model.addressChoice == .chosen)
        #expect(model.addressChange?.alias.id == tailscale.id)
        #expect(model.addressChange?.isFallback == false)
        #expect(model.isConnected, "the same account: the library doesn't sync again")

        // A network change at home keeps the choice.
        let chosen = model.addressChange
        await model.networkChanged()
        #expect(model.connection?.alias.id == tailscale.id)
        #expect(model.addressChange == chosen)

        try await model.setPreferredAddress(nil, for: AccountsHarness.serverA)
        #expect(model.connection?.alias.route == .localNetwork, "Automatic: the usual order again")
        #expect(model.addressChoice == .automatic)
    }

    @Test func aChosenAddressThatStopsAnsweringGivesWayAndComesBack() async throws {
        let (h, model) = try await homeAndTailscale()
        let tailscale = try tailscaleAddress(model)
        try await model.setPreferredAddress(tailscale.id, for: AccountsHarness.serverA)

        h.fake.setBehavior("100.101.102.103:8096", .fail(.cannotConnectToHost))
        await model.networkChanged()
        #expect(model.connection?.alias.route == .localNetwork, "another address of the same server, for now")
        #expect(model.addressChoice == .fallback(chosen: tailscale))
        #expect(model.addressChange?.isFallback == true)

        h.fake.setBehavior("100.101.102.103:8096", .normal)
        await model.networkChanged()
        #expect(model.connection?.alias.id == tailscale.id)
        #expect(model.addressChoice == .chosen)
        #expect(model.addressChange?.isFallback == false)
    }

    @Test func choosingAnAddressThatDoesntAnswerKeepsTheConnectionAndSaysSo() async throws {
        let (h, model) = try await homeAndTailscale()
        let tailscale = try tailscaleAddress(model)
        let before = model.connection
        h.fake.setBehavior("100.101.102.103:8096", .fail(.cannotConnectToHost))

        try await model.setPreferredAddress(tailscale.id, for: AccountsHarness.serverA)
        #expect(model.connection == before)
        #expect(model.activeProfile?.preferredAliasID == tailscale.id, "the choice is saved all the same")
        #expect(model.addressChoice == .fallback(chosen: tailscale))
        // Phase 27: the tap is answered although the connection stayed where it was.
        #expect(model.addressChange?.isFallback == true)
        #expect(model.addressChange?.alias.id == before?.alias.id)
    }

    /// Phase 27, R27-12: a tap on an address always says how it went, also when the
    /// connection is already on that address.
    @Test func choosingTheAddressInUseSaysItIsConnected() async throws {
        let (_, model) = try await homeAndTailscale()
        let home = try #require(model.connection?.alias)
        #expect(model.addressChange == nil)

        try await model.setPreferredAddress(home.id, for: AccountsHarness.serverA)
        #expect(model.connection?.alias.id == home.id)
        #expect(model.addressChoice == .chosen)
        #expect(model.addressChange?.alias.id == home.id)
        #expect(model.addressChange?.isFallback == false)

        // The same for Automatic: where the connection is now.
        let said = model.addressChange
        try await model.setPreferredAddress(nil, for: AccountsHarness.serverA)
        #expect(model.addressChoice == .automatic)
        #expect(model.addressChange != said)
        #expect(model.addressChange?.alias.id == home.id)
    }

    /// Phase 27, R27-14: opening the app says which address it connected through. Signing in
    /// and "Try Again" stay quiet, as before.
    @Test func aLaunchSaysWhichAddressItConnectedThrough() async throws {
        let (h, model) = try await homeAndTailscale()
        #expect(model.addressChange == nil, "signing in isn't a launch")

        let launched = AccountsModel(accounts: try h.makeAccounts())
        #expect(launched.addressChange == nil)
        await launched.start()
        #expect(launched.connection?.alias.route == .localNetwork)
        #expect(launched.addressChange?.alias.route == .localNetwork)
        #expect(launched.addressChange?.isFallback == false)

        // A launch without a network says nothing; nothing is connected.
        h.fake.setBehavior("192.168.1.20:8096", .fail(.cannotConnectToHost))
        h.fake.setBehavior("100.101.102.103:8096", .fail(.cannotConnectToHost))
        let offline = AccountsModel(accounts: try h.makeAccounts())
        await offline.start()
        #expect(offline.connection == nil)
        #expect(offline.addressChange == nil)
        h.fake.setBehavior("192.168.1.20:8096", .normal)
        await offline.connectActive()
        #expect(offline.connection != nil)
        #expect(offline.addressChange == nil, "\"Try Again\" isn't a launch")
    }

    @Test func startingWithAChosenAddressThatDoesntAnswerSaysSo() async throws {
        let (h, model) = try await homeAndTailscale()
        let tailscale = try tailscaleAddress(model)
        try await model.setPreferredAddress(tailscale.id, for: AccountsHarness.serverA)

        // A launch where the choice answers says where it connected (Phase 27; before, nothing).
        let launched = AccountsModel(accounts: try h.makeAccounts())
        await launched.start()
        #expect(launched.connection?.alias.id == tailscale.id)
        #expect(launched.addressChange?.alias.id == tailscale.id)
        #expect(launched.addressChange?.isFallback == false)

        h.fake.setBehavior("100.101.102.103:8096", .fail(.cannotConnectToHost))
        let relaunched = AccountsModel(accounts: try h.makeAccounts())
        await relaunched.start()
        #expect(relaunched.connection?.alias.route == .localNetwork)
        #expect(relaunched.addressChoice == .fallback(chosen: tailscale))
        #expect(relaunched.addressChange?.isFallback == true, "said once at launch, not only in Settings")
    }

    @Test func switchingAndSigningOut() async throws {
        let h = AccountsHarness()
        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        let a = try await model.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        try await model.signIn(to: a, username: "listener", password: AccountsHarness.password)
        let b = try await model.discover(address: AccountsHarness.lanB, allowsInsecureHTTP: true)
        try await model.signIn(to: b, username: "other", password: AccountsHarness.password)
        #expect(model.connection?.serverID == AccountsHarness.serverB)

        await model.switchTo(serverID: AccountsHarness.serverA)
        #expect(model.connection?.serverID == AccountsHarness.serverA)
        #expect(model.connection?.user.name == "listener")

        try await model.signOut(serverID: AccountsHarness.serverA)
        guard case .signedOut(let profile) = model.status else {
            Issue.record("expected signed out, got \(model.status)")
            return
        }
        #expect(profile.id == AccountsHarness.serverA)
        #expect(try h.tokenKeys() == [SecretKey.token(serverID: AccountsHarness.serverB, userID: "user-2")])

        try await model.remove(serverID: AccountsHarness.serverA)
        #expect(model.connection?.serverID == AccountsHarness.serverB)
    }

    @Test func unavailableStorage() async {
        let model = AccountsModel.unavailable()
        await model.start()
        #expect(model.status == .unavailable)
        await #expect(throws: ConnectionError.storageFailure) {
            try await model.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        }
        let scope = LibraryScope(serverID: AccountsHarness.serverA, userID: "user-1")
        await #expect(throws: ConnectionError.storageFailure) {
            _ = try await model.streamClient(for: scope, reverify: false)
        }
    }

    // MARK: - As the library source

    @Test func libraryScopeFollowsTheSignedInAccountEvenOffline() async throws {
        let h = AccountsHarness()
        try await h.signInToA(try h.makeAccounts())
        h.fake.setBehavior("music.example.com:443", .fail(.notConnectedToInternet))

        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()

        #expect(model.libraryScope == LibraryScope(serverID: AccountsHarness.serverA, userID: "user-1"))
        #expect(!model.isConnected)
        await #expect(throws: ConnectionError.self) {
            try await model.libraryClient(for: try #require(model.libraryScope))
        }
    }

    @Test func libraryClientUsesTheVerifiedAliasAndOnlyItsOwnScope() async throws {
        let h = AccountsHarness()
        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        let server = try await model.discover(address: AccountsHarness.httpsA, allowsInsecureHTTP: false)
        try await model.signIn(to: server, username: "listener", password: AccountsHarness.password)
        let scope = try #require(model.libraryScope)
        #expect(model.isConnected)

        let client = try await model.libraryClient(for: scope)
        let page = try await client.tracks(PageRequest(startIndex: 0, limit: 7), changedSince: nil)
        #expect(page.totalCount == 4321)
        let request = try #require(h.fake.requests.last)
        #expect(request.url?.host() == "music.example.com")
        #expect(request.url?.path() == "/Items")
        #expect(FakeJellyfin.token(in: request) != nil)
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
            .queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query["userId"] == "user-1")
        #expect(query["IncludeItemTypes"] == "Audio")
        #expect(query["StartIndex"] == "0" && query["Limit"] == "7")
        #expect(query["SortBy"] == "DateCreated,SortName")
        #expect(query["MinDateLastSaved"] == nil)

        let other = LibraryScope(serverID: AccountsHarness.serverA, userID: "user-2")
        await #expect(throws: ConnectionError.notCurrentAccount) {
            try await model.libraryClient(for: other)
        }
        await #expect(throws: ConnectionError.notCurrentAccount) {
            _ = try await model.streamClient(for: other, reverify: false)
        }
        await #expect(throws: ConnectionError.notCurrentAccount) {
            _ = try await model.streamClient(for: other, reverify: true)
        }
        await #expect(throws: ConnectionError.notCurrentAccount) {
            _ = try await model.downloadSource(for: other)
        }
        await #expect(throws: ConnectionError.notCurrentAccount) {
            _ = try await model.personalClient(for: other)
        }
        await #expect(throws: ConnectionError.notCurrentAccount) {
            _ = try await model.instantMixClient(for: other)
        }
        // The right scope gets a client.
        _ = try await model.instantMixClient(for: scope)
    }

    @Test func noConnectionGivesNoInstantMixClient() async throws {
        let h = AccountsHarness()
        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        let scope = LibraryScope(serverID: AccountsHarness.serverA, userID: "user-1")
        await #expect(throws: ConnectionError.unreachable) { _ = try await model.instantMixClient(for: scope) }
    }

    @Test func theAccountAndServerCasesSayWhatHappened() {
        #expect(ConnectionError.notCurrentAccount.errorDescription == "The signed-in account changed.")
        #expect(ConnectionError.unknownServer.errorDescription == "This server is no longer set up in FinMusic.")
        #expect(ConnectionError.cancelled.errorDescription == "The request was cancelled.")
        #expect(ConnectionError.notCurrentAccount.recoverySuggestion == nil)
        #expect(ConnectionError.unknownServer.recoverySuggestion == nil)
        #expect(ConnectionError.notCurrentAccount.isSuperseded && ConnectionError.unknownServer.isSuperseded)
        #expect(ConnectionError.cancelled.isSuperseded && !ConnectionError.unreachable.isSuperseded)
    }

    @Test func removingAServerReportsItForDataCleanup() async throws {
        let h = AccountsHarness()
        try await h.signInToA(try h.makeAccounts())
        let model = AccountsModel(accounts: try h.makeAccounts())
        await model.start()
        var removed: [String] = []
        model.onServerRemoved = { removed.append($0) }

        try await model.remove(serverID: AccountsHarness.serverA)

        #expect(removed == [AccountsHarness.serverA])
        #expect(model.libraryScope == nil)
    }
}
