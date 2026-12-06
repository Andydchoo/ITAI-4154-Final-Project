import Foundation
import Testing
@testable import JellyfinMusicCore

/// Records what the session tells downloads and personal changes.
@MainActor
final class ConnectionRecorder: ConnectionGated {
    private(set) var calls: [Bool] = []

    func setConnected(_ connected: Bool) {
        calls.append(connected)
    }
}

/// The models the app gives the session, on the fake server and fake player, with no window.
@MainActor
struct SessionHarness {
    let accountsHarness: AccountsHarness
    let accounts: AccountsModel
    let library: LibraryModel
    let player: PlaybackCoordinator
    let engine = FakePlayerEngine()
    let store: PlaybackStateStore
    let downloads = ConnectionRecorder()
    let personal = ConnectionRecorder()
    let session: AppSession
    let directory: URL

    /// A relaunch: the accounts and saved queues already exist in `accountsHarness` and `directory`.
    init(_ accountsHarness: AccountsHarness, directory: URL) throws {
        self.accountsHarness = accountsHarness
        self.directory = directory
        accounts = AccountsModel(accounts: try accountsHarness.makeAccounts())
        library = LibraryModel(source: accounts, location: LibraryLocation(baseDirectory: directory.appending(path: "Library")))
        store = PlaybackStateStore(baseDirectory: directory.appending(path: "Playback"))
        player = PlaybackCoordinator(engine: engine, sources: accounts, store: store)
        session = AppSession(accounts: accounts, library: library, player: player, downloads: downloads, personal: personal)
    }

    static func newDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "AppSession-\(UUID().uuidString)")
    }

    /// Server A signed in earlier, with a saved queue at Song 2, 42 s.
    static func signedInToA() async throws -> SessionHarness {
        let h = AccountsHarness()
        try await h.signInToA(try h.makeAccounts())
        let directory = newDirectory()
        let session = try SessionHarness(h, directory: directory)
        let scope = try #require(session.accounts.libraryScope)
        try await session.store.save(PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(3), startAt: 1), position: 42),
                                     for: scope)
        return session
    }

    /// Requests that list artists (one per library sync) sent to `host`.
    func syncs(on host: String) -> Int {
        accountsHarness.fake.requests.filter {
            FakeJellyfin.hostPort($0) == host && $0.url?.path().hasSuffix("/Artists/AlbumArtists") == true
        }.count
    }

    func connects(on host: String) -> Int {
        accountsHarness.fake.requests.filter { FakeJellyfin.hostPort($0) == host && $0.url?.path().hasSuffix("/Users/Me") == true }.count
    }

    func eventually(_ what: String = "", _ condition: () -> Bool) async {
        for _ in 0..<1_000 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition(), "timed out: \(what)")
    }

    /// Lets the session read changes and finish what it started.
    func settle() async {
        for _ in 0..<5 { await Task.yield() }
        await session.activations()
    }
}

@MainActor
@Suite("App session (no window)", .serialized)
struct AppSessionTests {
    static let hostA = "music.example.com:443"

    @Test func aStartConnectsOpensTheLibraryAndRestoresTheQueuePaused() async throws {
        let h = try await SessionHarness.signedInToA()
        #expect(h.library.state == .noLibrary && h.player.current == nil, "nothing happens before start")

        await h.session.start()
        #expect(h.accounts.connection?.serverID == AccountsHarness.serverA)
        await h.eventually("connection passed on") { h.downloads.calls == [false, true] }
        await h.settle()

        #expect(h.library.state == .ready, "\(h.library.state)")
        #expect(h.library.scope == h.accounts.libraryScope)
        #expect(h.syncs(on: Self.hostA) >= 1, "the library synced once connected")
        #expect(h.player.current?.track.title == "Song 2")
        #expect(h.player.elapsed == 42)
        #expect(h.player.status == .paused)
        #expect(!h.player.wantsToPlay, "never plays by itself")
        #expect(h.engine.items.isEmpty, "nothing opens until play")
        #expect(h.downloads.calls == [false, true])
        #expect(h.personal.calls == [false, true])
    }

