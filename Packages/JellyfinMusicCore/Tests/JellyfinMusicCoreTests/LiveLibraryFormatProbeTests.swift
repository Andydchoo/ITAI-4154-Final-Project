import Foundation
import Testing
@testable import JellyfinMusicCore

/// Read-only count of the library's audio formats against the own engine's readers (Phase 36:
/// the old player goes; which songs would play converted, or wait offline?). Run only when named:
/// `LIVE_FILTER=LiveLibraryFormatProbeTests scripts/test-live.sh`.
///
/// It signs in and out its own session and sends GET requests only: `Items` pages of the user's
/// songs with `Fields=MediaSources` (the item's container, else its first source's; the codec and
/// channels of that source's first audio stream). It prints only formats and counts (`LibraryFormatTally`), never a
/// title, id, path, album, artist, URL, host, token or header, and no failure message carries a
/// server word.
@Suite("Live library format probe", .serialized, .enabled(if: LiveEnvironment.isConfigured, "JF_TEST_* not set"))
struct LiveLibraryFormatProbeTests {
    private static let pageSize = 200
    private static let pageCap = 400

    @Test func countTheLibrarysFormats() async throws {
        let alias = try LiveEnvironment.alias(try #require(LiveEnvironment.url))
        let api = LiveEnvironment.api(deviceID: "finmusic-live-format-probe")
        let user = try #require(LiveEnvironment.user)
        let password = try #require(LiveEnvironment.password)
        let grant: AuthenticationGrant
        do {
            grant = try await api.authenticate(at: alias, username: user, password: password)
        } catch {
            // No error text: a failure could name the server.
            Issue.record("formats: sign-in failed")
            return
        }
        let probe = Probe(api: api, alias: alias, token: grant.token, userID: grant.user.id)
        var tally = LibraryFormatTally()
        var pages = 0
        var finished = false
        var index = 0
        while pages < Self.pageCap {
            guard let page = await probe.songs(startIndex: index, limit: Self.pageSize) else { break }
            pages += 1
            for song in page.songs { tally.add(container: song.container, codec: song.codec, channels: song.channels) }
            index += page.songs.count
            if page.songs.isEmpty || index >= page.total {
                finished = true
                break
            }
        }
        if !finished && pages >= Self.pageCap { Issue.record("formats: stopped at the page cap") }
        do {
            try await api.logout(at: alias, token: grant.token)
        } catch {
            Issue.record("formats: sign-out failed")
        }

        print("LIVE: formats: songs \(tally.songs), pages \(pages)")
        for line in tally.lines() { print(line) }
        let songs = tally.songs
        #expect(finished)
        #expect(songs > 0)
    }

    /// The three words of one song.
    private struct SongFormat: Sendable {
        let container: String?
        let codec: String?
        let channels: Int?
    }

    private struct SongPage: Sendable {
        let songs: [SongFormat]
        let total: Int
    }

    private struct Probe {
        let api: JellyfinAPI
        let alias: ServerAlias
        let token: String
        let userID: String

        /// `GET Items?IncludeItemTypes=Audio&Recursive=true&StartIndex&Limit&SortBy=DateCreated,SortName
        /// &SortOrder=Ascending&Fields=MediaSources&EnableUserData=false&EnableImages=false&userId`,
        /// the query of the other library probes (`LiveMediaProbeTests.mediaFieldCoverage`), the
        /// token in the `Authorization` header only. Nil, with an issue recorded, when it fails.
        func songs(startIndex: Int, limit: Int) async -> SongPage? {
            let query = [
                "IncludeItemTypes": "Audio", "Recursive": "true", "StartIndex": String(startIndex), "Limit": String(limit),
                "SortBy": "DateCreated,SortName", "SortOrder": "Ascending", "Fields": "MediaSources",
                "EnableUserData": "false", "EnableImages": "false", "userId": userID,
            ]
            do {
                var request = try api.authorizedRequest(alias, path: "Items", token: token)
                request.url?.append(queryItems: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
                let (data, response) = try await api.transport.send(request)
                guard response.statusCode == 200 else {
                    Issue.record("formats: HTTP status \(response.statusCode)")
                    return nil
                }
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    Issue.record("formats: the response is not an object")
                    return nil
                }
                let items = object["Items"] as? [[String: Any]] ?? []
                let songs = items.map { item -> SongFormat in
                    let source = (item["MediaSources"] as? [[String: Any]])?.first
                    let stream = (source?["MediaStreams"] as? [[String: Any]])?.first { $0["Type"] as? String == "Audio" }
                    // The item's own container first: the app decides on it (`Track.container`).
                    let container = item["Container"] as? String ?? source?["Container"] as? String
                    return SongFormat(container: container, codec: stream?["Codec"] as? String, channels: stream?["Channels"] as? Int)
                }
                return SongPage(songs: songs, total: object["TotalRecordCount"] as? Int ?? -1)
            } catch {
                // No error text: a transport error can carry the address.
                Issue.record("formats: the request failed")
                return nil
            }
        }
    }
}
