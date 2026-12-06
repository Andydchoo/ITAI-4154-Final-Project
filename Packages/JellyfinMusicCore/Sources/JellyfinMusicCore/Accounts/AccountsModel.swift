import Foundation
import Observation

/// UI-facing state for servers and the active session. Main-actor isolated because SwiftUI
/// reads it; all work happens in `ServerAccounts`.
@MainActor
@Observable
public final class AccountsModel {
    public enum Status: Equatable, Sendable {
        case noServer
        case connecting(ServerProfile)
        /// `songCount` is nil until the read-only probe answered.
        case connected(ActiveConnection, songCount: Int?)
        case signedOut(ServerProfile)
        case expired(ServerProfile)
        case failed(ServerProfile, ConnectionError)
        /// Secure storage couldn't be opened; servers can't be used at all.
        case unavailable
    }

    /// The connection moved to another verified address after a network change (the app
    /// shows it for a moment). `id` tells two changes to the same address apart.
    public struct AddressChange: Equatable, Sendable {
        public let id = UUID()
        public let alias: ServerAlias
        /// The address the user chose didn't answer, so `alias` stands in for it.
        public let isFallback: Bool

        public init(alias: ServerAlias, isFallback: Bool = false) {
            self.alias = alias
            self.isFallback = isFallback
        }
    }

    /// How the address in use relates to the user's choice under "Connect Via".
    public enum AddressChoice: Equatable, Sendable {
        /// Nothing chosen: the automatic order.
        case automatic
        /// The chosen address is the one in use (or nothing is connected yet).
        case chosen
        /// The chosen address didn't answer; another address of the same server is in use.
        case fallback(chosen: ServerAlias)
    }

    public private(set) var registry = ServerRegistry()
    public private(set) var status: Status = .noServer
    /// The latest thing to say about the address in use (the app shows it for a moment): the
    /// address a launch connected through, a move after a network change, or the outcome of
    /// the user's choice. Nil until there is one.
    public private(set) var addressChange: AddressChange?

    /// Called after a server was removed, with its ID (the app deletes its saved library).
    public var onServerRemoved: (@MainActor (String) async -> Void)?

    private let accounts: ServerAccounts?
    /// Incremented by every connection attempt, so a slow, older attempt can't overwrite the
    /// status of a newer one (e.g. after switching servers).
    private var generation = 0

    /// Starts from the saved registry: a signed-in account shows as connecting (and its
    /// saved library opens) right away. Before, the first frames said "No Server" and then
    /// "Signed Out" until `start()` had read the registry.
    public convenience init(accounts: ServerAccounts) {
        let registry = accounts.savedRegistry
        self.init(accounts: accounts, status: Self.launchStatus(registry))
        self.registry = registry
    }

    private static func launchStatus(_ registry: ServerRegistry) -> Status {
        guard let profile = registry.activeProfile else { return .noServer }
        return profile.user == nil ? .signedOut(profile) : .connecting(profile)
    }

    /// A model whose storage failed to open.
    public static func unavailable() -> AccountsModel {
        AccountsModel(accounts: nil, status: .unavailable)
    }

    private init(accounts: ServerAccounts?, status: Status) {
        self.accounts = accounts
        self.status = status
    }

    public var activeProfile: ServerProfile? { registry.activeProfile }

    public var connection: ActiveConnection? {
        if case .connected(let connection, _) = status { connection } else { nil }
    }

    /// The launch: connects the saved account and says which address it went through.
    public func start() async {
        await refreshRegistry()
        await connect(announcing: true)
    }

    /// Verifies an alias and the stored token of the active server.
    public func connectActive() async {
        await connect(announcing: false)
    }

    /// `announcing`: say where it connected (a launch). Otherwise only a stand-in for a chosen
    /// address is said.
    private func connect(announcing: Bool) async {
        guard let accounts else { return }
        generation += 1
        let attempt = generation
        guard let profile = registry.activeProfile else {
            status = .noServer
            return
        }
        guard profile.user != nil else {
            status = .signedOut(profile)
            return
        }
        status = .connecting(profile)
        let newStatus: Status
        do {
            let connection = try await accounts.connect(serverID: profile.id)
            newStatus = .connected(connection, songCount: nil)
        } catch {
            let error = ConnectionError(error)
            newStatus = error == .sessionExpired ? .expired(profile) : .failed(profile, error)
        }
        await refreshRegistry()
        guard attempt == generation else { return }
        status = newStatus

        if case .connected(let connection, _) = newStatus {
            // A launch says where it connected. Otherwise only this is said, once, here and
            // not only in Settings: the chosen address didn't answer.
            if announcing || isFallback { addressChange = AddressChange(alias: connection.alias, isFallback: isFallback) }
            let count = try? await accounts.songCount(for: connection)
            guard attempt == generation else { return }
            status = .connected(connection, songCount: count)
        }
    }

