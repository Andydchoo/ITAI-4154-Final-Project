import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Playback queue autoplay")
struct PlaybackQueueAutoplayTests {
    typealias F = PlaybackFixtures
    typealias S = ShuffleFixtures

    /// The queue's rule for autoplayed entries: the upcoming ones are one block at the very
    /// end, every mark belongs to a queued entry, and no entry is both hand-queued and autoplayed.
    static func invariantHolds(_ queue: PlaybackQueue) -> Bool {
        let ids = Set(queue.items.map(\.id))
        guard queue.autoplayEntryIDs.isSubset(of: ids), queue.autoplayEntryIDs.isDisjoint(with: queue.manualEntryIDs)
        else { return false }
        let marks = queue.upNext.map { queue.autoplayEntryIDs.contains($0.id) }
        guard let first = marks.firstIndex(of: true) else { return true }
        return marks[first...].allSatisfy { $0 }
    }

    /// Songs 1…`own` from `startAt`, then `autoplay` autoplayed songs numbered from 101.
    static func queue(own: Int, startAt: Int = 0, autoplay: Int) -> PlaybackQueue {
        var queue = PlaybackQueue(tracks: F.tracks(own), startAt: startAt, source: .songs)
        queue.appendAutoplay(autoplayTracks(autoplay))
        return queue
    }

    static func autoplayTracks(_ count: Int) -> [Track] {
        (0..<count).map { F.track(101 + $0) }
    }

    static func isAutoplayed(_ queue: PlaybackQueue, _ index: Int) -> Bool {
        queue.autoplayEntryIDs.contains(queue.items[index].id)
    }

    static func songs(_ items: some Sequence<QueueItem>) -> [Track] { items.map { $0.track } }

    static func ids(_ tracks: [Track]) -> [String] { tracks.map { $0.id } }

    static func entryIDs(_ items: some Sequence<QueueItem>) -> [UUID] { items.map { $0.id } }

    // MARK: - Appending and Add to Queue

    @Test func appendAutoplayMarksTheEntriesAndPutsThemLast() {
        let queue = Self.queue(own: 3, autoplay: 2)
        #expect(F.titles(queue.items) == ["Song 1", "Song 2", "Song 3", "Song 101", "Song 102"])
        let marked = Set(queue.items[3...].map(\.id))
        #expect(queue.autoplayEntryIDs == marked)
        #expect(queue.manualEntryIDs.isEmpty)
        #expect(queue.source == .songs)
        #expect(queue.shuffle == nil)
        #expect(queue.currentIndex == 0)
        #expect(Self.invariantHolds(queue))

        // Autoplay never starts a queue.
        var empty = PlaybackQueue()
        empty.appendAutoplay(Self.autoplayTracks(2))
        #expect(empty.isEmpty)
        #expect(empty.currentIndex == nil)
        #expect(empty.autoplayEntryIDs.isEmpty)
    }

    @Test func addToQueueLandsBeforeTheAutoplaySongsAndPlayNextRightAfterTheCurrentSong() {
        var queue = Self.queue(own: 3, startAt: 1, autoplay: 2)
        queue.append([F.track(4)])
        #expect(F.titles(queue.items) == ["Song 1", "Song 2", "Song 3", "Song 4", "Song 101", "Song 102"])
        let added = queue.items[3].id
        #expect(queue.manualEntryIDs == [added])
        #expect(!queue.autoplayEntryIDs.contains(added))

        queue.playNext([F.track(5)])
        #expect(F.titles(queue.items) == ["Song 1", "Song 2", "Song 5", "Song 3", "Song 4", "Song 101", "Song 102"])
        #expect(Self.invariantHolds(queue))

        // While an autoplayed song plays, Add to Queue goes right after it, before the next autoplayed one.
        _ = queue.jump(to: queue.items[5].id)
        queue.append([F.track(6)])
        #expect(F.titles(queue.items.suffix(3)) == ["Song 101", "Song 6", "Song 102"])
        #expect(F.titles(queue.upcomingAutoplay) == ["Song 102"])
        #expect(queue.lastOwnTrack?.title == "Song 6")
        #expect(Self.invariantHolds(queue))
    }

    // MARK: - Removing

    @Test func removeUpcomingAutoplayRemovesOnlyUpcomingAutoplayedSongs() {
        var queue = Self.queue(own: 2, startAt: 1, autoplay: 3)
        _ = queue.advance(manual: false)
        let current = queue.current
        #expect(current?.track.title == "Song 101")
        let removed = queue.removeUpcomingAutoplay()
        #expect(removed)
        #expect(F.titles(queue.items) == ["Song 1", "Song 2", "Song 101"])
        #expect(queue.current == current)
        // The current autoplayed song keeps its mark.
        let currentID = queue.items[2].id
        #expect(queue.autoplayEntryIDs == [currentID])
        let again = queue.removeUpcomingAutoplay()
        #expect(!again)
        #expect(Self.invariantHolds(queue))

        var own = PlaybackQueue(tracks: F.tracks(3))
        let nothing = own.removeUpcomingAutoplay()
        #expect(!nothing)
        #expect(F.titles(own.items) == ["Song 1", "Song 2", "Song 3"])
    }

