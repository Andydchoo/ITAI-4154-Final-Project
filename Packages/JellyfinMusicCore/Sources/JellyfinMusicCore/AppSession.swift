import Foundation
import Observation

/// Work that runs only over a verified connection of the signed-in account: downloads, and
/// favorites, play reports and playlist edits.
@MainActor
public protocol ConnectionGated: AnyObject {
    func setConnected(_ connected: Bool)
}

extension DownloadsModel: ConnectionGated {}
extension PersonalModel: ConnectionGated {}

/// The app's start-up, shared by every scene (the iPhone window now, CarPlay later), so none
/// of it depends on a view: the account connects, its saved library opens and syncs, its
/// saved queue comes back paused, and downloads and personal changes follow the connection.
/// Each scene calls `start()` when it appears; the first call does the work, later ones wait
/// for it. Launches without a scene (a widget button, finished background downloads) don't
/// start the session, as before.
@MainActor
public final class AppSession {
    private let accounts: AccountsModel
    private let library: LibraryModel
    private let player: PlaybackCoordinator
    private let downloads: any ConnectionGated
    private let personal: any ConnectionGated
    private var starting: Task<Void, Never>?
    /// The account state the session last acted on (nil until started).
    private var followed: SessionAccountState?
    private var playerActivation: Task<Void, Never>?
    private var libraryActivation: Task<Void, Never>?
    private var saveObservers: [any NSObjectProtocol] = []
    private var resumeObservers: [any NSObjectProtocol] = []

    public init(accounts: AccountsModel, library: LibraryModel, player: PlaybackCoordinator,
                downloads: any ConnectionGated, personal: any ConnectionGated) {
        self.accounts = accounts
        self.library = library
        self.player = player
        self.downloads = downloads
        self.personal = personal
    }

    /// Opens the signed-in account's saved library and queue at once (they're known offline),
    /// then connects. Returns when the connection attempt finished; the library sync goes on.
    public func start() async {
        if let starting {
            await starting.value
            return
        }
        let task = Task {
            follow()
            await accounts.start()
        }
        starting = task
        await task.value
    }

    /// Saves the queue and position whenever one of `names` is posted, for any object (the
    /// app passes the scenes' "inactive" and "background" notifications). Set up once.
    public func saveQueue(on names: [Notification.Name], center: NotificationCenter = .default) {
        guard saveObservers.isEmpty else { return }
        for name in names {
            saveObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.save() }
            })
        }
    }

    /// Checks what a suspension may have broken whenever one of `names` is posted, for any
    /// object (the app passes the scenes' "did activate" notification). Set up once.
    public func resumeConnections(on names: [Notification.Name], center: NotificationCenter = .default) {
        guard resumeObservers.isEmpty else { return }
        for name in names {
            resumeObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            })
        }
    }

    /// A scene came forward, perhaps after iOS had suspended the app.
    private func resume() {
        // A converted song's transfer may have died during a suspension: the engine ends it
        // now instead of after its idle timeout.
        player.appBecameActive()
        // A chosen address that gave way is tried again here too, not only when the network
        // changes: Tailscale switched on in its own app isn't always a change of path.
        if case .fallback = accounts.addressChoice {
            Task { await accounts.networkChanged() }
        }
    }

    /// Before iOS may suspend or end the app.
    private func save() {
        Task { await player.flush() }
    }

    /// Waits for the activations started so far (tests).
    func activations() async {
        await playerActivation?.value
        await libraryActivation?.value
    }

    /// Acts on the account's current state, then watches it again: Observation reports a
    /// change once, before it happens, so the new state is read on the next main-actor turn.
    /// A burst of changes is read as one.
    private func follow() {
        let state = withObservationTracking {
            SessionAccountState(scope: library.activationKey.scope, isConnected: library.activationKey.isConnected,
                                addressID: accounts.connection?.alias.id)
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        for change in SessionAccountState.changes(from: followed, to: state) {
            perform(change)
        }
        followed = state
    }

    private func perform(_ change: SessionAccountState.Change) {
        switch change {
        case .scope(let scope):
            // The account's saved queue, paused; nothing plays until asked.
            playerActivation = Task { await player.activate(scope: scope) }
        case .library:
            // Its saved library at once; a sync whenever a connection to its server appears.
            libraryActivation = Task { await library.activate() }
        case .connected(let connected):
            downloads.setConnected(connected)
            personal.setConnected(connected)
        case .address:
            // They follow it to another address (e.g. LAN → Tailscale); so do songs opened later.
            downloads.setConnected(true)
            personal.setConnected(true)
            player.serverAddressChanged()
        }
    }
}

/// What the session follows of the signed-in account, and the work each change needs.
struct SessionAccountState: Equatable {
    var scope: LibraryScope?
    var isConnected: Bool
    /// The verified address of the current connection.
    var addressID: UUID?

    enum Change: Equatable {
        /// Restore that account's saved queue.
        case scope(LibraryScope?)
        /// Open (or reopen) the library, and sync if connected.
        case library
        case connected(Bool)
        /// The connection moved to another address.
        case address
    }

    /// The first state (`old` nil) starts everything; afterwards only what changed.
    static func changes(from old: Self?, to new: Self) -> [Change] {
        var changes: [Change] = []
        // `old?.scope` is nil both without an old state and without an account.
        if old == nil || old?.scope != new.scope {
            changes.append(.scope(new.scope))
        }
        if old?.scope != new.scope || old?.isConnected != new.isConnected {
            changes.append(.library)
        }
        if old?.isConnected != new.isConnected {
            changes.append(.connected(new.isConnected))
        }
        if let was = old?.addressID, let now = new.addressID, was != now {
            changes.append(.address)
        }
        return changes
    }
}