    /// Offline, or the server down: the saved library and queue still open (paused).
    @Test func aStartWithoutTheServerStillOpensTheSavedLibraryAndQueue() async throws {
        let h = try await SessionHarness.signedInToA()
        h.accountsHarness.fake.setBehavior(Self.hostA, .fail(.notConnectedToInternet))

        await h.session.start()
        await h.settle()
        #expect(h.accounts.connection == nil)
        #expect(h.library.state == .ready, "\(h.library.state)")
        #expect(h.syncs(on: Self.hostA) == 0)
        #expect(h.player.current?.track.title == "Song 2")
        #expect(h.player.status == .paused && !h.player.wantsToPlay)
        #expect(h.downloads.calls == [false])
        #expect(h.personal.calls == [false])
    }

    /// A second scene (or a second call) does nothing again: no connection check, no sync,
    /// no restore. One that arrives while the first start runs waits for it.
    @Test func aSecondStartDoesNothingAgainAndWaitsForTheFirst() async throws {
        let h = try await SessionHarness.signedInToA()
        let first = Task { await h.session.start() }
        await Task.yield()
        await h.session.start()
        #expect(h.accounts.connection != nil, "the second call waited for the connection")
        await first.value
        await h.eventually("connection passed on") { h.downloads.calls == [false, true] }
        await h.settle()
        let connects = h.connects(on: Self.hostA)
        let syncs = h.syncs(on: Self.hostA)
        h.player.seek(to: 50)

        await h.session.start()
        await h.session.start()
        await h.settle()
        #expect(h.connects(on: Self.hostA) == connects)
        #expect(h.syncs(on: Self.hostA) == syncs)
        #expect(h.downloads.calls == [false, true])
        #expect(h.personal.calls == [false, true])
        #expect(h.player.current?.track.title == "Song 2")
        #expect(h.player.elapsed == 50, "the queue wasn't restored again")
    }

