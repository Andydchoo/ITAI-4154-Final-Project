import Foundation
import Synchronization
@testable import JellyfinMusicCore

/// An in-memory Jellyfin account for favorites, plays and playlists, with the semantics of
/// the 12.1 source (`PlaylistManager`, `PlaylistsController`): a playlist's entries are its
/// `LinkedChildren`; the listing shows those that resolve and that this user may see,
/// `itemIDs` those that resolve; remove by entry ID takes every entry with that ID and drops
/// unresolved ones; add inserts at `position` of all entries; move runs the server's own
/// index arithmetic (neighbor found by ID, positions over every entry); unknown entry IDs
/// are ignored with success; duplicates may be added; and (by default) an entry's ID is the
/// song's ID. Failures can be injected per request kind.
final class FakePersonalServer: Sendable {
    enum EntryIDs: Sendable {
        /// Jellyfin 12.1: `PlaylistItemId` == the song's item ID.
        case songID
        /// A fresh unique ID per entry (servers whose entries have their own IDs).
        case unique
    }

    enum Failure: Sendable {
        /// The request never arrives.
        case before(ConnectionError)
        /// The server applies the request, then the answer is lost.
        case after(ConnectionError)
        /// No failure (to fail a later request of the same kind).
        case pass
    }

    struct Playlist: Sendable {
        var name: String
        var entries: [PlaylistEntryRecord]
        var owner: String
        var editors: Set<String> = []
    }

    struct State: Sendable {
        var favorites: Set<String> = []
        var plays: [String: (count: Int, last: Date?)] = [:]
        var playlists: [String: Playlist] = [:]
        var administrators: Set<String> = []
        var entryIDs: EntryIDs = .songID
        var nextEntry = 0
        var nextPlaylist = 0
        /// Requests that change something, in order (e.g. "played <id>", "move <entry> 2").
        var writes: [String] = []
        /// Every request, in order ("GET playlist <id>", …).
        var log: [String] = []
        var failures: [String: [Failure]] = [:]
        /// Moves are accepted but do nothing (like an unknown entry ID).
        var ignoresMoves = false
        /// Positioned adds are accepted but do nothing (like a song it won't add).
        var ignoresInserts = false
        /// Songs this user may not see (e.g. parental rating): in `itemIDs`, not in the listing.
        var hidden: Set<String> = []
        /// Songs deleted from the library but still linked: in neither.
        var missing: Set<String> = []
        /// Runs after each playlist request (another device editing meanwhile).
        var afterPerform: (@Sendable (inout State) -> Void)?
    }

    let state = Mutex(State())

    init(entryIDs: EntryIDs = .songID) {
        state.withLock { $0.entryIDs = entryIDs }
    }

    func client(for scope: LibraryScope) -> FakePersonalClient {
        FakePersonalClient(server: self, scope: scope)
    }

    func addPlaylist(_ id: String, name: String, trackIDs: [String], owner: String) {
        state.withLock { state in
            let entries = trackIDs.map { PlaylistEntryRecord(entryID: Self.entryID(for: $0, in: &state), trackID: $0) }
            state.playlists[id] = Playlist(name: name, entries: entries, owner: owner)
        }
    }

    /// Fails the next requests of `kind` ("favorite", "played", "userData", "playlist",
    /// "perform", "create", "delete", "favorites", "access").
    func fail(_ kind: String, _ failures: Failure...) {
        state.withLock { $0.failures[kind, default: []].append(contentsOf: failures) }
    }

    var writes: [String] { state.withLock { $0.writes } }
    var log: [String] { state.withLock { $0.log } }

    /// Every entry the server keeps (hidden and missing songs included).
    func trackIDs(_ playlistID: String) -> [String] {
        state.withLock { $0.playlists[playlistID]?.entries.map(\.trackID) ?? [] }
    }

    /// Entries that resolve to a song in the library.
    fileprivate static func resolved(_ entries: [PlaylistEntryRecord], _ state: State) -> [PlaylistEntryRecord] {
        entries.filter { !state.missing.contains($0.trackID) }
    }

    /// Gives every entry a new ID (a server whose entry IDs aren't stable).
    func renumberEntries(_ playlistID: String) {
        state.withLock { state in
            guard var playlist = state.playlists[playlistID] else { return }
            playlist.entries = playlist.entries.map { PlaylistEntryRecord(entryID: Self.entryID(for: $0.trackID, in: &state), trackID: $0.trackID) }
            state.playlists[playlistID] = playlist
        }
    }

    /// `PlaylistManager.MoveItemAsync` (12.1), step by step.
    fileprivate static func move(_ entryID: String, to newIndex: Int, in playlist: inout Playlist, _ state: State) throws {
        let children = resolved(playlist.entries, state)
        let accessible = children.filter { !state.hidden.contains($0.trackID) }
        let oldIndexAccessible = accessible.firstIndex { $0.entryID == entryID } ?? -1
        if oldIndexAccessible == newIndex { return }
        let prior = max(newIndex - 1, 0)
        // `accessibleChildren[newPriorItemIndex]` throws past the end: a 500.
        guard accessible.indices.contains(prior) else { throw ConnectionError.serverError(500) }
        let priorAll = children.firstIndex { $0.entryID == accessible[prior].entryID } ?? -1
        let adjusted = newIndex == 0 ? (priorAll > 0 ? priorAll - 1 : 0) : priorAll + 1
        guard let item = playlist.entries.firstIndex(where: { $0.entryID == entryID }) else { return }
        var list = playlist.entries
        let entry = list.remove(at: item)
        if newIndex >= list.count {
            list.append(entry)
        } else {
            list.insert(entry, at: adjusted)
        }
        playlist.entries = list
    }

