import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 32, R27-5: names written in another script are found by typing Latin letters (their
/// reading made on the device), and items by the words of their sort name. Made-up names.
@Suite("Search by other names")
struct SearchOtherNamesTests {
    private let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    private func id(_ prefix: String, _ index: Int) -> String { FakeLibraryServer.hex(prefix, index) }

    /// Readings the Japanese tokenizer gives (checked on macOS 27): 山田花子 "yamada hanako",
    /// 東京夜行 "toukyou yakou", ホシゾラ "hoshi zora", さくらの うみ "sakura no umi",
    /// ゆうやけ "yuuyake". Hangul by rule: 하늘바다 "haneulbada", 푸른 밤 "puleun bam".
    private func library(_ directory: borrowing TemporaryDirectory) async throws -> LibraryStore {
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([
            ArtistRecord(id: id("ar", 1), name: "山田花子"),
            ArtistRecord(id: id("ar", 2), name: "ホシゾラ"),
            ArtistRecord(id: id("ar", 3), name: "하늘바다"),
            ArtistRecord(id: id("ar", 4), name: "Lumen", sortName: "Lumen Orchestra Collective"),
            ArtistRecord(id: id("ar", 5), name: "Marlow Quince"),
        ])
        try await store.writer.upsert([
            AlbumRecord(id: id("al", 1), title: "東京夜行", artistName: "山田花子", artistIDs: [id("ar", 1)]),
            AlbumRecord(id: id("al", 2), title: "푸른 밤", artistName: "하늘바다", artistIDs: [id("ar", 3)]),
            AlbumRecord(id: id("al", 3), title: "Tokyo Lantern Days", artistName: "Marlow Quince", artistIDs: [id("ar", 5)]),
            AlbumRecord(id: id("al", 4), title: "Umibe Sessions", artistName: "Marlow Quince", artistIDs: [id("ar", 5)]),
        ])
        try await store.writer.upsert([
            TrackRecord(id: id("tr", 1), title: "さくらの うみ", artistName: "ホシゾラ", albumID: id("al", 4),
                        albumTitle: "Umibe Sessions", trackNumber: 1, albumArtist: "Marlow Quince"),
            TrackRecord(id: id("tr", 2), title: "Harbor Lights", artistName: "Marlow Quince", albumID: id("al", 1),
                        albumTitle: "東京夜行", trackNumber: 1, albumArtist: "山田花子"),
            TrackRecord(id: id("tr", 3), title: "Tokyo Rain", artistName: "Marlow Quince", albumID: id("al", 3),
                        albumTitle: "Tokyo Lantern Days", trackNumber: 1, albumArtist: "Marlow Quince"),
        ])
        try await store.writer.upsert([PlaylistRecord(id: id("pl", 1), name: "ゆうやけ"), PlaylistRecord(id: id("pl", 2), name: "Evening Mix")])
        return store
    }

    private var yamada: Artist { Artist(id: id("ar", 1), name: "山田花子", imageTag: nil) }

    // MARK: - Found by Latin typing

    @Test(arguments: ["yamada", "Yamada Hanako", "yamadahanako", "y", "yam", "yamada han", "hanako yamada"])
    func anArtistInJapaneseScriptIsFoundByItsReading(_ typed: String) async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search(typed)
        #expect(results.artists.map(\.name).contains("山田花子"), "\(typed)")
        #expect(results.correctedText == nil, "\(typed): found as typed")
    }

    @Test func aHanOnlyNameIsReadAsJapaneseNotAsPinyin() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let japanese = try await store.reader.search("yamada hanako")
        #expect(japanese.topHit == .artist(yamada))
        let pinyin = try await store.reader.search("shan tian hua")
        #expect(pinyin.artists.isEmpty && pinyin.albums.isEmpty, "the Chinese reading of the characters isn't indexed")
        let tones = try await store.reader.search("dong jing")
        #expect(tones.albums.isEmpty)
    }

    @Test func aMistypedReadingIsCorrected() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let typo = try await store.reader.search("yamda")
        #expect(typo.artists.map(\.name) == ["山田花子"])
        #expect(typo.correctedText == "yamada", "the typo pass corrects to a reading word")
        let korean = try await store.reader.search("haneulbda")
        #expect(korean.artists.map(\.name) == ["하늘바다"])
    }

    @Test func katakanaTheTokenizerSplitsIsFoundJoinedAndInPieces() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        for typed in ["hoshizora", "hoshi zora", "hoshiz", "zora"] {
            let results = try await store.reader.search(typed)
            #expect(results.artists.map(\.name) == ["ホシゾラ"], "\(typed)")
        }
        let hoshizora = try await store.reader.search("hoshizora")
        #expect(hoshizora.topHit == .artist(Artist(id: id("ar", 2), name: "ホシゾラ", imageTag: nil)))
    }

    @Test func aKoreanNameIsFoundByItsRomanization() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let haneulbada = try await store.reader.search("haneulbada")
        #expect(haneulbada.artists.map(\.name) == ["하늘바다"])
        let haneul = try await store.reader.search("haneul")
        #expect(haneul.artists.map(\.name) == ["하늘바다"], "as you type")
        let album = try await store.reader.search("puleun bam")
        #expect(album.albums.map(\.title) == ["푸른 밤"])
        let album2 = try await store.reader.album(id: id("al", 2))
        #expect(album.topHit == .album(try #require(album2)))
    }

    /// The user's decisions "Add the usual spelling" (Korean) and "Both spellings" (Cyrillic).
    @Test func koreanAndCyrillicNamesAreFoundByBothSpellingsAsYouType() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        try await store.writer.upsert([
            ArtistRecord(id: id("ar", 6), name: "노래 바람"), ArtistRecord(id: id("ar", 7), name: "Щука"),
            ArtistRecord(id: id("ar", 8), name: "Жук"), ArtistRecord(id: id("ar", 9), name: "Любовь"),
            ArtistRecord(id: id("ar", 10), name: "Объект"),
        ])
        for typed in ["norae", "nor", "nolae", "nol", "baram", "bar", "balam", "norae balam"] {
            let results = try await store.reader.search(typed)
            #expect(results.artists.map(\.id) == [id("ar", 6)], "\(typed)")
        }
        for typed in ["shchuka", "shch", "suka", "suk"] {
            let results = try await store.reader.search(typed)
            #expect(results.artists.map(\.id) == [id("ar", 7)], "\(typed)")
        }
        for typed in ["zhuk", "zh", "zuk"] {
            let results = try await store.reader.search(typed)
            #expect(results.artists.map(\.id) == [id("ar", 8)], "\(typed)")
        }
        // ь and ъ come out as modifier letters (ʹ, ʺ), which a reading leaves out.
        for typed in ["lyubov", "lyub", "lubov", "lub"] {
            let results = try await store.reader.search(typed)
            #expect(results.artists.map(\.id) == [id("ar", 9)], "\(typed)")
        }
        for typed in ["obyekt", "obye", "obekt", "obe"] {
            let results = try await store.reader.search(typed)
            #expect(results.artists.map(\.id) == [id("ar", 10)], "\(typed)")
        }
        let norae = try await store.reader.search("norae")
        #expect(norae.topHit == .artist(Artist(id: id("ar", 6), name: "노래 바람", imageTag: nil)))
    }

    @Test func anAlbumIsFoundByItsTitlesReadingWithLongVowelsShortAndByItsArtist() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        for typed in ["toukyou yakou", "tokyo yako", "tokyoyako", "toukyouyakou", "yakou"] {
            let results = try await store.reader.search(typed)
            #expect(results.albums.map(\.title).contains("東京夜行"), "\(typed)")
        }
        let yamada = try await store.reader.search("yamada")
        #expect(yamada.albums.map(\.title) == ["東京夜行"], "by its artist's reading")
        let tokyoYakou = try await store.reader.search("tokyo yakou")
        let album1 = try await store.reader.album(id: id("al", 1))
        #expect(tokyoYakou.topHit == .album(try #require(album1)))
    }

    @Test func aSongIsFoundByItsTitleArtistAndAlbumReadingsWithTheRightLabel() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        for typed in ["sakura no umi", "sakura umi", "sakurano", "sakura hoshizora"] {
            let results = try await store.reader.search(typed)
            #expect(results.songs.map(\.title) == ["さくらの うみ"], "\(typed)")
            #expect(results.reasons[id("tr", 1)] == nil, "\(typed): the row shows the title and artist that matched")
        }
        // "umi" starts "Umibe", the album: the title's reading matched, so no "Album:" label.
        let umi = try await store.reader.search("umi")
        #expect(umi.songs.map(\.title).first == "さくらの うみ")
        #expect(umi.reasons[id("tr", 1)] == nil)
        // Found by the album's reading: labeled with the album as written.
        let byAlbum = try await store.reader.search("yakou")
        #expect(byAlbum.songs.map(\.title) == ["Harbor Lights"])
        #expect(byAlbum.reasons[id("tr", 2)] == .album("東京夜行"))
        let byAlbumArtist = try await store.reader.search("harbor yamada")
        #expect(byAlbumArtist.reasons[id("tr", 2)] == .albumArtist("山田花子"))
    }

    @Test func aPlaylistIsFoundByItsReading() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        for typed in ["yuuyake", "yuyake", "yuu"] {
            let results = try await store.reader.search(typed)
            #expect(results.playlists.map(\.name) == ["ゆうやけ"], "\(typed)")
        }
        let yuuyake = try await store.reader.search("yuuyake")
        #expect(yuuyake.topHit == .playlist(Playlist(id: id("pl", 1), name: "ゆうやけ", trackCount: nil)))
    }

    @Test func sortNameWordsTheNameLacksFindTheItem() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search("collective")
        #expect(results.artists.map(\.name) == ["Lumen"])
        let lumenOrch = try await store.reader.search("lumen orch")
        #expect(lumenOrch.artists.map(\.name) == ["Lumen"])
    }

    // MARK: - Ranking, Top Hit, earlier rules

    @Test func namesRankAboveOtherNames() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search("tokyo")
        #expect(results.albums.map(\.title) == ["Tokyo Lantern Days", "東京夜行"])
        #expect(results.songs.map(\.title) == ["Tokyo Rain", "Harbor Lights"], "a title match above an album reading")
        let album3 = try await store.reader.album(id: id("al", 3))
        #expect(results.topHit == .album(try #require(album3)))

        // The whole name as written beats the whole name as read, even across kinds.
        try await store.writer.upsert([AlbumRecord(id: id("al", 9), title: "Hoshizora", artistName: "Marlow Quince", artistIDs: [id("ar", 5)])])
        let both = try await store.reader.search("hoshizora")
        #expect(both.artists.map(\.name) == ["ホシゾラ"])
        let album9 = try await store.reader.album(id: id("al", 9))
        #expect(both.topHit == .album(try #require(album9)))
    }

    /// Pins the weights: under equal weights the short other-names match of the second item
    /// would rank above the long name of the first (bm25 favors short fields).
    @Test func aNameAsWrittenRanksAboveOtherNamesInEveryIndex() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let long = "Lantern One Two Three Four Five Six Seven"
        let names = [(long, long), ("Quiet", "Quiet Lantern"), ("Moss", "Moss Fern"), ("Reed", "Reed Fern")]
        try await store.writer.upsert(names.enumerated().map { ArtistRecord(id: id("ar", $0.offset), name: $0.element.0, sortName: $0.element.1) })
        try await store.writer.upsert(names.enumerated().map {
            TrackRecord(id: id("tr", $0.offset), title: $0.element.0, sortName: $0.element.1, artistName: "Marlow Quince")
        })
        try await store.writer.upsert(names.enumerated().map { PlaylistRecord(id: id("pl", $0.offset), name: $0.element.0, sortName: $0.element.1) })
        let results = try await store.reader.search("lantern")
        #expect(results.songs.map(\.title) == [long, "Quiet"])
        #expect(results.artists.map(\.name) == [long, "Quiet"])
        #expect(results.playlists.map(\.name) == [long, "Quiet"])
    }

    @Test func theLastWordIsStillLeftOutAndThreeLettersStillGetOneTypo() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let begun = try await store.reader.search("yamada zzzzzz")
        #expect(begun.artists.map(\.name) == ["山田花子"])
        #expect(begun.correctedText == "yamada")
        #expect(begun.topHit == .artist(yamada))
        let short = try await store.reader.search("umo")
        #expect(short.songs.map(\.title) == ["さくらの うみ"], "one typo in three letters, to a whole reading word")
        #expect(short.correctedText == "umi")
    }

    // MARK: - Write paths

    @Test func aChangedArtistAndARenamedPlaylistAreFoundByTheNewReadingOnly() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let revision = { try SQLiteConnection(url: directory.location.databaseURL(for: scope))
            .query("SELECT value FROM meta WHERE key = 'searchRevision'") { $0.text(0) }.first }

        try await store.writer.upsert([ArtistRecord(id: id("ar", 1), name: "みどりの そら")])
        let midoriSora = try await store.reader.search("midori sora")
        #expect(midoriSora.artists.map(\.id) == [id("ar", 1)])
        let yamada = try await store.reader.search("yamada")
        #expect(yamada.artists.isEmpty)
        let hanako = try await store.reader.search("hanako")
        #expect(hanako.artists.isEmpty)

        let before = try revision()
        try await store.writer.storePlaylist(id("pl", 1), PlaylistSnapshot(name: "ほしぞら", entries: []))
        #expect(try revision() != before)
        let hoshizora = try await store.reader.search("hoshizora")
        #expect(hoshizora.playlists.map(\.id) == [id("pl", 1)])
        let yuuyake = try await store.reader.search("yuuyake")
        #expect(yuuyake.playlists.isEmpty)
        try await store.writer.storePlaylist(id("pl", 1), PlaylistSnapshot(name: "Night Shift", entries: []))
        let hoshizoraAfterRename = try await store.reader.search("hoshizora")
        #expect(hoshizoraAfterRename.playlists.isEmpty, "a Latin name has no other names")
        let nightShift = try await store.reader.search("night shift")
        #expect(nightShift.playlists.map(\.id) == [id("pl", 1)])

        try await store.writer.storePlaylist(id("pl", 3), PlaylistSnapshot(name: "あおい", entries: []))
        let aoi = try await store.reader.search("aoi")
        #expect(aoi.playlists.map(\.id) == [id("pl", 3)], "a playlist made on this device")
        try await store.writer.deletePlaylistLocally(id("pl", 3))
        let aoiAfterDelete = try await store.reader.search("aoi")
        #expect(aoiAfterDelete.playlists.isEmpty)

        try await store.writer.beginListing(.artist)
        try await store.writer.upsert([ArtistRecord(id: id("ar", 3), name: "하늘바다")], markSeen: true)
        try await store.writer.removeUnseen(.artist)
        let midori = try await store.reader.search("midori")
        #expect(midori.artists.isEmpty, "removed with the artist")
        let haneulbada = try await store.reader.search("haneulbada")
        #expect(haneulbada.artists.map(\.id) == [id("ar", 3)])
    }

    /// Sync writes every listed row again; a row that didn't change (other names included)
    /// must not rewrite its index entry or count as a name change.
    @Test func writingUnchangedRowsAgainTouchesNeitherTheIndexesNorTheRevision() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let connection = try SQLiteConnection(url: directory.location.databaseURL(for: scope))
        func state() throws -> [String] {
            try ["artist", "album", "track", "playlist"].map { table in
                try connection.query("SELECT count(*) || ':' || coalesce(sum(length(block)), 0) || ':' || coalesce(max(id), 0) FROM \(table)_fts_data") { $0.text(0) }[0]
            } + connection.query("SELECT value FROM meta WHERE key = 'searchRevision'") { $0.text(0) }
        }
        let before = try state()
        let artists = try await store.writer.upsert([ArtistRecord(id: id("ar", 1), name: "山田花子"),
                                                     ArtistRecord(id: id("ar", 4), name: "Lumen", sortName: "Lumen Orchestra Collective")])
        let albums = try await store.writer.upsert([AlbumRecord(id: id("al", 1), title: "東京夜行", artistName: "山田花子", artistIDs: [id("ar", 1)])])
        let tracks = try await store.writer.upsert([TrackRecord(id: id("tr", 1), title: "さくらの うみ", artistName: "ホシゾラ", albumID: id("al", 4),
                                                                albumTitle: "Umibe Sessions", trackNumber: 1, albumArtist: "Marlow Quince")])
        let playlists = try await store.writer.upsert([PlaylistRecord(id: id("pl", 1), name: "ゆうやけ")])
        let changedRows: [Int] = [artists, albums, tracks, playlists]
        #expect(changedRows == [0, 0, 0, 0])
        let after = try state()
        #expect(after == before, "no index entry rewritten, no name change counted")
        // The probe sees a real change.
        try await store.writer.upsert([ArtistRecord(id: id("ar", 1), name: "あおい")])
        let changed = try state()
        #expect(changed[0] != before[0] && changed[4] != before[4])
    }

    /// A later source of names (aliases) stores rows in `search_alias`; the next write of the
    /// item adds them to its other names, with no schema change or index rebuild.
    @Test func namesFromAnotherSourceJoinTheOtherNames() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        try SQLiteConnection(url: directory.location.databaseURL(for: scope)).run(
            "INSERT INTO search_alias(item_id, source, name) VALUES(?, 'test', 'Hanako Y.'), (?, 'test', 'ミドリ')",
            [.text(id("ar", 1)), .text(id("ar", 1))])
        let changed = try await store.writer.upsert([ArtistRecord(id: id("ar", 1), name: "山田花子")])
        #expect(changed == 1, "the other names changed")
        let hanakoY = try await store.reader.search("hanako y")
        #expect(hanakoY.artists.map(\.id) == [id("ar", 1)])
        let midori = try await store.reader.search("midori")
        #expect(midori.artists.map(\.id) == [id("ar", 1)], "an alias gets a reading too")
        let unchanged = try await store.writer.upsert([ArtistRecord(id: id("ar", 1), name: "山田花子")])
        #expect(unchanged == 0, "unchanged now")
    }

    // MARK: - Migration

    /// A database as Phase 29–36 left it: schema v7 with names in two scripts, a song the
    /// server removed that the user kept (`removed_at`), and a watermark.
    private func makeVersion7(_ directory: borrowing TemporaryDirectory, extraSQL: String? = nil) throws -> URL {
        try directory.location.prepare(for: scope)
        let url = directory.location.databaseURL(for: scope)
        do {
            let v7 = try SQLiteConnection(url: url)
            for migration in LibrarySchema.migrations where migration.version <= 7 {
                try v7.execute(migration.sql)
            }
            try v7.setUserVersion(7)
            try v7.run("INSERT INTO artist(id, name, sort_name) VALUES(?, '山田花子', '山田花子'), (?, 'Marlow Quince', 'marlow quince')",
                       [.text(id("ar", 1)), .text(id("ar", 2))])
            try v7.run("INSERT INTO artist(id, name, sort_name) VALUES(?, 'Lumen', 'Lumen Orchestra Collective')", [.text(id("ar", 3))])
            try v7.run("INSERT INTO album(id, title, sort_name, artist_name, artist_ids, genre_ids) VALUES(?, '東京夜行', '東京夜行', '山田花子', '', '')",
                       [.text(id("al", 1))])
            try v7.run("""
                INSERT INTO track(id, title, sort_name, artist_name, album_id, album_title, album_artist)
                VALUES(?, 'さくらの うみ', 'さくらの うみ', 'ホシゾラ', ?, '東京夜行', '山田花子'),
                      (?, 'Harbor Lights', 'harbor lights', 'Marlow Quince', NULL, NULL, NULL)
                """, [.text(id("tr", 1)), .text(id("al", 1)), .text(id("tr", 2))])
            try v7.run("INSERT INTO playlist(id, name, sort_name) VALUES(?, 'ゆうやけ', 'ゆうやけ')", [.text(id("pl", 1))])
            try v7.run("INSERT INTO track(id, title, sort_name, artist_name, removed_at) VALUES(?, 'ゆうひ', 'ゆうひ', 'Marlow Quince', 500)",
                       [.text(id("tr", 3))])
            try v7.run("INSERT INTO meta(key, value) VALUES('watermark', '1000'), ('lastSync', '1000')")
            if let extraSQL { try v7.execute(extraSQL) }
        }
        return url
    }

    @Test func aVersion7DatabaseGetsOtherNamesWithoutASync() async throws {
        let directory = try TemporaryDirectory()
        let url = try makeVersion7(directory)
        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try SQLiteConnection(url: url).userVersion == 8)
        #expect(LibrarySchema.migrations.map(\.version) == [1, 2, 3, 4, 5, 6, 7, 8], "append-only")
        let state = try await store.writer.syncState()
        #expect(state.watermark == Date(timeIntervalSince1970: 1000), "no sync is forced")
        let filled = try SQLiteConnection(url: url).query("SELECT id, other_names FROM artist ORDER BY id") { ($0.text(0), $0.optionalText(1)) }
        #expect(filled.map(\.1) == ["yamadahanako yamada hanako", nil, "orchestra collective"], "Latin rows get nothing")

        let yamada = try await store.reader.search("yamada")
        #expect(yamada.artists.map(\.id) == [id("ar", 1)])
        let tokyo = try await store.reader.search("tokyo")
        #expect(tokyo.albums.map(\.id) == [id("al", 1)])
        let sakuraHoshizora = try await store.reader.search("sakura hoshizora")
        #expect(sakuraHoshizora.songs.map(\.id) == [id("tr", 1)])
        let yuuyake = try await store.reader.search("yuuyake")
        #expect(yuuyake.playlists.map(\.id) == [id("pl", 1)])
        let collective = try await store.reader.search("collective")
        #expect(collective.artists.map(\.id) == [id("ar", 3)])
        // What was found before is found as before.
        let marlow = try await store.reader.search("marlow")
        #expect(marlow.artists.map(\.id) == [id("ar", 2)])
        let harbor = try await store.reader.search("harbor")
        #expect(harbor.songs.map(\.id) == [id("tr", 2)])
        let yamadaHanakoWritten = try await store.reader.search("山田花子")
        #expect(yamadaHanakoWritten.artists.map(\.id) == [id("ar", 1)])
        let tokyoYakouWritten = try await store.reader.search("東京夜行")
        #expect(tokyoYakouWritten.songs.map(\.id) == [id("tr", 1)])
        // The rebuilt indexes follow later writes.
        try await store.writer.upsert([ArtistRecord(id: id("ar", 2), name: "あおい")])
        let aoi = try await store.reader.search("aoi")
        #expect(aoi.artists.map(\.id) == [id("ar", 2)])
        let marlowAfterRename = try await store.reader.search("marlow")
        #expect(marlowAfterRename.artists.isEmpty)
    }

    /// The fill reads the tables page by page (`LibrarySchema.fillPageSize` rows): rows on
    /// every page get their other names.
    @Test func theFillReachesRowsPastTheFirstPages() async throws {
        let directory = try TemporaryDirectory()
        let count = 2 * LibrarySchema.fillPageSize + 100
        _ = try makeVersion7(directory, extraSQL: """
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < \(count))
            INSERT INTO artist(id, name, sort_name) SELECT printf('ff%030d', i), 'Filler ' || i, 'Filler ' || i FROM n;
            INSERT INTO artist(id, name, sort_name) VALUES('\(id("ar", 9))', 'ほしぞら', 'ほしぞら');
            """)
        let store = try LibraryStore.open(scope, in: directory.location)
        let hoshizora = try await store.reader.search("hoshizora")
        #expect(hoshizora.artists.map(\.id) == [id("ar", 9)])
        let yamada = try await store.reader.search("yamada")
        #expect(yamada.artists.map(\.id) == [id("ar", 1)])
    }

    @Test func aKeptSongTheServerRemovedGetsOtherNamesAndStaysHidden() async throws {
        let directory = try TemporaryDirectory()
        let url = try makeVersion7(directory)
        let store = try LibraryStore.open(scope, in: directory.location)
        let row = try SQLiteConnection(url: url).query("SELECT other_names, removed_at FROM track WHERE id = ?", [.text(id("tr", 3))]) {
            ($0.optionalText(0), $0.optionalDouble(1))
        }.first
        #expect(row?.0 == "yuuhi yuhi", "filled like every row, so it is found again once the server lists it")
        #expect(row?.1 == 500, "still marked removed")
        let yuuhi = try await store.reader.search("yuuhi")
        #expect(yuuhi.songs.isEmpty, "hidden from search, as before")
    }

    /// The migration runs in one transaction: when it fails part-way (here v8's new table
    /// exists already), the database stays a usable v7 and the error propagates.
    @Test func aMigrationThatFailsPartWayLeavesAUsableVersion7() throws {
        let directory = try TemporaryDirectory()
        let url = try makeVersion7(directory, extraSQL: "CREATE TABLE search_alias(item_id TEXT)")
        #expect(throws: (any Error).self) { try LibraryStore.open(scope, in: directory.location) }
        let connection = try SQLiteConnection(url: url)
        #expect(try connection.userVersion == 7)
        let columns = try connection.query("SELECT name FROM pragma_table_info('artist')") { $0.text(0) }
        #expect(!columns.contains("other_names"))
        let triggers = try connection.query("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'artist_%' ORDER BY name") { $0.text(0) }
        #expect(triggers == ["artist_ad", "artist_ai", "artist_au"])
        let search = "SELECT a.id FROM artist_fts JOIN artist a ON a.rowid = artist_fts.rowid WHERE artist_fts MATCH ?"
        #expect(try connection.query(search, [.text("marlow*")]) { $0.text(0) } == [id("ar", 2)])
        try connection.run("INSERT INTO artist(id, name, sort_name) VALUES(?, 'Velvet Hours', 'velvet hours')", [.text(id("ar", 4))])
        #expect(try connection.query(search, [.text("velvet*")]) { $0.text(0) } == [id("ar", 4)], "the old triggers still index")
    }

    @Test func aMigratedDatabaseHasTheSchemaOfANewOneAndSoundIndexes() throws {
        let directory = try TemporaryDirectory()
        let url = try makeVersion7(directory)
        _ = try LibraryStore.open(scope, in: directory.location)
        let fresh = LibraryScope(serverID: scope.serverID, userID: FakeLibraryServer.hex("us", 2))
        _ = try LibraryStore.open(fresh, in: directory.location)
        func schema(_ url: URL) throws -> [String] {
            try SQLiteConnection(url: url).query("""
                SELECT type, name, tbl_name, sql FROM sqlite_master
                WHERE type IN ('table', 'index', 'trigger') AND name NOT LIKE 'sqlite_%' ORDER BY type, name
                """) { row in
                let sql = (row.optionalText(3) ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                return [row.text(0), row.text(1), row.text(2), sql].joined(separator: " | ")
            }
        }
        let migrated = try schema(url)
        let new = try schema(directory.location.databaseURL(for: fresh))
        #expect(migrated == new)
        #expect(migrated.contains { $0.hasPrefix("table | search_alias") })
        // External-content indexes: rank 1 also compares each index with its table.
        let connection = try SQLiteConnection(url: url)
        for table in ["artist", "album", "track", "playlist"] {
            try connection.run("INSERT INTO \(table)_fts(\(table)_fts, rank) VALUES('integrity-check', 1)")
        }
    }

    @Test func aVersion8DatabaseIsOpenedAgainUntouched() async throws {
        let directory = try TemporaryDirectory()
        let url = directory.location.databaseURL(for: scope)
        do {
            let store = try await library(directory)
            try await store.writer.setSyncState(LibrarySyncState(watermark: Date(timeIntervalSince1970: 1000)))
        }
        // A marker no reading makes: it stays only if nothing is filled or rebuilt again.
        try SQLiteConnection(url: url).run("UPDATE artist SET other_names = 'markerword' WHERE id = ?", [.text(id("ar", 5))])
        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try SQLiteConnection(url: url).userVersion == 8)
        let markerword = try await store.reader.search("markerword")
        #expect(markerword.artists.map(\.id) == [id("ar", 5)])
        let yamada = try await store.reader.search("yamada")
        #expect(yamada.artists.map(\.id) == [id("ar", 1)])
        let state = try await store.writer.syncState()
        #expect(state.watermark == Date(timeIntervalSince1970: 1000))
    }
}
