import Foundation
import Observation
import os

/// UI-facing favorites, listening history, playlist editing, Home and Smart Playlists for the
/// signed-in account. Main-actor isolated because SwiftUI and the player read it;
/// `PersonalSync` does the work. Follows the library store (one per server + account) like
/// downloads, so it works offline with the saved library.
@MainActor
@Observable
public final class PersonalModel {
    public private(set) var scope: LibraryScope?
    /// Favorite songs as shown (the server's, plus changes not sent yet).
    public private(set) var favorites: Set<String> = []
    /// Songs heard lately, oldest first, for Smart Shuffle.
    public private(set) var recentTrackIDs: [String] = []
    public private(set) var isConnected = false
    /// Incremented after personal changes were committed (favorites, history, playlist
    /// edits): Home, playlists and Smart Playlists re-query when it changes. Library screens
    /// follow `LibraryModel.revision` instead, which these changes don't touch.
    public private(set) var revision = 0

    /// A play was recorded (Smart Cache re-plans).
    @ObservationIgnored public var onListenRecorded: (@MainActor (ListenEvent) -> Void)?
    /// Favorites changed (Smart Cache keeps favorites after one listen).
    @ObservationIgnored public var onFavoritesChanged: (@MainActor () -> Void)?
    /// A playlist was created or deleted (downloaded playlists follow).
    @ObservationIgnored public var onPlaylistsChanged: (@MainActor () -> Void)?

    @ObservationIgnored private let clients: any PersonalClientProvider
    /// The account's store, the connection state and the "newest check wins" rule.
    @ObservationIgnored private let account = AccountFollower()
    private var store: LibraryStore? { account.store }
    private var generation: Int { account.generation }
    @ObservationIgnored private var sync: PersonalSync?
    @ObservationIgnored private var networkAvailable = true
    /// Playlist edits are saved one after another, in the order they were made.
    @ObservationIgnored private var savingEdits: Task<Void, Never>?
    @ObservationIgnored private var changeObserver: Task<Void, Never>?
    @ObservationIgnored private let now: @Sendable () -> Date
    private static let recentCount = 50
    private static let logger = Logger.finMusic("personal")

    public init(clients: any PersonalClientProvider, now: @escaping @Sendable () -> Date = { Date() }) {
        self.clients = clients
        self.now = now
    }

    // MARK: - Lifecycle

    /// Opens the personal data of `store`'s account (or closes it for nil).
    public func attach(_ store: LibraryStore?) {
        guard account.attach(store) else { return }
        if let sync { Task { await sync.close() } }
        sync = nil
        changeObserver?.cancel()
        changeObserver = nil
        scope = store?.scope
        favorites = []
        recentTrackIDs = []
        isConnected = false
        guard let store else { return }
        sync = PersonalSync(store: store, now: now)
        observe(store)
        Task {
            await reload()
            await refreshClient()
        }
    }

    /// Whether a verified connection to the account's server exists.
    public func setConnected(_ connected: Bool) {
        account.hasConnection = connected
        Task { await refreshClient() }
    }

    /// Whether the iPhone has a network path (the app sets it from `NWPathMonitor`). The
    /// account stays "connected" until its next connection check, so without this an edit
    /// made in Airplane Mode showed "Saving changes…" until the network returned.
    /// Without a path, edits wait as offline changes.
    public func setNetworkAvailable(_ available: Bool) {
        guard available != networkAvailable else { return }
        networkAvailable = available
        Task { await refreshClient() }
    }

    /// After a library sync: the server's favorites may have changed elsewhere.
    public func libraryDidSync() {
        guard let sync else { return }
        Task {
            try? await sync.refreshFavorites()
            await reload()
        }
    }

