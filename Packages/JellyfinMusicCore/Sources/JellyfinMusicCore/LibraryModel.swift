import Foundation
import Observation
import os

/// Where the library model gets its account scope and a client to sync with. `AccountsModel`
/// is the real source; `SampleLibrarySource` serves fixtures for previews and UI tests.
@MainActor
public protocol LibrarySource: AnyObject {
    /// The signed-in account whose saved library to show. Known offline.
    var libraryScope: LibraryScope? { get }
    /// Whether a verified connection to that account's server exists right now.
    var isConnected: Bool { get }
    /// A client for the current connection; throws the reason when there is none.
    func libraryClient(for scope: LibraryScope) async throws -> any LibraryClient
    /// Tries to connect again (pull-to-refresh while offline).
    func reconnect() async
}

/// UI-facing state of the library. Main-actor isolated because SwiftUI reads it; the store's
/// actors do all database work, and sync writes never happen here.
///
/// Lifecycle: `activate()` (driven by `activationKey`) opens the saved library of the
/// current scope immediately, then runs an incremental sync when connected.
/// `refresh()` (pull-to-refresh) runs a full sync. No periodic or background sync.
@MainActor
@Observable
public final class LibraryModel {
    public enum State: Equatable, Sendable {
        /// No signed-in account.
        case noLibrary
        case opening
        case ready
        /// The database couldn't be opened.
        case unavailable(String)
    }

    public enum SyncStatus: Equatable, Sendable {
        case idle
        case syncing
        case succeeded
        case failed(LibrarySyncError)
    }

    /// What a library screen should show.
    public enum Presentation: Equatable, Sendable {
        case noLibrary
        case loading
        case content
        /// Synced fine; the account has no music.
        case empty
        /// Nothing saved yet and the first sync failed.
        case failed(LibrarySyncError)
        case unavailable(String)
    }

    public struct ActivationKey: Hashable, Sendable {
        public let scope: LibraryScope?
        public let isConnected: Bool
    }

    public private(set) var state: State = .noLibrary
    public private(set) var counts = LibraryCounts()
    public private(set) var syncStatus: SyncStatus = .idle
    public private(set) var lastReport: LibrarySyncReport?
    public private(set) var lastSync: Date?
    public private(set) var recentSearches: [RecentSearch] = []
    /// Incremented after every committed change; screens re-query when it changes.
    public private(set) var revision = 0
    /// Whether the open store's counts were read at least once. Until then its empty counts
    /// say nothing, so screens show loading, not "Couldn't Load Library".
    private var hasReadCounts = false

    public var scope: LibraryScope? { store?.scope }

    /// The open library's reader when it belongs to `scope`, else nil (Phase 38: autoplay reads the
    /// saved library of the account it was asked for, never another's).
    public func reader(for scope: LibraryScope) -> LibraryReader? {
        guard let store, store.scope == scope else { return nil }
        return store.reader
    }

    /// Called with the opened store (or nil when it closes); downloads use the same database.
    @ObservationIgnored public var onStoreChange: (@MainActor (LibraryStore?) -> Void)?
    /// Called after a sync finished (downloaded albums and playlists are re-read then).
    @ObservationIgnored public var onSyncCompleted: (@MainActor () -> Void)?
    /// Called after every re-read following a committed change (favorites, history and
    /// playlist edits are written through the same writer).
    @ObservationIgnored public var onReload: (@MainActor () -> Void)?
    /// Lyrics saved on this device for a server (`LyricsCache.savedLyrics`), indexed once per
    /// library for search; later answers come through `indexLyrics`.
    @ObservationIgnored public var savedLyrics: (@Sendable (_ serverID: String) async -> [LyricsIndexEntry])?
    private var savedLyricsTask: Task<Void, Never>?

