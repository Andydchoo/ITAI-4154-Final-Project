import Foundation

/// A song's play state for this account on the server.
public struct UserItemData: Equatable, Sendable {
    public var isFavorite: Bool
    public var playCount: Int
    public var lastPlayed: Date?

    public init(isFavorite: Bool = false, playCount: Int = 0, lastPlayed: Date? = nil) {
        self.isFavorite = isFavorite
        self.playCount = playCount
        self.lastPlayed = lastPlayed
    }
}

/// What this account may do with a playlist.
public struct PlaylistAccess: Equatable, Sendable {
    /// Add, remove, move, rename: the owner, or a share with edit rights.
    public var canEdit: Bool
    /// Delete: the owner, or an administrator.
    public var canDelete: Bool

    public init(canEdit: Bool, canDelete: Bool) {
        self.canEdit = canEdit
        self.canDelete = canDelete
    }
}

/// The account's writes and the reads they depend on: favorites, play reports, playlists.
/// This is the adapter boundary; `JellyfinPersonalClient` is the live one.
/// Errors are `ConnectionError`s: `serverError(404)` for something that no longer exists,
/// `accessDenied` for a refused permission.
public protocol PersonalClient: Sendable {
    /// The account this client acts for (normalized IDs).
    var scope: LibraryScope { get }
    func favoriteTrackIDs() async throws -> Set<String>
    /// Sets the favorite state; returns the state the server reports afterwards.
    func setFavorite(_ itemID: String, _ favorite: Bool) async throws -> Bool
    /// Counts one play that ended at `date` (play count + 1, last played = `date`).
    func reportPlayed(_ itemID: String, at date: Date) async throws
    func userData(_ itemID: String) async throws -> UserItemData
    /// The playlist's name and entries, in order (a complete listing), and every item ID
    /// including those this account can't see (`itemIDs`).
    func playlist(_ id: String) async throws -> PlaylistSnapshot
    func playlistAccess(_ id: String) async throws -> PlaylistAccess
    /// Creates a private audio playlist; returns its ID.
    func createPlaylist(name: String, trackIDs: [String]) async throws -> String
    func perform(_ request: PlaylistRequest, onPlaylist id: String) async throws
    /// Deletes a playlist (only after checking that `id` is a playlist).
    func deletePlaylist(_ id: String) async throws
}

/// Where the personal sync gets a client for the signed-in account.
@MainActor
public protocol PersonalClientProvider: AnyObject {
    /// A client for `scope` on the current verified connection; throws when there is none.
    func personalClient(for scope: LibraryScope) async throws -> any PersonalClient
}

/// Favorites, play reports and playlist edits on one verified alias (created only by
/// `ServerAccounts`; the token stays in memory).
///
/// Endpoints (official SDK 3.3.0 `Paths`; behavior from the Jellyfin 12.1 source and a
/// read-only probe, see docs/ARCHITECTURE.md › Verified in Phase 06):
/// - `POST`/`DELETE /UserFavoriteItems/{id}`; favorites listing `GET /Items?…Filters=IsFavorite`.
/// - `POST /UserPlayedItems/{id}?datePlayed=yyyyMMddHHmmss` (UTC); `GET /UserItems/{id}/UserData`.
/// - `GET /Items?ids={id}` (name), `GET /Playlists/{id}/Items` (entries with `PlaylistItemId`,
///   only those this account can see), `GET /Playlists/{id}` (`ItemIds`: every item, which
///   `position` counts).
/// - `GET /Playlists/{id}` (shares) and `GET /Playlists/{id}/Users` (owner only) for access.
/// - `POST /Playlists`, `POST /Playlists/{id}` (rename), `POST /Playlists/{id}/Items?ids=&position=`,
///   `DELETE /Playlists/{id}/Items?entryIds=`, `POST /Playlists/{id}/Items/{entryId}/Move/{index}`.
/// - `DELETE /Items/{id}`, sent only after `GET /Playlists/{id}` answered 200: on any other
///   item it would delete library files.
struct JellyfinPersonalClient: PersonalClient {
    let api: JellyfinAPI
    let alias: ServerAlias
    let token: String
    let scope: LibraryScope

    private var userID: String { scope.userID }