    /// Re-reads favorites and recent songs (after any committed change).
    public func reload() async {
        guard let store else { return }
        let signpost = Signposts.poi.beginInterval("Personal reload")
        defer { Signposts.poi.endInterval("Personal reload", signpost) }
        let attempt = generation
        do {
            let favorites = try await store.reader.favoriteTrackIDs()
            let since = now().addingTimeInterval(-30 * 86_400)
            let recent = try await store.reader.listenEvents(since: since)
            guard attempt == generation else { return }
            var seen = Set<String>()
            var order: [String] = []
            for event in recent.reversed() where seen.insert(event.trackID).inserted {
                order.append(event.trackID)
                if order.count == Self.recentCount { break }
            }
            if favorites != self.favorites {
                self.favorites = favorites
                onFavoritesChanged?()
            }
            recentTrackIDs = order.reversed()
        } catch {
            Self.logger.error("Couldn't read personal data: \(Redactor.describe(error), privacy: .public)")
        }
    }

    /// Re-reads after personal commits, coalescing bursts (a flush writes several times).
    private func observe(_ store: LibraryStore) {
        let changes = store.writer.personalChanges
        changeObserver = Task { [weak self] in
            for await _ in changes {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled, self.store === store else { return }
                await self.reload()
                self.revision += 1
            }
        }
    }

    private func refreshClient() async {
        guard let sync else { return }
        await account.refresh(when: networkAvailable) { scope in
            try await clients.personalClient(for: scope)
        } failed: { error in
            Self.logger.notice("No personal client: \(Redactor.describe(ConnectionError(error)), privacy: .public)")
        } apply: { client, isNewest in
            await sync.setClient(client)
            guard isNewest() else { return }
            isConnected = client != nil
            if client != nil {
                try? await sync.refreshFavorites()
                await reload()
            }
        }
    }

    // MARK: - Listening

    /// A finished play from the player: kept in the history (and reported if meaningful).
    public func record(_ event: ListenEvent) {
        guard let sync else { return }
        Task {
            do {
                try await sync.record(event)
            } catch {
                Self.logger.error("Couldn't record a listen: \(Redactor.describe(error), privacy: .public)")
            }
            onListenRecorded?(event)
            await reload()
        }
    }

    // MARK: - Favorites

    public func isFavorite(_ trackID: String) -> Bool {
        favorites.contains(trackID)
    }

    public func toggleFavorite(_ track: Track) {
        setFavorite(track.id, !isFavorite(track.id))
    }

    /// Shown at once; sent to the server now or when it can be reached.
    public func setFavorite(_ trackID: String, _ favorite: Bool) {
        guard let sync else { return }
        Signposts.poi.emitEvent("Favorite")
        if favorite { favorites.insert(trackID) } else { favorites.remove(trackID) }
        onFavoritesChanged?()
        Task {
            do {
                try await sync.setFavorite(trackID, favorite)
            } catch {
                Self.logger.error("Couldn't save a favorite: \(Redactor.describe(error), privacy: .public)")
            }
            await reload()
        }
    }

    // MARK: - Playlists

    /// The playlist with this device's unconfirmed edits applied.
    public func contents(of playlistID: String) async -> PlaylistContents? {
        guard let store else { return nil }
        let signpost = Signposts.poi.beginInterval("Playlist contents")
        defer { Signposts.poi.endInterval("Playlist contents", signpost) }
        do {
            guard let playlist = try await store.reader.playlist(id: playlistID) else { return nil }
            let base = try await store.reader.entryRecords(inPlaylist: playlistID)
            let changes = try await store.reader.pendingChanges(kind: .playlist).filter { $0.itemID == playlistID }
            let access = try await store.reader.playlistAccess(playlistID)
            let (name, shown, conflicts) = Self.applying(changes, to: base, name: playlist.name)
            let tracks = try await store.reader.tracks(ids: Array(Set(shown.map(\.trackID))))
            let shownPlaylist = Playlist(id: playlist.id, name: name, trackCount: shown.count, imageTag: playlist.imageTag)
            return PlaylistContents(playlist: shownPlaylist, entries: shown, library: tracks,
                                    pendingCount: changes.count - conflicts.count, conflicts: conflicts, access: access)
        } catch {
            Self.logger.error("Couldn't read a playlist: \(Redactor.describe(error), privacy: .public)")
            return nil
        }
    }