    fileprivate static func entryID(for trackID: String, in state: inout State) -> String {
        switch state.entryIDs {
        case .songID:
            return trackID
        case .unique:
            state.nextEntry += 1
            return FakeLibraryServer.hex("en", state.nextEntry)
        }
    }

    /// Runs one request: logs it, applies an injected failure, then `body`.
    fileprivate func handle<T: Sendable>(_ kind: String, _ description: String, _ body: (inout State) throws -> T) throws -> T {
        try state.withLock { state in
            state.log.append("\(kind) \(description)")
            let failure = state.failures[kind]?.isEmpty == false ? state.failures[kind]!.removeFirst() : nil
            if case .pass = failure { return try body(&state) }
            if case .before(let error) = failure { throw error }
            let result = try body(&state)
            if case .after(let error) = failure { throw error }
            return result
        }
    }
}

struct FakePersonalClient: PersonalClient {
    let server: FakePersonalServer
    let scope: LibraryScope

    private var user: String { scope.userID }

    func favoriteTrackIDs() async throws -> Set<String> {
        try server.handle("favorites", "") { $0.favorites }
    }

    func setFavorite(_ itemID: String, _ favorite: Bool) async throws -> Bool {
        try server.handle("favorite", "\(itemID) \(favorite)") { state in
            state.writes.append("favorite \(itemID) \(favorite)")
            if favorite { state.favorites.insert(itemID) } else { state.favorites.remove(itemID) }
            return favorite
        }
    }

    func reportPlayed(_ itemID: String, at date: Date) async throws {
        try server.handle("played", itemID) { state in
            state.writes.append("played \(itemID) \(Int(date.timeIntervalSince1970))")
            let old = state.plays[itemID] ?? (0, nil)
            // MarkPlayed stores the date to the second (yyyyMMddHHmmss).
            state.plays[itemID] = (old.count + 1, Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)))
        }
    }

    func userData(_ itemID: String) async throws -> UserItemData {
        try server.handle("userData", itemID) { state in
            let plays = state.plays[itemID] ?? (0, nil)
            return UserItemData(isFavorite: state.favorites.contains(itemID), playCount: plays.count, lastPlayed: plays.last)
        }
    }

    func playlist(_ id: String) async throws -> PlaylistSnapshot {
        try server.handle("playlist", id) { state in
            guard let playlist = state.playlists[id] else { throw ConnectionError.serverError(404) }
            let resolved = FakePersonalServer.resolved(playlist.entries, state)
            return PlaylistSnapshot(name: playlist.name, entries: resolved.filter { !state.hidden.contains($0.trackID) },
                                    itemIDs: resolved.map(\.trackID))
        }
    }

    func playlistAccess(_ id: String) async throws -> PlaylistAccess {
        try server.handle("access", id) { [user] state in
            guard let playlist = state.playlists[id] else { throw ConnectionError.serverError(404) }
            let owner = playlist.owner == user
            return PlaylistAccess(canEdit: owner || playlist.editors.contains(user),
                                  canDelete: owner || state.administrators.contains(user))
        }
    }

    func createPlaylist(name: String, trackIDs: [String]) async throws -> String {
        try server.handle("create", name) { [user] state in
            state.nextPlaylist += 1
            let id = FakeLibraryServer.hex("pn", state.nextPlaylist)
            let entries = trackIDs.map { PlaylistEntryRecord(entryID: FakePersonalServer.entryID(for: $0, in: &state), trackID: $0) }
            state.playlists[id] = FakePersonalServer.Playlist(name: name, entries: entries, owner: user)
            state.writes.append("create \(name)")
            return id
        }
    }

    func perform(_ request: PlaylistRequest, onPlaylist id: String) async throws {
        try server.handle("perform", "\(request)") { [user] state in
            guard var playlist = state.playlists[id] else { throw ConnectionError.serverError(404) }
            guard playlist.owner == user || playlist.editors.contains(user) else { throw ConnectionError.accessDenied }
            switch request {
            case .add(let trackIDs):
                state.writes.append("add \(trackIDs.count)")
                playlist.entries += trackIDs.map { PlaylistEntryRecord(entryID: FakePersonalServer.entryID(for: $0, in: &state), trackID: $0) }
            case .insert(let trackID, let position):
                state.writes.append("insert \(trackID) \(position)")
                guard !state.ignoresInserts else { break }
                let entry = PlaylistEntryRecord(entryID: FakePersonalServer.entryID(for: trackID, in: &state), trackID: trackID)
                playlist.entries.insert(entry, at: min(max(position, 0), playlist.entries.count))
            case .remove(let entryIDs):
                state.writes.append("remove \(entryIDs.joined(separator: ","))")
                playlist.entries = FakePersonalServer.resolved(playlist.entries, state).filter { !entryIDs.contains($0.entryID) }
            case .move(let entryID, let newIndex):
                state.writes.append("move \(entryID) \(newIndex)")
                if !state.ignoresMoves {
                    try FakePersonalServer.move(entryID, to: newIndex, in: &playlist, state)
                }
            case .rename(let name):
                state.writes.append("rename \(name)")
                playlist.name = name
            }
            state.playlists[id] = playlist
            if let hook = state.afterPerform { hook(&state) }
        }
    }

    func deletePlaylist(_ id: String) async throws {
        try server.handle("delete", id) { [user] state in
            guard let playlist = state.playlists[id] else { throw ConnectionError.serverError(404) }
            guard playlist.owner == user || state.administrators.contains(user) else { throw ConnectionError.accessDenied }
            state.writes.append("delete \(id)")
            state.playlists[id] = nil
        }
    }
}
