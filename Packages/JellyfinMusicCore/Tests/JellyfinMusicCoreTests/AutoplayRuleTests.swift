import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 38, increment 2: the pure rule that picks a batch of autoplayed songs.
@Suite("Autoplay rule")
struct AutoplayRuleTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func id(_ n: Int) -> String { FakeLibraryServer.hex("tr", n) }
    func ago(hours: Double) -> Date { now.addingTimeInterval(-hours * 3_600) }

    func track(_ n: Int, minutes: Double? = 3) -> Track {
        Track(id: Self.id(n), title: "Song \(n)", artistName: "Artist", albumID: nil, albumTitle: nil, trackNumber: nil,
              discNumber: nil, duration: minutes.map { Duration.seconds($0 * 60) })
    }

    func candidate(_ n: Int, artist: Bool = false, genre: Bool = false, year: Int? = nil, minutes: Double? = 3) -> AutoplayCandidate {
        AutoplayCandidate(track: track(n, minutes: minutes), sharesGenre: genre, sharesArtist: artist, year: year)
    }

    func pick(
        _ candidates: [AutoplayCandidate], serverIDs: Set<String> = [], seedYear: Int? = nil, queued: Set<String> = [],
        events: [ListenEvent] = [], favorites: Set<String> = [], downloadedOnly: Set<String>? = nil, salt: UInt64 = 1,
        rules: AutoplayRule.Rules = AutoplayRule.Rules()
    ) -> [String] {
        AutoplayRule.pick(
            candidates: candidates, serverIDs: serverIDs, seedYear: seedYear, queued: queued, events: events,
            favorites: favorites, downloadedOnly: downloadedOnly, now: now, salt: salt, rules: rules
        ).map(\.id)
    }

    func listen(_ n: Int, hoursAgo: Double) -> ListenEvent {
        ListenEvent(trackID: Self.id(n), kind: .meaningful, date: ago(hours: hoursAgo))
    }

    func skip(_ n: Int, hoursAgo: Double) -> ListenEvent {
        ListenEvent(trackID: Self.id(n), kind: .skip, date: ago(hours: hoursAgo))
    }

    /// How often `first` comes before `second` over `salts` salts, with only the two as candidates.
    func shareAhead(_ first: AutoplayCandidate, of second: AutoplayCandidate, salts: Int = 400, serverIDs: Set<String> = [],
                    seedYear: Int? = nil, events: [ListenEvent] = [], favorites: Set<String> = []) -> Double {
        var ahead = 0
        for salt in 0..<salts {
            let result = pick([first, second], serverIDs: serverIDs, seedYear: seedYear, events: events, favorites: favorites,
                              salt: UInt64(salt))
            if result.first == first.track.id { ahead += 1 }
        }
        return Double(ahead) / Double(salts)
    }

    // MARK: - The filters

    @Test func songsAlreadyInTheQueueAreNeverAdded() {
        let candidates = (1...5).map { candidate($0, artist: true) }
        let result = pick(candidates, queued: [Self.id(2), Self.id(4)])
        #expect(Set(result) == Set([1, 3, 5].map(Self.id)))
    }

    @Test func aSongHeardInTheLastTwoHoursIsNeverAdded() {
        let candidates = (1...4).map { candidate($0, artist: true) }
        let events = [listen(1, hoursAgo: 0.5), listen(2, hoursAgo: 1.99), listen(3, hoursAgo: 2.5)]
        let result = pick(candidates, events: events)
        #expect(Set(result) == Set([3, 4].map(Self.id)), "heard 2.5 hours ago is allowed again")
    }

    @Test func anyEventWithinTheWindowKeepsASongOutASkipToo() {
        let candidates = (1...3).map { candidate($0, artist: true) }
        let result = pick(candidates, events: [skip(1, hoursAgo: 0.1), skip(2, hoursAgo: 2.5)])
        #expect(Set(result) == Set([2, 3].map(Self.id)), "a skip 6 minutes ago keeps song 1 out; one 2.5 hours ago doesn't")
    }

    @Test func theWindowIncludesItsEdgeAndTheFuture() {
        let candidates = (1...4).map { candidate($0, artist: true) }
        let events = [listen(1, hoursAgo: 2.0), skip(2, hoursAgo: 2.0), listen(3, hoursAgo: -1), skip(4, hoursAgo: 2.001)]
        #expect(Set(pick(candidates, events: events)) == [Self.id(4)], "exactly 2 hours ago and an event dated after now are inside")
    }

    @Test func theRecentWindowIsARule() {
        var rules = AutoplayRule.Rules()
        rules.recentWindow = 30 * 60
        let events = [listen(1, hoursAgo: 0.25), listen(2, hoursAgo: 1)]
        #expect(Set(pick([candidate(1), candidate(2)], events: events, rules: rules)) == [Self.id(2)])
    }

    @Test func aSongSkippedThreeTimesWithoutAFinishedListenIsNeverAdded() {
        let candidates = (1...4).map { candidate($0, artist: true) }
        let events =
            [skip(1, hoursAgo: 30), skip(1, hoursAgo: 50), skip(1, hoursAgo: 70)]  // three skips, never heard: out
            + [skip(2, hoursAgo: 30), skip(2, hoursAgo: 50)]  // two skips: still in
            + [skip(3, hoursAgo: 30), skip(3, hoursAgo: 50), skip(3, hoursAgo: 70), skip(3, hoursAgo: 90), listen(3, hoursAgo: 200)]  // heard once: in
        let result = pick(candidates, events: events)
        #expect(Set(result) == Set([2, 3, 4].map(Self.id)))
    }

    @Test func theSkipLimitIsARule() {
        var rules = AutoplayRule.Rules()
        rules.skipLimit = 2
        let events = [skip(1, hoursAgo: 30), skip(1, hoursAgo: 40)]
        #expect(pick([candidate(1)], events: events, rules: rules).isEmpty)
    }

    @Test func aSongLongerThanFifteenMinutesIsNeverAdded() {
        let candidates = [
            candidate(1, minutes: 15), candidate(2, minutes: 15.01), candidate(3, minutes: 60), candidate(4, minutes: nil),
            candidate(5, minutes: 0.5),
        ]
        let result = pick(candidates)
        #expect(Set(result) == Set([1, 4, 5].map(Self.id)), "exactly 15 minutes and a song with no length are allowed")
    }

    @Test func offlineOnlyDownloadedSongsAreAdded() {
        let candidates = (1...6).map { candidate($0, artist: true) }
        let result = pick(candidates, downloadedOnly: [Self.id(2), Self.id(5), Self.id(99)])
        #expect(Set(result) == Set([2, 5].map(Self.id)), "an ID that isn't a candidate is not invented")
    }

    @Test func offlineWithNoDownloadedSongsAddsNothing() {
        #expect(pick((1...6).map { candidate($0, artist: true) }, downloadedOnly: []).isEmpty)
    }

    @Test func onlineTheDownloadedSetIsNotAFilter() {
        #expect(pick((1...3).map { candidate($0) }, downloadedOnly: nil).count == 3)
    }

    @Test func theFiltersApplyTogether() {
        let candidates = [candidate(1), candidate(2), candidate(3, minutes: 20), candidate(4), candidate(5)]
        let result = pick(candidates, queued: [Self.id(1)], events: [listen(2, hoursAgo: 1)], downloadedOnly: [Self.id(3), Self.id(4)])
        #expect(result == [Self.id(4)])
    }

    // MARK: - The batch

    @Test func theSameSongIsNeverTwiceAndItsFactsAreMerged() {
        // The library knows song 2 shares an artist; the server suggested it again without any facts.
        let candidates = [candidate(1), candidate(2), candidate(2, artist: true), candidate(1), candidate(3)]
        let result = pick(candidates)
        #expect(result.count == 3 && Set(result).count == 3)
        let merged = (0..<200).filter { salt in
            pick([candidate(1), candidate(2), candidate(2, artist: true)], salt: UInt64(salt)).first == Self.id(2)
        }.count
        #expect(merged > 180, "the merged song ranks as one with an artist")
    }

    @Test func theMergeDoesNotDependOnWhichCopyComesFirst() {
        for candidates in [[candidate(1), candidate(2), candidate(2, artist: true)],
                           [candidate(1), candidate(2, artist: true), candidate(2)],
                           [candidate(2, artist: true), candidate(2), candidate(1)]] {
            let ahead = (0..<200).filter { pick(candidates, salt: UInt64($0)).first == Self.id(2) }.count
            #expect(ahead > 180)
        }
    }

    @Test func aBatchHoldsAtMostTen() {
        let result = pick((1...40).map { candidate($0, genre: true) })
        #expect(result.count == 10 && Set(result).count == 10)
    }

    @Test func theBatchSizeIsARule() {
        var rules = AutoplayRule.Rules()
        rules.batchSize = 4
        #expect(pick((1...40).map { candidate($0) }, rules: rules).count == 4)
        rules.batchSize = 0
        #expect(pick((1...40).map { candidate($0) }, rules: rules).isEmpty)
    }

    @Test func fewerFittingSongsThanABatchGivesWhatThereIs() {
        #expect(Set(pick((1...6).map { candidate($0, artist: true) })) == Set((1...6).map(Self.id)))
        #expect(pick((1...30).map { candidate($0) }, queued: Set((1...27).map(Self.id))).count == 3)
    }

    @Test func noCandidatesGiveNothing() {
        #expect(pick([]).isEmpty)
        #expect(pick([candidate(1)], queued: [Self.id(1)]).isEmpty)
    }

    @Test func theDefaultsAreTheUsersAnswers() {
        let rules = AutoplayRule.Rules()
        #expect(rules.batchSize == 10 && rules.skipLimit == 3)
        #expect(rules.recentWindow == 2 * 3_600)
        #expect(rules.maxDuration == .seconds(15 * 60))
    }

    // MARK: - Ranking and the draw

    @Test func theSameSaltGivesTheSameResultInAnyInputOrder() {
        let candidates = (1...30).map { candidate($0, artist: $0 % 3 == 0, genre: $0 % 2 == 0, year: 1990 + $0 % 15) }
        let first = pick(candidates, seedYear: 1995, salt: 77)
        #expect(first == pick(candidates, seedYear: 1995, salt: 77))
        #expect(first == pick(candidates.reversed(), seedYear: 1995, salt: 77), "input order is not a tie-break")
    }

    @Test func differentSaltsPickDifferentlyAmongEqualSongs() {
        let candidates = (1...40).map { candidate($0, genre: true) }
        #expect(pick(candidates, salt: 1) != pick(candidates, salt: 2))
        let firsts = Set((0..<40).compactMap { pick(candidates, salt: UInt64($0)).first })
        #expect(firsts.count > 10, "the first song varies with the salt")
        let members = Set((0..<40).flatMap { pick(candidates, salt: UInt64($0)) })
        #expect(members.count > 30, "over refills most of the equal songs get their turn")
    }

    @Test func aSongWithStrongFactsUsuallyComesBeforeOneWithNone() {
        let none = candidate(1)
        #expect(shareAhead(candidate(2, artist: true), of: none, salts: 200) > 0.9)
        #expect(shareAhead(candidate(3, genre: true), of: none, salts: 200) > 0.9)
        #expect(shareAhead(none, of: candidate(2, artist: true), salts: 200) < 0.1)
    }

    @Test func aSongWithBothFactsOutranksOneWithJustOne() {
        #expect(shareAhead(candidate(1, artist: true, genre: true), of: candidate(2, artist: true), salts: 200) > 0.9)
    }

    @Test func aFavoriteIsRaised() {
        let favorite = candidate(1)
        let plain = candidate(2)
        #expect(shareAhead(favorite, of: plain) < 0.65, "no favorite: a fair draw")
        #expect(shareAhead(favorite, of: plain, favorites: [Self.id(1)]) > 0.8)
    }

    @Test func aSongTheServerSuggestedIsRaised() {
        let suggested = candidate(1)
        let plain = candidate(2)
        #expect(shareAhead(suggested, of: plain, serverIDs: [Self.id(1)]) > 0.8)
    }

    @Test func theSameDecadeIsAWeakRaise() {
        let sameDecade = candidate(1, year: 1997)
        let otherDecade = candidate(2, year: 2011)
        let ahead = shareAhead(sameDecade, of: otherDecade, seedYear: 1991)
        #expect(ahead > 0.55 && ahead < 0.8, "a tie-break, not a rule")
        let unknown = shareAhead(candidate(3), of: candidate(4), seedYear: 1991)
        #expect(unknown < 0.65, "no year: no raise")
        #expect(shareAhead(sameDecade, of: otherDecade, seedYear: nil) < 0.65, "no seed year: no raise")
    }

    @Test func theDecadeIsNotTheCentury() {
        // 1985 and 1991 are both in the 1900s but not in one decade: the picks are those of a song with no year.
        for salt in 0..<200 {
            let withYear = pick([candidate(1, year: 1985), candidate(2)], seedYear: 1991, salt: UInt64(salt))
            let withoutYear = pick([candidate(1), candidate(2)], seedYear: 1991, salt: UInt64(salt))
            #expect(withYear == withoutYear)
        }
    }

    @Test func skipsDoNotRaiseASong() {
        // Two skips (below the limit) long ago leave the picks as they are without any history.
        let skips = [skip(1, hoursAgo: 30), skip(1, hoursAgo: 50)]
        for salt in 0..<200 {
            #expect(pick([candidate(1), candidate(2)], events: skips, salt: UInt64(salt))
                == pick([candidate(1), candidate(2)], salt: UInt64(salt)))
        }
    }

    @Test func finishedListensRaiseASongALittleAndAreCapped() {
        let often = candidate(1)
        let never = candidate(2)
        let history = (1...5).map { listen(1, hoursAgo: 24 * Double($0) + 3) }
        let ahead = shareAhead(often, of: never, events: history)
        #expect(ahead > 0.62 && ahead < 0.85)
        let veryOften = (1...60).map { listen(1, hoursAgo: 24 * Double($0) + 3) }
        for salt in 0..<100 {
            let a = pick([often, never], events: history, salt: UInt64(salt))
            let b = pick([often, never], events: veryOften, salt: UInt64(salt))
            #expect(a == b, "more than the cap adds nothing")
        }
    }

    @Test func aBatchIsNotSimplyTheTopTenByScore() {
        // Twelve songs with both facts and twelve with one: by score alone the batch would always be the first twelve's ten.
        let strong = (1...12).map { candidate($0, artist: true, genre: true) }
        let weaker = (13...24).map { candidate($0, artist: true) }
        let both = Set(strong.map(\.track.id))
        var batchesWithAWeakerSong = 0
        var strongInBatches = 0
        for salt in 0..<100 {
            let result = pick(strong + weaker, salt: UInt64(salt))
            if result.contains(where: { !both.contains($0) }) { batchesWithAWeakerSong += 1 }
            strongInBatches += result.filter(both.contains).count
        }
        #expect(batchesWithAWeakerSong > 10, "a weaker song sometimes makes the batch")
        #expect(strongInBatches > 900 * 8 / 10, "but the stronger songs are most of it")
    }

    @Test func aSongWithNoFactsAtAllStillCanBeAdded() {
        #expect(pick([candidate(1)]) == [Self.id(1)])
    }
}
