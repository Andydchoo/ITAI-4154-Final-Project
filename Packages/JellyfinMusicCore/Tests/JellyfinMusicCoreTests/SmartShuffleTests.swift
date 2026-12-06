import Foundation
import Testing
@testable import JellyfinMusicCore

enum ShuffleFixtures {
    /// A song by `artist` on `album` (both by number).
    static func song(_ n: Int, artist: Int, album: Int? = nil) -> Track {
        Track(
            id: FakeLibraryServer.hex("tr", n), title: "Song \(n)", artistName: "Artist \(artist)",
            albumID: FakeLibraryServer.hex("al", album ?? artist), albumTitle: "Album \(album ?? artist)",
            trackNumber: n, discNumber: 1, duration: .seconds(200)
        )
    }

    /// `counts[i]` songs by artist i, numbered from 1.
    static func library(_ counts: [Int], albumsPerArtist: Int = 1) -> [Track] {
        var tracks: [Track] = []
        for (artist, count) in counts.enumerated() {
            for i in 0..<count {
                tracks.append(song(tracks.count + 1, artist: artist, album: artist * 100 + i % albumsPerArtist))
            }
        }
        return tracks
    }

    static func adjacentSameArtist(_ tracks: [Track]) -> Int {
        zip(tracks, tracks.dropFirst()).count { $0.artistName == $1.artistName }
    }

    static func order(_ tracks: [Track], seed: UInt64, recent: [String] = []) -> [Track] {
        SmartShuffle.order(tracks, seed: seed, recent: recent) { ($0.id, $0.artistName, $0.albumID) }
    }

    /// The fewest same-artist neighbors any order can have.
    static func unavoidable(_ tracks: [Track]) -> Int {
        let counts = Dictionary(grouping: tracks, by: \.artistName).values.map(\.count)
        let largest = counts.max() ?? 0
        return max(0, 2 * largest - tracks.count - 1)
    }
}

@Suite("Smart Shuffle")
struct SmartShuffleTests {
    typealias F = ShuffleFixtures

    @Test func everySongOnceAndTheSameSeedGivesTheSameOrder() {
        let tracks = F.library([4, 3, 3, 2])
        let a = F.order(tracks, seed: 42)
        #expect(Set(a.map(\.id)) == Set(tracks.map(\.id)))
        #expect(a.count == tracks.count)
        #expect(F.order(tracks, seed: 42) == a)
        // The input order doesn't matter, only the songs and the seed.
        #expect(F.order(tracks.reversed(), seed: 42) == a)
        let others = (0..<20).map { F.order(tracks, seed: UInt64($0)) }
        #expect(Set(others.map { $0.map(\.id) }).count > 15)
    }

    @Test func duplicatesArePlayedOnlyOnce() {
        let tracks = F.library([3, 2])
        let ordered = F.order(tracks + [tracks[0], tracks[3]], seed: 7)
        #expect(ordered.count == 5)
        #expect(Set(ordered.map(\.id)).count == 5)
    }

    @Test func degenerateLibraries() {
        #expect(F.order([], seed: 1).isEmpty)
        let one = [F.song(1, artist: 0)]
        #expect(F.order(one, seed: 1) == one)
        let two = F.library([1, 1])
        #expect(Set(F.order(two, seed: 1).map(\.id)) == Set(two.map(\.id)))

        // One artist only: its albums alternate.
        let single = F.library([6], albumsPerArtist: 2)
        for seed in 0..<50 {
            let ordered = F.order(single, seed: UInt64(seed))
            #expect(ordered.count == 6)
            #expect(zip(ordered, ordered.dropFirst()).allSatisfy { $0.albumID != $1.albumID })
        }
    }

    @Test func aSmallLibraryNeverPutsAnArtistTwiceInARowWhenItCanBeAvoided() {
        let tracks = F.library([3, 2])
        for seed in 0..<200 {
            let ordered = F.order(tracks, seed: UInt64(seed))
            #expect(F.adjacentSameArtist(ordered) == 0, "seed \(seed): \(ordered.map(\.artistName))")
        }
    }

