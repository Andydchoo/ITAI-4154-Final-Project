import Foundation
import os

/// Sends one account's favorites, play reports and playlist edits to its server, oldest
/// first, and keeps the server's favorites list fresh. An actor because it owns the client
/// and the one flush that may run at a time.
///
/// Invariants:
/// - Every change is in the database before anything is sent; offline, changes wait there.
/// - A change is marked `sent` right before its request goes out. A change still `sent`
///   later (the connection dropped, or the app quit, before the answer) is checked against
///   the server before it is sent again: a play whose time the server already shows as the
///   last play, or a playlist edit the playlist already shows, isn't sent a second time.
///   Jellyfin has no idempotency keys, so this avoids double counts without promising
///   exactly-once delivery: an uncertain play is dropped rather than risked twice.
/// - Playlist edits are planned against a fresh listing, checked by reading the playlist
///   again after each request (the server answers 204 even for entries it doesn't know),
///   and become conflicts when they can't be matched. Later edits of that playlist wait.
/// - An edit of one copy of a song whose copies share an entry ID is a `PlaylistRebuild`
///   (remove every copy, add the others back one by one). Its start and target are saved
///   before the first request, so after a crash or a lost connection it resumes from what
///   the server shows instead of becoming a conflict; a list that is no step of it is one.
/// - Only a client of this store's account is accepted.
/// - After every `await`, state is checked again (closed, client replaced, change discarded).
actor PersonalSync {
    nonisolated let scope: LibraryScope
    private let store: LibraryStore
    private let now: @Sendable () -> Date
    private var client: (any PersonalClient)?
    /// Flushes; a change queued while one runs causes one more.
    private let flushes = CoalescingTask()
    /// The one timer that flushes again after a change failed for now.
    private let retries = CoalescingTask()
    private var closed = false
    private var pruned = false

    /// Plays and favorites that keep failing (not offline) are given up after this many tries.
    static let maxAttempts = 20
    static let retryDelay: Duration = .seconds(60)
    private static let logger = Logger.finMusic("personal")

    init(store: LibraryStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.scope = store.scope
        self.now = now
    }

    // MARK: - Lifecycle

    /// The current connection's client, or nil while offline or signed out. A client of
    /// another account is refused.
    func setClient(_ client: (any PersonalClient)?) {
        guard !closed else { return }
        if let client, client.scope != scope {
            Self.logger.error("Refused a personal client of another account")
            return
        }
        self.client = client
        if client != nil { scheduleFlush() }
    }

    var isConnected: Bool { client != nil }

    func close() {
        closed = true
        client = nil
        flushes.cancel()
        retries.cancel()
    }

    // MARK: - Recording changes (work offline)

    /// A finished play: kept in the history; a meaningful listen is also reported.
    func record(_ event: ListenEvent) async throws {
        guard !closed else { return }
        try await store.writer.recordListen(event)
        if !pruned {
            pruned = true
            try await store.writer.pruneListens(before: now().addingTimeInterval(-ListeningHistory.retention))
        }
        if event.kind == .meaningful { scheduleFlush() }
    }

    func setFavorite(_ trackID: String, _ favorite: Bool) async throws {
        guard !closed else { return }
        try await store.writer.setFavorite(trackID, favorite, now: now())
        scheduleFlush()
    }

    /// Queues a playlist edit and starts sending it. Returns the change's ID.
    @discardableResult
    func edit(_ edit: PlaylistEdit, playlistID: String) async throws -> Int {
        guard !closed else { throw ConnectionError.cancelled }
        let id = try await store.writer.enqueue(edit, playlistID: playlistID, now: now())
        scheduleFlush()
        return id
    }

    /// Conflicting edits of a playlist are planned again against the server's playlist.
    func retry(playlistID: String) async throws {
        try await store.writer.retryConflicts(playlistID: playlistID)
        scheduleFlush()
    }

    /// Drops every unconfirmed edit of a playlist; the server's version is shown again.
    func discard(playlistID: String) async throws {
        try await store.writer.discardEdits(playlistID: playlistID)
    }

    // MARK: - Online only

    /// Replaces the stored favorites with the server's (unconfirmed changes stay on top).
    func refreshFavorites() async throws {
        let client = try requireClient()
        let ids = try await client.favoriteTrackIDs()
        guard isCurrent(client) else { return }
        try await store.writer.replaceFavorites(ids, now: now())
    }

    /// Asks the server what this account may do with a playlist, and stores it.
    @discardableResult
    func refreshAccess(playlistID: String) async throws -> PlaylistAccess {
        let client = try requireClient()
        let access = try await client.playlistAccess(playlistID)
        guard isCurrent(client) else { throw ConnectionError.cancelled }
        try await store.writer.setAccess(access, playlistID: playlistID, now: now())
        return access
    }

    /// Reads a playlist from the server and stores it.
    func refreshPlaylist(_ id: String) async throws {
        let client = try requireClient()
        let snapshot = try await client.playlist(id)
        guard isCurrent(client) else { return }
        try await store.writer.storePlaylist(id, snapshot)
    }

    /// Creates a private playlist on the server (needs a connection) and stores it.
    func createPlaylist(name: String, trackIDs: [String]) async throws -> String {
        let client = try requireClient()
        let id = try await client.createPlaylist(name: name, trackIDs: trackIDs)
        let snapshot = try await client.playlist(id)
        guard !closed else { throw ConnectionError.cancelled }
        try await store.writer.storePlaylist(id, snapshot)
        try await store.writer.setAccess(PlaylistAccess(canEdit: true, canDelete: true), playlistID: id, now: now())
        return id
    }

    /// Deletes a playlist on the server (needs a connection; never queued) and here.
    func deletePlaylist(_ id: String) async throws {
        let client = try requireClient()
        try await client.deletePlaylist(id)
        guard !closed else { return }
        try await store.writer.deletePlaylistLocally(id)
    }

    // MARK: - Flushing

    /// Sends what is pending now and waits until nothing more can be sent.
    func flush() async {
        scheduleFlush()
        await flushes.wait()
    }

    /// Waits for the flush that is running or scheduled, without asking for another pass
    /// (tests: `setClient` already starts one; `flush()` right after it could add a second
    /// pass that retries an interruption the test made on purpose).
    func flushFinished() async {
        await flushes.wait()
    }

    private func scheduleFlush() {
        guard !closed, client != nil else { return }
        flushes.schedule { [weak self] in await self?.flushOnce() }
    }

    private enum Outcome {
        case done
        /// Try again at a later flush; for a playlist, its later edits wait.
        case later
        /// A conflict: the playlist's later edits wait until the user decides.
        case blocked
        /// No connection (or no session): stop this flush.
        case stop
    }

    private func flushOnce() async {
        guard !closed, let client else { return }
        let changes: [PendingChange]
        do {
            changes = try await store.writer.pendingChanges()
        } catch {
            Self.logger.error("Couldn't read pending changes: \(Redactor.describe(error), privacy: .public)")
            return
        }
        var waiting = Set<String>()
        var failedLater = false
        for change in changes {
            guard !closed, isCurrent(client) else { return }
            let outcome: Outcome
            switch change.change {
            case .favorite(let on):
                outcome = await sendFavorite(change, on, client)
            case .played(let date):
                outcome = await sendPlay(change, date, client)
            case .playlist(let edit):
                if change.state == .conflict || waiting.contains(change.itemID) {
                    waiting.insert(change.itemID)
                    continue
                }
                outcome = await sendPlaylistEdit(change, edit, client)
                if case .done = outcome {} else { waiting.insert(change.itemID) }
            }
            switch outcome {
            case .done, .blocked: break
            case .later: failedLater = true
            case .stop: return
            }
        }
        if failedLater { scheduleRetry() }
    }

    private func scheduleRetry() {
        retries.schedule(after: Self.retryDelay) { [weak self] in await self?.scheduleFlush() }
    }

    private func sendFavorite(_ change: PendingChange, _ on: Bool, _ client: any PersonalClient) async -> Outcome {
        do {
            try await store.writer.markSent(change: change.id, attempt: nil)
            let state = try await client.setFavorite(change.itemID, on)
            try await store.writer.confirmFavorite(change: change.id, trackID: change.itemID, isFavorite: state, now: now())
            return .done
        } catch {
            return await failed(change, ConnectionError(error))
        }
    }

    private func sendPlay(_ change: PendingChange, _ date: Date, _ client: any PersonalClient) async -> Outcome {
        do {
            if change.state == .sent {
                // An earlier request got no answer. If the server's last play is this one (or
                // later), it counted, or counting it again could double it: don't resend.
                let data = try await client.userData(change.itemID)
                guard isCurrent(client) else { return .stop }
                if let last = data.lastPlayed, last >= date.addingTimeInterval(-1) {
                    try await store.writer.deletePending(change: change.id)
                    return .done
                }
            }
            try await store.writer.markSent(change: change.id, attempt: nil)
            try await client.reportPlayed(change.itemID, at: date)
            try await store.writer.deletePending(change: change.id)
            return .done
        } catch {
            return await failed(change, ConnectionError(error))
        }
    }

    /// A bookkeeping write whose failure must not stop the sync, but must be visible: before,
    /// these were `try?`, and a change could stay in its old state with nothing logged.
    private func tryWrite(_ what: String, _ write: () async throws -> Void) async {
        do {
            try await write()
        } catch {
            Self.logger.error("Couldn't \(what, privacy: .public): \(Redactor.describe(error), privacy: .public)")
        }
    }

    /// Shared handling of favorite and play failures.
    private func failed(_ change: PendingChange, _ error: ConnectionError) async -> Outcome {
        switch error {
        case .offline, .timedOut, .unreachable, .cancelled, .notCurrentAccount, .unknownServer, .localNetworkDenied, .sessionExpired:
            return .stop
        case .serverError(404):
            // The song is gone from the server: nothing to report or favorite.
            await tryWrite("drop a change for a missing song") { try await store.writer.deletePending(change: change.id) }
            return .done
        default:
            Self.logger.notice("Change \(change.kind.rawValue, privacy: .public) failed: \(Redactor.describe(error), privacy: .public)")
            if change.attempts + 1 >= Self.maxAttempts {
                await tryWrite("drop a change after its last attempt") { try await store.writer.deletePending(change: change.id) }
                return .done
            }
            await tryWrite("note a change's failure") {
                try await store.writer.notePendingFailure(change: change.id, Redactor.describe(error))
            }
            return .later
        }
    }

    private func sendPlaylistEdit(_ change: PendingChange, _ edit: PlaylistEdit, _ client: any PersonalClient) async -> Outcome {
        let playlistID = change.itemID
        let writer = store.writer
        do {
            let snapshot = try await client.playlist(playlistID)
            // Discarded by the user meanwhile?
            guard isCurrent(client), let current = try await writer.pendingChange(change.id), current.state != .conflict else {
                return .done
            }
            // A rebuild interrupted halfway (or retried after a conflict) carries on from what
            // the server shows; planning the edit afresh couldn't match with copies missing.
            // On "Try Again", a list that changed before any copy was touched is planned afresh.
            if let rebuild = current.attempt?.rebuild,
               current.state == .sent || rebuild.next(in: snapshot) != .conflict(.changedOnServer) {
                return try await runRebuild(change.id, rebuild, from: snapshot, playlistID, client)
            }
            if current.state == .sent, let attempt = current.attempt {
                if PlaylistEditing.isApplied(edit, attempt: attempt, in: snapshot) {
                    try await writer.storePlaylist(playlistID, snapshot, completing: change.id)
                    return .done
                }
            }
            switch PlaylistEditing.plan(edit, against: snapshot) {
            case .done:
                try await writer.storePlaylist(playlistID, snapshot, completing: change.id)
                return .done
            case .conflict(let conflict):
                try await writer.storePlaylist(playlistID, snapshot)
                try await writer.markConflict(change: change.id, conflict)
                return .blocked
            case .rebuild(let rebuild):
                return try await runRebuild(change.id, rebuild, from: snapshot, playlistID, client)
            case .send(let request, let attempt):
                try await writer.markSent(change: change.id, attempt: attempt)
                try await client.perform(request, onPlaylist: playlistID)
                // The server answers 204 even for entries it doesn't know: read it back.
                let after = try await client.playlist(playlistID)
                if PlaylistEditing.isApplied(edit, attempt: attempt, in: after) {
                    try await writer.storePlaylist(playlistID, after, completing: change.id)
                    return .done
                }
                // A Move that missed (e.g. Jellyfin 12.1 next to entries this account can't
                // see) is done again as a rebuild, which places by explicit positions.
                if case .move = request, case .rebuild(let rebuild) = PlaylistEditing.plan(edit, against: after, rebuildMoves: true) {
                    return try await runRebuild(change.id, rebuild, from: after, playlistID, client)
                }
                try await writer.storePlaylist(playlistID, after)
                try await writer.markConflict(change: change.id, .notApplied)
                return .blocked
            }
        } catch {
            let error = ConnectionError(error)
            switch error {
            case .offline, .timedOut, .unreachable, .cancelled, .notCurrentAccount, .unknownServer, .localNetworkDenied, .sessionExpired:
                return .stop
            case .serverError(404):
                await tryWrite("mark a playlist conflict") { try await writer.markConflict(change: change.id, .playlistGone) }
                return .blocked
            case .accessDenied:
                await tryWrite("mark a playlist conflict") { try await writer.markConflict(change: change.id, .notPermitted) }
                await tryWrite("record the playlist's access") {
                    try await writer.setAccess(PlaylistAccess(canEdit: false, canDelete: false), playlistID: playlistID, now: now())
                }
                return .blocked
            default:
                Self.logger.notice("Playlist edit failed: \(Redactor.describe(error), privacy: .public)")
                await tryWrite("note a playlist edit's failure") {
                    try await writer.notePendingFailure(change: change.id, Redactor.describe(error))
                }
                return .later
            }
        }
    }

    /// Sends a rebuild's requests one at a time, reading the playlist back after each, until
    /// the server shows the target. Every request must move it one step on; otherwise (or if
    /// the list is no step of it) the edit becomes a conflict and nothing more is sent.
    private func runRebuild(
        _ changeID: Int, _ rebuild: PlaylistRebuild, from start: PlaylistSnapshot, _ playlistID: String, _ client: any PersonalClient
    ) async throws -> Outcome {
        let writer = store.writer
        try await writer.markSent(change: changeID, attempt: PlaylistAttempt(rebuild: rebuild))
        var snapshot = start
        // One removal and one insert per copy; a server that puts a copy elsewhere could
        // otherwise bring the list back to its start and go round again.
        var requestsLeft = rebuild.target.count { $0 == rebuild.trackID } + 1
        while true {
            switch rebuild.next(in: snapshot) {
            case .done:
                try await writer.storePlaylist(playlistID, snapshot, completing: changeID)
                return .done
            case .conflict(let conflict):
                try await writer.storePlaylist(playlistID, snapshot)
                try await writer.markConflict(change: changeID, conflict)
                return .blocked
            case .send(let request):
                guard isCurrent(client) else { return .stop }
                // Discarded by the user meanwhile.
                guard try await writer.pendingChange(changeID) != nil else { return .done }
                try await client.perform(request, onPlaylist: playlistID)
                requestsLeft -= 1
                let after = try await client.playlist(playlistID)
                try await writer.storePlaylist(playlistID, after)
                if after.trackIDs == snapshot.trackIDs || (requestsLeft < 0 && after.trackIDs != rebuild.target) {
                    let copiesMissing = after.trackIDs.count { $0 == rebuild.trackID } != rebuild.before.count { $0 == rebuild.trackID }
                    try await writer.markConflict(change: changeID, copiesMissing ? .interrupted : .notApplied)
                    return .blocked
                }
                snapshot = after
            }
        }
    }

    // MARK: - Helpers

    private func requireClient() throws -> any PersonalClient {
        guard !closed else { throw ConnectionError.cancelled }
        guard let client else { throw ConnectionError.unreachable }
        return client
    }

    /// Whether `client` is still the one in use (no reconnect or sign-out meanwhile).
    private func isCurrent(_ client: any PersonalClient) -> Bool {
        guard let current = self.client else { return false }
        return current.scope == client.scope && !closed
    }
}