    private let source: any LibrarySource
    private let location: LibraryLocation
    private var store: LibraryStore?
    private var sync: LibrarySync?
    private var changeObserver: Task<Void, Never>?
    /// Incremented by every open/close, so a slow open can't install an outdated store.
    private var generation = 0
    /// The open in progress and its account. An activation for the same account waits for it:
    /// two opens of the same file at once, while it was created or migrated, made one fail
    /// ("disk I/O error"); until the rebuild rule was narrowed, that even deleted and rebuilt the
    /// database (the launch activation and the one when the connection appears overlapped).
    private var opening: (scope: LibraryScope, task: Task<Void, Never>)?
    /// The file open running for each account, including one whose result a later open or
    /// close already discarded: it may still be creating or migrating the file. After a quick
    /// switch A → B → A, the new open of A waits for it instead of opening the same file at
    /// once (the second of two such opens failed: "table meta already exists").
    private var fileOpens: [LibraryScope: Task<LibraryStore, any Error>] = [:]
    private static let logger = Logger.finMusic("library")

    public init(source: any LibrarySource, location: LibraryLocation) {
        self.source = source
        self.location = location
    }

    // MARK: - Lifecycle

    public var activationKey: ActivationKey {
        ActivationKey(scope: source.libraryScope, isConnected: source.isConnected)
    }

    /// Shows the current account's saved library, then fetches changes if connected.
    public func activate() async {
        let scope = source.libraryScope
        if let opening, opening.scope == scope {
            await opening.task.value
        } else if scope != store?.scope || state != .ready {
            await open(scope)
        }
        if source.isConnected, store != nil {
            await runSync(.incremental)
        }
    }

    /// Pull-to-refresh: reconnects if needed, then lists everything again.
    public func refresh() async {
        if !source.isConnected {
            await source.reconnect()
        }
        await runSync(.full)
    }

    /// Deletes the saved library of a removed server (all its accounts).
    public func deleteData(forServer serverID: String) async {
        if store?.scope.serverID == JellyfinID.normalize(serverID) {
            close()
            state = .noLibrary
        }
        let location = location
        do {
            try await Task.detached { try location.deleteData(serverID: serverID) }.value
        } catch {
            Self.logger.error("Couldn't delete library data: \(Redactor.describe(error), privacy: .public)")
        }
    }

    public var presentation: Presentation {
        switch state {
        // An account whose library `activate()` hasn't opened yet (the first frames).
        case .noLibrary: return source.libraryScope == nil ? .noLibrary : .loading
        case .opening: return .loading
        case .unavailable(let message): return .unavailable(message)
        case .ready:
            if !counts.isEmpty { return .content }
            if !hasReadCounts { return .loading }
            switch syncStatus {
            case .syncing: return .loading
            case .failed(let error): return .failed(error)
            case .succeeded: return .empty
            case .idle: return lastSync != nil ? .empty : (source.isConnected ? .loading : .failed(.connection(.unreachable)))
            }
        }
    }

    private func open(_ scope: LibraryScope?) async {
        close()
        generation += 1
        let attempt = generation
        guard let scope else {
            state = .noLibrary
            return
        }
        state = .opening
        let task = Task { await load(scope, attempt: attempt) }
        opening = (scope, task)
        await task.value
        if attempt == generation { opening = nil }
    }

    private func load(_ scope: LibraryScope, attempt: Int) async {
        let location = location
        do {
            while let running = fileOpens[scope] {
                _ = await running.result
                if fileOpens[scope] == running { fileOpens[scope] = nil }
            }
            // Another account may have been chosen while waiting.
            guard attempt == generation else { return }
            // Opening may migrate or rebuild the file: keep it off the main actor.
            let fileOpen = Task.detached { try LibraryStore.open(scope, in: location) }
            fileOpens[scope] = fileOpen
            let result = await fileOpen.result
            if fileOpens[scope] == fileOpen { fileOpens[scope] = nil }
            let store = try result.get()
            guard attempt == generation else { return }
            self.store = store
            sync = LibrarySync(store: store)
            state = .ready
            onStoreChange?(store)
            await reload()
            // A close during the read (sign-out, account switch) must not leave an observer
            // on the closed store: it would keep the store's connections alive.
            guard attempt == generation else { return }
            observe(store)
            Task { await prepareSearch(store) }
        } catch {
            guard attempt == generation else { return }
            Self.logger.error("Couldn't open the library: \(Redactor.describe(error), privacy: .public)")
            state = .unavailable(Redactor.describe(error))
        }
    }

