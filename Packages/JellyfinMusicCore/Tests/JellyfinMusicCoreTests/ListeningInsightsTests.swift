import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Listening insights and Smart Playlists")
struct ListeningInsightsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
    static func song(_ n: Int) -> String { FakeLibraryServer.hex("tr", n) }
    static func album(_ n: Int) -> String { FakeLibraryServer.hex("al", n) }
    static func artist(_ n: Int) -> String { FakeLibraryServer.hex("ar", n) }

    func listens(_ song: Int, _ days: [Double]) -> [ListenEvent] {
        days.map { ListenEvent(trackID: Self.song(song), kind: .meaningful, date: ago($0)) }
    }

    func skips(_ song: Int, _ days: [Double]) -> [ListenEvent] {
        days.map { ListenEvent(trackID: Self.song(song), kind: .skip, date: ago($0)) }
    }

    /// Events in time order, as the store returns them.
    func history(_ parts: [ListenEvent]...) -> [ListenEvent] {
        parts.flatMap { $0 }.sorted { $0.date < $1.date }
    }

    func list(_ kind: SmartPlaylistKind, _ events: [ListenEvent], favorites: [String: Date] = [:]) -> [String] {
        ListeningInsights.smartPlaylist(kind, events: events, favorites: favorites, now: now)
    }

    @Test func recentlyPlayedIsByLastListenAndIgnoresSkips() {
        let events = history(listens(1, [10, 1]), listens(2, [5]), skips(3, [0.1]))
        #expect(list(.recentlyPlayed, events) == [1, 2].map(Self.song))
    }

    @Test func mostPlayedNeedsTwoListensAndCountsAllHistory() {
        let events = history(listens(1, [300, 200, 100]), listens(2, [1, 2]), listens(3, [1]), skips(2, [1, 1, 1]))
        #expect(list(.mostPlayed, events) == [1, 2].map(Self.song))
    }

    @Test func onRepeatIsRecentRepetitionNotAllTimeCountsAndSkipsHurt() {
        let events = history(
            listens(1, [1, 2, 3]),              // three this week
            listens(2, [20, 21, 22, 23, 24]),   // many, but weeks ago
            listens(3, [1, 1.5, 2, 10, 12]),    // more, and recent
            listens(4, [1, 2, 3]), skips(4, [1, 1, 1])  // skipped as often as heard
        )
        #expect(list(.onRepeat, events) == [3, 1].map(Self.song))
    }

    @Test func forgottenFavoritesAreLovedSongsNotHeardLately() {
        let favorites = [Self.song(5): ago(100), Self.song(6): ago(2), Self.song(7): ago(60)]
        let events = history(
            listens(1, [200, 150, 120]),    // often, long ago
            listens(2, [200, 150, 120, 1]), // often, and again lately
            listens(3, [200, 150]),         // not often enough
            listens(5, [90]),               // favorite, heard long ago
            listens(7, [3])                 // favorite, heard lately
        )
        // Song 6 has been a favorite for only 2 days and was never heard here: not forgotten yet.
        #expect(list(.forgottenFavorites, events, favorites: favorites) == [1, 5].map(Self.song))
    }

    @Test func favoritesAreNewestFirst() {
        let favorites = [Self.song(1): ago(10), Self.song(2): ago(1), Self.song(3): ago(5)]
        #expect(list(.favorites, [], favorites: favorites) == [2, 3, 1].map(Self.song))
    }

    @Test func listsAreEmptyWithoutHistoryAndDeterministic() {
        for kind in SmartPlaylistKind.allCases {
            #expect(list(kind, []).isEmpty)
        }
        let events = history(listens(1, [1, 2]), listens(2, [1, 2]), listens(3, [1, 2]))
        #expect(list(.mostPlayed, events) == list(.mostPlayed, events.reversed().sorted { $0.date < $1.date }))
    }

    // MARK: - Home shelves

    var facts: [String: SongFacts] {
        Dictionary(uniqueKeysWithValues: (1...9).map { n in
            (Self.song(n), SongFacts(trackID: Self.song(n), albumID: Self.album((n + 1) / 2), artistID: Self.artist(n <= 4 ? 1 : 2)))
        })
    }

    @Test func heavyRotationNeedsSeveralRecentListensOfAnAlbum() {
        let events = history(
            listens(1, [1, 2]), listens(2, [3]),          // album 1: 3 listens this month
            listens(3, [1]), listens(4, [1]),             // album 2: only 2
            listens(5, [40, 41, 42, 43]),                 // album 3: last month
            listens(7, [1, 1, 1, 1, 1])                   // album 4: 5 listens
        )
        #expect(ListeningInsights.heavyRotation(events: events, songs: facts, now: now) == [4, 1].map(Self.album))
    }

    @Test func recommendationsAreUnplayedAlbumsOfFavoriteArtistsThenGenres() {
        let albums = [
            AlbumFacts(albumID: Self.album(1), artistID: Self.artist(1), genreIDs: ["rock"], dateAdded: ago(100)),
            AlbumFacts(albumID: Self.album(2), artistID: Self.artist(1), genreIDs: ["rock"], dateAdded: ago(10)),
            AlbumFacts(albumID: Self.album(20), artistID: Self.artist(1), genreIDs: [], dateAdded: ago(50)),
            AlbumFacts(albumID: Self.album(30), artistID: Self.artist(3), genreIDs: ["rock"], dateAdded: ago(5)),
            AlbumFacts(albumID: Self.album(40), artistID: Self.artist(4), genreIDs: ["jazz"], dateAdded: ago(5)),
        ]
        // Artist 1's album 1 was heard this week.
        let events = history(listens(1, [1, 2, 3]))
        let recommended = ListeningInsights.recommendedAlbums(events: events, songs: facts, albums: albums, now: now)
        #expect(recommended == [2, 20, 30].map(Self.album))
        #expect(ListeningInsights.recommendedAlbums(events: [], songs: facts, albums: albums, now: now).isEmpty)
    }

    // MARK: - Recommended for You as songs

    /// An album's songs "a<n>-1" … "a<n>-count".
    func songs(_ albums: [Int: Int]) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: albums.map { album, count in ("al\(album)", (1...count).map { "al\(album)-s\($0)" }) })
    }

    func recommendedSongs(_ albums: [Int], _ songs: [String: [String]], lately: Set<String> = [], day: Int = 100, tiles: Int = 20) -> [String] {
        var rules = ListeningInsights.Rules()
        rules.shelfLimit = tiles
        return ListeningInsights.recommendedSongs(albums: albums.map { "al\($0)" }, songs: songs, playedLately: lately, day: day, rules: rules)
    }

    @Test func recommendedSongsGoRoundTheAlbumsOneSongEachPerRound() {
        let all = songs([1: 5, 2: 5, 3: 5, 4: 5, 5: 5, 6: 5])
        let shelf = recommendedSongs([1, 2, 3, 4, 5, 6], all, tiles: 12)
        #expect(shelf.count == 12)
        // The first round has one song of each album in the albums' order, and so has the second.
        let albumsOfShelf = shelf.map { String($0.split(separator: "-")[0]) }
        #expect(Array(albumsOfShelf.prefix(6)) == (1...6).map { "al\($0)" })
        #expect(Array(albumsOfShelf.dropFirst(6)) == (1...6).map { "al\($0)" })
        // Each album gives 2 of 12 tiles.
        let perAlbum = Dictionary(grouping: albumsOfShelf, by: { $0 }).mapValues(\.count)
        #expect(perAlbum == Dictionary(uniqueKeysWithValues: (1...6).map { ("al\($0)", 2) }))
    }

    @Test func recommendedSongsMoreAlbumsThanTilesTakeTheFirstAlbums() {
        let all = songs(Dictionary(uniqueKeysWithValues: (1...10).map { ($0, 3) }))
        let shelf = recommendedSongs(Array(1...10), all, tiles: 4)
        #expect(shelf.map { String($0.split(separator: "-")[0]) } == (1...4).map { "al\($0)" })
    }

    @Test func aShortAlbumDropsOutAndItsShareGoesToTheOthers() {
        let all = songs([1: 1, 2: 4])
        let shelf = recommendedSongs([1, 2], all, tiles: 20)
        #expect(shelf.count == 5)
        #expect(shelf.first == "al1-s1")
        #expect(shelf[1].hasPrefix("al2-"))
        #expect(Set(shelf) == Set(all.values.joined()))
    }

    @Test func recommendedSongsWithFewerSongsThanTilesAreAllOfThem() {
        let all = songs([1: 2, 2: 3])
        let shelf = recommendedSongs([1, 2], all, tiles: 20)
        #expect(Set(shelf) == Set(all.values.joined()))
        #expect(shelf.count == 5)
    }

    @Test func recommendedSongsNeedAnAlbumWithSongs() {
        #expect(recommendedSongs([], songs([1: 3])).isEmpty)
        #expect(recommendedSongs([1, 2], [:]).isEmpty)
        // An album the library has no songs of (all removed) is skipped; the others fill in.
        #expect(recommendedSongs([1, 2], songs([2: 2])).count == 2)
        // An album named twice counts once.
        #expect(recommendedSongs([1, 1], songs([1: 3])).count == 3)
    }

    @Test func theDaySeedIsStableWithinADayAndVariesAcrossDays() {
        let all = songs([1: 8, 2: 8, 3: 8])
        let today = recommendedSongs([1, 2, 3], all, day: 20_500, tiles: 6)
        #expect(today == recommendedSongs([1, 2, 3], all, day: 20_500, tiles: 6))
        // Over a fortnight the shelf is not always the same.
        let fortnight = Set((0..<14).map { recommendedSongs([1, 2, 3], all, day: 20_500 + $0, tiles: 6) })
        #expect(fortnight.count > 1)
        // The order of the other albums' songs doesn't depend on the input order.
        let reversed = all.mapValues { Array($0.reversed()) }
        #expect(recommendedSongs([1, 2, 3], reversed, day: 20_500, tiles: 6) == today)
    }

    @Test func aSongPlayedLatelyIsPassedOverWhileTheAlbumHasOthers() {
        let all = songs([1: 3, 2: 1])
        let day = 20_500
        let plain = recommendedSongs([1], all, day: day, tiles: 20)
        let first = plain[0]
        let shelf = recommendedSongs([1], all, lately: [first], day: day, tiles: 20)
        #expect(shelf.last == first)
        #expect(shelf.first != first)
        #expect(Set(shelf) == Set(plain))
        // Every song of an album played lately: still offered, in the album's order.
        let allLately = recommendedSongs([2], all, lately: ["al2-s1"], day: day)
        #expect(allLately == ["al2-s1"])
        // With only one tile the other song of the album is the one shown.
        #expect(recommendedSongs([1], all, lately: [first], day: day, tiles: 1) != [first])
    }

    @Test func songsPlayedLatelyAreThoseOfTheLastMonthIgnoringSkips() {
        let events = history(listens(1, [40]), listens(2, [5]), skips(3, [1]))
        #expect(ListeningInsights.songsPlayedLately(events: events, now: now) == [Self.song(2)])
    }

    @Test func theDayNumberChangesAtMidnightOfTheCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let noon = Date(timeIntervalSince1970: Double(1_800_000_000 - 1_800_000_000 % 86_400 + 43_200))
        let sameDay = ListeningInsights.dayNumber(of: noon.addingTimeInterval(3 * 3_600), calendar: calendar)
        #expect(sameDay == ListeningInsights.dayNumber(of: noon, calendar: calendar))
        #expect(ListeningInsights.dayNumber(of: noon.addingTimeInterval(86_400), calendar: calendar)
            == ListeningInsights.dayNumber(of: noon, calendar: calendar) + 1)
    }
}
