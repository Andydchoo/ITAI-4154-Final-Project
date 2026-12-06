import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Answers by method and path with canned responses, and records every request.
final class ScriptedTransport: HTTPTransport {
    struct Reply: Sendable {
        var status: Int
        var body: String
        var headers: [String: String] = [:]
    }

    private let state = Mutex<(replies: [String: [Reply]], requests: [URLRequest])>(([:], []))

    /// Replies for `"<METHOD> <path>"` (path without the query), used in order; the last repeats.
    func on(_ key: String, _ replies: Reply...) {
        state.withLock { $0.replies[key, default: []].append(contentsOf: replies) }
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }

    /// "<METHOD> <path>?<query>" of every request.
    var lines: [String] {
        requests.map { request in
            let url = request.url!
            return "\(request.httpMethod ?? "GET") \(url.path())" + (url.query().map { "?\($0)" } ?? "")
        }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let key = "\(request.httpMethod ?? "GET") \(url.path())"
        let reply = state.withLock { state -> Reply in
            state.requests.append(request)
            guard var list = state.replies[key], !list.isEmpty else { return Reply(status: 404, body: "") }
            let reply = list.count > 1 ? list.removeFirst() : list[0]
            state.replies[key] = list
            return reply
        }
        return (Data(reply.body.utf8), HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!)
    }
}

@Suite("Jellyfin personal client")
struct PersonalClientTests {
    static let user = FakeLibraryServer.hex("us", 1)
    static let song = FakeLibraryServer.hex("tr", 1)
    static let playlistID = FakeLibraryServer.hex("pl", 1)

    let transport = ScriptedTransport()