    /// The stored playlist with this device's unconfirmed edits on top; conflicting edits
    /// aren't applied (they're shown as conflicts).
    private static func applying(
        _ changes: [PendingChange], to base: [PlaylistEntryRecord], name: String
    ) -> (name: String, entries: [PlaylistEditing.ShownEntry], conflicts: [PlaylistConflict]) {
        var shown = base.map { PlaylistEditing.ShownEntry(trackID: $0.trackID, entryID: $0.entryID) }
        var name = name
        var conflicts: [PlaylistConflict] = []
        for change in changes {
            guard case .playlist(let edit) = change.change else { continue }
            if let conflict = change.conflict {
                conflicts.append(conflict)
                continue
            }
            if case .rename(_, let to) = edit { name = to }
            if let applied = PlaylistEditing.apply(edit, attempt: change.attempt, to: shown) { shown = applied }
        }
        return (name, shown, conflicts)
    }

    /// Every playlist with this device's unconfirmed edits applied (name and song count),
    /// as `contents(of:)` shows each one, in name order (`direction`). A playlist renamed
    /// here but not yet by the server stands where its new name sorts. Library › Playlists
    /// lists these and follows `revision` too, so a song added, removed or a rename shows at
    /// once, offline as well. Before, the list showed the server's count until the edit was
    /// sent and read back.
    public func playlists(direction: ListDirection = .ascending) async -> [Playlist] {
        guard let store else { return [] }
        do {
            let edits = Dictionary(grouping: try await store.reader.pendingChanges(kind: .playlist), by: \.itemID)
            var result: [(playlist: Playlist, sortName: String)] = []
            var isRenamed = false
            for (playlist, sortName) in try await store.reader.playlistsWithSortNames(direction: direction) {
                guard let changes = edits[playlist.id] else {
                    result.append((playlist, sortName))
                    continue
                }
                let base = try await store.reader.entryRecords(inPlaylist: playlist.id)
                let (name, shown, _) = Self.applying(changes, to: base, name: playlist.name)
                let applied = Playlist(id: playlist.id, name: name, trackCount: shown.count, imageTag: playlist.imageTag)
                // A row that isn't renamed keeps the sort name stored for it; a renamed row is compared by
                // its new name (the store sorts a playlist by its name).
                isRenamed = isRenamed || name != playlist.name
                result.append((applied, name == playlist.name ? sortName : name))
            }
            // Only a rename can move a row: then A to Z is sorted again here, as the store does
            // (ASCII letters ignore case; ties by ID), and Z to A is its reverse.
            if isRenamed {
                result.sort { Self.precedes(($0.sortName, $0.playlist.id), ($1.sortName, $1.playlist.id)) }
                if direction == .descending { result.reverse() }
            }
            return result.map(\.playlist)
        } catch {
            Self.logger.error("Couldn't read playlists: \(Redactor.describe(error), privacy: .public)")
            return []
        }
    }