    /// The network changed (e.g. you left home Wi-Fi, or Tailscale was turned on): checks the
    /// server's addresses again and moves to the preferred one that answers (the user's
    /// choice first; a choice that stopped answering gives way, and is returned to here). Connected, the
    /// status keeps its account and only the address changes, so the library doesn't sync;
    /// if nothing answers, the current address is kept (playback and downloads retry by
    /// themselves). After a connectivity failure (e.g. the app opened without a network), it
    /// connects again like "Try Again".
    public func networkChanged() async {
        guard let accounts else { return }
        switch status {
        case .connected(let current, _):
            await moveToCurrentAddress(of: current, accounts: accounts)
        case .failed(_, let error) where error.isConnectivityFailure:
            await connectActive()
            if let connection { addressChange = AddressChange(alias: connection.alias, isFallback: isFallback) }
        default:
            break
        }
    }

    /// Checks the connected server's addresses again and moves to the one the user's choice,
    /// or else the automatic order, gives now. Only the address changes (same account).
    private func moveToCurrentAddress(of current: ActiveConnection, accounts: ServerAccounts) async {
        let attempt = generation
        guard let fresh = try? await accounts.connect(serverID: current.serverID) else { return }
        await refreshRegistry()
        guard attempt == generation, case .connected(let latest, let songCount) = status,
              latest.serverID == fresh.serverID, latest.user.id == fresh.user.id, latest.alias.id != fresh.alias.id
        else { return }
        status = .connected(fresh, songCount: songCount)
        addressChange = AddressChange(alias: fresh.alias, isFallback: isFallback)
    }

    public func discover(address: String, allowsInsecureHTTP: Bool) async throws -> DiscoveredServer {
        try await requireAccounts().discover(address: address, allowsInsecureHTTP: allowsInsecureHTTP)
    }

    /// Signs in to a newly discovered server and makes it active.
    public func signIn(to server: DiscoveredServer, username: String, password: String) async throws {
        try await requireAccounts().signIn(to: server, username: username, password: password)
        await refreshRegistry()
        await connectActive()
    }

    /// Signs in again to a configured server.
    public func signIn(serverID: String, username: String, password: String) async throws {
        try await requireAccounts().signIn(serverID: serverID, username: username, password: password)
        await refreshRegistry()
        if registry.activeServerID == serverID {
            await connectActive()
        }
    }

    public func switchTo(serverID: String) async {
        guard let accounts, registry.activeServerID != serverID else { return }
        try? await accounts.setActive(serverID: serverID)
        await refreshRegistry()
        await connectActive()
    }

    public func signOut(serverID: String, evenIfUnreachable: Bool = false) async throws {
        try await requireAccounts().signOut(serverID: serverID, evenIfUnreachable: evenIfUnreachable)
        await refreshRegistry()
        if registry.activeServerID == serverID {
            await connectActive()
        }
    }

    public func remove(serverID: String, evenIfUnreachable: Bool = false) async throws {
        try await requireAccounts().remove(serverID: serverID, evenIfUnreachable: evenIfUnreachable)
        await refreshRegistry()
        await onServerRemoved?(serverID)
        await connectActive()
    }

    public func addAlias(address: String, allowsInsecureHTTP: Bool, to serverID: String) async throws {
        try await requireAccounts().addAlias(address: address, allowsInsecureHTTP: allowsInsecureHTTP, to: serverID)
        await refreshRegistry()
    }

    public func removeAlias(_ aliasID: UUID, from serverID: String) async throws {
        try await requireAccounts().removeAlias(aliasID, from: serverID)
        await refreshRegistry()
    }

    /// The active server's address in use, against the user's choice.
    public var addressChoice: AddressChoice {
        guard let chosen = registry.activeProfile?.preferredAlias else { return .automatic }
        guard let connection, connection.alias.id != chosen.id else { return .chosen }
        return .fallback(chosen: chosen)
    }

