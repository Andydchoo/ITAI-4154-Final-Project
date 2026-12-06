import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Read-only probe of what the server supplies for Phase 07 (lyrics, image types and sizes,
/// the lyric and image fetchers installed), run by `scripts/test-live.sh` when `LIVE_FILTER`
/// names it. **Only `GET` requests.** It prints counts, sizes, HTTP statuses, field names and
/// provider names, never song titles, lyrics, file paths, tokens or host names.
///
/// Endpoints (official SDK 3.3.0 `Paths`, Jellyfin `v12.1` source):
/// - `GET /Audio/{id}/Lyrics` (`GetLyrics`) → `LyricDto`, 404 when the song has none.
/// - `GET /Items/{id}/Images` (`GetItemImageInfos`) → `[ImageInfo]` with `Width`/`Height`/`Size`.
/// - `GET /Items/{id}/Images/Primary` (`GetItemImage`).
/// - `GET /Libraries/AvailableOptions?libraryContentType=music` (`GetLibraryOptionsInfo`,
///   any signed-in user): the lyric and image fetchers the installed plugins offer.
@Suite("Live visuals probe", .serialized, .enabled(if: LiveEnvironment.isConfigured, "JF_TEST_* not set"))
struct LiveVisualsProbeTests {
    @Test func lyricsAndImages() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-visuals-probe")
        let grant = try await api.authenticate(
            at: alias, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let probe = Probe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        do {
            try await lyrics(probe)
            try await images(probe)
            try await fetchers(probe)
        } catch {
            try? await api.logout(at: alias, token: grant.token)
            throw error
        }
        try await api.logout(at: alias, token: grant.token)
    }

    /// The app's own paths, read-only: lyrics through `PlaybackCoordinator.fetchLyrics` and
    /// album/artist artwork through `fetchArtwork` → `ArtworkPipeline` (disk cache in a
    /// temporary folder), via `AccountsModel` with its alias and session checks.
    @Test func theAppsLyricsAndArtworkPaths() async throws {
        let accounts = try ServerAccounts(transport: URLSessionTransport(), secrets: InMemorySecretStore(), profiles: InMemoryProfileStore(),
                                          device: "FinMusic live visuals test", appVersion: "0.0")
        let server = try await accounts.discover(address: try #require(LiveEnvironment.url), allowsInsecureHTTP: true)
        let profile = try await accounts.signIn(
            to: server, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        let directory = try TemporaryDirectory()
        do {
            let model = await AccountsModel(accounts: accounts)
            await model.start()
            let connection = try #require(await model.connection)
            let library = try await accounts.libraryClient(for: connection)
            let coordinator = await PlaybackCoordinator(engine: FakePlayerEngine(), sources: model, store: nil)
            await coordinator.activate(scope: await model.libraryScope)

            // Lyrics: songs the server flags, and songs it doesn't.
            let songs = try await library.tracks(PageRequest(startIndex: 0, limit: 1_000), changedSince: nil).items
            var found = 0, synced = 0, missing = 0
            for record in songs.prefix(60) {
                let track = Track(id: record.id, title: record.title, artistName: record.artistName, albumID: record.albumID,
                                  albumTitle: record.albumTitle, trackNumber: record.trackNumber, discNumber: record.discNumber,
                                  duration: nil, imageTag: record.imageTag)
                if let lyrics = try await coordinator.fetchLyrics(for: track) {
                    found += 1
                    if lyrics.isSynced { synced += 1 }
                    #expect(!lyrics.lines.isEmpty)
                } else {
                    missing += 1
                }
            }
            print("LIVE: app lyrics of 60 songs: found=\(found) synced=\(synced) none=\(missing)")

            // Artwork: albums and album artists through the pipeline; a second pass is served from disk.
            let albums = try await library.albums(PageRequest(startIndex: 0, limit: 8), changedSince: nil).items
            let artists = try await library.artists(PageRequest(startIndex: 0, limit: 40)).items.filter { $0.imageTag != nil }.prefix(4)
            let serverID = connection.serverID
            let fetches = Counter()
            let pipeline = ArtworkPipeline(cache: ArtworkDiskCache(base: directory.url, limit: 50_000_000), pinned: { _ in nil },
                                           fetch: { request in fetches.add(); return try await coordinator.fetchArtwork(request) })
            let items = albums.map { ArtworkItem(itemID: $0.id, tag: $0.imageTag) } + artists.map { ArtworkItem(itemID: $0.id, tag: $0.imageTag) }
            var loaded = 0, withoutTag = 0
            for item in items {
                guard let request = item.request(serverID: serverID, size: .tile) else { withoutTag += 1; continue }
                if let data = await pipeline.data(for: request), ArtworkDecoder.image(from: data, maxPixelSize: 360) != nil { loaded += 1 }
            }
            let firstPass = fetches.value
            for item in items {
                if let request = item.request(serverID: serverID, size: .tile) { _ = await pipeline.data(for: request) }
            }
            print("LIVE: app artwork items=\(items.count) loaded=\(loaded) noTag=\(withoutTag) fetches first=\(firstPass) second=\(fetches.value - firstPass) cache=\(await pipeline.cache.usage()) B")
            #expect(loaded == items.count - withoutTag)
            #expect(fetches.value == firstPass, "the second pass comes from the disk cache")
        } catch {
            try? await accounts.signOut(serverID: profile.id, evenIfUnreachable: true)
            throw error
        }
        try await accounts.signOut(serverID: profile.id)
    }

    final class Counter: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func add() { count.withLock { $0 += 1 } }
    }

    private func lyrics(_ probe: Probe) async throws {
        var songs: [[String: Any]] = []
        var index = 0
        var total = 0
        repeat {
            let page = try await probe.json("Items", [
                "IncludeItemTypes": "Audio", "Recursive": "true", "StartIndex": String(index), "Limit": "500",
                "SortBy": "SortName", "EnableImages": "false", "EnableUserData": "false",
            ])
            let items = page["Items"] as? [[String: Any]] ?? []
            total = page["TotalRecordCount"] as? Int ?? 0
            songs += items
            index += items.count
            if items.isEmpty { break }
        } while index < total
        let flagged = songs.filter { $0["HasLyrics"] as? Bool == true }
        let flagPresent = songs.count { $0["HasLyrics"] != nil }
        print("LIVE: songs=\(songs.count) HasLyrics present=\(flagPresent) true=\(flagged.count)")

        var statuses: [Int: Int] = [:]
        var synced = 0, unsynced = 0, rawLRC = 0, withCues = 0, withMetadata = 0
        var metadataKeys = Set<String>(), lineKeys = Set<String>(), lineCounts: [Int] = []
        for song in flagged.prefix(40) {
            guard let id = song["Id"] as? String else { continue }
            let (data, status) = try await probe.raw("Audio/\(id)/Lyrics", [:])
            statuses[status, default: 0] += 1
            guard status == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let lines = object["Lyrics"] as? [[String: Any]] ?? []
            lineCounts.append(lines.count)
            lineKeys.formUnion(lines.flatMap(\.keys))
            if let metadata = object["Metadata"] as? [String: Any], !metadata.isEmpty {
                withMetadata += 1
                metadataKeys.formUnion(metadata.keys)
            }
            if lines.contains(where: { $0["Start"] != nil }) { synced += 1 } else { unsynced += 1 }
            if lines.contains(where: { ($0["Cues"] as? [Any])?.isEmpty == false }) { withCues += 1 }
            // A `.lrc` file the server's LRC parser rejects falls through to its text parser,
            // which returns the timestamps as text.
            if lines.contains(where: { ($0["Text"] as? String)?.range(of: #"^\[\d+:\d"#, options: .regularExpression) != nil }) {
                rawLRC += 1
            }
        }
        let sorted = lineCounts.sorted()
        print("LIVE: lyrics sampled=\(min(flagged.count, 40)) statuses=\(statuses.sorted { $0.key < $1.key }) synced=\(synced) unsynced=\(unsynced) withCues=\(withCues) timestampsAsText=\(rawLRC) withMetadata=\(withMetadata)")
        print("LIVE: lyric line keys=\(lineKeys.sorted()) metadata keys=\(metadataKeys.sorted()) lines min/median/max=\(sorted.first ?? 0)/\(sorted.isEmpty ? 0 : sorted[sorted.count / 2])/\(sorted.last ?? 0)")

        if let without = songs.first(where: { $0["HasLyrics"] as? Bool == false })?["Id"] as? String {
            let (_, status) = try await probe.raw("Audio/\(without)/Lyrics", [:])
            print("LIVE: lyrics of a song without HasLyrics → HTTP \(status)")
        }
        let (_, unknown) = try await probe.raw("Audio/\(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""))/Lyrics", [:])
        print("LIVE: lyrics of an unknown ID → HTTP \(unknown)")
    }

    private func images(_ probe: Probe) async throws {
        for (label, path, query) in [
            ("albums", "Items", ["IncludeItemTypes": "MusicAlbum", "Recursive": "true"]),
            ("album artists", "Artists/AlbumArtists", [String: String]()),
            ("artists", "Artists", [String: String]()),
            ("playlists", "Items", ["IncludeItemTypes": "Playlist", "Recursive": "true"]),
            ("genres", "MusicGenres", [String: String]()),
        ] {
            var q = query
            q["Fields"] = "SortName"
            q["EnableImages"] = "true"
            let page = try await probe.json(path, q)
            let items = page["Items"] as? [[String: Any]] ?? []
            var types: [String: Int] = [:]
            for item in items {
                for key in (item["ImageTags"] as? [String: Any] ?? [:]).keys { types[key, default: 0] += 1 }
                if !(item["BackdropImageTags"] as? [Any] ?? []).isEmpty { types["Backdrop", default: 0] += 1 }
            }
            let blur = items.count { !(($0["ImageBlurHashes"] as? [String: Any]) ?? [:]).isEmpty }
            print("LIVE: \(label) total=\(items.count) image types=\(types.sorted { $0.key < $1.key }) withBlurHashes=\(blur)")

            // Stored sizes of up to 12 items with a primary image.
            var widths: [Int] = [], bytes: [Int] = [], formats: [String: Int] = [:]
            for item in items.filter({ ($0["ImageTags"] as? [String: Any])?["Primary"] != nil }).prefix(12) {
                guard let id = item["Id"] as? String else { continue }
                let (data, status) = try await probe.raw("Items/\(id)/Images", [:])
                guard status == 200, let infos = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { continue }
                for info in infos where info["ImageType"] as? String == "Primary" {
                    widths.append(min(info["Width"] as? Int ?? 0, info["Height"] as? Int ?? 0))
                    bytes.append(info["Size"] as? Int ?? 0)
                    // Only the extension of the stored file, never the path.
                    let ext = ((info["Path"] as? String).map { URL(fileURLWithPath: $0).pathExtension.lowercased() }) ?? "?"
                    formats[ext, default: 0] += 1
                }
            }
            let w = widths.sorted(), b = bytes.sorted()
            if !w.isEmpty {
                print("LIVE: \(label) stored primary shorter side min/median/max=\(w.first!)/\(w[w.count / 2])/\(w.last!) px, bytes median=\(b[b.count / 2]), files=\(formats.sorted { $0.key < $1.key })")
            }
        }

        // What a resized request returns, for each cache size, with and without `format`.
        let albums = try await probe.json("Items", ["IncludeItemTypes": "MusicAlbum", "Recursive": "true", "Limit": "5", "EnableImages": "true"])
        for album in albums["Items"] as? [[String: Any]] ?? [] {
            guard let id = album["Id"] as? String, let tag = (album["ImageTags"] as? [String: String])?["Primary"] else { continue }
            for size in ArtworkRequest.Size.allCases {
                for format in [nil, "Jpg"] as [String?] {
                    var query = ["tag": tag, "maxWidth": String(size.rawValue), "maxHeight": String(size.rawValue), "quality": "90"]
                    if let format { query["format"] = format }
                    let (data, status, type) = try await probe.image("Items/\(id)/Images/Primary", query)
                    print("LIVE: album image \(size.rawValue)px format=\(format ?? "-") → HTTP \(status) \(type) \(data.count) B")
                }
            }
            break
        }
    }

    private func fetchers(_ probe: Probe) async throws {
        let (data, status) = try await probe.raw("Libraries/AvailableOptions", ["libraryContentType": "music", "isNewLibrary": "false"])
        print("LIVE: /Libraries/AvailableOptions → HTTP \(status)")
        guard status == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        func names(_ key: String, in object: [String: Any]) -> [String] {
            (object[key] as? [[String: Any]] ?? []).compactMap { $0["Name"] as? String }.sorted()
        }
        print("LIVE: lyric fetchers=\(names("LyricFetchers", in: object)) metadata savers=\(names("MetadataSavers", in: object))")
        for type in object["TypeOptions"] as? [[String: Any]] ?? [] {
            guard let name = type["Type"] as? String, ["MusicAlbum", "MusicArtist", "Audio"].contains(name) else { continue }
            print("LIVE: \(name) image fetchers=\(names("ImageFetchers", in: type)) metadata fetchers=\(names("MetadataFetchers", in: type))")
        }
    }

    private struct Probe {
        let api: JellyfinAPI
        let alias: ServerAlias
        let token: String
        let userID: String

        func raw(_ path: String, _ query: [String: String]) async throws -> (Data, Int) {
            let (data, status, _) = try await image(path, query)
            return (data, status)
        }

        func image(_ path: String, _ query: [String: String]) async throws -> (Data, Int, String) {
            var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            items.append(URLQueryItem(name: "userId", value: userID))
            var request = try api.authorizedRequest(alias, path: path, token: token)
            request.url?.append(queryItems: items)
            let (data, response) = try await api.transport.send(request)
            return (data, response.statusCode, response.value(forHTTPHeaderField: "Content-Type") ?? "?")
        }

        func json(_ path: String, _ query: [String: String]) async throws -> [String: Any] {
            let (data, status) = try await raw(path, query)
            try #require(status == 200)
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
    }
}
