import Foundation
import Testing
@testable import JellyfinMusicCore

/// Smart Cache and the listening insights (Home, Smart Playlists) read the same history
/// through `ListeningHistory`. Written while the two still had their own grouping and decay
/// functions: the pairs gave equal results then, and Smart Cache's side must keep giving
/// what the one definition gives.
///
/// Since Phase 29 (the user's rule) Smart Cache groups only the **whole** listens (and the
/// skips) that way; the insights still take every meaningful listen.
@Suite("Listening history model")
struct ListeningModelTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// 400 events over a dozen songs and 120 days, in no particular order, some at the same
    /// time; a third of the listens weren't of the whole song.
    private var events: [ListenEvent] {
        (0..<400).map { n in
            let song = (n * 7 + n / 5) % 12
            let age = Double((n * 37) % 120) * 86_400 + Double((n * 13) % 5) * 3_600
            let kind: ListenEvent.Kind = n % 4 == 3 ? .skip : .meaningful
            return ListenEvent(trackID: "song-\(song)", kind: kind, date: now.addingTimeInterval(-age), heardAll: kind == .meaningful && n % 3 != 0)
        }
    }

    @Test func smartCacheGroupsTheWholeListensAsTheInsightsGroupAllOfThem() {
        let events = events
        let favorites: Set<String> = ["song-1", "song-5", "not-listened-to"]
        let stats = ListeningStats.from(events, favorites: favorites)
        let counted = events.filter { $0.kind == .skip || $0.heardAll }
        let histories = ListeningHistory.bySong(counted)
        let all = ListeningHistory.bySong(events)

        #expect(counted.count < events.count && counted.contains { $0.heardAll })
        #expect(stats.map(\.trackID) == histories.keys.sorted(), "the same songs, Smart Cache's sorted by ID")
        #expect(stats.count == Set(counted.map(\.trackID)).count && stats.count >= 4)
        #expect(stats.contains { !$0.skips.isEmpty } && stats.contains { $0.wholeListens.count > 1 })
        for stat in stats {
            let history = histories[stat.trackID]
            #expect(history?.listens == stat.wholeListens, "\(stat.trackID): listens in the events' order")
            #expect(history?.skips == stat.skips, "\(stat.trackID): skips in the events' order")
            #expect(stat.isFavorite == favorites.contains(stat.trackID))
            // Against the events themselves.
            #expect(stat.wholeListens == events.filter { $0.trackID == stat.trackID && $0.heardAll }.map(\.date))
            #expect(stat.skips == events.filter { $0.trackID == stat.trackID && $0.kind == .skip }.map(\.date))
            // The insights see more: every meaningful listen of the song.
            #expect((all[stat.trackID]?.listens.count ?? 0) >= stat.wholeListens.count)
            #expect(all[stat.trackID]?.listens == events.filter { $0.trackID == stat.trackID && $0.kind == .meaningful }.map(\.date))
        }
        #expect(all.values.reduce(0) { $0 + $1.listens.count } > stats.reduce(0) { $0 + $1.wholeListens.count },
                "there are listens the cache doesn't count")
        #expect(ListeningStats.from([], favorites: favorites).isEmpty, "a favorite never listened to has no history")
        #expect(ListeningHistory.bySong([]).isEmpty)
    }

    @Test func smartCacheAndTheInsightsWeighAListenAlike() {
        let policy = SmartCachePolicy()
        let ages: [TimeInterval] = [0, 1, 3_600, 86_400, 7 * 86_400, 14 * 86_400, 30 * 86_400, 90 * 86_400, 400 * 86_400, -3_600]
        let halfLives: [TimeInterval] = [policy.halfLife, 7 * 86_400, 30 * 86_400]
        for halfLife in halfLives {
            var policy = policy
            policy.halfLife = halfLife
            for age in ages {
                let date = now.addingTimeInterval(-age)
                let weight = policy.weight(of: date, now: now)
                #expect(weight == ListeningHistory.weight(of: date, now: now, halfLife: halfLife), "age \(age), half-life \(halfLife)")
                #expect(weight == pow(0.5, max(0, age) / halfLife))
            }
        }
        #expect(policy.weight(of: now.addingTimeInterval(-policy.halfLife), now: now) == 0.5)
        #expect(policy.weight(of: now.addingTimeInterval(3_600), now: now) == 1, "a listen dated in the future counts fully")
    }
}
