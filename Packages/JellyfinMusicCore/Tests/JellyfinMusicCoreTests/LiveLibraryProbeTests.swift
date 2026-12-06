import Foundation
import Testing
@testable import JellyfinMusicCore

/// Read-only probe of the library endpoints Phase 03 sync relies on, run by
/// `scripts/test-live.sh`. It prints only field names, counts, sizes and timings, never
/// library values, tokens or host names. It signs in and out its own session.
@Suite("Live library probe", .serialized, .enabled(if: LiveEnvironment.isConfigured, "JF_TEST_* not set"))
struct LiveLibraryProbeTests {
    @Test func libraryEndpointShapes() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-library-probe")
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

    private func run(_ probe: Probe) async throws {
        let fields = "DateCreated,SortName,Genres,ChildCount,Etag,DateLastSaved,ParentId"
        for type in ["Audio", "MusicAlbum", "MusicArtist", "Playlist", "MusicGenre"] {
            let page = try await probe.get("Items", [
                "IncludeItemTypes": type, "Recursive": "true", "Limit": "3",
                "SortBy": "DateCreated,SortName", "SortOrder": "Ascending", "Fields": fields,
            ])
            print("LIVE: /Items \(type) total=\(page.total) keys=\(page.keys)")
            if type == "Playlist" {
                print("LIVE: playlist MediaType values=\(Set(page.items.compactMap { $0["MediaType"] as? String }).sorted())")
                let all = try await probe.get("Items", [
                    "IncludeItemTypes": type, "Recursive": "true", "Fields": "ChildCount",
                ])
                let largest = all.items.max { ($0["ChildCount"] as? Int ?? 0) < ($1["ChildCount"] as? Int ?? 0) }
                if let id = largest?["Id"] as? String {
                    let entries = try await probe.get("Playlists/\(id)/Items", ["Limit": "3", "Fields": fields])
                    print("LIVE: /Playlists/{id}/Items total=\(entries.total) keys=\(entries.keys)")
                }
            }
        }
        for path in ["Artists/AlbumArtists", "Artists", "MusicGenres"] {
            let page = try await probe.get(path, ["Limit": "3", "Fields": fields])
            print("LIVE: /\(path) total=\(page.total) keys=\(page.keys)")
        }

        let bare = try await probe.get("Items", [
            "IncludeItemTypes": "Audio", "Recursive": "true", "Limit": "3", "Fields": "DateLastSaved",
            "EnableImages": "false", "EnableUserData": "false",
        ])
        print("LIVE: Audio Fields=DateLastSaved only, no images/user data: keys=\(bare.keys) bytes=\(bare.bytes)")
        print("LIVE: HTTP Date header present=\(bare.serverDate != nil)")
        if let serverDate = bare.serverDate {
            print("LIVE: server clock minus Mac clock = \(Int(serverDate.timeIntervalSinceNow)) s")
        }
        let monthAgo = Date.now.addingTimeInterval(-30 * 86_400).ISO8601Format()
        let recent = try await probe.get("Items", [
            "IncludeItemTypes": "Audio", "Recursive": "true", "Limit": "0", "MinDateLastSaved": monthAgo,
        ])
        print("LIVE: Audio saved within 30 days total=\(recent.total)")

        // Incremental-change filter: a far-future date should return nothing, a far-past date everything.
        for date in ["2100-01-01T00:00:00Z", "2000-01-01T00:00:00Z"] {
            let page = try await probe.get("Items", [
                "IncludeItemTypes": "Audio", "Recursive": "true", "Limit": "0", "MinDateLastSaved": date,
            ])
            print("LIVE: Audio MinDateLastSaved=\(date) total=\(page.total)")
        }

        // Paging consistency and payload size of a full song listing.
        let start = ContinuousClock.now
        var ids = Set<String>()
        var totals = Set<Int>()
        var bytes = 0
        var index = 0
        var pages = 0
        repeat {
            let page = try await probe.get("Items", [
                "IncludeItemTypes": "Audio", "Recursive": "true", "StartIndex": String(index), "Limit": "200",
                "SortBy": "DateCreated,SortName", "SortOrder": "Ascending", "Fields": fields,
                "EnableImages": "true", "EnableUserData": "false",
            ])
            totals.insert(page.total)
            bytes += page.bytes
            ids.formUnion(page.items.compactMap { $0["Id"] as? String })
            index += page.items.count
            pages += 1
            if page.items.isEmpty { break }
        } while index < (totals.max() ?? 0)
        let elapsed = ContinuousClock.now - start
        print("LIVE: Audio paged listing pages=\(pages) unique=\(ids.count) totals=\(totals.sorted()) bytes=\(bytes) bytesPerItem=\(ids.isEmpty ? 0 : bytes / ids.count) elapsed=\(elapsed.formatted(.units(allowed: [.milliseconds])))")
        #expect(totals.count == 1)
        #expect(ids.count == totals.first)
    }