    private func close() {
        generation += 1
        opening = nil
        changeObserver?.cancel()
        changeObserver = nil
        if store != nil {
            onStoreChange?(nil)
        }
        if let sync {
            Task { await sync.cancel() }
        }
        savedLyricsTask?.cancel()
        savedLyricsTask = nil
        store = nil
        sync = nil
        counts = LibraryCounts()
        lastSync = nil
        lastReport = nil
        recentSearches = []
        syncStatus = .idle
        hasReadCounts = false
        revision += 1
    }

    /// Re-queries after background commits, coalescing bursts during a sync.
    private func observe(_ store: LibraryStore) {
        let changes = store.writer.changes
        changeObserver = Task { [weak self] in
            for await _ in changes {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled, self.store === store else { return }
                await self.reload()
            }
        }
    }

    private func runSync(_ mode: LibrarySyncMode) async {
        guard let store, let sync else { return }
        syncStatus = .syncing
        let client: any LibraryClient
        do {
            client = try await source.libraryClient(for: store.scope)
        } catch {
            guard self.store === store else { return }
            syncStatus = .failed(LibrarySyncError(error))
            return
        }
        let report = await sync.sync(mode, client: client)
        guard self.store === store else { return }
        lastReport = report
        if report.wasCancelled {
            syncStatus = .idle
        } else if let error = report.firstError {
            syncStatus = .failed(error)
        } else {
            syncStatus = .succeeded
        }
        await reload()
        onSyncCompleted?()
        Task { await prepareSearch(store) }
    }

    private func reload() async {
        guard let store else { return }
        let signpost = Signposts.poi.beginInterval("Library reload")
        defer { Signposts.poi.endInterval("Library reload", signpost) }
        do {
            let counts = try await store.reader.counts()
            let syncState = try await store.writer.syncState()
            let recent = try await store.reader.recentSearches()
            guard self.store === store else { return }
            self.counts = counts
            hasReadCounts = true
            lastSync = syncState.lastSync
            recentSearches = recent
            revision += 1
            onReload?()
            if counts.songs > 0 { indexSavedLyricsOnce(store) }
        } catch {
            Self.logger.error("Couldn't read the library: \(Redactor.describe(error), privacy: .public)")
            // Don't show loading forever: the sync state then decides what the screens say.
            if self.store === store { hasReadCounts = true }
        }
    }

    // MARK: - Queries (run on the reader actor)

    public func artists(offset: Int, limit: Int, direction: ListDirection = .ascending) async -> [Artist] {
        await read([]) { try await $0.artists(offset: offset, limit: limit, direction: direction) }
    }

    public func albums(offset: Int, limit: Int, direction: ListDirection = .ascending) async -> [Album] {
        await read([]) { try await $0.albums(offset: offset, limit: limit, direction: direction) }
    }

    public func songs(offset: Int, limit: Int, order: SongOrder = SongOrder()) async -> [Track] {
        await read([]) { try await $0.songs(offset: offset, limit: limit, order: order) }
    }

    public func playlists() async -> [Playlist] {
        await read([]) { try await $0.playlists() }
    }

    /// The playlist a link names (a widget's "Playing from"). A link's ID may be written in
    /// another letter case than the library's, so when none matches as written, case is
    /// ignored.
    public func playlist(linkedAs id: String) async -> Playlist? {
        await read(nil) { reader in
            if let playlist = try await reader.playlist(id: id) { return playlist }
            let lowered = id.lowercased()
            return try await reader.playlists().first { $0.id.lowercased() == lowered }
        }
    }

    public func genres() async -> [Genre] {
        await read([]) { try await $0.genres() }
    }

    public func recentlyAdded(limit: Int = 30) async -> [Album] {
        await read([]) { try await $0.recentlyAdded(limit: limit) }
    }

    public func album(id: String) async -> Album? {
        await read(nil) { try await $0.album(id: id) }
    }