    var client: JellyfinPersonalClient {
        JellyfinPersonalClient(
            api: JellyfinAPI(transport: transport, identity: ClientIdentity(device: "Test", deviceID: "dev", version: "1")),
            alias: ServerAlias(url: try! ServerURL.parse("https://music.example.com"), allowsInsecureHTTP: false),
            token: "secret-token",
            scope: LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: Self.user)
        )
    }

    @Test func aPlayIsReportedWithItsUTCTimeAndTheTokenOnlyInTheHeader() async throws {
        transport.on("POST /UserPlayedItems/\(Self.song)", .init(status: 200, body: #"{"PlayCount":1}"#))
        let date = try #require(ISO8601DateFormatter().date(from: "2026-10-22T21:05:09Z"))
        try await client.reportPlayed(Self.song, at: date)
        #expect(transport.lines == ["POST /UserPlayedItems/\(Self.song)?userId=\(Self.user)&datePlayed=20261022210509"])
        let request = try #require(transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.contains("Token=\"secret-token\"") == true)
        #expect(request.url?.absoluteString.contains("secret-token") == false)
    }

    @Test func favoritesUsePostAndDeleteAndReadTheResultingState() async throws {
        transport.on("POST /UserFavoriteItems/\(Self.song)", .init(status: 200, body: #"{"IsFavorite":true}"#))
        transport.on("DELETE /UserFavoriteItems/\(Self.song)", .init(status: 200, body: #"{"IsFavorite":false}"#))
        #expect(try await client.setFavorite(Self.song, true))
        #expect(try await client.setFavorite(Self.song, false) == false)
        #expect(transport.lines.map { $0.components(separatedBy: "?")[0] } == [
            "POST /UserFavoriteItems/\(Self.song)", "DELETE /UserFavoriteItems/\(Self.song)",
        ])
    }

    @Test func userDataReadsTheLastPlay() async throws {
        transport.on("GET /UserItems/\(Self.song)/UserData",
                     .init(status: 200, body: #"{"PlayCount":3,"IsFavorite":true,"LastPlayedDate":"2026-10-22T21:05:09.0000000Z"}"#))
        let data = try await client.userData(Self.song)
        #expect(data.playCount == 3 && data.isFavorite)
        #expect(data.lastPlayed == ISO8601DateFormatter().date(from: "2026-10-22T21:05:09Z"))
    }

    @Test func aPlaylistIsReadCompletelyAcrossPages() async throws {
        transport.on("GET /Items", .init(status: 200, body: #"{"Items":[{"Id":"\#(Self.playlistID)","Name":"Mix","Type":"Playlist"}],"TotalRecordCount":1}"#))
        let page1 = (1...500).map { #"{"Id":"\#(FakeLibraryServer.hex("tr", $0))","PlaylistItemId":"\#(FakeLibraryServer.hex("tr", $0))"}"# }
        transport.on("GET /Playlists/\(Self.playlistID)/Items",
                     .init(status: 200, body: #"{"Items":[\#(page1.joined(separator: ","))],"TotalRecordCount":501}"#),
                     .init(status: 200, body: #"{"Items":[{"Id":"\#(Self.song)","PlaylistItemId":"\#(Self.song)"}],"TotalRecordCount":501}"#))
        // Every item, including one this account can't see; Jellyfin may write GUIDs with dashes.
        let hidden = "0123abcd-0000-4000-8000-00000000beef"
        let itemIDs = (1...500).map { #""\#(FakeLibraryServer.hex("tr", $0))""# } + [#""\#(hidden)""#, #""\#(Self.song)""#]
        transport.on("GET /Playlists/\(Self.playlistID)",
                     .init(status: 200, body: #"{"OpenAccess":false,"Shares":[],"ItemIds":[\#(itemIDs.joined(separator: ","))]}"#))
        let playlist = try await client.playlist(Self.playlistID)
        #expect(playlist.name == "Mix")
        #expect(playlist.entries.count == 501)
        #expect(playlist.itemIDs?.count == 502)
        #expect(playlist.itemIDs?[500] == "0123abcd000040008000" + "00000000beef")
        #expect(transport.lines.filter { $0.contains("/Playlists/") }.count == 3)
        #expect(transport.lines[0].contains("ids=\(Self.playlistID)"))
    }

    @Test func somethingThatIsNotAPlaylistIsNotFound() async throws {
        transport.on("GET /Items", .init(status: 200, body: #"{"Items":[{"Id":"\#(Self.playlistID)","Name":"Song","Type":"Audio"}]}"#))
        await #expect(throws: ConnectionError.serverError(404)) { _ = try await client.playlist(Self.playlistID) }
    }

    @Test func anIncompleteListingIsRefused() async throws {
        transport.on("GET /Items", .init(status: 200, body: #"{"Items":[{"Id":"\#(Self.playlistID)","Name":"Mix","Type":"Playlist"}]}"#))
        // One entry without a PlaylistItemId can't be edited safely.
        transport.on("GET /Playlists/\(Self.playlistID)/Items",
                     .init(status: 200, body: #"{"Items":[{"Id":"\#(Self.song)"}],"TotalRecordCount":1}"#))
        await #expect(throws: ConnectionError.invalidResponse) { _ = try await client.playlist(Self.playlistID) }
    }

    @Test func editsUseTheDocumentedRequests() async throws {
        let entry = FakeLibraryServer.hex("en", 1)
        transport.on("POST /Playlists/\(Self.playlistID)/Items", .init(status: 204, body: ""), .init(status: 204, body: ""))
        transport.on("DELETE /Playlists/\(Self.playlistID)/Items", .init(status: 204, body: ""))
        transport.on("POST /Playlists/\(Self.playlistID)/Items/\(entry)/Move/2", .init(status: 204, body: ""))
        transport.on("POST /Playlists/\(Self.playlistID)", .init(status: 204, body: ""))
        try await client.perform(.add(trackIDs: [Self.song, FakeLibraryServer.hex("tr", 2)]), onPlaylist: Self.playlistID)
        try await client.perform(.insert(trackID: Self.song, position: 3), onPlaylist: Self.playlistID)
        try await client.perform(.remove(entryIDs: [entry]), onPlaylist: Self.playlistID)
        try await client.perform(.move(entryID: entry, newIndex: 2), onPlaylist: Self.playlistID)
        try await client.perform(.rename("New \"name\""), onPlaylist: Self.playlistID)
        #expect(transport.lines == [
            "POST /Playlists/\(Self.playlistID)/Items?ids=\(Self.song),\(FakeLibraryServer.hex("tr", 2))&userId=\(Self.user)",
            "POST /Playlists/\(Self.playlistID)/Items?ids=\(Self.song)&position=3&userId=\(Self.user)",
            "DELETE /Playlists/\(Self.playlistID)/Items?entryIds=\(entry)",
            "POST /Playlists/\(Self.playlistID)/Items/\(entry)/Move/2",
            "POST /Playlists/\(Self.playlistID)",
        ])
        let body = try #require(transport.requests.last?.httpBody)
        #expect(try JSONSerialization.jsonObject(with: body) as? [String: String] == ["Name": "New \"name\""])
    }

    @Test func idsThatArentJellyfinIDsNeverReachAURL() async throws {
        await #expect(throws: ConnectionError.invalidResponse) {
            try await client.perform(.remove(entryIDs: ["../../Items"]), onPlaylist: Self.playlistID)
        }
        await #expect(throws: ConnectionError.invalidResponse) { try await client.deletePlaylist("..%2FItems") }
        #expect(transport.requests.isEmpty)
    }

    @Test func deletingChecksThatItIsAPlaylistFirst() async throws {
        // Not a playlist (e.g. a song ID): 404, and no DELETE is ever sent.
        await #expect(throws: ConnectionError.serverError(404)) { try await client.deletePlaylist(Self.song) }
        #expect(transport.lines == ["GET /Playlists/\(Self.song)"])

        transport.on("GET /Playlists/\(Self.playlistID)", .init(status: 200, body: #"{"OpenAccess":false,"Shares":[],"ItemIds":[]}"#))
        transport.on("DELETE /Items/\(Self.playlistID)", .init(status: 401, body: "Unauthorized access"), .init(status: 204, body: ""))
        // The server's "not allowed" answer is 401 here, which is not an expired session.
        await #expect(throws: ConnectionError.accessDenied) { try await client.deletePlaylist(Self.playlistID) }
        try await client.deletePlaylist(Self.playlistID)
        #expect(transport.lines.suffix(2) == ["GET /Playlists/\(Self.playlistID)", "DELETE /Items/\(Self.playlistID)"])
    }

    @Test func accessComesFromOwnershipAndShares() async throws {
        transport.on("GET /Playlists/\(Self.playlistID)",
                     .init(status: 200, body: #"{"OpenAccess":true,"Shares":[{"UserId":"\#(Self.user)","CanEdit":true}],"ItemIds":[]}"#))
        transport.on("GET /Playlists/\(Self.playlistID)/Users", .init(status: 403, body: ""), .init(status: 200, body: "[]"))
        transport.on("GET /Users/Me", .init(status: 200, body: #"{"Id":"\#(Self.user)","Policy":{"IsAdministrator":false}}"#))
        #expect(try await client.playlistAccess(Self.playlistID) == PlaylistAccess(canEdit: true, canDelete: false))
        #expect(try await client.playlistAccess(Self.playlistID) == PlaylistAccess(canEdit: true, canDelete: true))
    }

    @Test func aNewPlaylistIsPrivateAndAudio() async throws {
        transport.on("POST /Playlists", .init(status: 200, body: #"{"Id":"\#(Self.playlistID)"}"#))
        #expect(try await client.createPlaylist(name: "Road Trip", trackIDs: [Self.song]) == Self.playlistID)
        let body = try #require(transport.requests.first?.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["Name"] as? String == "Road Trip")
        #expect(json["Ids"] as? [String] == [Self.song])
        #expect(json["MediaType"] as? String == "Audio")
        #expect(json["IsPublic"] as? Bool == false)
        #expect(json["UserId"] as? String == Self.user)
    }
}

@Suite("Playlist editing rules")
struct PlaylistEditingTests {
    static func snapshot(_ songs: [Int], sharedIDs: Bool = false, name: String = "Mix") -> PlaylistSnapshot {
        PlaylistSnapshot(name: name, entries: songs.enumerated().map { index, song in
            PlaylistEntryRecord(entryID: sharedIDs ? id(song) : FakeLibraryServer.hex("en", index + 1), trackID: id(song))
        })
    }

    static func id(_ n: Int) -> String { FakeLibraryServer.hex("tr", n) }

    @Test func entryReferencesNameACopyOfASong() {
        let ids = [1, 2, 1, 3].map(Self.id)
        let ref = EntryRef(at: 2, in: ids)
        #expect(ref == EntryRef(trackID: Self.id(1), occurrence: 1, copies: 2))
        #expect(ref.index(in: ids) == 2)
        #expect(ref.index(in: [1, 2, 3].map(Self.id)) == nil, "fewer copies: ambiguous")
        #expect(ref.index(in: [1, 1, 2, 1].map(Self.id)) == nil, "more copies: ambiguous")
    }

    @Test func plansUseTheCurrentEntryIDs() {
        let playlist = Self.snapshot([1, 2, 1, 3])
        #expect(PlaylistEditing.plan(.remove(EntryRef(trackID: Self.id(1), occurrence: 1, copies: 2)), against: playlist)
                == .send(.remove(entryIDs: [FakeLibraryServer.hex("en", 3)]), PlaylistAttempt(copiesBefore: [Self.id(1): 2])))
        let move = PlaylistEditing.move(from: 3, to: 0, in: playlist.entries.map(\.trackID))!
        #expect(PlaylistEditing.plan(move, against: playlist) == .send(.move(entryID: FakeLibraryServer.hex("en", 4), newIndex: 0), PlaylistAttempt()))
        #expect(PlaylistEditing.plan(.rename(from: "Mix", to: "Mix"), against: playlist) == .done)
        #expect(PlaylistEditing.plan(.rename(from: "Old", to: "New"), against: playlist) == .conflict(.renamedElsewhere))
        #expect(PlaylistEditing.plan(.remove(EntryRef(trackID: Self.id(9), occurrence: 0, copies: 1)), against: playlist) == .done,
                "already gone")
    }

    @Test func movesLandWhereTheUserDroppedThem() {
        let ids = [1, 2, 3, 4, 5].map(Self.id)
        for from in ids.indices {
            for to in ids.indices where to != from {
                var expected = ids
                expected.insert(expected.remove(at: from), at: to)
                let edit = PlaylistEditing.move(from: from, to: to, in: ids)!
                let shown = PlaylistEditing.apply(edit, to: ids.map { .init(trackID: $0, entryID: $0) })!
                #expect(shown.map(\.trackID) == expected)
                // And the server request (final index) produces the same order.
                guard case .send(.move(let entryID, let newIndex), let attempt) = PlaylistEditing.plan(edit, against: Self.snapshot([1, 2, 3, 4, 5]))
                else { Issue.record("no move for \(from) → \(to)"); continue }
                var server = Self.snapshot([1, 2, 3, 4, 5]).entries
                let entry = server.remove(at: server.firstIndex { $0.entryID == entryID }!)
                server.insert(entry, at: newIndex)
                #expect(server.map(\.trackID) == expected)
                #expect(PlaylistEditing.isApplied(edit, attempt: attempt, in: PlaylistSnapshot(name: "Mix", entries: server)))
            }
        }
    }

    @Test func oneCopyOfASongWhoseCopiesShareAnEntryIDIsRebuilt() {
        // Jellyfin 12.1: entry ID = song ID, so both copies of song 1 share one.
        let ids = [1, 2, 1].map(Self.id)
        let playlist = Self.snapshot([1, 2, 1], sharedIDs: true)
        let first = EntryRef(trackID: Self.id(1), occurrence: 0, copies: 2)
        let second = EntryRef(trackID: Self.id(1), occurrence: 1, copies: 2)
        let two = EntryRef(trackID: Self.id(2), occurrence: 0, copies: 1)
        #expect(PlaylistEditing.plan(.remove(second), against: playlist)
                == .rebuild(PlaylistRebuild(trackID: Self.id(1), before: ids, target: [1, 2].map(Self.id))))
        #expect(PlaylistEditing.plan(.remove(first), against: playlist)
                == .rebuild(PlaylistRebuild(trackID: Self.id(1), before: ids, target: [2, 1].map(Self.id))))
        #expect(PlaylistEditing.plan(.move(second, after: nil), against: playlist)
                == .rebuild(PlaylistRebuild(trackID: Self.id(1), before: ids, target: [1, 1, 2].map(Self.id))))
        // Even the first copy: the server finds "the" entry by its shared ID.
        #expect(PlaylistEditing.plan(.move(first, after: two), against: playlist)
                == .rebuild(PlaylistRebuild(trackID: Self.id(1), before: ids, target: [2, 1, 1].map(Self.id))))
        // A song in the playlist once is removed with one request.
        #expect(PlaylistEditing.plan(.remove(two), against: playlist)
                == .send(.remove(entryIDs: [Self.id(2)]), PlaylistAttempt(copiesBefore: [Self.id(2): 1])))
        // Edits saved by earlier builds still replay.
        #expect(PlaylistEditing.plan(.removeAll(trackID: Self.id(1)), against: playlist)
                == .send(.remove(entryIDs: [Self.id(1)]), PlaylistAttempt(copiesBefore: [Self.id(1): 2])))
    }

    @Test func aSingleMoveIsUsedOnlyWhereTheServerPlacesItRight() {
        func plan(_ songs: [Int], shared: Bool = true, hidden: [Int] = [], from: Int, to: Int) -> PlaylistEditing.Plan {
            var playlist = Self.snapshot(songs, sharedIDs: shared)
            playlist.itemIDs = (songs + hidden).map(Self.id)
            return PlaylistEditing.plan(PlaylistEditing.move(from: from, to: to, in: songs.map(Self.id))!, against: playlist)
        }
        func isSingle(_ plan: PlaylistEditing.Plan) -> Bool {
            if case .send(.move, _) = plan { return true }
            return false
        }
        // 12.1, every song once, nothing hidden: one Move request.
        #expect(isSingle(plan([1, 2, 3, 4], from: 3, to: 1)))
        // The new neighbor is a second copy: the server would look up the first one and put
        // song 1 back where it was ([2, 1, 3, 2, 4, 5] instead of [2, 3, 2, 4, 1, 5]).
        #expect(!isSingle(plan([2, 1, 3, 2, 4, 5], from: 1, to: 4)))
        // An entry this account can't see: the server's positions count it.
        #expect(!isSingle(plan([1, 2, 3, 4], hidden: [9], from: 3, to: 1)))
        // Entries with their own IDs: always one request.
        #expect(isSingle(plan([1, 2, 3, 2], shared: false, from: 0, to: 3)))
        #expect(isSingle(plan([1, 2, 1, 3], shared: false, from: 2, to: 0)))
    }

    @Test func aRebuildRemovesEveryCopyThenAddsTheOthersBackInPlace() {
        let rebuild = PlaylistRebuild(trackID: Self.id(1), before: [1, 2, 1, 3, 1].map(Self.id), target: [2, 1, 3, 1].map(Self.id))
        func next(_ songs: [Int], all: [Int]? = nil) -> PlaylistRebuild.Step {
            var playlist = Self.snapshot(songs, sharedIDs: true)
            playlist.itemIDs = (all ?? songs).map(Self.id)
            return rebuild.next(in: playlist)
        }
        #expect(next([1, 2, 1, 3, 1]) == .send(.remove(entryIDs: [Self.id(1)])))
        #expect(next([2, 3]) == .send(.insert(trackID: Self.id(1), position: 1)))
        #expect(next([2, 1, 3]) == .send(.insert(trackID: Self.id(1), position: 3)))
        #expect(next([2, 1, 3, 1]) == .done)
        // Positions count the items this account can't see (9 between 2 and 3).
        #expect(next([2, 3], all: [2, 9, 3]) == .send(.insert(trackID: Self.id(1), position: 1)))
        #expect(next([2, 1, 3], all: [2, 1, 9, 3]) == .send(.insert(trackID: Self.id(1), position: 4)))
        #expect(next([2, 1, 3], all: [9, 2, 1, 3]) == .send(.insert(trackID: Self.id(1), position: 4)))
        // A list that is no step of it: changed elsewhere, before or after copies were removed.
        #expect(next([1, 2, 1, 3, 1, 5]) == .conflict(.changedOnServer))
        #expect(next([2, 3, 5]) == .conflict(.interrupted))
        #expect(next([2, 1, 3], all: [2, 1, 3, 4]) == .send(.insert(trackID: Self.id(1), position: 3)), "4 is hidden")
        #expect(next([2, 1, 3], all: [3, 1, 2]) == .conflict(.changedOnServer), "the two reads disagree")
    }

    @Test func aRebuildUnderWayShowsItsTarget() {
        let rebuild = PlaylistRebuild(trackID: Self.id(1), before: [1, 2, 1].map(Self.id), target: [1, 1, 2].map(Self.id))
        let attempt = PlaylistAttempt(rebuild: rebuild)
        let edit = PlaylistEdit.move(EntryRef(trackID: Self.id(1), occurrence: 1, copies: 2), after: nil)
        func shown(_ songs: [Int]) -> [String]? {
            PlaylistEditing.apply(edit, attempt: attempt, to: songs.map { .init(trackID: Self.id($0), entryID: Self.id($0)) })?.map(\.trackID)
        }
        for step in [[1, 2, 1], [2], [1, 2], [1, 1, 2]] {
            #expect(shown(step) == [1, 1, 2].map(Self.id), "server at \(step)")
        }
        // Copies not back yet show as unsent.
        let halfway = PlaylistEditing.apply(edit, attempt: attempt, to: [.init(trackID: Self.id(2), entryID: Self.id(2))])
        #expect(halfway?.map(\.entryID) == [nil, nil, Self.id(2)])
    }

    @Test func appliedChecksCompareWithThePlaylistBeforeTheRequest() {
        let add = PlaylistEdit.add(trackIDs: [Self.id(1), Self.id(1)])
        let attempt = PlaylistAttempt(copiesBefore: [Self.id(1): 1])
        #expect(PlaylistEditing.isApplied(add, attempt: attempt, in: Self.snapshot([1, 2, 1, 1])))
        #expect(!PlaylistEditing.isApplied(add, attempt: attempt, in: Self.snapshot([1, 2])))
        let remove = PlaylistEdit.remove(EntryRef(trackID: Self.id(2), occurrence: 0, copies: 1))
        #expect(PlaylistEditing.isApplied(remove, attempt: PlaylistAttempt(copiesBefore: [Self.id(2): 1]), in: Self.snapshot([1])))
        #expect(!PlaylistEditing.isApplied(remove, attempt: PlaylistAttempt(copiesBefore: [Self.id(2): 1]), in: Self.snapshot([1, 2])))
    }

    @Test func pendingAddsShowWithoutAnEntryID() {
        let shown = PlaylistEditing.apply(.add(trackIDs: [Self.id(5)]), to: [.init(trackID: Self.id(1), entryID: "e1")])!
        #expect(shown == [.init(trackID: Self.id(1), entryID: "e1"), .init(trackID: Self.id(5), entryID: nil)])
        #expect(PlaylistEditing.apply(.remove(EntryRef(trackID: Self.id(9), occurrence: 0, copies: 1)), to: shown) == nil)
    }
}