    @Test func removingAnAutoplayedEntryDropsItsMarkAndReplacingClearsAll() {
        var queue = Self.queue(own: 2, autoplay: 3)
        let gone = queue.items[3].id
        let removed = queue.remove([gone])
        #expect(removed)
        #expect(!queue.autoplayEntryIDs.contains(gone))
        #expect(queue.autoplayEntryIDs.count == 2)
        #expect(Self.invariantHolds(queue))

        queue.clearUpNext()
        #expect(queue.autoplayEntryIDs.isEmpty)

        var replaced = Self.queue(own: 2, autoplay: 2)
        replaced.replace(with: F.tracks(3))
        #expect(replaced.autoplayEntryIDs.isEmpty)

        var shuffled = Self.queue(own: 2, autoplay: 2)
        shuffled.replaceShuffled(with: F.tracks(3), seed: 4)
        #expect(shuffled.autoplayEntryIDs.isEmpty)

        var cleared = Self.queue(own: 2, autoplay: 2)
        cleared.clear()
        #expect(cleared.autoplayEntryIDs.isEmpty)
    }

    // MARK: - Reading

    @Test func ownUpNextUpcomingAutoplayAndLastOwnTrack() {
        var queue = Self.queue(own: 3, autoplay: 2)
        #expect(F.titles(queue.ownUpNext) == ["Song 2", "Song 3"])
        #expect(F.titles(queue.upcomingAutoplay) == ["Song 101", "Song 102"])
        #expect(queue.lastOwnTrack?.title == "Song 3")

        // The current song is itself autoplayed: the seed is the last own song in history.
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)
        #expect(queue.current?.track.title == "Song 101")
        #expect(queue.ownUpNext.isEmpty)
        #expect(F.titles(queue.upcomingAutoplay) == ["Song 102"])
        #expect(queue.lastOwnTrack?.title == "Song 3")

        let own = PlaybackQueue(tracks: F.tracks(3), startAt: 1)
        #expect(F.titles(own.ownUpNext) == F.titles(own.upNext))
        #expect(own.upcomingAutoplay.isEmpty)
        #expect(own.lastOwnTrack?.title == "Song 3")

