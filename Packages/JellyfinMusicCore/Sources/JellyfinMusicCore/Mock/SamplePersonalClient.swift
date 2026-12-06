import Foundation

/// The fixture library's favorites, plays and playlists, kept in memory for one launch
/// (previews, UI tests, `-FinMusicMockLibrary`). Playlists start as the fixtures list them;
/// edits follow Jellyfin 12.1 (a song's entry ID is the song's ID).
public actor SamplePersonalServer {
    private var favorites: Set<String> = []
    private var plays: [String: (count: Int, last: Date)] = [:]
    private var playlists: [String: PlaylistSnapshot]?
    private var created = 0

    public init() {}

    private func loaded() async throws -> [String: PlaylistSnapshot] {
        if let playlists { return playlists }
        let client = MockLibraryClient()
        var result: [String: PlaylistSnapshot] = [:]
        for playlist in try await client.playlists(PageRequest(startIndex: 0, limit: 1_000)).items {
            let entries = try await client.playlistEntries(playlistID: playlist.id, PageRequest(startIndex: 0, limit: 10_000)).items
            result[playlist.id] = PlaylistSnapshot(name: playlist.name, entries: entries)
        }
        if let playlists { return playlists }
        playlists = result
        return result
    }

    func favoriteIDs() -> Set<String> { favorites }

    func setFavorite(_ id: String, _ on: Bool) -> Bool {
        if on { favorites.insert(id) } else { favorites.remove(id) }
        return on
    }

    func played(_ id: String, at date: Date) {
        plays[id] = ((plays[id]?.count ?? 0) + 1, date)
    }

    func userData(_ id: String) -> UserItemData {
        UserItemData(isFavorite: favorites.contains(id), playCount: plays[id]?.count ?? 0, lastPlayed: plays[id]?.last)
    }

    func playlist(_ id: String) async throws -> PlaylistSnapshot {
        guard var playlist = try await loaded()[id] else { throw ConnectionError.serverError(404) }
        // Every item is visible here.
        playlist.itemIDs = playlist.trackIDs
        return playlist
    }

    func create(name: String, trackIDs: [String]) async throws -> String {
        var all = try await loaded()
        created += 1
        let id = String(format: "%032x", 0x5a_0000 + created)
        all[id] = PlaylistSnapshot(name: name, entries: trackIDs.map { PlaylistEntryRecord(entryID: $0, trackID: $0) })
        playlists = all
        return id
    }

    func perform(_ request: PlaylistRequest, on id: String) async throws {
        var all = try await loaded()
        guard var playlist = all[id] else { throw ConnectionError.serverError(404) }
        switch request {
        case .add(let trackIDs):
            playlist.entries += trackIDs.map { PlaylistEntryRecord(entryID: $0, trackID: $0) }
        case .insert(let trackID, let position):
            playlist.entries.insert(PlaylistEntryRecord(entryID: trackID, trackID: trackID),
                                    at: min(max(position, 0), playlist.entries.count))
        case .remove(let entryIDs):
            playlist.entries.removeAll { entryIDs.contains($0.entryID) }
        case .move(let entryID, let newIndex):
            if let from = playlist.entries.firstIndex(where: { $0.entryID == entryID }) {
                let entry = playlist.entries.remove(at: from)
                playlist.entries.insert(entry, at: min(newIndex, playlist.entries.count))
            }
        case .rename(let name):
            playlist.name = name
        }
        all[id] = playlist
        playlists = all
    }

    func delete(_ id: String) async throws {
        var all = try await loaded()
        guard all.removeValue(forKey: id) != nil else { throw ConnectionError.serverError(404) }
        playlists = all
    }
}

/// `PersonalClient` over `SamplePersonalServer`; every playlist is editable.
struct SamplePersonalClient: PersonalClient {
    let server: SamplePersonalServer
    let scope: LibraryScope

    init(server: SamplePersonalServer, scope: LibraryScope = .sample) {
        self.server = server
        self.scope = scope
    }

    func favoriteTrackIDs() async throws -> Set<String> { await server.favoriteIDs() }
    func setFavorite(_ itemID: String, _ favorite: Bool) async throws -> Bool { await server.setFavorite(itemID, favorite) }
    func reportPlayed(_ itemID: String, at date: Date) async throws { await server.played(itemID, at: date) }
    func userData(_ itemID: String) async throws -> UserItemData { await server.userData(itemID) }
    func playlist(_ id: String) async throws -> PlaylistSnapshot { try await server.playlist(id) }

    func playlistAccess(_ id: String) async throws -> PlaylistAccess {
        _ = try await server.playlist(id)
        return PlaylistAccess(canEdit: true, canDelete: true)
    }

    func createPlaylist(name: String, trackIDs: [String]) async throws -> String {
        try await server.create(name: name, trackIDs: trackIDs)
    }

    func perform(_ request: PlaylistRequest, onPlaylist id: String) async throws {
        try await server.perform(request, on: id)
    }

    func deletePlaylist(_ id: String) async throws { try await server.delete(id) }
}