    func favoriteTrackIDs() async throws -> Set<String> {
        var ids = Set<String>()
        var start = 0
        while true {
            let (data, _) = try await api.get(at: alias, token: token, path: "Items", query: [
                URLQueryItem(name: "userId", value: userID),
                URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
                URLQueryItem(name: "Recursive", value: "true"),
                URLQueryItem(name: "Filters", value: "IsFavorite"),
                URLQueryItem(name: "EnableUserData", value: "false"),
                URLQueryItem(name: "EnableImages", value: "false"),
                URLQueryItem(name: "EnableTotalRecordCount", value: "true"),
                URLQueryItem(name: "StartIndex", value: String(start)),
                URLQueryItem(name: "Limit", value: "500"),
            ])
            guard let page = try? JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: data) else {
                throw ConnectionError.invalidResponse
            }
            for item in page.items where JellyfinID.isValid(item.id) {
                ids.insert(JellyfinID.normalize(item.id))
            }
            start += page.items.count + page.skippedCount
            if page.items.isEmpty || start >= (page.totalRecordCount ?? 0) { return ids }
        }
    }

    func setFavorite(_ itemID: String, _ favorite: Bool) async throws -> Bool {
        try Self.check(itemID)
        let (data, _) = try await api.send(favorite ? "POST" : "DELETE", at: alias, token: token,
                                           path: "UserFavoriteItems/\(itemID)", query: [URLQueryItem(name: "userId", value: userID)])
        guard let dto = try? JellyfinDecoding.makeDecoder().decode(UserItemDataDTO.self, from: data) else {
            throw ConnectionError.invalidResponse
        }
        return dto.isFavorite ?? favorite
    }

    func reportPlayed(_ itemID: String, at date: Date) async throws {
        try Self.check(itemID)
        _ = try await api.send("POST", at: alias, token: token, path: "UserPlayedItems/\(itemID)", query: [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "datePlayed", value: Self.playedDate(date)),
        ])
    }

    func userData(_ itemID: String) async throws -> UserItemData {
        try Self.check(itemID)
        let (data, _) = try await api.get(at: alias, token: token, path: "UserItems/\(itemID)/UserData",
                                          query: [URLQueryItem(name: "userId", value: userID)])
        guard let dto = try? JellyfinDecoding.makeDecoder().decode(UserItemDataDTO.self, from: data) else {
            throw ConnectionError.invalidResponse
        }
        return UserItemData(isFavorite: dto.isFavorite ?? false, playCount: dto.playCount ?? 0, lastPlayed: dto.lastPlayedDate)
    }

    func playlist(_ id: String) async throws -> PlaylistSnapshot {
        try Self.check(id)
        let (itemData, _) = try await api.get(at: alias, token: token, path: "Items", query: [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "ids", value: id),
            URLQueryItem(name: "EnableUserData", value: "false"),
            URLQueryItem(name: "EnableImages", value: "false"),
        ])
        guard let items = try? JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: itemData) else {
            throw ConnectionError.invalidResponse
        }
        guard let item = items.items.first(where: { JellyfinID.normalize($0.id) == JellyfinID.normalize(id) }), item.type == "Playlist"
        else { throw ConnectionError.serverError(404) }
        var entries: [PlaylistEntryRecord] = []
        var start = 0
        while true {
            let (data, _) = try await api.get(at: alias, token: token, path: "Playlists/\(id)/Items", query: [
                URLQueryItem(name: "userId", value: userID),
                URLQueryItem(name: "StartIndex", value: String(start)),
                URLQueryItem(name: "Limit", value: "500"),
                URLQueryItem(name: "EnableUserData", value: "false"),
                URLQueryItem(name: "EnableImages", value: "false"),
            ])
            guard let page = try? JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: data) else {
                throw ConnectionError.invalidResponse
            }
            // Edits are planned against this listing, so it must be complete.
            guard page.skippedCount == 0 else { throw ConnectionError.invalidResponse }
            for dto in page.items {
                guard let entry = dto.playlistEntryRecord else { throw ConnectionError.invalidResponse }
                entries.append(entry)
            }
            start += page.items.count
            if page.items.isEmpty || start >= (page.totalRecordCount ?? 0) { break }
        }
        let (detailData, _) = try await api.get(at: alias, token: token, path: "Playlists/\(id)", query: [])
        guard let detail = try? JellyfinDecoding.makeDecoder().decode(PlaylistDTO.self, from: detailData),
              let itemIDs = detail.itemIDs, itemIDs.allSatisfy(JellyfinID.isValid)
        else { throw ConnectionError.invalidResponse }
        return PlaylistSnapshot(name: item.name ?? "", entries: entries, itemIDs: itemIDs.map(JellyfinID.normalize))
    }

    func playlistAccess(_ id: String) async throws -> PlaylistAccess {
        try Self.check(id)
        let (data, _) = try await api.get(at: alias, token: token, path: "Playlists/\(id)", query: [])
        guard let detail = try? JellyfinDecoding.makeDecoder().decode(PlaylistDTO.self, from: data) else {
            throw ConnectionError.invalidResponse
        }
        // Owner-only endpoint: 200 for the owner, 403 for everyone else.
        let isOwner: Bool
        do {
            _ = try await api.get(at: alias, token: token, path: "Playlists/\(id)/Users", query: [])
            isOwner = true
        } catch ConnectionError.accessDenied {
            isOwner = false
        }
        let me = JellyfinID.normalize(userID)
        let shareCanEdit = detail.shares?.contains { JellyfinID.normalize($0.userID ?? "") == me && $0.canEdit == true } ?? false
        let isAdministrator = isOwner ? false : try await self.isAdministrator()
        return PlaylistAccess(canEdit: isOwner || shareCanEdit, canDelete: isOwner || isAdministrator)
    }

    func createPlaylist(name: String, trackIDs: [String]) async throws -> String {
        for id in trackIDs { try Self.check(id) }
        let body = try JSONEncoder().encode(CreatePlaylistDTO(name: name, ids: trackIDs, userID: userID, mediaType: "Audio", isPublic: false))
        let (data, _) = try await api.send("POST", at: alias, token: token, path: "Playlists", body: body)
        guard let result = try? JellyfinDecoding.makeDecoder().decode(PlaylistCreationResultDTO.self, from: data),
              let id = result.id, JellyfinID.isValid(id)
        else { throw ConnectionError.invalidResponse }
        return JellyfinID.normalize(id)
    }

    func perform(_ request: PlaylistRequest, onPlaylist id: String) async throws {
        try Self.check(id)
        switch request {
        case .add(let trackIDs):
            for trackID in trackIDs { try Self.check(trackID) }
            _ = try await api.send("POST", at: alias, token: token, path: "Playlists/\(id)/Items", query: [
                URLQueryItem(name: "ids", value: trackIDs.joined(separator: ",")),
                URLQueryItem(name: "userId", value: userID),
            ])
        case .insert(let trackID, let position):
            try Self.check(trackID)
            guard position >= 0 else { throw ConnectionError.invalidResponse }
            _ = try await api.send("POST", at: alias, token: token, path: "Playlists/\(id)/Items", query: [
                URLQueryItem(name: "ids", value: trackID),
                URLQueryItem(name: "position", value: String(position)),
                URLQueryItem(name: "userId", value: userID),
            ])
        case .remove(let entryIDs):
            for entryID in entryIDs { try Self.check(entryID) }
            _ = try await api.send("DELETE", at: alias, token: token, path: "Playlists/\(id)/Items", query: [
                URLQueryItem(name: "entryIds", value: entryIDs.joined(separator: ",")),
            ])
        case .move(let entryID, let newIndex):
            try Self.check(entryID)
            guard newIndex >= 0 else { throw ConnectionError.invalidResponse }
            _ = try await api.send("POST", at: alias, token: token, path: "Playlists/\(id)/Items/\(entryID)/Move/\(newIndex)")
        case .rename(let name):
            let body = try JSONEncoder().encode(UpdatePlaylistDTO(name: name))
            _ = try await api.send("POST", at: alias, token: token, path: "Playlists/\(id)", body: body)
        }
    }

    func deletePlaylist(_ id: String) async throws {
        try Self.check(id)
        // Throws serverError(404) unless `id` is a playlist this account can see.
        _ = try await api.get(at: alias, token: token, path: "Playlists/\(id)", query: [])
        // This endpoint answers 401 when the account may not delete the item.
        _ = try await api.send("DELETE", at: alias, token: token, path: "Items/\(id)", unauthorized: .accessDenied)
    }

    private func isAdministrator() async throws -> Bool {
        let (data, _) = try await api.get(at: alias, token: token, path: "Users/Me", query: [])
        return (try? JellyfinDecoding.makeDecoder().decode(UserPolicyDTO.self, from: data))?.policy?.isAdministrator ?? false
    }

    /// Item IDs go into URL paths only if they look like Jellyfin IDs.
    private static func check(_ id: String) throws {
        guard JellyfinID.isValid(id) else { throw ConnectionError.invalidResponse }
    }

    /// The format Jellyfin's `LegacyDateTimeModelBinder` reads as UTC (`yyyyMMddHHmmss`).
    static func playedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter.string(from: date)
    }
}