    private var isFallback: Bool {
        if case .fallback = addressChoice { true } else { false }
    }

    /// Saves the user's choice of an address (nil: Automatic) and, for the connected server,
    /// moves to the address that choice gives now. The outcome is always said
    /// (`addressChange`): where the connection is now, also when it didn't have to move, and
    /// as a stand-in when the chosen address didn't answer.
    public func setPreferredAddress(_ aliasID: UUID?, for serverID: String) async throws {
        let accounts = try requireAccounts()
        try await accounts.setPreferredAlias(aliasID, for: serverID)
        await refreshRegistry()
        if case .connected(let current, _) = status, current.serverID == serverID {
            let said = addressChange?.id
            await moveToCurrentAddress(of: current, accounts: accounts)
            // Re-read after the await: the move says it itself when the address changed.
            if addressChange?.id == said, let connection, connection.serverID == serverID {
                addressChange = AddressChange(alias: connection.alias, isFallback: isFallback)
            }
        }
    }

    private func refreshRegistry() async {
        guard let accounts else { return }
        registry = await accounts.registry
    }

    private func requireAccounts() throws -> ServerAccounts {
        guard let accounts else { throw ConnectionError.storageFailure }
        return accounts
    }
}

extension AccountsModel: LibrarySource {
    /// The active server's signed-in account. Comes from the saved profile, so the saved
    /// library shows even when the server can't be reached.
    public var libraryScope: LibraryScope? {
        guard let profile = registry.activeProfile, let user = profile.user else { return nil }
        return LibraryScope(serverID: profile.id, userID: user.id)
    }

    public var isConnected: Bool { connection != nil }

    public func libraryClient(for scope: LibraryScope) async throws -> any LibraryClient {
        guard let connection else {
            switch status {
            case .failed(_, let error): throw error
            case .expired, .signedOut: throw ConnectionError.sessionExpired
            default: throw ConnectionError.unreachable
            }
        }
        // A connection to another account must never fill this scope's library.
        guard connection.scope == scope else {
            throw ConnectionError.notCurrentAccount
        }
        return try await requireAccounts().libraryClient(for: connection)
    }

    public func reconnect() async {
        await connectActive()
    }
}

extension AccountsModel: PlaybackSourceProvider {
    /// Uses the current connection when it belongs to `scope`. With `reverify` (or without a
    /// connection) it verifies the server's aliases again through `ServerAccounts.connect`,
    /// which also probes the session, but leaves `status` alone: changing it would make the
    /// library sync, and playback must never trigger a sync.
    public func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient {
        let accounts = try requireAccounts()
        if !reverify, let connection, connection.scope == scope {
            return try await accounts.streamClient(for: connection)
        }
        guard libraryScope == scope else { throw ConnectionError.notCurrentAccount }
        let fresh = try await accounts.connect(serverID: scope.serverID)
        guard fresh.scope == scope else {
            throw ConnectionError.notCurrentAccount
        }
        return try await accounts.streamClient(for: fresh)
    }
}

extension AccountsModel: DownloadSourceProvider {
    /// Uses the current connection only: downloads never trigger alias checks or a sync.
    public func downloadSource(for scope: LibraryScope) async throws -> any DownloadSource {
        guard let connection else { throw ConnectionError.unreachable }
        guard connection.scope == scope else {
            throw ConnectionError.notCurrentAccount
        }
        return try await requireAccounts().downloadSource(for: connection)
    }
}

extension AccountsModel: PersonalClientProvider {
    /// Uses the current connection only, like downloads: personal changes never trigger
    /// alias checks or a sync, and a connection to another account is refused.
    public func personalClient(for scope: LibraryScope) async throws -> any PersonalClient {
        guard let connection else { throw ConnectionError.unreachable }
        guard connection.scope == scope else {
            throw ConnectionError.notCurrentAccount
        }
        return try await requireAccounts().personalClient(for: connection)
    }
}

extension AccountsModel: InstantMixClientProvider {
    /// Uses the current connection only, like downloads and personal changes: autoplay never
    /// triggers alias checks or a sync, and a connection to another account is refused.
    public func instantMixClient(for scope: LibraryScope) async throws -> any InstantMixClient {
        guard let connection else { throw ConnectionError.unreachable }
        guard connection.scope == scope else {
            throw ConnectionError.notCurrentAccount
        }
        return try await requireAccounts().instantMixClient(for: connection)
    }
}