    @Test func aDominantArtistIsSeparatedAsMuchAsPossible() {
        // 7 of 10 songs by one artist: at least 3 neighbors are unavoidable.
        let tracks = F.library([7, 2, 1])
        #expect(F.unavoidable(tracks) == 3)
        for seed in 0..<100 {
            #expect(F.adjacentSameArtist(F.order(tracks, seed: UInt64(seed))) == 3)
        }
    }

    @Test func smallMixesReachTheMinimumForEverySeed() {
        var rng = SeededGenerator(seed: 2026)
        for _ in 0..<300 {
            let artists = 1 + rng.index(below: 4)
            let counts = (0..<artists).map { _ in 1 + rng.index(below: 5) }
            let tracks = F.library(counts, albumsPerArtist: 2)
            let ordered = F.order(tracks, seed: rng.next())
            #expect(F.adjacentSameArtist(ordered) == F.unavoidable(tracks), "counts \(counts)")
        }
    }

    @Test func aLargeLibrarySpreadsEachArtistOverTheWholeOrder() {
        // About 600 songs by 70 artists, a few with many songs (the largest has 120).
        let counts = (0..<60).map { max(2, 120 / ($0 + 1)) } + Array(repeating: 1, count: 10)
        let tracks = F.library(counts, albumsPerArtist: 3)
        let ordered = F.order(tracks, seed: 99)
        #expect(ordered.count == tracks.count)
        #expect(F.adjacentSameArtist(ordered) == 0)
        // Each artist with several songs is spread out: on average close to evenly spaced,
        // and never closer than 40 % of the even spacing (or 2 songs).
        let positions = Dictionary(grouping: ordered.indices, by: { ordered[$0].artistName })
        for (artist, places) in positions where places.count >= 4 {
            let gaps = zip(places, places.dropFirst()).map { $1 - $0 }
            let even = Double(ordered.count) / Double(places.count)
            #expect(Double(gaps.reduce(0, +)) / Double(gaps.count) >= 0.6 * even, "\(artist)")
            #expect(gaps.min()! >= max(2, Int(0.4 * even)), "\(artist): \(places.count) songs, gaps \(gaps)")
        }
        // A uniform shuffle of the same songs puts dozens of same-artist pairs together.
        var rng = SeededGenerator(seed: 99)
        var uniform = tracks
        rng.shuffle(&uniform)
        #expect(F.adjacentSameArtist(uniform) > 20)
    }

    @Test func recentlyHeardSongsComeLast() {
        let tracks = F.library([4, 4, 4])
        let recent = [tracks[0].id, tracks[5].id, tracks[9].id]
        let ordered = F.order(tracks, seed: 3, recent: recent)
        #expect(Set(ordered.suffix(3).map(\.id)) == Set(recent))
        #expect(F.adjacentSameArtist(ordered) == 0)
    }

    @Test func aWholeLargeLibraryIsShuffledQuickly() {
        let tracks = F.library((0..<2_000).map { 5 + $0 % 40 }, albumsPerArtist: 3)
        #expect(tracks.count > 40_000)
        let start = ContinuousClock.now
        let ordered = F.order(tracks, seed: 5)
        let elapsed = ContinuousClock.now - start
        #expect(ordered.count == tracks.count)
        #expect(F.adjacentSameArtist(ordered) == 0)
        // Generous bound (debug build); a quadratic pass would take minutes here.
        #expect(elapsed < .seconds(10), "\(elapsed)")
    }
}

@Suite("Playback queue shuffle")
struct PlaybackQueueShuffleTests {
    typealias F = ShuffleFixtures