        let empty = PlaybackQueue()
        #expect(empty.ownUpNext.isEmpty)
        #expect(empty.upcomingAutoplay.isEmpty)
        #expect(empty.lastOwnTrack == nil)
    }

    // MARK: - Playing into autoplay

    @Test func withRepeatOffTheLastOwnSongWalksIntoTheAutoplaySongs() {
        var queue = Self.queue(own: 3, startAt: 2, autoplay: 3)
        let window = queue.window(lookAhead: 2)
        #expect(F.titles(window) == ["Song 3", "Song 101", "Song 102"])
        let next = queue.index(after: 2, manual: false)
        #expect(next == 3)
        let advanced = queue.advance(manual: false)
        #expect(advanced)
        #expect(queue.current?.track.title == "Song 101")
    }

    // MARK: - Shuffle

    @Test func shuffleLeavesTheAutoplaySongsLastInTheirOrder() {
        let own = S.library([3, 3])
        let autoplay = [S.song(101, artist: 5), S.song(102, artist: 6), S.song(103, artist: 7)]
        var queue = PlaybackQueue(tracks: own, startAt: 1)
        queue.appendAutoplay(autoplay)
        var plain = PlaybackQueue(tracks: own, startAt: 1)
        let current = queue.current

        queue.setShuffle(true, seed: 5)
        plain.setShuffle(true, seed: 5)
        #expect(queue.current == current)
        #expect(queue.currentIndex == 0)
        #expect(Self.songs(queue.upcomingAutoplay) == autoplay)
        // The user's songs are shuffled exactly as in a queue without autoplay.
        #expect(Self.songs(queue.ownUpNext) == Self.songs(plain.upNext))
        #expect(queue.shuffle?.originalOrder == Self.ids(own))
        #expect(Self.invariantHolds(queue))

        queue.setShuffle(false, seed: 0)
        plain.setShuffle(false, seed: 0)
        #expect(queue.current == current)
        #expect(Self.songs(queue.upcomingAutoplay) == autoplay)
        #expect(Self.songs(queue.ownUpNext) == Array(own[2...]))
        #expect(Self.songs(queue.history) == Self.songs(plain.history))
        #expect(Self.songs(queue.ownUpNext) == Self.songs(plain.upNext))
        #expect(Self.invariantHolds(queue))
    }

    @Test func shuffleDropsHeardAutoplaySongsAndWorksWhileAnAutoplayedSongPlays() {
        let own = S.library([2, 2])
        let autoplay = [S.song(101, artist: 5), S.song(102, artist: 6), S.song(103, artist: 7)]
        var queue = PlaybackQueue(tracks: own, startAt: 3)
        queue.appendAutoplay(autoplay)
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)
        let heard = queue.items[4].id
        let current = queue.current
        #expect(current?.track == autoplay[1])

        queue.setShuffle(true, seed: 9)
        #expect(queue.current == current)
        let currentMarked = Self.isAutoplayed(queue, queue.currentIndex ?? 0)
        #expect(currentMarked)
        #expect(!Self.entryIDs(queue.items).contains(heard))
        #expect(!queue.autoplayEntryIDs.contains(heard))
        #expect(Self.songs(queue.upcomingAutoplay) == [autoplay[2]])
        #expect(Set(Self.ids(Self.songs(queue.ownUpNext))) == Set(Self.ids(own)))
        // Autoplayed entries, the current one included, take no part in the original order.
        #expect(queue.shuffle?.originalOrder == Self.ids(own))
        #expect(Self.invariantHolds(queue))

        queue.setShuffle(false, seed: 0)
        #expect(queue.current == current)
        #expect(Self.songs(queue.history) == own)
        #expect(Self.songs(queue.upcomingAutoplay) == [autoplay[2]])
        #expect(Self.invariantHolds(queue))
    }

    @Test func shuffleOffWhileAnAutoplayedSongPlaysKeepsTheOwnSongsAsHistory() {
        let own = S.library([2, 2])
        let autoplay = [S.song(101, artist: 5), S.song(102, artist: 6), S.song(103, artist: 7)]
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: own, seed: 3)
        while queue.advance(manual: false) {}
        // Shuffle was on before the autoplayed songs were queued.
        queue.appendAutoplay(autoplay)
        _ = queue.advance(manual: false)
        let current = queue.current
        #expect(current?.track == autoplay[0])

        queue.setShuffle(false, seed: 0)
        #expect(queue.current == current)
        #expect(Self.songs(queue.history) == own)
        #expect(queue.ownUpNext.isEmpty)
        #expect(Self.songs(queue.upcomingAutoplay) == Array(autoplay[1...]))
        #expect(Self.invariantHolds(queue))
    }

    @Test func shuffleOffKeepsHeardAutoplaySongsAsHistoryRightBeforeTheCurrentOne() {
        let own = S.library([2, 2])
        let autoplay = [S.song(101, artist: 5), S.song(102, artist: 6), S.song(103, artist: 7)]
        var queue = PlaybackQueue(tracks: own)
        queue.setShuffle(true, seed: 6)
        while queue.advance(manual: false) {}
        queue.appendAutoplay(autoplay)
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)
        let heard = queue.items[4]
        #expect(heard.track == autoplay[0])
        #expect(queue.current?.track == autoplay[1])

        queue.setShuffle(false, seed: 0)
        let index = queue.currentIndex ?? 0
        #expect(queue.current?.track == autoplay[1])
        #expect(index > 0)
        let previous = queue.items[max(index - 1, 0)]
        #expect(previous == heard)
        #expect(queue.autoplayEntryIDs.contains(heard.id))
        #expect(Self.songs(queue.upcomingAutoplay) == [autoplay[2]])
        #expect(Self.invariantHolds(queue))
    }

    @Test func shuffleOffAfterARepeatAllCycleDropsTheMarksOfEntriesNoLongerQueued() {
        let own = S.library([2, 2])
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: own, seed: 12)
        while queue.advance(manual: false) {}
        queue.appendAutoplay([S.song(101, artist: 5)])
        _ = queue.advance(manual: false)
        queue.repeatMode = .all
        _ = queue.advance(manual: false)
        queue.setShuffle(false, seed: 0)
        #expect(queue.autoplayEntryIDs.isSubset(of: Self.entryIDs(queue.items)))
        #expect(Self.invariantHolds(queue))
    }

    // MARK: - Repeat all with shuffle

    @Test func repeatAllAfterTheUpcomingAutoplaySongsWereRemovedCyclesAsWithoutAutoplay() {
        let tracks = S.library([3, 2, 2])
        var queue = PlaybackQueue()
        var plain = PlaybackQueue()
        queue.replaceShuffled(with: tracks, seed: 21)
        plain.replaceShuffled(with: tracks, seed: 21)
        while queue.advance(manual: false) {}
        while plain.advance(manual: false) {}
        queue.appendAutoplay([S.song(101, artist: 5)])
        let removed = queue.removeUpcomingAutoplay()
        #expect(removed)

        queue.repeatMode = .all
        plain.repeatMode = .all
        #expect(Self.songs(queue.items) == Self.songs(plain.items))
        #expect(queue.currentIndex == plain.currentIndex)
        #expect(queue.shuffle?.cycle == plain.shuffle?.cycle)
        #expect(queue.shuffle?.originalOrder == plain.shuffle?.originalOrder)
        #expect(queue.autoplayEntryIDs.isEmpty)
        for _ in 0..<(tracks.count * 2) {
            _ = queue.advance(manual: false)
            _ = plain.advance(manual: false)
        }
        #expect(Self.songs(queue.items) == Self.songs(plain.items))
        #expect(queue.currentIndex == plain.currentIndex)
    }

    @Test func repeatAllOnAnAutoplayedSongCyclesTheOwnSongsAndTheKeptOne() {
        let tracks = S.library([3, 2, 2])
        let autoplay = [S.song(101, artist: 5), S.song(102, artist: 6)]
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: tracks, seed: 21)
        while queue.advance(manual: false) {}
        // Two autoplayed songs end the cycle: one heard, one current.
        queue.appendAutoplay(autoplay)
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)

        queue.repeatMode = .all
        // The heard one is gone; the current one is now the user's and in the next cycle.
        #expect(!Self.ids(Self.songs(queue.items)).contains(autoplay[0].id))
        #expect(Set(Self.ids(Self.songs(queue.upNext))) == Set(Self.ids(tracks) + [autoplay[1].id]))
        #expect(queue.upNext.count == tracks.count + 1)
        #expect(queue.autoplayEntryIDs.isEmpty)
    }

    @Test func repeatAllWhileAutoplaySongsAreUpcomingDropsThemAndCyclesTheOwnSongs() {
        let tracks = S.library([3, 2, 2])
        let autoplay = [S.song(101, artist: 5), S.song(102, artist: 6)]
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: tracks, seed: 21)
        while queue.advance(manual: false) {}
        queue.appendAutoplay(autoplay)
        queue.repeatMode = .all
        let autoplayIDs = Set(Self.ids(autoplay))
        var played: [String] = []
        for _ in 0..<(tracks.count * 3) {
            let advanced = queue.advance(manual: false)
            #expect(advanced)
            played.append(queue.current?.track.id ?? "")
            #expect(Self.invariantHolds(queue))
        }
        #expect(Set(played).isDisjoint(with: autoplayIDs))
        #expect(Set(played) == Set(Self.ids(tracks)))
        #expect(queue.autoplayEntryIDs.isEmpty)
    }

    // MARK: - Reordering

    @Test func movesStayWithinTheOwnSongsOrWithinTheAutoplaySongs() {
        var queue = Self.queue(own: 4, autoplay: 3)
        // Up Next: Song 2, 3, 4 | 101, 102, 103.
        queue.moveUpNext(fromOffsets: [0], toOffset: 3)
        #expect(F.titles(queue.upNext) == ["Song 3", "Song 4", "Song 2", "Song 101", "Song 102", "Song 103"])
        queue.moveUpNext(fromOffsets: [5], toOffset: 3)
        #expect(F.titles(queue.upNext) == ["Song 3", "Song 4", "Song 2", "Song 103", "Song 101", "Song 102"])
        #expect(Self.invariantHolds(queue))

        let before = queue
        queue.moveUpNext(fromOffsets: [0], toOffset: 6)
        #expect(queue == before)
        queue.moveUpNext(fromOffsets: [3], toOffset: 0)
        #expect(queue == before)
        queue.moveUpNext(fromOffsets: [2], toOffset: 4)
        #expect(queue == before)
        queue.moveUpNext(fromOffsets: [2, 3], toOffset: 0)
        #expect(queue == before)
    }

    // MARK: - Going back

    @Test func goingBackPastASongAddedDuringAutoplayKeepsTheAutoplaySongsLast() {
        var queue = Self.queue(own: 2, startAt: 1, autoplay: 2)
        _ = queue.advance(manual: false)
        queue.append([F.track(3)])
        #expect(F.titles(queue.items) == ["Song 1", "Song 2", "Song 101", "Song 3", "Song 102"])
        _ = queue.goBack()
        #expect(queue.current?.track.title == "Song 2")
        #expect(F.titles(queue.upcomingAutoplay) == ["Song 102"])
        #expect(F.titles(queue.ownUpNext) == ["Song 101", "Song 3"])
        #expect(Self.invariantHolds(queue))
    }

    /// `[1, 2, 101a, 3m, 102a]` with Song 101 current: Song 3 was added during autoplay.
    static func queueWithASongAddedDuringAutoplay() -> PlaybackQueue {
        var queue = Self.queue(own: 2, startAt: 1, autoplay: 2)
        _ = queue.advance(manual: false)
        queue.append([F.track(3)])
        return queue
    }

    @Test func jumpingBackPastASongAddedDuringAutoplayKeepsTheAutoplaySongsLast() {
        var queue = Self.queueWithASongAddedDuringAutoplay()
        let first = queue.items[0].id
        let jumped = queue.jump(to: first)
        #expect(jumped)
        #expect(F.titles(queue.upcomingAutoplay) == ["Song 102"])
        #expect(F.titles(queue.ownUpNext) == ["Song 2", "Song 101", "Song 3"])
        #expect(Self.invariantHolds(queue))
    }

    @Test func aRepeatAllWrapAfterASongAddedDuringAutoplayReplaysTheOwnSongsAndTheKeptOne() {
        var queue = Self.queueWithASongAddedDuringAutoplay()
        let last = queue.items[4].id
        _ = queue.jump(to: last)
        queue.repeatMode = .all
        #expect(F.titles(queue.items) == ["Song 1", "Song 2", "Song 3", "Song 102"])
        let wrapped = queue.advance(manual: false)
        #expect(wrapped)
        #expect(queue.currentIndex == 0)
        #expect(queue.upcomingAutoplay.isEmpty)
        #expect(queue.autoplayEntryIDs.isEmpty)
        #expect(Self.invariantHolds(queue))
    }

    // MARK: - Repeat drops autoplay

    @Test func repeatDropsEveryAutoplayedSongButTheCurrentOneWhichBecomesOwn() {
        var queue = Self.queue(own: 2, startAt: 1, autoplay: 3)
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)
        let current = queue.current
        #expect(current?.track.title == "Song 102")
        queue.repeatMode = .one
        #expect(F.titles(queue.items) == ["Song 1", "Song 2", "Song 102"])
        #expect(queue.current == current)
        #expect(queue.autoplayEntryIDs.isEmpty)
        #expect(queue.manualEntryIDs.isEmpty)
        let before = queue
        let again = queue.dropAutoplayForRepeat()
        #expect(!again)
        #expect(queue == before)

        // Only the current song is autoplayed: nothing is removed, but its mark goes.
        var only = Self.queue(own: 2, startAt: 1, autoplay: 1)
        _ = only.advance(manual: false)
        let unmarked = only.dropAutoplayForRepeat()
        #expect(unmarked)
        #expect(F.titles(only.items) == ["Song 1", "Song 2", "Song 101"])
        #expect(only.autoplayEntryIDs.isEmpty)

        // An own song current: every autoplayed song goes, heard or upcoming.
        var own = Self.queue(own: 1, autoplay: 2)
        _ = own.advance(manual: false)
        own.append([F.track(2)])
        _ = own.advance(manual: false)
        #expect(F.titles(own.items) == ["Song 1", "Song 101", "Song 2", "Song 102"])
        #expect(own.current?.track.title == "Song 2")
        let ownCurrent = own.current
        own.repeatMode = .all
        #expect(F.titles(own.items) == ["Song 1", "Song 2"])
        #expect(own.current == ownCurrent)
        #expect(own.autoplayEntryIDs.isEmpty)
    }

    @Test func theDropReportsAChangeWheneverThereWereMarks() {
        // An own song current and last of the own songs under Shuffle, as many autoplayed
        // songs upcoming as the next cycle holds.
        let tracks = S.library([2, 2])
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: tracks, seed: 3)
        while queue.advance(manual: false) {}
        queue.appendAutoplay([S.song(101, artist: 5), S.song(102, artist: 6), S.song(103, artist: 7), S.song(104, artist: 8)])
        var explicit = queue
        let changed = explicit.dropAutoplayForRepeat()
        #expect(changed)
        #expect(explicit.autoplayEntryIDs.isEmpty)

        // Repeat all drops them itself and appends the next cycle; nothing is left to drop.
        queue.repeatMode = .all
        #expect(queue.autoplayEntryIDs.isEmpty)
        #expect(queue.upNext.count == tracks.count)
        let after = queue
        let again = queue.dropAutoplayForRepeat()
        #expect(!again)
        #expect(queue == after)
    }

    @Test func settingRepeatAloneDropsTheAutoplaySongs() {
        for mode in [RepeatMode.all, .one] {
            var queue = Self.queue(own: 2, startAt: 1, autoplay: 3)
            _ = queue.advance(manual: false)
            queue.repeatMode = mode
            #expect(F.titles(queue.items) == ["Song 1", "Song 2", "Song 101"], "\(mode)")
            #expect(queue.current?.track.title == "Song 101")
            #expect(queue.autoplayEntryIDs.isEmpty)
        }
    }

    @Test func whileRepeatIsOnNothingIsAutoplayed() {
        for mode in [RepeatMode.all, .one] {
            var queue = PlaybackQueue(tracks: F.tracks(2), repeatMode: mode)
            let before = queue
            queue.appendAutoplay(Self.autoplayTracks(2))
            #expect(queue == before, "\(mode)")
        }
    }

    @Test func anExplicitDropAndSettingRepeatGiveTheSameQueueInEitherOrder() {
        var base = Self.queue(own: 2, startAt: 1, autoplay: 3)
        _ = base.advance(manual: false)
        var dropFirst = base
        dropFirst.dropAutoplayForRepeat()
        dropFirst.repeatMode = .all
        var modeFirst = base
        modeFirst.repeatMode = .all
        modeFirst.dropAutoplayForRepeat()
        #expect(dropFirst == modeFirst)

        // With Shuffle the next cycle's entries are new, so their songs are compared.
        var shuffled = PlaybackQueue()
        shuffled.replaceShuffled(with: S.library([2, 2]), seed: 5)
        while shuffled.advance(manual: false) {}
        shuffled.appendAutoplay([S.song(101, artist: 5), S.song(102, artist: 6)])
        _ = shuffled.advance(manual: false)
        var a = shuffled
        a.dropAutoplayForRepeat()
        a.repeatMode = .all
        var b = shuffled
        b.repeatMode = .all
        b.dropAutoplayForRepeat()
        #expect(Self.songs(a.items) == Self.songs(b.items))
        #expect(a.currentIndex == b.currentIndex)
        #expect(a.shuffle?.originalOrder == b.shuffle?.originalOrder)
        #expect(a.shuffle?.cycle == b.shuffle?.cycle)
        #expect(a.autoplayEntryIDs.isEmpty && b.autoplayEntryIDs.isEmpty)
    }

    @Test func repeatKeepsTheCurrentEntryWhenEarlierAutoplaySongsAreRemoved() {
        // [1, 101a, *2m, 3m, 102a]
        var queue = Self.queue(own: 1, autoplay: 2)
        _ = queue.advance(manual: false)
        queue.append([F.track(2)])
        queue.append([F.track(3)])
        _ = queue.advance(manual: false)
        #expect(F.titles(queue.items) == ["Song 1", "Song 101", "Song 2", "Song 3", "Song 102"])
        #expect(queue.current?.track.title == "Song 2")
        queue.repeatMode = .all
        #expect(queue.currentIndex == 1)
        #expect(queue.current?.track.title == "Song 2")
        #expect(F.titles(queue.upNext) == ["Song 3"])
    }

    @Test func shuffleOffAfterRepeatOnAnAutoplayedSongKeepsTheOwnSongsAsHistory() {
        let own = S.library([2, 2])
        let autoplay = [S.song(101, artist: 5), S.song(102, artist: 6), S.song(103, artist: 7)]
        var queue = PlaybackQueue()
        queue.replaceShuffled(with: own, seed: 3)
        while queue.advance(manual: false) {}
        queue.appendAutoplay(autoplay)
        _ = queue.advance(manual: false)
        queue.repeatMode = .one
        // The kept song is the user's now, last in the original order.
        #expect(queue.shuffle?.originalOrder == Self.ids(own + [autoplay[0]]))
        queue.setShuffle(false, seed: 0)
        #expect(Self.songs(queue.items) == own + [autoplay[0]])
        #expect(queue.currentIndex == 4)
    }

    @Test func repeatRemovingTheCycleStartMovesItToTheFirstRemainingEntryOfTheCycle() {
        var queue = Self.queue(own: 2, startAt: 1, autoplay: 3)
        _ = queue.advance(manual: false)
        // Shuffle on while Song 101 plays: the cycle starts at it.
        queue.setShuffle(true, seed: 4)
        let start = queue.items[0].id
        #expect(queue.shuffle?.cycleStart == start)
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)
        #expect(queue.current?.track.title == "Song 102")
        queue.repeatMode = .one
        #expect(!Self.entryIDs(queue.items).contains(start))
        let first = queue.items[0].id
        #expect(queue.shuffle?.cycleStart == first)
    }

    @Test func withoutAutoplaySongsRepeatDropsNothing() {
        var queue = PlaybackQueue(tracks: F.tracks(3), startAt: 1)
        queue.append([F.track(4)])
        let before = queue
        let dropped = queue.dropAutoplayForRepeat()
        #expect(!dropped)
        #expect(queue == before)
    }

    @Test func afterRepeatDropsAutoplayAWrapOrACycleHoldsOnlyTheOwnSongsAndTheKeptOne() {
        // Repeat all without shuffle: the wrap replays the user's songs and the kept one.
        var queue = Self.queue(own: 3, startAt: 2, autoplay: 3)
        _ = queue.advance(manual: false)
        _ = queue.advance(manual: false)
        let kept = queue.current?.track.title
        queue.repeatMode = .all
        var played: [String] = []
        for _ in 0..<8 {
            _ = queue.advance(manual: false)
            played.append(queue.current?.track.title ?? "")
        }
        #expect(Set(played) == Set(["Song 1", "Song 2", "Song 3", kept ?? ""]))

        // Repeat all with shuffle: the next cycle holds the user's songs and the kept one.
        let tracks = S.library([3, 2, 2])
        let autoplay = [S.song(101, artist: 5), S.song(102, artist: 6), S.song(103, artist: 7)]
        var shuffled = PlaybackQueue()
        shuffled.replaceShuffled(with: tracks, seed: 21)
        while shuffled.advance(manual: false) {}
        shuffled.appendAutoplay(autoplay)
        _ = shuffled.advance(manual: false)
        _ = shuffled.advance(manual: false)
        shuffled.repeatMode = .all
        // The kept song is now the last of the cycle, so the next cycle is ready at once.
        #expect(shuffled.upNext.count == tracks.count + 1)
        let expected = Set(Self.ids(tracks) + [autoplay[1].id])
        var heard: [String] = []
        for _ in 0..<(tracks.count * 3) {
            let advanced = shuffled.advance(manual: false)
            #expect(advanced)
            heard.append(shuffled.current?.track.id ?? "")
        }
        #expect(Set(heard) == expected)
        #expect(shuffled.autoplayEntryIDs.isEmpty)
    }

    // MARK: - Saving

    @Test func aQueueSavedBeforeAutoplayStillLoads() throws {
        // Written by the encoder before Phase 38: two made-up songs, the second hand-queued.
        let literal = """
        {"items":[\
        {"id":"0B3C6A1E-6E2F-4C1D-9A55-1F0E2D3C4B5A","track":{"id":"7472000000000000000000000000000001",\
        "title":"Paper Lanterns","artistName":"The Made-Up Band","albumTitle":"Invented Album","trackNumber":1}},\
        {"id":"5D8E7F60-1A2B-4C3D-8E9F-0A1B2C3D4E5F","track":{"id":"7472000000000000000000000000000002",\
        "title":"Quiet Harbour","artistName":"The Made-Up Band","albumTitle":"Invented Album","trackNumber":2}}],\
        "currentIndex":0,"repeatMode":"off","source":{"kind":"songs"},\
        "manualEntryIDs":["5D8E7F60-1A2B-4C3D-8E9F-0A1B2C3D4E5F"]}
        """
        let loaded = try JSONDecoder().decode(PlaybackQueue.self, from: Data(literal.utf8))
        #expect(F.titles(loaded.items) == ["Paper Lanterns", "Quiet Harbour"])
        #expect(loaded.currentIndex == 0)
        #expect(loaded.source == .songs)
        #expect(loaded.manualEntryIDs.count == 1)
        #expect(loaded.autoplayEntryIDs.isEmpty)
        #expect(F.titles(loaded.ownUpNext) == ["Quiet Harbour"])
        #expect(loaded.upcomingAutoplay.isEmpty)
    }

    @Test func aQueueWithoutAutoplayMarksIsSavedWithoutTheKey() throws {
        var queue = PlaybackQueue(tracks: F.tracks(3), startAt: 1, source: .songs)
        queue.append([F.track(4)])
        let data = try JSONEncoder().encode(queue)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("autoplayEntryIDs"))
        let loaded = try JSONDecoder().decode(PlaybackQueue.self, from: data)
        #expect(loaded.autoplayEntryIDs.isEmpty)
        #expect(loaded == queue)
    }

    @Test func aQueueWithAutoplaySongsSurvivesSavingAndLoading() throws {
        var queue = Self.queue(own: 2, startAt: 1, autoplay: 3)
        _ = queue.advance(manual: false)
        let data = try JSONEncoder().encode(queue)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("autoplayEntryIDs"))
        let loaded = try JSONDecoder().decode(PlaybackQueue.self, from: data)
        #expect(loaded == queue)
        #expect(loaded.autoplayEntryIDs.count == 3)
        #expect(F.titles(loaded.upcomingAutoplay) == ["Song 102", "Song 103"])
    }

    @Test func savedMarksOfEntriesNoLongerQueuedAreDropped() throws {
        let queue = Self.queue(own: 2, autoplay: 2)
        let data = try JSONEncoder().encode(queue)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let stray = UUID()
        object["autoplayEntryIDs"] = (Array(queue.autoplayEntryIDs) + [stray]).map(\.uuidString)
        let loaded = try JSONDecoder().decode(PlaybackQueue.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(loaded.autoplayEntryIDs == queue.autoplayEntryIDs)
        #expect(!loaded.autoplayEntryIDs.contains(stray))
    }

    @Test func aSavedIDMarkedBothHandQueuedAndAutoplayedLoadsAsHandQueued() throws {
        var queue = PlaybackQueue(tracks: F.tracks(2))
        queue.append([F.track(3)])
        queue.appendAutoplay([F.track(101)])
        let handQueued = queue.items[2].id
        let data = try JSONEncoder().encode(queue)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["autoplayEntryIDs"] = (Array(queue.autoplayEntryIDs) + [handQueued]).map(\.uuidString)
        var loaded = try JSONDecoder().decode(PlaybackQueue.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(loaded.autoplayEntryIDs == queue.autoplayEntryIDs)
        #expect(loaded.manualEntryIDs == [handQueued])
        loaded.setShuffle(true, seed: 2)
        #expect(loaded.items.count == 4)
        #expect(Set(Self.entryIDs(loaded.items)).count == 4)
    }

    @Test func aSavedQueueWithRepeatOnAndAutoplayMarksLoadsWithoutThem() throws {
        var queue = Self.queue(own: 2, startAt: 1, autoplay: 3)
        _ = queue.advance(manual: false)
        let data = try JSONEncoder().encode(queue)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["repeatMode"] = "all"
        let loaded = try JSONDecoder().decode(PlaybackQueue.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(F.titles(loaded.items) == ["Song 1", "Song 2", "Song 101"])
        #expect(loaded.current?.track.title == "Song 101")
        #expect(loaded.autoplayEntryIDs.isEmpty)
    }

    // MARK: - The rule after mixed edits

    @Test func theAutoplaySongsStayOneBlockAtTheEndThroughMixedEdits() throws {
        var queue = PlaybackQueue(tracks: S.library([3, 3]), startAt: 0, source: .songs)
        var number = 200
        func more(_ count: Int) -> [Track] {
            (0..<count).map { _ in
                number += 1
                return S.song(number, artist: number % 4 + 10)
            }
        }
        let steps: [(String, (inout PlaybackQueue) throws -> Void)] = [
            ("autoplay 3", { $0.appendAutoplay(more(3)) }),
            ("add to queue", { $0.append(more(1)) }),
            ("play next", { $0.playNext(more(1)) }),
            ("move own", { $0.moveUpNext(fromOffsets: [0], toOffset: 2) }),
            ("move block", { $0.moveUpNext(fromOffsets: [$0.upNext.count - 1], toOffset: $0.upNext.count - 3) }),
            ("mixing move", { $0.moveUpNext(fromOffsets: [0], toOffset: $0.upNext.count) }),
            ("shuffle on", { $0.setShuffle(true, seed: 7) }),
            ("skip to the block", { queue in _ = queue.jump(to: try #require(queue.upcomingAutoplay.first).id) }),
            ("add during autoplay", { $0.append(more(1)) }),
            ("autoplay 2", { $0.appendAutoplay(more(2)) }),
            ("back", { _ = $0.goBack() }),
            ("back", { _ = $0.goBack() }),
            ("shuffle off", { $0.setShuffle(false, seed: 0) }),
            ("remove one autoplayed", { queue in _ = queue.remove([try #require(queue.upcomingAutoplay.last).id]) }),
            ("forward", { _ = $0.advance(manual: true) }),
            ("jump to the start", { queue in _ = queue.jump(to: queue.items[0].id) }),
            ("repeat all", { $0.repeatMode = .all }),
            ("remove upcoming autoplay", { _ = $0.removeUpcomingAutoplay() }),
            ("repeat off", { $0.repeatMode = .off }),
            ("autoplay 2", { $0.appendAutoplay(more(2)) }),
            ("shuffle on", { $0.setShuffle(true, seed: 8) }),
            ("repeat all", { $0.repeatMode = .all }),
            ("to the end", { queue in _ = queue.jump(to: queue.items[queue.items.count - 1].id) }),
            ("wrap", { _ = $0.advance(manual: false) }),
            ("clear up next", { $0.clearUpNext() }),
        ]
        for (name, step) in steps {
            try step(&queue)
            #expect(Self.invariantHolds(queue), "after \(name)")
        }
    }
}
