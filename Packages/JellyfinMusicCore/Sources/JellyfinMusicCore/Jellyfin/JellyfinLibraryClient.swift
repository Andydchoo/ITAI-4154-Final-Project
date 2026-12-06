import Foundation

/// `LibraryClient` for one verified, authenticated connection. Created by `ServerAccounts`
/// (which owns the token) for the alias that passed the `ServerId` check. Every request goes
/// through `JellyfinAPI.authorizedRequest`, so the transport policy is enforced per call.
///
/// Endpoints and fields were verified read-only against Jellyfin 12.1.0:
/// `/Items`, `/Artists/AlbumArtists`, `/MusicGenres`, `/Playlists/{id}/Items`.
struct JellyfinLibraryClient: LibraryClient {
    let api: JellyfinAPI
    let alias: ServerAlias
    let token: String
    let userID: String

    /// Creation order, so items added during a sync land on later pages instead of
    /// shifting earlier ones.
    private static let creationOrder = [
        URLQueryItem(name: "SortBy", value: "DateCreated,SortName"),
        URLQueryItem(name: "SortOrder", value: "Ascending"),
    ]
    private static let nameOrder = [
        URLQueryItem(name: "SortBy", value: "SortName"),
        URLQueryItem(name: "SortOrder", value: "Ascending"),
    ]

    func artists(_ page: PageRequest) async throws -> LibraryPage<ArtistRecord> {
        try await fetch("Artists/AlbumArtists", page, Self.nameOrder + [
            URLQueryItem(name: "Fields", value: "SortName"),
        ]) { $0.artistRecord }
    }

    func albums(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<AlbumRecord> {
        try await fetch("Items", page, Self.creationOrder + Self.changed(since: changedSince) + [
            URLQueryItem(name: "IncludeItemTypes", value: "MusicAlbum"),
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "Fields", value: "DateCreated,SortName,ChildCount,Genres"),
        ]) { $0.albumRecord }
    }

    func tracks(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<TrackRecord> {
        try await fetch("Items", page, Self.creationOrder + Self.changed(since: changedSince) + [
            URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
            URLQueryItem(name: "Recursive", value: "true"),
            // People: composers for search (+18 % payload per song, measured live 2026-10-29).
            URLQueryItem(name: "Fields", value: "DateCreated,SortName,People"),
        ]) { $0.trackRecord }
    }

    func playlists(_ page: PageRequest) async throws -> LibraryPage<PlaylistRecord> {
        try await fetch("Items", page, Self.creationOrder + [
            URLQueryItem(name: "IncludeItemTypes", value: "Playlist"),
            URLQueryItem(name: "MediaTypes", value: "Audio"),
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "Fields", value: "DateCreated,SortName,ChildCount"),
        ]) { $0.playlistRecord }
    }

    func genres(_ page: PageRequest) async throws -> LibraryPage<GenreRecord> {
        try await fetch("MusicGenres", page, Self.nameOrder + [
            URLQueryItem(name: "Fields", value: "SortName"),
        ]) { $0.genreRecord }
    }

    func playlistEntries(playlistID: String, _ page: PageRequest) async throws -> LibraryPage<PlaylistEntryRecord> {
        guard JellyfinID.isValid(playlistID) else { throw ConnectionError.invalidResponse }
        return try await fetch("Playlists/\(playlistID)/Items", page, []) { $0.playlistEntryRecord }
    }

    // MARK: - Plumbing

    private static func changed(since date: Date?) -> [URLQueryItem] {
        guard let date else { return [] }
        return [URLQueryItem(name: "MinDateLastSaved", value: date.ISO8601Format())]
    }

    private func fetch<Record: Sendable>(
        _ path: String, _ page: PageRequest, _ query: [URLQueryItem], map: (BaseItemDTO) -> Record?
    ) async throws -> LibraryPage<Record> {
        let common = [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "StartIndex", value: String(page.startIndex)),
            URLQueryItem(name: "Limit", value: String(page.limit)),
            URLQueryItem(name: "EnableTotalRecordCount", value: "true"),
            URLQueryItem(name: "EnableUserData", value: "false"),
            URLQueryItem(name: "ImageTypeLimit", value: "1"),
            URLQueryItem(name: "EnableImageTypes", value: "Primary"),
        ]
        let (data, serverDate) = try await api.get(at: alias, token: token, path: path, query: common + query)
        guard let response = try? JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: data) else {
            throw ConnectionError.invalidResponse
        }
        // Items with an ID that can't be used safely are skipped like undecodable ones.
        let valid = response.items.filter { JellyfinID.isValid($0.id) }
        let records = valid.compactMap(map)
        return LibraryPage(
            items: records,
            totalCount: response.totalRecordCount ?? (page.startIndex + response.items.count),
            skippedCount: response.skippedCount + (response.items.count - records.count),
            serverDate: serverDate
        )
    }
}