    /// Name order as SQLite's `COLLATE NOCASE` gives it: ASCII letters ignore case, other
    /// characters compare by their UTF-8 bytes.
    private static func precedes(_ a: (name: String, id: String), _ b: (name: String, id: String)) -> Bool {
        func folded(_ text: String) -> [UInt8] {
            text.utf8.map { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) ? $0 + 32 : $0 }
        }
        let (nameA, nameB) = (folded(a.name), folded(b.name))
        if nameA != nameB { return nameA.lexicographicallyPrecedes(nameB) }
        return Array(a.id.utf8).lexicographicallyPrecedes(Array(b.id.utf8))
    }

    /// Asks the server (online) what this account may do with the playlist, and reads the
    /// playlist again.
    public func refresh(playlistID: String) async {
        guard let sync, isConnected else { return }
        do {
            try await sync.refreshAccess(playlistID: playlistID)
            try await sync.refreshPlaylist(playlistID)
        } catch {
            Self.logger.notice("Couldn't refresh a playlist: \(Redactor.describe(ConnectionError(error)), privacy: .public)")
        }
    }

    /// Playlists songs can be added to: those this account may edit, and those not checked
    /// yet (the server decides; a refusal shows as a conflict).
    public func editablePlaylists() async -> [Playlist] {
        guard let store else { return [] }
        do {
            var result: [Playlist] = []
            for playlist in await playlists() where try await store.reader.playlistAccess(playlist.id)?.canEdit != false {
                result.append(playlist)
            }
            return result
        } catch {
            return []
        }
    }

    public func add(_ tracks: [Track], to playlistID: String) async {
        guard !tracks.isEmpty else { return }
        await enqueue(.add(trackIDs: tracks.map(\.id)), playlistID)
    }

    /// Removes exactly this copy. Returns the playlist as shown from now on (at once; the
    /// edit is saved, then sent, in the background).
    @discardableResult
    public func remove(_ row: PlaylistContents.Row, in contents: PlaylistContents) -> PlaylistContents? {
        guard let (edit, result) = contents.removing(row) else { return nil }
        save(edit, contents.playlist.id)
        return result
    }

    /// Moves the row at `from` so it ends at row index `to` (any copy of a song). Returns
    /// the playlist as shown from now on.
    @discardableResult
    public func move(from: Int, to: Int, in contents: PlaylistContents) -> PlaylistContents? {
        guard let (edit, result) = contents.moving(from: from, to: to) else { return nil }
        save(edit, contents.playlist.id)
        return result
    }

    /// Waits until the edits made so far are saved (they may still be unsent).
    public func editsSaved() async {
        await savingEdits?.value
    }

    public func rename(_ contents: PlaylistContents, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != contents.playlist.name else { return }
        await enqueue(.rename(from: contents.playlist.name, to: trimmed), contents.playlist.id)
    }

    /// Plans the playlist's conflicting edits again against the server's version.
    public func retry(playlistID: String) async {
        guard let sync else { return }
        try? await sync.retry(playlistID: playlistID)
        await sync.flush()
    }

    /// Drops this device's unconfirmed edits of the playlist.
    public func discardChanges(playlistID: String) async {
        guard let sync else { return }
        try? await sync.discard(playlistID: playlistID)
    }

    /// Creates a private playlist on the server (online only). Returns it.
    public func createPlaylist(name: String, tracks: [Track] = []) async throws(PlaylistActionError) -> Playlist {
        guard let sync, let store else { throw .offline }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let id = try await sync.createPlaylist(name: trimmed.isEmpty ? "New Playlist" : trimmed, trackIDs: tracks.map(\.id))
            onPlaylistsChanged?()
            guard let playlist = try await store.reader.playlist(id: id) else { throw PlaylistActionError.failed("missing") }
            return playlist
        } catch {
            throw Self.actionError(error)
        }
    }

    /// Deletes a playlist on the server (online only; never queued).
    public func deletePlaylist(_ playlistID: String) async throws(PlaylistActionError) {
        guard let sync else { throw .offline }
        do {
            try await sync.deletePlaylist(playlistID)
            onPlaylistsChanged?()
        } catch {
            throw Self.actionError(error)
        }
    }

    private func enqueue(_ edit: PlaylistEdit, _ playlistID: String) async {
        await save(edit, playlistID).value
    }

    @discardableResult
    private func save(_ edit: PlaylistEdit, _ playlistID: String) -> Task<Void, Never> {
        let previous = savingEdits
        let task = Task { [sync] in
            await previous?.value
            guard let sync else { return }
            do {
                try await sync.edit(edit, playlistID: playlistID)
            } catch {
                Self.logger.error("Couldn't queue a playlist edit: \(Redactor.describe(error), privacy: .public)")
            }
        }
        savingEdits = task
        return task
    }

    private static func actionError(_ error: any Error) -> PlaylistActionError {
        if let error = error as? PlaylistActionError { return error }
        switch ConnectionError(error) {
        case .offline, .unreachable, .timedOut, .localNetworkDenied: return .offline
        case .accessDenied: return .notPermitted
        case let other: return .failed(other.localizedDescription)
        }
    }

    // MARK: - Home and Smart Playlists

    public func home() async -> HomeContent {
        guard let store else { return HomeContent() }
        let signpost = Signposts.poi.beginInterval("Home")
        defer { Signposts.poi.endInterval("Home", signpost) }
        let now = now()
        let shelfLimit = ListeningInsights.Rules().shelfLimit
        do {
            let events = try await store.reader.listenEvents(since: now.addingTimeInterval(-ListeningHistory.retention))
            let favoriteDates = try await store.reader.favoriteDates()
            let shown = try await store.reader.favoriteTrackIDs()
            let favorites = favoriteDates.filter { shown.contains($0.key) }
            let songs = try await store.reader.listenedSongFacts()
            let albums = try await store.reader.albumFacts()
            let derived = await Self.derive(events: events, favorites: favorites, songs: songs, albums: albums, now: now)
            var content = HomeContent()
            content.hasHistory = !events.isEmpty
            content.heavyRotation = try await store.reader.albums(ids: derived.heavy)
            let favoriteIDs = derived.lists[.favorites] ?? []
            let recentIDs = derived.lists[.recentlyPlayed] ?? []
            let covers = try await store.reader.tracks(
                ids: Array(Set(derived.lists.values.compactMap(\.first) + favoriteIDs.prefix(10) + recentIDs)))
            // As the Smart Playlist: songs gone from the library are skipped before the cut.
            content.recentlyPlayed = Array(recentIDs.compactMap { covers[$0] }.prefix(shelfLimit))
            let recommendedAlbums = try await store.reader.albums(ids: derived.recommended).map(\.id)
            let albumSongs = try await store.reader.songs(inAlbums: recommendedAlbums)
            let recommendedIDs = ListeningInsights.recommendedSongs(
                albums: recommendedAlbums, songs: albumSongs.mapValues { $0.map(\.id) },
                playedLately: derived.playedLately.union(content.recentlyPlayed.map(\.id)),
                day: ListeningInsights.dayNumber(of: now))
            let recommendedByID = Dictionary(albumSongs.values.joined().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            content.recommended = recommendedIDs.compactMap { recommendedByID[$0] }
            content.favorites = favoriteIDs.prefix(10).compactMap { covers[$0] }
            content.favoriteCount = favoriteIDs.count
            content.smartPlaylists = SmartPlaylistKind.allCases.map { kind in
                let ids = derived.lists[kind] ?? []
                return HomeContent.SmartPlaylistSummary(kind: kind, count: ids.count, cover: ids.first.flatMap { covers[$0] })
            }
            return content
        } catch {
            Self.logger.error("Couldn't build Home: \(Redactor.describe(error), privacy: .public)")
            return HomeContent()
        }
    }

    /// The songs of a Smart Playlist, in order (those in the library).
    public func smartPlaylist(_ kind: SmartPlaylistKind) async -> [Track] {
        guard let store else { return [] }
        let now = now()
        do {
            let events = try await store.reader.listenEvents(since: now.addingTimeInterval(-ListeningHistory.retention))
            let shown = try await store.reader.favoriteTrackIDs()
            let favorites = try await store.reader.favoriteDates().filter { shown.contains($0.key) }
            let ids = ListeningInsights.smartPlaylist(kind, events: events, favorites: favorites, now: now)
            let tracks = try await store.reader.tracks(ids: ids)
            return ids.compactMap { tracks[$0] }
        } catch {
            return []
        }
    }

    private struct Derived: Sendable {
        var heavy: [String]
        var recommended: [String]
        var playedLately: Set<String>
        var lists: [SmartPlaylistKind: [String]]
    }

    /// The pure rules, off the main actor (the history can hold thousands of events).
    private nonisolated static func derive(
        events: [ListenEvent], favorites: [String: Date], songs: [String: SongFacts], albums: [AlbumFacts], now: Date
    ) async -> Derived {
        var lists: [SmartPlaylistKind: [String]] = [:]
        for kind in SmartPlaylistKind.allCases {
            lists[kind] = ListeningInsights.smartPlaylist(kind, events: events, favorites: favorites, now: now)
        }
        return Derived(
            heavy: ListeningInsights.heavyRotation(events: events, songs: songs, now: now),
            recommended: ListeningInsights.recommendedAlbums(events: events, songs: songs, albums: albums, now: now),
            playedLately: ListeningInsights.songsPlayedLately(events: events, now: now),
            lists: lists
        )
    }
}