    public func albums(byArtist artistID: String) async -> [Album] {
        await read([]) { try await $0.albums(byArtist: artistID) }
    }

    public func albums(inGenre genreID: String) async -> [Album] {
        await read([]) { try await $0.albums(inGenre: genreID) }
    }

    public func songs(inAlbum albumID: String) async -> [Track] {
        await read([]) { try await $0.songs(inAlbum: albumID) }
    }

    public func entries(inPlaylist playlistID: String) async -> [PlaylistEntry] {
        await read([]) { try await $0.entries(inPlaylist: playlistID) }
    }

    /// The album artist of a song's album, or an artist with the song's artist name.
    public func artist(for track: Track) async -> Artist? {
        await read(nil) { try await $0.artist(for: track) }
    }

    /// `includeProviderLyrics`: whether LRCLIB lyrics count (only while that setting is on,
    /// like Now Playing).
    public func search(_ text: String, includeProviderLyrics: Bool = false) async -> LibrarySearchResults {
        await read(LibrarySearchResults()) { try await $0.search(text, includeProviderLyrics: includeProviderLyrics) }
    }

    /// Recent searches to suggest while typing `text`.
    public func suggestions(for text: String) -> [RecentSearch] {
        RecentSearch.suggestions(for: text, in: recentSearches)
    }

    /// Typo correction's words are read off the main actor, before the user types.
    private func prepareSearch(_ store: LibraryStore) async {
        do {
            try await store.reader.prepareSearch()
        } catch {
            Self.logger.error("Couldn't prepare search: \(Redactor.describe(error), privacy: .public)")
        }
    }

    // MARK: - Saved lyrics for search

    /// Indexes lyrics just saved for a song of `serverID`'s library (ignored for another server).
    public func indexLyrics(_ entry: LyricsIndexEntry, serverID: String) async {
        guard let store, store.scope.serverID == JellyfinID.normalize(serverID) else { return }
        do {
            try await store.writer.indexLyrics([entry])
        } catch {
            Self.logger.error("Couldn't index lyrics: \(Redactor.describe(error), privacy: .public)")
        }
    }

    /// Indexes the lyrics saved before (for example before this version) once per library,
    /// as soon as it has songs to match them with.
    private func indexSavedLyricsOnce(_ store: LibraryStore) {
        guard savedLyricsTask == nil, let savedLyrics else { return }
        savedLyricsTask = Task { [weak self] in
            do {
                guard try await !store.writer.hasIndexedSavedLyrics() else { return }
                let entries = await savedLyrics(store.scope.serverID)
                guard let self, self.store === store, !Task.isCancelled else { return }
                try await store.writer.indexLyrics(entries)
                try await store.writer.setIndexedSavedLyrics()
            } catch {
                Self.logger.error("Couldn't index saved lyrics: \(Redactor.describe(error), privacy: .public)")
            }
        }
    }

    private func read<T: Sendable>(_ fallback: T, _ body: (LibraryReader) async throws -> T) async -> T {
        guard let reader = store?.reader else { return fallback }
        do {
            return try await body(reader)
        } catch {
            Self.logger.error("Library query failed: \(Redactor.describe(error), privacy: .public)")
            return fallback
        }
    }

    // MARK: - Recent searches

    public func addRecentSearch(_ text: String) async {
        await writeRecent { try await $0.addRecentSearch(text) }
    }

    public func deleteRecentSearch(_ search: RecentSearch) async {
        await writeRecent { try await $0.deleteRecentSearch(search) }
    }

    public func clearRecentSearches() async {
        await writeRecent { try await $0.clearRecentSearches() }
    }

    private func writeRecent(_ body: (LibraryWriter) async throws -> Void) async {
        guard let store else { return }
        do {
            try await body(store.writer)
            let recent = try await store.reader.recentSearches()
            guard self.store === store else { return }
            recentSearches = recent
        } catch {
            Self.logger.error("Recent searches failed: \(Redactor.describe(error), privacy: .public)")
        }
    }
}