    /// Switching servers: the other account's library and queue come in, once.
    @Test func aScopeChangeActivatesTheOtherAccount() async throws {
        let ah = AccountsHarness()
        let accounts = try ah.makeAccounts()
        try await ah.signInToA(accounts)
        let b = try await accounts.discover(address: AccountsHarness.lanB, allowsInsecureHTTP: true)
        try await accounts.signIn(to: b, username: "other", password: AccountsHarness.password)
        let h = try SessionHarness(ah, directory: SessionHarness.newDirectory())
        let scopeB = try #require(h.accounts.libraryScope)
        try await h.store.save(PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(3), startAt: 2), position: 7), for: scopeB)
        let scopeA = LibraryScope(serverID: AccountsHarness.serverA, userID: "user-1")
        try await h.store.save(PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(3), startAt: 0), position: 3), for: scopeA)

        await h.session.start()
        await h.eventually("B connected") { h.downloads.calls.last == true }
        await h.settle()
        #expect(h.library.scope == scopeB)
        #expect(h.player.current?.track.title == "Song 3")
        #expect(h.syncs(on: Self.hostA) == 0)

        await h.accounts.switchTo(serverID: AccountsHarness.serverA)
        await h.eventually("A's queue") { h.player.current?.track.title == "Song 1" }
        await h.eventually("A connected") { h.downloads.calls.last == true && h.accounts.connection?.serverID == AccountsHarness.serverA }
        await h.settle()
        #expect(h.library.scope == scopeA)
        #expect(h.library.state == .ready, "\(h.library.state)")
        #expect(h.player.elapsed == 3 && h.player.status == .paused && !h.player.wantsToPlay)
        #expect(h.syncs(on: Self.hostA) >= 1, "A's library synced")
        #expect(await h.store.load(scopeB)?.position == 7, "B's queue was saved, not lost")

        let syncs = h.syncs(on: Self.hostA)
        let calls = h.downloads.calls
        await h.session.start()
        await h.settle()
        #expect(h.syncs(on: Self.hostA) == syncs && h.downloads.calls == calls, "no second activation")
    }

    /// Leaving home: downloads, personal changes and playback follow the new address.
    @Test func aNewAddressIsPassedOnToDownloadsPersonalAndPlayback() async throws {
        let ah = AccountsHarness()
        ah.fake.addServer("100.101.102.103:8096", .init(id: AccountsHarness.serverA, name: "Server A"))
        let accounts = try ah.makeAccounts()
        try await ah.signInToA(accounts, address: AccountsHarness.lanA, insecure: true)
        try await accounts.addAlias(address: ServerAccountsAliasPreferenceTests.tailscaleA, allowsInsecureHTTP: true,
                                    to: AccountsHarness.serverA)
        let h = try SessionHarness(ah, directory: SessionHarness.newDirectory())
        let log = PlaybackEventLog(directory: h.directory.appending(path: "Log"))
        h.player.eventLog = log

        await h.session.start()
        await h.eventually("connected") { h.downloads.calls == [false, true] }
        #expect(h.accounts.connection?.alias.route == .localNetwork)

        ah.fake.setBehavior("192.168.1.20:8096", .fail(.cannotConnectToHost))
        await h.accounts.networkChanged()
        #expect(h.accounts.connection?.alias.route == .tailscale)
        await h.eventually("new address passed on") { h.downloads.calls == [false, true, true] }
        #expect(h.personal.calls == [false, true, true])
        log.flush()
        let events = (try? String(contentsOf: log.fileURL, encoding: .utf8)) ?? ""
        #expect(events.contains("server address changed"))
    }

    /// The scenes going inactive or to the background save the current queue and position.
    @Test func leavingTheScreenSavesTheQueue() async throws {
        let h = try await SessionHarness.signedInToA()
        let center = NotificationCenter()
        let inactive = Notification.Name("test.sceneWillDeactivate")
        let background = Notification.Name("test.sceneDidEnterBackground")
        h.session.saveQueue(on: [inactive, background], center: center)
        h.session.saveQueue(on: [inactive, background], center: center)
        await h.session.start()
        await h.settle()
        let scope = try #require(h.accounts.libraryScope)
        #expect(h.player.elapsed == 42)

        for name in [inactive, background] {
            try await h.store.save(PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(1), startAt: 0), position: 1),
                                   for: scope)
            center.post(name: name, object: nil)
            for _ in 0..<1_000 {
                if await h.store.load(scope)?.position == 42 { break }
                try? await Task.sleep(for: .milliseconds(5))
            }
            let saved = try #require(await h.store.load(scope))
            #expect(saved.position == 42, "\(name.rawValue)")
            #expect(saved.queue.current?.track.title == "Song 2")
        }
    }

    /// A widget button can launch the app without a window: the button works on the saved
    /// queue without the session (no connection check, no library). When the window then
    /// appears, the session starts without restoring the queue again.
    @Test func aWidgetButtonBeforeAnySceneWorksAndTheSessionKeepsItsQueue() async throws {
        let h = try await SessionHarness.signedInToA()
        await h.player.perform(.togglePlayPause, scope: h.library.activationKey.scope)
        #expect(h.player.current?.track.title == "Song 2")
        #expect(h.player.wantsToPlay)
        #expect(!h.accounts.isConnected)
        #expect(h.library.state == .noLibrary)
        #expect(h.syncs(on: Self.hostA) == 0)

        await h.session.start()
        await h.eventually("connection passed on") { h.downloads.calls == [false, true] }
        await h.settle()
        #expect(h.library.state == .ready, "\(h.library.state)")
        #expect(h.player.current?.track.title == "Song 2")
        #expect(h.player.wantsToPlay, "still playing: the session didn't restore over it")
    }

    // MARK: Coming forward again (Phase 30)

    @Test func aSceneComingForwardLetsPlaybackCheckWhatASuspensionBroke() async throws {
        let h = try await SessionHarness.signedInToA()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let center = NotificationCenter()
        let active = Notification.Name("test.sceneDidActivate")
        h.session.resumeConnections(on: [active], center: center)
        h.session.resumeConnections(on: [active], center: center)
        await h.session.start()
        await h.settle()
        #expect(h.engine.becameActive == 0)

        center.post(name: active, object: nil)
        await h.eventually("the engine was told once") { h.engine.becameActive == 1 }
        #expect(h.engine.becameActive == 1, "set up once")
    }

    @Test func aSceneComingForwardReturnsToAChosenAddressThatAnswersAgain() async throws {
        let h = try await SessionHarness.signedInToA()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let center = NotificationCenter()
        let active = Notification.Name("test.sceneDidActivate")
        h.session.resumeConnections(on: [active], center: center)
        await h.session.start()
        await h.settle()
        try await h.accounts.addAlias(address: AccountsHarness.lanA, allowsInsecureHTTP: true, to: AccountsHarness.serverA)
        let lan = try #require(h.accounts.activeProfile?.aliases.first { $0.route == .localNetwork })

        // With nothing chosen, or the choice in use, coming forward checks no address.
        let checks = h.connects(on: "music.example.com:443") + h.connects(on: "192.168.1.20:8096")
        center.post(name: active, object: nil)
        try await h.accounts.setPreferredAddress(lan.id, for: AccountsHarness.serverA)
        #expect(h.accounts.addressChoice == .chosen)
        let afterChoosing = h.connects(on: "music.example.com:443") + h.connects(on: "192.168.1.20:8096")
        #expect(afterChoosing == checks + 1, "only the choice itself checked the addresses")
        center.post(name: active, object: nil)
        await h.settle()
        #expect(h.connects(on: "music.example.com:443") + h.connects(on: "192.168.1.20:8096") == afterChoosing)

        // The chosen address stops answering: another one stands in.
        h.accountsHarness.fake.setBehavior("192.168.1.20:8096", .fail(.cannotConnectToHost))
        await h.accounts.networkChanged()
        #expect(h.accounts.addressChoice == .fallback(chosen: lan))

        // It answers again, with no network change to say so: coming forward tries it.
        h.accountsHarness.fake.setBehavior("192.168.1.20:8096", .normal)
        center.post(name: active, object: nil)
        await h.eventually("back on the chosen address") { h.accounts.addressChoice == .chosen }
    }
}

