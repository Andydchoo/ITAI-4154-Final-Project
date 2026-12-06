import Foundation
import Testing
@testable import JellyfinMusicCore

/// Read-only probe of the endpoints Phase 06 builds on (favorites, playlists, user data),
/// run by `scripts/test-live.sh` when `LIVE_FILTER` names it. **Only `GET` requests**: no
/// favorite, playlist or play-state write is sent. It prints field names, counts, booleans
/// and HTTP statuses, never library values, names, tokens or host names.
@Suite("Live personalization probe", .serialized, .enabled(if: LiveEnvironment.isConfigured, "JF_TEST_* not set"))
struct LivePersonalizationProbeTests {
    @Test func personalizationEndpointShapes() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-personalization-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let probe = Probe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        do {
            try await run(probe)
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    /// The app's own client, read paths only (`favoriteTrackIDs`, `playlist`, `playlistAccess`,
    /// `userData`), through `ServerAccounts` with its alias and session checks.
    @Test func theAppsClientReadsFavoritesPlaylistsAndAccess() async throws {
        let accounts = try ServerAccounts(transport: URLSessionTransport(), secrets: InMemorySecretStore(), profiles: InMemoryProfileStore(),
                                          device: "FinMusic live personal test", appVersion: "0.0")
        let server = try await accounts.discover(address: try #require(LiveEnvironment.url), allowsInsecureHTTP: true)
        let profile = try await accounts.signIn(
            to: server, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        do {
            let connection = try await accounts.connect(serverID: profile.id)
            let client = try await accounts.personalClient(for: connection)
            let library = try await accounts.libraryClient(for: connection)
            print("LIVE: client favorites=\(try await client.favoriteTrackIDs().count)")
            let playlists = try await library.playlists(PageRequest(startIndex: 0, limit: 100)).items
            for (index, playlist) in playlists.enumerated() {
                let snapshot = try await client.playlist(playlist.id)
                let listed = try await library.playlistEntries(playlistID: playlist.id, PageRequest(startIndex: 0, limit: 10_000)).items
                #expect(snapshot.entries == listed, "the client's complete read matches the sync listing")
                #expect(snapshot.name == playlist.name)
                // Every item (`GET /Playlists/{id}` ItemIds): the visible entries must be an
                // ordered subsequence of it, which positioned adds count over.
                let all = try #require(snapshot.itemIDs)
                let visible = Set(snapshot.entries.map(\.trackID))
                #expect(all.filter(visible.contains) == snapshot.entries.map(\.trackID))
                let access = try await client.playlistAccess(playlist.id)
                print("LIVE: client playlist #\(index) entries=\(snapshot.entries.count) itemIds=\(all.count) hidden=\(all.count { !visible.contains($0) }) entryIdIsSongId=\(snapshot.entries.allSatisfy { $0.entryID == $0.trackID }) canEdit=\(access.canEdit) canDelete=\(access.canDelete)")
                if let song = snapshot.entries.first?.trackID {
                    let data = try await client.userData(song)
                    print("LIVE: client userData playCount>0=\(data.playCount > 0) lastPlayed=\(data.lastPlayed != nil)")
                }
            }
            // The delete guard's first step on a song ID: not a playlist (no DELETE is sent here).
            if let playlist = playlists.first(where: { ($0.trackCount ?? 0) > 0 }),
               let song = try await client.playlist(playlist.id).entries.first?.trackID {
                await #expect(throws: ConnectionError.serverError(404)) { _ = try await client.playlist(song) }
            }
        } catch {
            try? await accounts.signOut(serverID: profile.id, evenIfUnreachable: true)
            throw error
        }
        try await accounts.signOut(serverID: profile.id)
    }

    private func run(_ probe: Probe) async throws {
        // The account's permissions (booleans only).
        let me = try await probe.object("Users/Me", [:])
        let policy = me.json?["Policy"] as? [String: Any] ?? [:]
        let flags = ["IsAdministrator", "EnableContentDeletion", "EnableCollectionManagement", "EnablePlaybackRemuxing"]
        print("LIVE: /Users/Me policy " + flags.map { "\($0)=\(policy[$0] as? Bool ?? false)" }.joined(separator: " "))

        // Playlists, with the server's own CanDelete flag.
        let playlists = try await probe.object("Items", [
            "IncludeItemTypes": "Playlist", "MediaTypes": "Audio", "Recursive": "true", "Fields": "ChildCount,CanDelete",
        ])
        let items = playlists.items
        print("LIVE: playlists total=\(items.count) keys=\(Set(items.flatMap(\.keys)).sorted())")
        print("LIVE: playlists CanDelete values=\(items.map { ($0["CanDelete"] as? Bool).map(String.init) ?? "absent" })")

        var firstSongID: String?
        for (index, playlist) in items.enumerated() {
            guard let id = playlist["Id"] as? String else { continue }
            let first = try await probe.object("Playlists/\(id)/Items", [:])
            let second = try await probe.object("Playlists/\(id)/Items", [:])
            let entries = first.items
            let entryIDs = entries.compactMap { $0["PlaylistItemId"] as? String }
            let itemIDs = entries.compactMap { $0["Id"] as? String }
            let sameAsItem = zip(entries.compactMap { $0["PlaylistItemId"] as? String }, itemIDs).filter { $0 == $1 }.count
            let stable = entryIDs == second.items.compactMap { $0["PlaylistItemId"] as? String }
            let duplicateSongs = itemIDs.count - Set(itemIDs).count
            print("LIVE: playlist #\(index) entries=\(entries.count) childCount=\(playlist["ChildCount"] as? Int ?? -1) withEntryID=\(entryIDs.count) uniqueEntryIDs=\(Set(entryIDs).count) entryID==itemID=\(sameAsItem) duplicateSongs=\(duplicateSongs) stableAcrossRequests=\(stable) total=\(first.total)")
            if firstSongID == nil { firstSongID = itemIDs.first }

            let detail = try await probe.object("Playlists/\(id)", [:])
            let shares = detail.json?["Shares"] as? [[String: Any]] ?? []
            let itemIDList = detail.json?["ItemIds"] as? [String] ?? []
            print("LIVE: playlist #\(index) GET /Playlists/{id} status=\(detail.status) keys=\((detail.json?.keys).map { Array($0).sorted() } ?? []) openAccess=\(detail.json?["OpenAccess"] as? Bool ?? false) shares=\(shares.count) itemIds=\(itemIDList.count) itemIdsMatchEntries=\(itemIDList.map(JellyfinID.normalize) == itemIDs.map(JellyfinID.normalize))")
            let users = try await probe.object("Playlists/\(id)/Users", [:])
            print("LIVE: playlist #\(index) GET /Playlists/{id}/Users status=\(users.status) (200 = owner)")
        }

        // A song is not a playlist: the guard before DELETE /Items/{id} relies on this 404.
        if let songID = firstSongID {
            let notPlaylist = try await probe.object("Playlists/\(songID)", [:])
            print("LIVE: GET /Playlists/{songId} status=\(notPlaylist.status)")
            let userData = try await probe.object("UserItems/\(songID)/UserData", [:])
            print("LIVE: GET /UserItems/{id}/UserData status=\(userData.status) keys=\((userData.json?.keys).map { Array($0).sorted() } ?? [])")
            if let date = userData.json?["LastPlayedDate"] as? String {
                print("LIVE: LastPlayedDate string length=\(date.count) endsWithZ=\(date.hasSuffix("Z"))")
            }
        }

        // Favorites and server play history per kind (counts only).
        for type in ["Audio", "MusicAlbum", "MusicArtist", "Playlist"] {
            let favorites = try await probe.object("Items", [
                "IncludeItemTypes": type, "Recursive": "true", "Filters": "IsFavorite", "Limit": "0", "EnableTotalRecordCount": "true",
            ])
            print("LIVE: favorites \(type) total=\(favorites.total)")
        }
        let played = try await probe.object("Items", [
            "IncludeItemTypes": "Audio", "Recursive": "true", "Filters": "IsPlayed", "SortBy": "DatePlayed",
            "SortOrder": "Descending", "Limit": "5", "EnableUserData": "true", "EnableTotalRecordCount": "true",
        ])
        let userDataKeys = Set(played.items.compactMap { $0["UserData"] as? [String: Any] }.flatMap(\.keys)).sorted()
        print("LIVE: played songs total=\(played.total) UserData keys=\(userDataKeys)")

        // Cost of user data in the song listing (bytes per item, with and without).
        for enable in ["false", "true"] {
            let page = try await probe.object("Items", [
                "IncludeItemTypes": "Audio", "Recursive": "true", "Limit": "200", "Fields": "DateCreated,SortName",
                "EnableUserData": enable, "ImageTypeLimit": "1", "EnableImageTypes": "Primary",
            ])
            print("LIVE: Audio listing EnableUserData=\(enable) bytesPerItem=\(page.items.isEmpty ? 0 : page.bytes / page.items.count)")
        }
    }

    private struct Probe {
        let api: JellyfinAPI
        let alias: ServerAlias
        let token: String
        let userID: String

        struct Response {
            let status: Int
            let json: [String: Any]?
            let bytes: Int
            var items: [[String: Any]] { json?["Items"] as? [[String: Any]] ?? [] }
            var total: Int { json?["TotalRecordCount"] as? Int ?? -1 }
        }

        /// A `GET` only: this probe never sends anything else.
        func object(_ path: String, _ query: [String: String]) async throws -> Response {
            var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            items.append(URLQueryItem(name: "userId", value: userID))
            var request = try api.authorizedRequest(alias, path: path, token: token)
            request.httpMethod = "GET"
            request.url?.append(queryItems: items)
            let (data, response) = try await api.transport.send(request)
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            return Response(status: response.statusCode, json: json, bytes: data.count)
        }
    }
}