// MARK: - Wire types (Jellyfin's PascalCase JSON)

struct UserItemDataDTO: Decodable, Sendable {
    let isFavorite: Bool?
    let playCount: Int?
    let lastPlayedDate: Date?

    enum CodingKeys: String, CodingKey {
        case isFavorite = "IsFavorite"
        case playCount = "PlayCount"
        case lastPlayedDate = "LastPlayedDate"
    }
}

struct PlaylistDTO: Decodable, Sendable {
    struct Share: Decodable, Sendable {
        let userID: String?
        let canEdit: Bool?
        enum CodingKeys: String, CodingKey {
            case userID = "UserId"
            case canEdit = "CanEdit"
        }
    }

    let openAccess: Bool?
    let shares: [Share]?
    let itemIDs: [String]?

    enum CodingKeys: String, CodingKey {
        case openAccess = "OpenAccess"
        case shares = "Shares"
        case itemIDs = "ItemIds"
    }
}

struct UserPolicyDTO: Decodable, Sendable {
    struct Policy: Decodable, Sendable {
        let isAdministrator: Bool?
        enum CodingKeys: String, CodingKey { case isAdministrator = "IsAdministrator" }
    }

    let policy: Policy?
    enum CodingKeys: String, CodingKey { case policy = "Policy" }
}

struct CreatePlaylistDTO: Encodable, Sendable {
    let name: String
    let ids: [String]
    let userID: String
    let mediaType: String
    let isPublic: Bool

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case ids = "Ids"
        case userID = "UserId"
        case mediaType = "MediaType"
        case isPublic = "IsPublic"
    }
}

struct UpdatePlaylistDTO: Encodable, Sendable {
    let name: String
    enum CodingKeys: String, CodingKey { case name = "Name" }
}

struct PlaylistCreationResultDTO: Decodable, Sendable {
    let id: String?
    enum CodingKeys: String, CodingKey { case id = "Id" }
}