/// Which work each account change needs.
@Suite("App session changes")
struct SessionAccountStateTests {
    typealias S = SessionAccountState
    static let a = LibraryScope(serverID: AccountsHarness.serverA, userID: "user-1")
    static let b = LibraryScope(serverID: AccountsHarness.serverB, userID: "user-2")
    static let lan = UUID()
    static let tailscale = UUID()

    @Test func theFirstStateStartsEverything() {
        #expect(S.changes(from: nil, to: S(scope: Self.a, isConnected: false)) == [.scope(Self.a), .library, .connected(false)])
        #expect(S.changes(from: nil, to: S(scope: nil, isConnected: false)) == [.scope(nil), .library, .connected(false)])
        #expect(S.changes(from: nil, to: S(scope: Self.a, isConnected: true, addressID: Self.lan))
                == [.scope(Self.a), .library, .connected(true)], "the first address isn't a change")
    }

    @Test func theSameStateNeedsNothing() {
        let state = S(scope: Self.a, isConnected: true, addressID: Self.lan)
        #expect(S.changes(from: state, to: state).isEmpty)
    }

    @Test func connectingSyncsAndPassesTheConnectionOn() {
        #expect(S.changes(from: S(scope: Self.a, isConnected: false), to: S(scope: Self.a, isConnected: true, addressID: Self.lan))
                == [.library, .connected(true)])
        #expect(S.changes(from: S(scope: Self.a, isConnected: true, addressID: Self.lan), to: S(scope: Self.a, isConnected: false))
                == [.library, .connected(false)])
    }

    @Test func anotherAccountActivatesOnce() {
        #expect(S.changes(from: S(scope: Self.a, isConnected: true, addressID: Self.lan), to: S(scope: Self.b, isConnected: false))
                == [.scope(Self.b), .library, .connected(false)])
        #expect(S.changes(from: S(scope: Self.a, isConnected: false), to: S(scope: nil, isConnected: false))
                == [.scope(nil), .library], "signed out")
    }

    @Test func onlyAMoveBetweenTwoAddressesIsAnAddressChange() {
        #expect(S.changes(from: S(scope: Self.a, isConnected: true, addressID: Self.lan),
                          to: S(scope: Self.a, isConnected: true, addressID: Self.tailscale)) == [.address])
        #expect(!S.changes(from: S(scope: Self.a, isConnected: false),
                           to: S(scope: Self.a, isConnected: true, addressID: Self.tailscale)).contains(.address))
        #expect(!S.changes(from: S(scope: Self.a, isConnected: true, addressID: Self.lan),
                           to: S(scope: Self.a, isConnected: false)).contains(.address))
    }
}
