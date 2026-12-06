import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 16: typo tolerance, more fields, saved lyrics, Top Hit, suggestions, schema v5.
@Suite("Advanced search")
struct SearchTests {
    private let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    private func id(_ prefix: String, _ index: Int) -> String { FakeLibraryServer.hex(prefix, index) }

    /// A small library with the cases the tests need.
    private func library(_ directory: borrowing TemporaryDirectory) async throws -> LibraryStore {
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([
            ArtistRecord(id: id("ar", 1), name: "Fleetwood Mac"),
            ArtistRecord(id: id("ar", 2), name: "AC/DC"),
            ArtistRecord(id: id("ar", 3), name: "Sigur Rós"),
            ArtistRecord(id: id("ar", 4), name: "Various Artists"),
        ])
        try await store.writer.upsert([GenreRecord(id: id("ge", 1), name: "Jazz Fusion"), GenreRecord(id: id("ge", 2), name: "Rock")])
        try await store.writer.upsert([
            AlbumRecord(id: id("al", 1), title: "Rumours", artistName: "Fleetwood Mac", artistIDs: [id("ar", 1)], genreIDs: [id("ge", 2)]),
            AlbumRecord(id: id("al", 2), title: "Highway to Hell", artistName: "AC/DC", artistIDs: [id("ar", 2)]),
            AlbumRecord(id: id("al", 3), title: "Ágætis byrjun", artistName: "Sigur Rós", artistIDs: [id("ar", 3)]),
            AlbumRecord(id: id("al", 4), title: "Late Night Sessions", artistName: "Various Artists", artistIDs: [id("ar", 4)],
                        genreIDs: [id("ge", 1)]),
        ])
        try await store.writer.upsert([
            TrackRecord(id: id("tr", 1), title: "Dreams", artistName: "Fleetwood Mac", albumID: id("al", 1), albumTitle: "Rumours",
                        trackNumber: 2, albumArtist: "Fleetwood Mac", composer: "Stevie Nicks"),
            TrackRecord(id: id("tr", 2), title: "Don't Stop", artistName: "Fleetwood Mac", albumID: id("al", 1), albumTitle: "Rumours",
                        trackNumber: 4, albumArtist: "Fleetwood Mac", composer: "Christine McVie"),
            TrackRecord(id: id("tr", 3), title: "Highway to Hell", artistName: "AC/DC", albumID: id("al", 2), albumTitle: "Highway to Hell",
                        trackNumber: 1, albumArtist: "AC/DC", composer: "Angus Young, Malcolm Young, Bon Scott"),
            TrackRecord(id: id("tr", 4), title: "Svefn-g-englar", artistName: "Sigur Rós", albumID: id("al", 3), albumTitle: "Ágætis byrjun",
                        trackNumber: 2, albumArtist: "Sigur Rós"),
            TrackRecord(id: id("tr", 5), title: "Blue Hour", artistName: "Mira Solano", albumID: id("al", 4), albumTitle: "Late Night Sessions",
                        trackNumber: 1, albumArtist: "Various Artists"),
            TrackRecord(id: id("tr", 6), title: "Nicks of Time", artistName: "The Razors", albumTitle: nil),
        ])
        return store
    }

    // MARK: - Edit distance

    @Test(arguments: [
        ("dreams", "draems", 1),  // transposition is one edit
        ("dreams", "dreems", 1),  // substitution
        ("dreams", "dreams", 0),
        ("dreams", "drems", 1),  // deletion
        ("dreams", "dreamss", 1),  // insertion
        ("fleetwood", "fleetwod", 1),
        ("fleetwood", "fletwoood", 2),
    ])
    func distanceCountsEdits(_ word: String, _ typed: String, _ expected: Int) {
        #expect(FuzzyMatch.distance(Array(typed.unicodeScalars), Array(word.unicodeScalars), limit: 2) == expected)
    }