    /// Phase 16: which extra search fields the songs carry (album artist, genres, composer),
    /// and what asking for them costs. GET only; prints counts and sizes, never values.
    @Test func searchFieldCoverage() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-library-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let probe = Probe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        do {
            // The sync's own song request, then the same pages with Genres and People added.
            for fields in ["DateCreated,SortName", "DateCreated,SortName,Genres", "DateCreated,SortName,People", "DateCreated,SortName,Genres,People"] {
                var index = 0
                var total = Int.max
                var bytes = 0
                var songs = 0
                var albumArtist = 0, albumArtistDiffers = 0, genreItems = 0, genres = 0, people = 0, composers = 0, lyricists = 0
                var kinds = Set<String>()
                while index < total {
                    let page = try await probe.get("Items", [
                        "IncludeItemTypes": "Audio", "Recursive": "true", "StartIndex": String(index), "Limit": "500",
                        "SortBy": "DateCreated,SortName", "SortOrder": "Ascending", "Fields": fields,
                        "EnableTotalRecordCount": "true", "EnableUserData": "false", "ImageTypeLimit": "1", "EnableImageTypes": "Primary",
                    ])
                    total = page.total
                    bytes += page.bytes
                    if page.items.isEmpty { break }
                    index += page.items.count
                    for item in page.items {
                        songs += 1
                        let artists = (item["Artists"] as? [String] ?? []).joined(separator: ", ")
                        if let name = item["AlbumArtist"] as? String, !name.isEmpty {
                            albumArtist += 1
                            if name != artists { albumArtistDiffers += 1 }
                        }
                        if !(item["GenreItems"] as? [Any] ?? []).isEmpty { genreItems += 1 }
                        if !(item["Genres"] as? [Any] ?? []).isEmpty { genres += 1 }
                        let list = item["People"] as? [[String: Any]] ?? []
                        if !list.isEmpty { people += 1 }
                        kinds.formUnion(list.compactMap { $0["Type"] as? String })
                        if list.contains(where: { $0["Type"] as? String == "Composer" }) { composers += 1 }
                        if list.contains(where: { $0["Type"] as? String == "Lyricist" }) { lyricists += 1 }
                    }
                }
                print("LIVE: Audio Fields=\(fields): songs=\(songs) bytes=\(bytes) bytesPerSong=\(songs == 0 ? 0 : bytes / songs) AlbumArtist=\(albumArtist) (differs from Artists \(albumArtistDiffers)) GenreItems=\(genreItems) Genres=\(genres) People=\(people) Composer=\(composers) Lyricist=\(lyricists) personTypes=\(kinds.sorted())")
            }
            let albums = try await probe.get("Items", ["IncludeItemTypes": "MusicAlbum", "Recursive": "true", "Fields": "Genres"])
            let albumsWithGenres = albums.items.filter { !($0["GenreItems"] as? [Any] ?? []).isEmpty }.count
            print("LIVE: albums=\(albums.total) with GenreItems=\(albumsWithGenres)")
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    /// Full, then incremental sync of the real library into a temporary store. Reads only;
    /// prints counts and timings.
    @Test func syncTheRealLibrary() async throws {
        let directory = try TemporaryDirectory()
        let secrets = InMemorySecretStore()
        let accounts = try ServerAccounts(transport: URLSessionTransport(), secrets: secrets, profiles: InMemoryProfileStore(),
                                          device: "FinMusic live sync test", appVersion: "0.0")
        let server = try await accounts.discover(address: try #require(LiveEnvironment.url), allowsInsecureHTTP: true)
        let profile = try await accounts.signIn(
            to: server, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        do {
            let connection = try await accounts.connect(serverID: profile.id)
            let client = try await accounts.libraryClient(for: connection)
            let scope = LibraryScope(serverID: connection.serverID, userID: connection.user.id)
            let store = try LibraryStore.open(scope, in: directory.location)
            let sync = LibrarySync(store: store)

            let clock = ContinuousClock()
            var start = clock.now
            let full = await sync.sync(.incremental, client: client)
            let fullTime = clock.now - start
            let counts = try await store.reader.counts()
            print("LIVE: full sync \(fullTime.formatted(.units(allowed: [.milliseconds]))): \(counts), changed \(full.changed), skipped \(full.skippedItems), incomplete \(full.incompleteListings), failures \(full.failures.map(\.kind))")
            #expect(full.mode == .full && full.succeeded && full.incompleteListings.isEmpty)
            #expect(counts.songs > 0)

            // Cross-checks with direct server totals (field names and counts only).
            let songTotal = try await client.tracks(PageRequest(startIndex: 0, limit: 0), changedSince: nil).totalCount
            let playlistTotal = try await client.playlists(PageRequest(startIndex: 0, limit: 0)).totalCount
            #expect(counts.songs == songTotal)
            print("LIVE: audio playlists (MediaTypes=Audio) total=\(playlistTotal)")

            let connectionCheck = try SQLiteConnection(url: directory.location.databaseURL(for: scope))
            let linked = try connectionCheck.scalar("SELECT count(*) FROM album_artist")
            let dangling = try connectionCheck.scalar("SELECT count(*) FROM album_artist WHERE artist_id NOT IN (SELECT id FROM artist)")
            let unlinkedAlbums = try connectionCheck.scalar("SELECT count(*) FROM album WHERE id NOT IN (SELECT album_id FROM album_artist)")
            let genreLinks = try connectionCheck.scalar("SELECT count(*) FROM album_genre")
            let danglingGenres = try connectionCheck.scalar("SELECT count(*) FROM album_genre WHERE genre_id NOT IN (SELECT id FROM genre)")
            let songsWithoutAlbum = try connectionCheck.scalar("SELECT count(*) FROM track WHERE album_id IS NULL")
            let songsWithMissingAlbum = try connectionCheck.scalar("SELECT count(*) FROM track WHERE album_id IS NOT NULL AND album_id NOT IN (SELECT id FROM album)")
            let albumImages = try connectionCheck.scalar("SELECT count(*) FROM album WHERE image_tag IS NOT NULL")
            let songImages = try connectionCheck.scalar("SELECT count(*) FROM track WHERE image_tag IS NOT NULL")
            let entries = try connectionCheck.scalar("SELECT count(*) FROM playlist_entry")
            let entriesMissing = try connectionCheck.scalar("SELECT count(*) FROM playlist_entry WHERE track_id NOT IN (SELECT id FROM track)")
            print("LIVE: album_artist links \(linked) (dangling \(dangling), albums without artist link \(unlinkedAlbums)); album_genre links \(genreLinks) (dangling \(danglingGenres))")
            print("LIVE: songs without album \(songsWithoutAlbum), songs whose album is missing \(songsWithMissingAlbum); image tags: albums \(albumImages)/\(counts.albums), songs \(songImages)/\(counts.songs)")
            print("LIVE: playlist entries \(entries) (song not in library \(entriesMissing))")

            start = clock.now
            let incremental = await sync.sync(.incremental, client: client)
            print("LIVE: incremental sync \(( clock.now - start).formatted(.units(allowed: [.milliseconds]))): changed \(incremental.changed), removed \(incremental.removed), incomplete \(incremental.incompleteListings), failures \(incremental.failures.map(\.kind))")
            #expect(incremental.mode == .incremental && incremental.succeeded && incremental.removed == 0)
            #expect(try await store.reader.counts() == counts)

            let sample = try await store.reader.search(try #require(try await store.reader.songs(offset: 0, limit: 1).first).title)
            #expect(!sample.songs.isEmpty)
        } catch {
            try? await accounts.signOut(serverID: profile.id, evenIfUnreachable: true)
            throw error
        }
        try await accounts.signOut(serverID: profile.id)
    }

    private struct Probe {
        let api: JellyfinAPI
        let alias: ServerAlias
        let token: String
        let userID: String

        struct Page {
            let items: [[String: Any]]
            let total: Int
            let bytes: Int
            let serverDate: Date?
            /// Union of the keys of all items, sorted.
            var keys: [String] { Set(items.flatMap(\.keys)).sorted() }
        }

        func get(_ path: String, _ query: [String: String]) async throws -> Page {
            var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            items.append(URLQueryItem(name: "userId", value: userID))
            var request = try api.authorizedRequest(alias, path: path, token: token)
            request.url?.append(queryItems: items)
            let (data, response) = try await api.transport.send(request)
            try #require(response.statusCode == 200)
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let list = object["Items"] as? [[String: Any]] ?? []
            let date = response.value(forHTTPHeaderField: "Date").flatMap { string in
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                return formatter.date(from: string)
            }
            return Page(items: list, total: object["TotalRecordCount"] as? Int ?? -1, bytes: data.count, serverDate: date)
        }
    }
}