    @Test func playingShuffledStartsAtTheFirstShuffledSong() {
        let tracks = F.library([3, 3, 2])
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: tracks, seed: 11, source: .songs)
        #expect(queue.items.map(\.track) == F.order(tracks, seed: 11))
        #expect(queue.currentIndex == 0)
        #expect(queue.shuffle?.originalOrder == tracks.map(\.id))
        #expect(queue.source == .songs)
        // Replacing the queue turns shuffle off.
        queue.replace(with: tracks)
        #expect(queue.shuffle == nil)
    }

    @Test func turningShuffleOnKeepsTheCurrentSongAndHandQueuedSongsNext() {
        let tracks = F.library([4, 4])
        var queue = PlaybackQueue(tracks: tracks, startAt: 2)
        let current = queue.current!
        queue.playNext([F.song(50, artist: 9)])
        queue.setShuffle(true, seed: 5)
        #expect(queue.current == current)
        #expect(queue.currentIndex == 0)
        #expect(queue.upNext.first?.track.id == F.song(50, artist: 9).id)
        let rest = queue.upNext.dropFirst().map(\.track)
        #expect(Set(rest.map(\.id)) == Set(tracks.map(\.id)).subtracting([current.track.id]))
        #expect(F.adjacentSameArtist([current.track] + rest) <= F.unavoidable([current.track] + rest))

        // Play Next while shuffled: right after the current song, before the shuffled songs.
        queue.playNext([F.song(51, artist: 9)])
        #expect(queue.upNext.first?.track.id == F.song(51, artist: 9).id)
        // Off: hand-queued songs still next, then the original order after the current song.
        queue.setShuffle(false, seed: 0)
        #expect(queue.current == current)
        #expect(queue.upNext.prefix(2).map(\.track.id) == [F.song(51, artist: 9).id, F.song(50, artist: 9).id])
        #expect(queue.upNext.dropFirst(2).map(\.track.id) == tracks[3...].map(\.id))
        #expect(queue.history.map(\.track.id) == tracks[..<2].map(\.id))
    }

    @Test func withRepeatOffEverySongPlaysOnceThenTheQueueEnds() {
        let tracks = F.library([5, 3, 2])
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: tracks, seed: 1)
        var played = [queue.current!.track.id]
        while queue.advance(manual: false) { played.append(queue.current!.track.id) }
        #expect(played.count == tracks.count)
        #expect(Set(played) == Set(tracks.map(\.id)))
    }

    @Test func repeatAllStartsANewShuffledCycleWithoutRepeatsInsideACycle() {
        let tracks = F.library([4, 4, 3, 1])
        var queue = PlaybackQueue()
        queue.repeatMode = .all
        queue.replaceShuffled(with: tracks, seed: 21)
        var played: [String] = [queue.current!.track.id]
        for _ in 0..<(tracks.count * 4 - 1) {
            let advanced = queue.advance(manual: false)
            #expect(advanced)
            played.append(queue.current!.track.id)
            // At most the current cycle and the next one are kept.
            #expect(queue.items.count <= tracks.count * 2)
        }
        let cycles = stride(from: 0, to: played.count, by: tracks.count).map { Array(played[$0..<($0 + tracks.count)]) }
        #expect(cycles.count == 4)
        for cycle in cycles {
            #expect(Set(cycle) == Set(tracks.map(\.id)))
        }
        // A new cycle doesn't begin with the songs that ended the previous one, and differs from it.
        for (previous, next) in zip(cycles, cycles.dropFirst()) {
            #expect(Set(next.prefix(3)).isDisjoint(with: previous.suffix(3)))
            #expect(previous != next)
        }
    }

    @Test func aShuffledQueueSurvivesSavingAndLoading() throws {
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: F.library([3, 3]), seed: 8, source: .songs)
        queue.append([F.song(70, artist: 7)])
        _ = queue.advance(manual: true)
        let data = try JSONEncoder().encode(queue)
        let loaded = try JSONDecoder().decode(PlaybackQueue.self, from: data)
        #expect(loaded == queue)
        #expect(loaded.shuffle?.seed == 8)
        #expect(loaded.manualEntryIDs.count == 1)

        // A queue saved before Phase 06 (no shuffle, no hand-queued entries) still loads.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["shuffle"] = nil
        object["manualEntryIDs"] = nil
        let old = try JSONDecoder().decode(PlaybackQueue.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.shuffle == nil && old.manualEntryIDs.isEmpty && old.items == queue.items)
    }
}