    @Test func distanceStopsAtTheLimitAndPrefixAllowsALongerWord() {
        let typed = Array("fletw".unicodeScalars)
        let word = Array("fleetwood".unicodeScalars)
        #expect(FuzzyMatch.distance(typed, word, limit: 1) == nil, "whole word: too far")
        #expect(FuzzyMatch.distance(typed, word, limit: 1, prefix: true) == 1, "start of the word: one edit")
        #expect(FuzzyMatch.limit(forLength: 2) == 0 && FuzzyMatch.limit(forLength: 3) == 1 && FuzzyMatch.limit(forLength: 4) == 1
                    && FuzzyMatch.limit(forLength: 7) == 2, "Phase 32: one typo from 3 characters")
        #expect(FuzzyMatch.words("Ágætis BYRJUN, Don't") == ["agætis", "byrjun", "don", "t"])
    }

    // MARK: - Typo tolerance

    @Test(arguments: [
        ("flettwood", "artist"),  // insertion
        ("fleetwod mac", "artist"),  // deletion
        ("fleetwodo", "artist"),  // transposition
        ("mac fletw", "artist"),  // a typo in the word still being typed
        ("rumuors", "album"),  // transposition
        ("drezms", "song"),  // substitution
        ("sigur rost", "artist"),  // accent left out and a typo
        ("agaetis", "album"),  // æ typed as "ae"
    ])
    func mistypedNamesAreFound(_ typed: String, _ kind: String) async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search(typed)
        switch kind {
        case "artist": #expect(!results.artists.isEmpty, "\(typed)")
        case "album": #expect(!results.albums.isEmpty, "\(typed)")
        default: #expect(!results.songs.isEmpty, "\(typed)")
        }
        #expect(results.correctedText != nil, "nothing matched as typed, so Search says what it searched")
    }

    @Test func punctuationAndSpacesDontMatter() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        #expect(try await store.reader.search("acdc").artists.map(\.name) == ["AC/DC"])
        #expect(try await store.reader.search("ac dc").artists.map(\.name) == ["AC/DC"], "the tokenizer splits at the slash")
        #expect(try await store.reader.search("AC/DC").artists.map(\.name) == ["AC/DC"])
        #expect(try await store.reader.search("dont stop").songs.map(\.title) == ["Don't Stop"])
        #expect(try await store.reader.search("SIGUR ROS").artists.map(\.name) == ["Sigur Rós"])
        #expect(try await store.reader.search("Svefn g englar").songs.count == 1)
    }

    /// Phase 27, R27-3: the other direction of "acdc". The library writes the name as one
    /// word and it is typed as two.
    @Test func aNameWrittenAsOneWordIsFoundWhenTypedWithASpace() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        try await store.writer.upsert([ArtistRecord(id: id("ar", 9), name: "TidepoolRecords")])
        try await store.writer.upsert([TrackRecord(id: id("tr", 9), title: "Low Water", artistName: "TidepoolRecords")])

        let results = try await store.reader.search("tidepool records")
        #expect(results.artists.map(\.name) == ["TidepoolRecords"])
        #expect(results.songs.map(\.title) == ["Low Water"])
        #expect(results.correctedText == "tidepoolrecords", "nothing matched as typed, so Search says what it searched")
        #expect(results.topHit == .artist(Artist(id: id("ar", 9), name: "TidepoolRecords", imageTag: nil)))

        #expect(try await store.reader.search("Tidepool Rec").artists.map(\.name) == ["TidepoolRecords"], "the word still being typed")
        #expect(try await store.reader.search("low tidepool records").songs.map(\.title) == ["Low Water"], "with another word of the song")
        #expect(try await store.reader.search("dreams tidepool records").isEmpty, "every other word must still match")
        // Phase 32: two words that are no name together find nothing, so the last is left out.
        let lastLeftOut = try await store.reader.search("tidepool zzzzzzzz")
        #expect(lastLeftOut.artists.map(\.name) == ["TidepoolRecords"])
        #expect(lastLeftOut.correctedText == "tidepool")
    }

    /// The user's choice "Like typos": joined names are added only when the words as typed
    /// find few names, and they come after those.
    @Test func joinedNamesFollowWhatMatchesAsTypedAndOnlyWhenLittleWasFound() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        try await store.writer.upsert([ArtistRecord(id: id("ar", 9), name: "TidepoolRecords")])
        try await store.writer.upsert([TrackRecord(id: id("tr", 9), title: "Tidepool Records Theme", artistName: "The Razors")])

        let few = try await store.reader.search("tidepool records")
        #expect(few.songs.map(\.title) == ["Tidepool Records Theme"])
        #expect(few.artists.map(\.name) == ["TidepoolRecords"], "one name as typed: the joined name is added")
        #expect(few.correctedText == nil, "something matched as typed")
        guard case .song(let track) = few.topHit else { Issue.record("expected the song, got \(String(describing: few.topHit))"); return }
        #expect(track.title == "Tidepool Records Theme", "what matches as typed ranks above a joined name")

        try await store.writer.upsert((10..<14).map {
            TrackRecord(id: id("tr", $0), title: "Tidepool Records Vol \($0)", artistName: "The Razors")
        })
        let many = try await store.reader.search("tidepool records")
        #expect(many.songs.count == LibraryReader.typoPassThreshold)
        #expect(many.artists.isEmpty, "five names as typed: nothing is joined, as with typos")
    }

    @Test func exactMatchesRankAboveCorrectedOnesAndShowNoNote() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        // "Blue" matches a song exactly; the typo pass may add "Blue"-like words below it.
        try await store.writer.upsert([TrackRecord(id: id("tr", 7), title: "Glue Factory", artistName: "The Razors")])
        let results = try await store.reader.search("blue")
        #expect(results.songs.first?.title == "Blue Hour")
        #expect(results.correctedText == nil)
        let corrected = try await store.reader.search("bleu")
        #expect(corrected.songs.map(\.title).contains("Blue Hour"))
        #expect(corrected.correctedText == "blue")
    }

    @Test func veryManyMatchingSongsAreListedByTitle() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let count = LibraryReader.rankedSongLimit + 1
        try await store.writer.upsert((0..<count).map {
            TrackRecord(id: id("tr", $0), title: "Track \(count - $0)", artistName: $0 == 7 ? "Track Track Track" : "Someone")
        })
        let titles = try await store.reader.search("t").songs.map(\.title)
        #expect(titles.count == 50)
        #expect(titles.first == "Track 1" && titles[1] == "Track 10", "by title, not by how often the word occurs")
        try await store.writer.upsert([TrackRecord(id: id("tr", 0), title: "Other", artistName: "Someone")])
        let ranked = try await store.reader.search("t").songs.map(\.title)
        #expect(ranked.first == "Track \(count - 7)", "up to the limit they are ranked: the song with the most matching words first")
    }

    @Test func shortAndUncorrectableWordsFindNothing() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        #expect(try await store.reader.search("xq").isEmpty, "no corrections below 3 characters")
        #expect(try await store.reader.search("zzzzzzzz").isEmpty)
        // Phase 32: every word must match; when nothing does, the last word is left out once.
        let lastLeftOut = try await store.reader.search("dreams zzzzzzzz")
        #expect(lastLeftOut.songs.map(\.title) == ["Dreams"])
        #expect(lastLeftOut.correctedText == "dreams")
    }

    @Test func typoWordsFollowNameChangesButNotLyricsOrRecentSearches() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        #expect(try await store.reader.search("razorss").songs.count == 1)
        let revision = { try SQLiteConnection(url: directory.location.databaseURL(for: scope))
            .query("SELECT value FROM meta WHERE key = 'searchRevision'") { $0.text(0) }.first }
        let before = try revision()
        try await store.writer.indexLyrics([LyricsIndexEntry(trackID: id("tr", 1), source: .server, lyrics: .plain(["la"], source: .server))])
        try await store.writer.addRecentSearch("razors")
        #expect(try revision() == before, "lyrics and recent searches don't change the words")
        try await store.writer.upsert([ArtistRecord(id: id("ar", 5), name: "Quixotic Lanterns")])
        #expect(try revision() != before)
        #expect(try await store.reader.search("quixottic").artists.map(\.name) == ["Quixotic Lanterns"], "a new name is corrected to")
    }

    // MARK: - Fields and reasons

    @Test func albumArtistComposerAndGenreMatchesSayWhy() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)

        let byAlbumArtist = try await store.reader.search("various")
        #expect(byAlbumArtist.songs.map(\.title) == ["Blue Hour"])
        #expect(byAlbumArtist.reasons[id("tr", 5)] == .albumArtist("Various Artists"))
        #expect(byAlbumArtist.reasons[id("al", 4)] == nil, "the album row shows its artist")

        let byAlbum = try await store.reader.search("rumours")
        #expect(byAlbum.songs.count == 2 && byAlbum.reasons[id("tr", 1)] == .album("Rumours"))
        #expect(try await store.reader.search("dreams rumours").reasons[id("tr", 1)] == .album("Rumours"))
        #expect(try await store.reader.search("dreams fleetwood").reasons[id("tr", 1)] == nil, "the row shows both")

        let byComposer = try await store.reader.search("stevie")
        #expect(byComposer.songs.map(\.title) == ["Dreams"])
        #expect(byComposer.reasons[id("tr", 1)] == .composer("Stevie Nicks"))

        // A title match ranks above a composer match, and needs no label.
        let nicks = try await store.reader.search("nicks")
        #expect(nicks.songs.map(\.title) == ["Nicks of Time", "Dreams"])
        #expect(nicks.reasons[id("tr", 6)] == nil)

        let byGenre = try await store.reader.search("jazz")
        #expect(byGenre.albums.map(\.title) == ["Late Night Sessions"])
        #expect(byGenre.songs.map(\.title) == ["Blue Hour"])
        #expect(byGenre.reasons[id("al", 4)] == .genre("Jazz Fusion"))
        #expect(byGenre.reasons[id("tr", 5)] == .genre("Jazz Fusion"))
        #expect(byGenre.topHit == nil, "genre-labeled items aren't Top Hits")

        // Genre items come after name matches, and a song is listed once.
        try await store.writer.upsert([TrackRecord(id: id("tr", 8), title: "Rock Bottom", artistName: "The Razors")])
        let rock = try await store.reader.search("rock")
        #expect(rock.songs.map(\.title) == ["Rock Bottom", "Dreams", "Don't Stop"])
        #expect(rock.reasons[id("tr", 8)] == nil && rock.reasons[id("tr", 1)] == .genre("Rock"))
        #expect(rock.albums.map(\.title) == ["Rumours"])
    }

    @Test func syncMapsComposersAndAlbumArtistFromTheServer() throws {
        let json = """
            {"Items": [{"Id": "\(id("tr", 1))", "Name": "Dreams", "Artists": ["Fleetwood Mac"], "AlbumArtist": "Fleetwood Mac",
              "People": [{"Name": "Stevie Nicks", "Type": "Composer"}, {"Name": "Fleetwood Mac", "Type": "Artist"},
                         {"Name": " Stevie Nicks ", "Type": "Composer"}, {"Name": "Lindsey Buckingham", "Type": "Composer"}]},
             {"Id": "\(id("tr", 2))", "Name": "No People", "AlbumArtist": "Various Artists"}],
             "TotalRecordCount": 2}
            """
        let response = try JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: Data(json.utf8))
        let records = response.items.map(\.trackRecord)
        #expect(records[0].composer == "Stevie Nicks, Lindsey Buckingham")
        #expect(records[0].albumArtist == "Fleetwood Mac")
        #expect(records[1].composer == nil && records[1].albumArtist == "Various Artists")
    }

    // MARK: - Top Hit

    @Test func topHitPrefersTheWholeNameThenItsStartThenArtistsFirst() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        // An album and a song are both called "Highway to Hell": the album wins the tie.
        #expect(try await store.reader.search("highway to hell").topHit == .album(try #require(try await store.reader.album(id: id("al", 2)))))
        let artist = try await store.reader.search("fleetwood")
        #expect(artist.topHit == .artist(Artist(id: id("ar", 1), name: "Fleetwood Mac", imageTag: nil)))
        let song = try await store.reader.search("dream")
        guard case .song(let track) = song.topHit else { Issue.record("expected a song, got \(String(describing: song.topHit))"); return }
        #expect(track.title == "Dreams")
        #expect(try await store.reader.search("stevie").topHit == nil, "matched only by composer")
    }

    // MARK: - Saved lyrics

    @Test func lyricsSearchOnlySavedTextAndProviderLyricsOnlyWhenAsked() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        func lyrics(_ lines: [String], _ source: Lyrics.Source) -> Lyrics { .plain(lines, source: source) }
        let changed = try await store.writer.indexLyrics([
            LyricsIndexEntry(trackID: id("tr", 1), source: .server, lyrics: lyrics(["Now here you go again", "You say you want your freedom"], .server)),
            LyricsIndexEntry(trackID: id("tr", 5), source: .lrclib, lyrics: lyrics(["Freedom in the blue hour"], .lrclib)),
            LyricsIndexEntry(trackID: id("tr", 99), source: .server, lyrics: lyrics(["Freedom not in this library"], .server)),
        ])
        #expect(changed == 2, "a song outside this library isn't indexed")

        let server = try await store.reader.search("freedom")
        #expect(server.lyrics.map(\.track.title) == ["Dreams"])
        #expect(server.lyrics.first?.line == "You say you want your freedom")
        #expect(server.songs.isEmpty, "lyrics have their own list")
        let withProvider = try await store.reader.search("freedom", includeProviderLyrics: true)
        #expect(Set(withProvider.lyrics.map(\.track.title)) == ["Dreams", "Blue Hour"])
        #expect(try await store.reader.search("want your free").lyrics.count == 1, "a phrase")
        #expect(try await store.reader.search("fr").lyrics.isEmpty, "not from fewer than 3 characters")
        #expect(try await store.reader.search("freedum").lyrics.isEmpty, "lyrics aren't typo-corrected")

        // Provider lyrics never replace server lyrics; "has none" removes that source's text.
        try await store.writer.indexLyrics([LyricsIndexEntry(trackID: id("tr", 1), source: .lrclib, lyrics: lyrics(["other words"], .lrclib))])
        #expect(try await store.reader.search("freedom").lyrics.count == 1)
        try await store.writer.indexLyrics([LyricsIndexEntry(trackID: id("tr", 1), source: .server, lyrics: nil)])
        #expect(try await store.reader.search("freedom").lyrics.isEmpty)
        // A song removed from the library takes its lyrics along.
        try await store.writer.beginListing(.track)
        try await store.writer.upsert([TrackRecord(id: id("tr", 1), title: "Dreams", artistName: "Fleetwood Mac")], markSeen: true)
        try await store.writer.removeUnseen(.track)
        #expect(try await store.reader.search("blue hour", includeProviderLyrics: true).lyrics.isEmpty)
    }

    @MainActor
    @Test func savedLyricsAreListedFromTheCacheAndIndexedOnce() async throws {
        let directory = try TemporaryDirectory()
        let cache = LyricsCache(base: directory.url.appending(path: "Caches"))
        let source = SampleLibrarySource()
        let model = LibraryModel(source: source, location: directory.location)
        await model.activate()
        let song = try #require(await model.songs(offset: 0, limit: 1).first)
        await cache.store(.plain(["A lantern in the copper rain"], source: .server), serverID: LibraryScope.sample.serverID,
                          trackID: song.id, source: .server)
        await cache.store(nil, serverID: LibraryScope.sample.serverID, trackID: song.id, source: .lrclib)
        let saved = await cache.savedLyrics(serverID: LibraryScope.sample.serverID)
        #expect(saved == [LyricsIndexEntry(trackID: song.id, source: .server, lyrics: .plain(["A lantern in the copper rain"], source: .server))])

        model.savedLyrics = { await cache.savedLyrics(serverID: $0) }
        await model.refresh()
        try await waitUntil { await !model.search("lantern").lyrics.isEmpty }
        // Once per library: later answers come through indexLyrics.
        await cache.store(.plain(["Second lantern"], source: .server), serverID: LibraryScope.sample.serverID, trackID: song.id, source: .server)
        await model.refresh()
        #expect(await model.search("second").lyrics.isEmpty)
        await model.indexLyrics(LyricsIndexEntry(trackID: song.id, source: .server, lyrics: .plain(["Second lantern"], source: .server)),
                                serverID: "another server")
        #expect(await model.search("second").lyrics.isEmpty, "another server's lyrics are ignored")
        await model.indexLyrics(LyricsIndexEntry(trackID: song.id, source: .server, lyrics: .plain(["Second lantern"], source: .server)),
                                serverID: LibraryScope.sample.serverID)
        #expect(await model.search("second").lyrics.map(\.track.id) == [song.id])
    }

    @MainActor
    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("condition not met in 2 s")
    }

    // MARK: - Suggestions

    @Test func suggestionsStartWithTheTypedTextMostRecentFirst() {
        let now = Date(timeIntervalSince1970: 1_000)
        let recent = ["Copper Rain", "copper", "Cöpper lanterns", "Coastline", "Copper Rain Live", "rain copper"].enumerated().map {
            RecentSearch(text: $0.element, date: now.addingTimeInterval(-Double($0.offset)))
        }
        #expect(RecentSearch.suggestions(for: "cop", in: recent).map(\.text) == ["Copper Rain", "copper", "Cöpper lanterns"])
        #expect(RecentSearch.suggestions(for: "COPPER", in: recent).map(\.text) == ["Copper Rain", "Cöpper lanterns", "Copper Rain Live"],
                "the search equal to the text isn't suggested")
        #expect(RecentSearch.suggestions(for: "  ", in: recent).isEmpty)
        #expect(RecentSearch.suggestions(for: "rain", in: recent).map(\.text) == ["rain copper"])
    }

    @Test func suggestionsAndLyricsBelongToTheirAccount() async throws {
        let directory = try TemporaryDirectory()
        let a = try await library(directory)
        let b = try LibraryStore.open(LibraryScope(serverID: scope.serverID, userID: FakeLibraryServer.hex("us", 2)), in: directory.location)
        try await b.writer.upsert([TrackRecord(id: id("tr", 1), title: "Dreams", artistName: "Fleetwood Mac")])
        try await a.writer.addRecentSearch("dreams live")
        try await a.writer.indexLyrics([LyricsIndexEntry(trackID: id("tr", 1), source: .server, lyrics: .plain(["freedom"], source: .server))])
        #expect(RecentSearch.suggestions(for: "dre", in: try await b.reader.recentSearches()).isEmpty)
        #expect(try await b.reader.search("freedom").lyrics.isEmpty)
        #expect(try await a.reader.search("freedom").lyrics.count == 1)
    }

    // MARK: - Migration

    @Test func aVersion4DatabaseGetsTheNewIndexWithoutAServerRequest() async throws {
        let directory = try TemporaryDirectory()
        try directory.location.prepare(for: scope)
        let url = directory.location.databaseURL(for: scope)
        do {
            // As Phase 06–15 left it: schema v4, an album, two songs, a recent search, a watermark.
            let v4 = try SQLiteConnection(url: url)
            for migration in LibrarySchema.migrations where migration.version <= 4 {
                try v4.execute(migration.sql)
            }
            try v4.setUserVersion(4)
            try v4.run("INSERT INTO album(id, title, sort_name, artist_name, artist_ids, genre_ids) VALUES(?, 'Late Night', 'Late Night', 'Various Artists', '', '')",
                       [.text(id("al", 1))])
            try v4.run("INSERT INTO track(id, title, sort_name, artist_name, album_id, album_title) VALUES(?, 'Blue Hour', 'Blue Hour', 'Mira Solano', ?, 'Late Night')",
                       [.text(id("tr", 1)), .text(id("al", 1))])
            try v4.run("INSERT INTO track(id, title, sort_name, artist_name) VALUES(?, 'Single', 'Single', 'Mira Solano')", [.text(id("tr", 2))])
            try v4.run("INSERT INTO recent_search(key, text, used_at) VALUES('blue', 'blue', 1)")
            try v4.run("INSERT INTO meta(key, value) VALUES('watermark', '1000'), ('lastSync', '1000')")
        }
        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try SQLiteConnection(url: url).userVersion == LibrarySchema.currentVersion)
        #expect(LibrarySchema.migrations.map(\.version).prefix(5) == [1, 2, 3, 4, 5], "append-only")
        let results = try await store.reader.search("various")
        #expect(results.songs.map(\.id) == [id("tr", 1)], "album artist filled from the stored album, searchable at once")
        #expect(results.reasons[id("tr", 1)] == .albumArtist("Various Artists"))
        #expect(try await store.reader.search("mira").songs.count == 2, "the rebuilt index has the old songs")
        #expect(try await store.reader.recentSearches().map(\.text) == ["blue"])
        #expect(try await store.writer.syncState().watermark == nil, "the next sync lists everything once, which fills composers")
        // The rebuilt index follows later writes (its triggers exist).
        try await store.writer.upsert([TrackRecord(id: id("tr", 2), title: "Single", artistName: "Mira Solano", composer: "Ada Lovelace")])
        #expect(try await store.reader.search("lovelace").songs.map(\.id) == [id("tr", 2)])
    }
}
