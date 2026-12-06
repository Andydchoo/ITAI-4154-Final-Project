import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

@Suite("Smart Cache policy and listen thresholds")
struct SmartCachePolicyTests {
    let policy = SmartCachePolicy()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func days(_ n: Double) -> Date { now.addingTimeInterval(-n * 86_400) }

    // MARK: - Thresholds

    @Test func threeWholeListensWithinFourteenDaysMakeASongEligible() {
        #expect(policy.minimumListens == 3)
        #expect(policy.isEligible(ListeningStats(trackID: "a", wholeListens: [days(1), days(5), days(13)]), now: now))
        #expect(!policy.isEligible(ListeningStats(trackID: "a", wholeListens: [days(1), days(13)]), now: now), "two aren't enough")
        #expect(!policy.isEligible(ListeningStats(trackID: "a", wholeListens: [days(1), days(2), days(15)]), now: now))
        #expect(!policy.isEligible(ListeningStats(trackID: "a", skips: [days(1), days(2), days(3)]), now: now))
    }

    /// The user's rule (Phase 29, round 1): Smart Cache counts a listen only when the whole
    /// song was heard. A listen from half the song still exists for Home and the play counts.
    @Test func onlyWholeListensCountForSmartCache() {
        func listens(_ id: String, _ count: Int, whole: Bool) -> [ListenEvent] {
            (1...count).map { ListenEvent(trackID: id, kind: .meaningful, date: days(Double($0)), heardAll: whole) }
        }
        let history = listens("whole", 3, whole: true) + listens("half", 9, whole: false)
            + listens("mixed", 2, whole: true) + listens("mixed", 5, whole: false)
            + [ListenEvent(trackID: "whole", kind: .skip, date: days(2))]
        let stats = ListeningStats.from(history, favorites: [])
        #expect(stats.map(\.trackID) == ["mixed", "whole"], "a song only ever heard in part has no place in the plan")
        #expect(stats.first { $0.trackID == "mixed" }?.wholeListens.count == 2)
        #expect(stats.first { $0.trackID == "whole" }?.skips.count == 1, "skips count as before")
        let plan = policy.plan(stats: stats, pinned: [], cached: [], inFlight: [], limit: 1_000, now: now) { _ in 100 }
        #expect(plan.download == ["whole"], "nine half listens cache nothing; two whole ones aren't three")
        // A favorite needs one whole listen, not one from half.
        #expect(policy.isEligible(ListeningStats.from(listens("f", 1, whole: true), favorites: ["f"])[0], now: now))
        #expect(ListeningStats.from(listens("f", 4, whole: false), favorites: ["f"]).isEmpty)
    }

    @Test func aListenIsWholeOnlyWhenTheSongPlayedThroughAndNearlyAllOfItWasHeard() {
        /// Plays a 200 s song from `start` to `end` in half-second steps.
        func heard(_ tracker: inout ListenTracker, _ entry: UUID, from start: Double, to end: Double) {
            for second in stride(from: start + 0.5, through: end, by: 0.5) { tracker.observe(position: second, entryID: entry) }
        }
        var tracker = ListenTracker()
        let entry = UUID()

        tracker.start(entryID: entry, trackID: "a", duration: 200, at: 0)
        heard(&tracker, entry, from: 0, to: 200)
        #expect(tracker.finish(.completed, at: now) == ListenEvent(trackID: "a", kind: .meaningful, date: now, heardAll: true))

        // Most of it, then on to the next song: meaningful, not whole.
        tracker.start(entryID: entry, trackID: "a", duration: 200, at: 0)
        heard(&tracker, entry, from: 0, to: 195)
        #expect(tracker.finish(.skipped, at: now) == ListenEvent(trackID: "a", kind: .meaningful, date: now))

        // Half of it, a jump near the end, and the song ends by itself: not whole.
        tracker.start(entryID: entry, trackID: "a", duration: 200, at: 0)
        heard(&tracker, entry, from: 0, to: 105)
        tracker.moved(to: 190)
        heard(&tracker, entry, from: 190, to: 200)
        #expect(tracker.finish(.completed, at: now) == ListenEvent(trackID: "a", kind: .meaningful, date: now))

        // A short jump back and forth still leaves nine tenths heard: whole.
        tracker.start(entryID: entry, trackID: "a", duration: 200, at: 0)
        heard(&tracker, entry, from: 0, to: 100)
        tracker.moved(to: 115)
        heard(&tracker, entry, from: 115, to: 200)
        #expect(tracker.finish(.completed, at: now)?.heardAll == true)
        #expect(ListenTracker.wholeThreshold(duration: 200) == 180)

        // Stopped or replaced at the very end: no judgement, not whole.
        tracker.start(entryID: entry, trackID: "a", duration: 200, at: 0)
        heard(&tracker, entry, from: 0, to: 199)
        #expect(tracker.finish(.interrupted, at: now)?.heardAll == false)

        // Without a known length nothing can be called whole.
        tracker.start(entryID: entry, trackID: "a", duration: nil, at: 0)
        heard(&tracker, entry, from: 0, to: 100)
        #expect(tracker.finish(.completed, at: now) == ListenEvent(trackID: "a", kind: .meaningful, date: now))
    }

    @Test func aFavoriteNeedsOneWholeListen() {
        #expect(policy.isEligible(ListeningStats(trackID: "a", wholeListens: [days(30)], isFavorite: true), now: now))
        #expect(!policy.isEligible(ListeningStats(trackID: "a", isFavorite: true), now: now))
        #expect(!policy.isEligible(ListeningStats(trackID: "a", wholeListens: [days(100)], isFavorite: true), now: now))
    }

    @Test func scoresWeighRecentListensFavoritesAndSkips() {
        let recent = policy.score(ListeningStats(trackID: "a", wholeListens: [days(0), days(0)]), now: now)
        let old = policy.score(ListeningStats(trackID: "a", wholeListens: [days(14), days(14)]), now: now)
        #expect(abs(recent - 2) < 1e-9)
        #expect(abs(old - 1) < 1e-9, "a listen 14 days ago counts half")
        let favorite = policy.score(ListeningStats(trackID: "a", wholeListens: [days(0)], isFavorite: true), now: now)
        #expect(abs(favorite - 2) < 1e-9)
        let skipped = policy.score(ListeningStats(trackID: "a", wholeListens: [days(0), days(0)], skips: [days(0), days(0)]), now: now)
        #expect(abs(skipped - 1) < 1e-9)
        // Deterministic and explainable.
        let stats = ListeningStats(trackID: "a", wholeListens: [days(1), days(2)], skips: [days(3)], isFavorite: true)
        #expect(policy.score(stats, now: now) == policy.score(stats, now: now))
        #expect(policy.explain(stats, now: now).contains("2 whole listens in 14 days"))
        #expect(policy.explain(stats, now: now).contains("favorite"))
    }

    @Test func listensBecomeMeaningfulAtHalfTheSongOrFourMinutes() {
        #expect(ListenTracker.meaningfulThreshold(duration: 180) == 90)
        #expect(ListenTracker.meaningfulThreshold(duration: 600) == 240)
        #expect(ListenTracker.meaningfulThreshold(duration: 12) == 10)
        #expect(ListenTracker.meaningfulThreshold(duration: nil) == 60)

        var tracker = ListenTracker()
        let entry = UUID()
        tracker.start(entryID: entry, trackID: "a", duration: 180, at: 0)
        for second in stride(from: 0.5, through: 89, by: 0.5) { tracker.observe(position: second, entryID: entry) }
        #expect(tracker.finish(.completed, at: now) == nil, "89 s of a 180 s song isn't enough")

        tracker.start(entryID: entry, trackID: "a", duration: 180, at: 0)
        for second in stride(from: 0.5, through: 91, by: 0.5) { tracker.observe(position: second, entryID: entry) }
        #expect(tracker.finish(.interrupted, at: now) == ListenEvent(trackID: "a", kind: .meaningful, date: now))
    }

    @Test func seekingDoesNotCountAsListening() {
        var tracker = ListenTracker()
        let entry = UUID()
        tracker.start(entryID: entry, trackID: "a", duration: 180, at: 0)
        tracker.observe(position: 1, entryID: entry)
        tracker.moved(to: 170)
        tracker.observe(position: 170.5, entryID: entry)
        tracker.observe(position: 120, entryID: entry)  // a jump back from the player
        tracker.observe(position: 160, entryID: entry)  // a jump forward
        tracker.observe(position: 180, entryID: UUID())  // another song's report
        #expect(tracker.listened == 1.5)
    }

    @Test func onlyEarlyUserSkipsAreSkips() {
        var tracker = ListenTracker()
        let entry = UUID()
        func play(_ seconds: Double, _ ending: ListenTracker.Ending) -> ListenEvent? {
            tracker.start(entryID: entry, trackID: "a", duration: 300, at: 0)
            for t in stride(from: 1.0, through: seconds, by: 1) { tracker.observe(position: t, entryID: entry) }
            return tracker.finish(ending, at: now)
        }
        #expect(play(10, .skipped)?.kind == .skip)
        #expect(play(45, .skipped) == nil, "not early: neither a skip nor meaningful")
        #expect(play(10, .interrupted) == nil, "replacing the queue isn't a skip")
        #expect(play(10, .completed) == nil)
        #expect(play(200, .skipped)?.kind == .meaningful)
    }

    // MARK: - Planning and eviction

    func stats(_ id: String, listens: Int, ageDays: Double = 1, favorite: Bool = false) -> ListeningStats {
        ListeningStats(trackID: id, wholeListens: Array(repeating: days(ageDays), count: listens), isFavorite: favorite)
    }

    @Test func planFillsTheBudgetMostUsefulFirst() {
        let plan = policy.plan(
            stats: [stats("a", listens: 2), stats("b", listens: 5), stats("c", listens: 3), stats("d", listens: 1)],
            pinned: [], cached: [], inFlight: [], limit: 250, now: now
        ) { _ in 100 }
        #expect(plan.download == ["b", "c"], "b (5) and c (3) fit; a doesn't; d isn't eligible")
        #expect(plan.evict.isEmpty)
    }

    @Test func pinnedSongsAreNeverPlannedOrEvicted() {
        let plan = policy.plan(
            stats: [stats("p", listens: 9), stats("a", listens: 2)],
            pinned: ["p"],
            cached: [CachedEntry(trackID: "p", bytes: 500, lastUsed: days(1)), CachedEntry(trackID: "x", bytes: 500, lastUsed: days(1))],
            inFlight: [], limit: 0, now: now
        ) { _ in 100 }
        #expect(!plan.download.contains("p"))
        #expect(!plan.evict.contains("p"))
        #expect(plan.evict == ["x"])
        #expect(policy.makeRoom(needed: 10, score: 99, cached: [CachedEntry(trackID: "p", bytes: 10, lastUsed: days(1))],
                                scores: [:], pinned: ["p"], limit: 10) == [])
    }

    @Test func overTheLimitTheLeastUsefulCachedSongsGoFirst() {
        let cached = [
            CachedEntry(trackID: "fav", bytes: 100, lastUsed: days(30)),
            CachedEntry(trackID: "old", bytes: 100, lastUsed: days(20)),
            CachedEntry(trackID: "stale", bytes: 100, lastUsed: days(10)),
        ]
        let plan = policy.plan(stats: [stats("fav", listens: 4)], pinned: [], cached: cached, inFlight: [], limit: 150, now: now) { _ in 100 }
        // "old" and "stale" have no listens (score 0): the least recently used goes first, then the next.
        #expect(plan.evict == ["old", "stale"])
        #expect(plan.download.isEmpty)
    }

    @Test func cachedFilesAreKeptWhenThereIsRoomEvenIfNoLongerEligible() {
        let cached = [CachedEntry(trackID: "x", bytes: 100, lastUsed: days(60))]
        let plan = policy.plan(stats: [stats("a", listens: 3)], pinned: [], cached: cached, inFlight: [], limit: 1_000, now: now) { _ in 100 }
        #expect(plan.evict.isEmpty)
        #expect(plan.download == ["a"])
    }

    // MARK: - Songs the user took out of Smart Cache (Phase 29)

    /// Whole listens (or skips) of a song, so many days ago.
    func events(_ id: String, daysAgo: [Double], kind: ListenEvent.Kind = .meaningful) -> [ListenEvent] {
        daysAgo.map { ListenEvent(trackID: id, kind: kind, date: days($0), heardAll: kind == .meaningful) }
    }

    /// What Smart Cache would download for this history, with song "a" removed five days ago.
    func planned(_ history: [ListenEvent], favorites: Set<String> = []) -> [String] {
        let stats = ListeningStats.from(history, favorites: favorites, removedAt: ["a": days(5)])
        return policy.plan(stats: stats, pinned: [], cached: [], inFlight: [], limit: 1_000, now: now) { _ in 100 }.download
    }

    @Test func aRemovedSongsEarlierHistoryNoLongerCounts() {
        // Both songs qualify by their listens; "a" was removed after them.
        #expect(planned(events("a", daysAgo: [8, 7, 6]) + events("b", daysAgo: [8, 7, 6])) == ["b"])
        // A listen at the very moment of the removal is from before it.
        #expect(planned(events("a", daysAgo: [5, 5, 5])).isEmpty)
        // Its earlier skips are gone with its earlier listens.
        let stats = ListeningStats.from(
            events("a", daysAgo: [8], kind: .skip) + events("a", daysAgo: [7, 4]), favorites: [], removedAt: ["a": days(5)])
        #expect(stats == [ListeningStats(trackID: "a", wholeListens: [days(4)])])
        // Without a removal nothing changes.
        #expect(ListeningStats.from(events("a", daysAgo: [7, 6]), favorites: []).first?.wholeListens.count == 2)
    }

    @Test func aRemovedSongIsPlannedAgainOnlyFromListensAfterTheRemoval() {
        #expect(planned(events("a", daysAgo: [8, 7, 6, 4, 3])).isEmpty, "two listens since the removal aren't enough")
        #expect(planned(events("a", daysAgo: [8, 7, 6, 4, 3, 2])) == ["a"], "three listens since the removal: the normal rule")
        #expect(planned(events("a", daysAgo: [7, 6]), favorites: ["a"]).isEmpty, "a favorite still needs a listen since")
        #expect(planned(events("a", daysAgo: [7, 6, 4]), favorites: ["a"]) == ["a"], "a favorite needs one")
    }

    @Test func inFlightAndUnsizedSongsAreNotPlannedTwice() {
        let plan = policy.plan(stats: [stats("a", listens: 2), stats("b", listens: 2)], pinned: [], cached: [], inFlight: ["a"],
                               limit: 1_000, now: now) { $0 == "b" ? nil : 100 }
        #expect(plan.download.isEmpty)
    }

    @Test func commitTimeEvictionTakesOnlyLessUsefulSongs() {
        let cached = [CachedEntry(trackID: "low", bytes: 100, lastUsed: days(1)), CachedEntry(trackID: "high", bytes: 100, lastUsed: days(1))]
        let scores = ["low": 0.5, "high": 3.0]
        #expect(policy.makeRoom(needed: 100, score: 2, cached: cached, scores: scores, pinned: [], limit: 250) == ["low"])
        #expect(policy.makeRoom(needed: 100, score: 2, cached: cached, scores: scores, pinned: [], limit: 300) == [])
        #expect(policy.makeRoom(needed: 200, score: 2, cached: cached, scores: scores, pinned: [], limit: 250) == nil,
                "would need to evict a more useful song")
    }

    @Test func sizeEstimates() {
        let estimate: Int64? = SmartCachePolicy.estimatedBytes(duration: 100, bitRate: 256_000)
        #expect(estimate == Int64(3_312_384))  // 100 s × 32 kB/s × 1.03 + 16 KiB
        #expect(SmartCachePolicy.estimatedBytes(duration: nil, bitRate: 256_000) == nil)
    }
}

@Suite("Smart Cache in the download manager", .serialized)
struct SmartCacheManagerTests {
    typealias H = DownloadHarness

    /// Listens as the app records them: into the shared history, then the manager is told.
    private func listen(_ manager: DownloadManager, _ id: String, times: Int, at date: Date, store: LibraryStore) async throws {
        for _ in 0..<times {
            let event = ListenEvent(trackID: id, kind: .meaningful, date: date, heardAll: true)
            try await store.writer.recordListen(event, reportPlay: false)
            await manager.listened(event)
        }
    }

    private func cachedIDs(_ h: H) async throws -> Set<String> {
        Set(try await h.snapshot().cached.map(\.track.id))
    }

    /// A request made while a re-plan runs used to be dropped: the plan had already read the
    /// history, and nothing planned again until the next listen, favorite or network change.
    @Test func aRequestMadeWhileARePlanRunsIsPlannedAfterIt() async throws {
        let h = try H()
        try await h.seed()
        // Called from inside the plan (its `now()`), once: asks for another plan while this
        // one runs, then records the listen that makes song 5 eligible.
        let duringPlan = Mutex<(@Sendable () -> Void)?>(nil)
        let asked = Mutex<Task<Void, Never>?>(nil)
        var configuration = DownloadManager.Configuration()
        configuration.smartCacheDebounce = .milliseconds(100)
        // Two listens are enough here: the second one is the request made during the plan.
        configuration.smartCache.minimumListens = 2
        let date = h.now
        let manager = try DownloadManager(
            store: h.store, location: h.location, transport: h.transport, verifier: h.verifier, configuration: configuration,
            now: {
                let fire = duringPlan.withLock { hook -> (@Sendable () -> Void)? in
                    defer { hook = nil }
                    return hook
                }
                fire?()
                return date
            }
        )
        try await manager.start(settings: h.settings, network: .metered)
        await manager.setSource(FakeDownloadSource())
        await manager.idle()

        let first = ListenEvent(trackID: H.track(5), kind: .meaningful, date: date, heardAll: true)
        let second = ListenEvent(trackID: H.track(5), kind: .meaningful, date: date.addingTimeInterval(-60), heardAll: true)
        try await h.store.writer.recordListen(first, reportPlay: false)
        let store = h.store
        let (fired, fire) = AsyncStream.makeStream(of: Void.self)
        duringPlan.withLock { hook in
            hook = {
                asked.withLock { task in
                    task = Task {
                        await manager.listened(second)
                        try? await store.writer.recordListen(second, reportPlay: false)
                    }
                }
                fire.yield()
                fire.finish()
            }
        }
        await manager.listened(first)
        for await _ in fired {}
        let request = asked.withLock { $0 }
        await request?.value
        await manager.idle()

        #expect(try await h.snapshot().jobs.map(\.track.id) == [H.track(5)], "the request made during the plan was dropped")
    }

    @Test func repeatedListensFillTheCacheOnWiFiOnlyAt256kAAC() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started(network: .metered)
        try await listen(manager, H.track(5), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await Task.sleep(for: .milliseconds(30))
        #expect(h.transport.audioRequests.isEmpty, "Wi-Fi only by default")
        #expect(try await h.snapshot().jobs.map(\.track.id) == [H.track(5)])

        h.transport.script(H.track(5), [.file(FakeDownloadTransport.m4a, contentType: "audio/mp4")])
        await manager.setNetwork(.unmetered)
        try await h.eventually { try await cachedIDs(h) == [H.track(5)] }
        let request = try #require(h.transport.requests(for: H.track(5)).first)
        #expect(request.allowsMeteredNetwork == false, "URLSession itself refuses cellular for cache transfers")
        #expect(request.request.url?.lastPathComponent == "stream.m4a")
        let snapshot = try await h.snapshot()
        #expect(snapshot.cached.first?.quality == .aac256)
        #expect(snapshot.files[H.track(5)]?.hasPrefix("SmartCache/") == true)
        #expect(snapshot.usage.cachedSongs == 1)
        #expect(snapshot.songs.isEmpty, "cached songs aren't manual downloads")
    }

    @Test func oneListenIsNotEnoughButAFavoriteWithOneIs() async throws {
        let h = try H()
        try await h.seed()
        try await h.store.writer.replaceFavorites([H.track(6)])
        let manager = try await h.started()
        try await listen(manager, H.track(5), times: 1, at: h.now, store: h.store)
        try await listen(manager, H.track(6), times: 1, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually { try await cachedIDs(h) == [H.track(6)] }
        await manager.idle()
        #expect(try await cachedIDs(h) == [H.track(6)])
    }

    @Test func turningSmartCacheOffStopsNewFilesButKeepsExistingOnes() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await listen(manager, H.track(5), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually { try await cachedIDs(h) == [H.track(5)] }
        let file = try await h.fileURL(H.track(5), .cache)

        var off = h.settings
        off.smartCacheEnabled = false
        await manager.apply(off)
        try await listen(manager, H.track(6), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await Task.sleep(for: .milliseconds(40))
        #expect(h.transport.requests(for: H.track(6)).isEmpty)
        #expect(try await h.snapshot().jobs.isEmpty)
        #expect(h.exists(file), "existing cache files stay")
        #expect(try await cachedIDs(h) == [H.track(5)])
    }

    @Test func evictionNeverTouchesPinnedFiles() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .album, itemID: H.album))
        try await listen(manager, H.track(5), times: 3, at: h.now, store: h.store)
        try await listen(manager, H.track(6), times: 3, at: h.now, store: h.store)
        // Pinned songs listened to a lot are still not cached or evicted.
        try await listen(manager, H.track(1), times: 5, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually { try await cachedIDs(h) == [H.track(5), H.track(6)] }
        await manager.idle()
        let pinnedFiles = try await (1...4).asyncMap { try await h.fileURL(H.track($0), .pinned) }
        #expect(pinnedFiles.allSatisfy(h.exists))

        // The user shrinks the cache to nothing.
        var tiny = h.settings
        tiny.smartCacheLimit = 0
        await manager.apply(tiny)
        try await h.eventually { try await cachedIDs(h).isEmpty }
        await manager.idle()
        #expect(pinnedFiles.allSatisfy(h.exists), "pinned files untouched")
        #expect(try await h.snapshot().songs.count == 4)
        #expect(h.location.files(in: .cache, scope: h.scope).isEmpty)
    }

    /// At commit time a cache file larger than planned only displaces less useful songs.
    @Test(arguments: [(listens: 3, cached: "5"), (listens: 6, cached: "6")])
    func aNewCacheFileOnlyDisplacesLessUsefulOnes(listens: Int, cached: String) async throws {
        let h = try H()
        try await h.seed()
        // Room for song 6's estimate (240 s at 256 kbps ≈ 7.93 MB) next to song 5's small
        // file, but not for the 7.999 MB file the "server" sends.
        h.settings.smartCacheLimit = 8_000_000
        h.transport.script(H.track(6), [.file(FakeDownloadTransport.flac + Data(repeating: 0, count: 7_997_000))])
        let manager = try await h.started()
        try await listen(manager, H.track(5), times: 4, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually { try await cachedIDs(h) == [H.track(5)] }
        await manager.idle()
        try await listen(manager, H.track(6), times: listens, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        await h.eventually { !h.transport.requests(for: H.track(6)).isEmpty }
        await manager.idle()
        #expect(try await cachedIDs(h) == [H.track(Int(cached)!)])
        #expect(try await h.snapshot().usage.cachedAudio <= 8_000_000)
    }

    @Test func pinningACachedSongMovesItWhenTheQualityMatches() async throws {
        let h = try H()
        try await h.seed()
        h.settings.downloadQuality = .aac256
        let manager = try await h.started()
        try await listen(manager, H.track(5), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually { try await cachedIDs(h) == [H.track(5)] }
        await manager.idle()
        let requests = h.transport.requests(for: H.track(5)).count

        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(5)))
        let snapshot = try await h.snapshot()
        #expect(snapshot.files[H.track(5)]?.hasPrefix("Pinned/") == true)
        #expect(snapshot.cached.isEmpty)
        #expect(h.transport.requests(for: H.track(5)).count == requests, "moved, not downloaded again")
        #expect(h.location.files(in: .cache, scope: h.scope).isEmpty)
    }

    @Test func aPinnedDownloadSupersedesTheCachedCopy() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await listen(manager, H.track(5), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually { try await cachedIDs(h) == [H.track(5)] }
        let cachedFile = try await h.fileURL(H.track(5), .cache)
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(5)))
        try await h.eventually { try await h.snapshot().files[H.track(5)]?.hasPrefix("Pinned/") == true }
        #expect(try await cachedIDs(h).isEmpty)
        #expect(!h.exists(cachedFile))
    }

    /// Phase 06: the history is kept longer (smart playlists), Smart Cache still looks at 90 days.
    @Test func listeningHistoryOlderThanNinetyDaysIsIgnoredButKept() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await listen(manager, H.track(5), times: 3, at: h.now.addingTimeInterval(-100 * 86_400), store: h.store)
        await manager.evaluateSmartCacheNow()
        let db = try DownloadDatabase(url: h.directory.location.databaseURL(for: h.scope))
        #expect(try db.listenEvents(since: .distantPast).count == 3)
        #expect(try await cachedIDs(h).isEmpty)
    }

    // MARK: - Removal by the user (Phase 29)

    /// A started manager with songs 5 and 6 cached from three whole listens each.
    private func cachedFiveAndSix(_ h: H) async throws -> DownloadManager {
        let manager = try await h.started()
        try await listen(manager, H.track(5), times: 3, at: h.now, store: h.store)
        try await listen(manager, H.track(6), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually("5 and 6 cached") { try await cachedIDs(h) == [H.track(5), H.track(6)] }
        await manager.idle()
        return manager
    }

    private func removals(_ h: H) throws -> Set<String> {
        Set(try DownloadDatabase(url: h.directory.location.databaseURL(for: h.scope)).smartCacheRemovals().keys)
    }

    @Test func aSongRemovedFromSmartCacheIsDeletedAndDoesNotComeBackByItself() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await cachedFiveAndSix(h)
        let removed = try await h.fileURL(H.track(5), .cache)
        let kept = try await h.fileURL(H.track(6), .cache)
        let before = try await h.snapshot().usage
        let requests = h.transport.requests(for: H.track(5)).count

        try await manager.removeFromSmartCache([H.track(5)])
        var snapshot = try await h.snapshot()
        #expect(snapshot.cached.map(\.track.id) == [H.track(6)])
        #expect(!h.exists(removed), "its file is deleted")
        #expect(h.exists(kept))
        #expect(snapshot.usage.cachedSongs == 1)
        #expect(snapshot.usage.cachedAudio < before.cachedAudio, "the storage numbers shrink with it")

        // The re-plan the removal asks for, and another: its two listens would qualify it again.
        await manager.idle()
        await manager.evaluateSmartCacheNow()
        await manager.idle()
        snapshot = try await h.snapshot()
        #expect(snapshot.cached.map(\.track.id) == [H.track(6)], "it came straight back")
        #expect(snapshot.jobs.isEmpty)
        #expect(h.transport.requests(for: H.track(5)).count == requests, "it was downloaded again")
        #expect(h.location.files(in: .cache, scope: h.scope).count == 1)
    }

    @Test func aRemovedSongIsCachedAgainOnceItWasPlayedAgain() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await cachedFiveAndSix(h)
        try await manager.removeFromSmartCache([H.track(5)])
        await manager.idle()

        h.advance(days: 1)
        try await listen(manager, H.track(5), times: 2, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        await manager.idle()
        #expect(try await cachedIDs(h) == [H.track(6)], "two listens since the removal aren't enough")
        #expect(try await h.snapshot().jobs.isEmpty)

        try await listen(manager, H.track(5), times: 1, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually("cached again") { try await cachedIDs(h) == [H.track(5), H.track(6)] }
    }

    @Test func downloadingARemovedSongByHandEndsTheRule() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await cachedFiveAndSix(h)
        try await manager.removeFromSmartCache([H.track(5)])
        await manager.idle()
        #expect(try removals(h) == [H.track(5)])

        let song = DownloadCollection(kind: .song, itemID: H.track(5))
        try await manager.download(song)
        try await h.eventually("pinned") { try await h.fileURL(H.track(5), .pinned) != nil }
        await manager.idle()
        #expect(try removals(h).isEmpty, "pinning it ended the rule")

        // No longer pinned: its listens count as they did before the removal.
        try await manager.remove(song)
        await manager.evaluateSmartCacheNow()
        try await h.eventually("cached again") { try await cachedIDs(h) == [H.track(5), H.track(6)] }
    }

    @Test func removingFromSmartCacheTouchesNeitherPinnedFilesNorSongsThatAreNotCached() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .album, itemID: H.album))
        try await listen(manager, H.track(5), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually("5 cached") { try await cachedIDs(h) == [H.track(5)] }
        try await h.eventually("album pinned") { try await h.snapshot().songs.count == 4 }
        await manager.idle()
        let pinned = try await h.fileURL(H.track(1), .pinned)

        // Song 1 is a download, song 6 isn't on the device at all.
        try await manager.removeFromSmartCache([H.track(1), H.track(6)])
        await manager.idle()
        #expect(h.exists(pinned))
        #expect(try await h.snapshot().songs.count == 4)
        #expect(try await cachedIDs(h) == [H.track(5)])
        #expect(try removals(h).isEmpty, "nothing was removed, so nothing is remembered")

        try await listen(manager, H.track(6), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually("6 cached as usual") { try await cachedIDs(h) == [H.track(5), H.track(6)] }
    }

    @Test func clearingSmartCacheRemovesEveryCachedSongAndNothingComesBackFromOldListens() async throws {
        let h = try H()
        try await h.seed()
        let seven = H.track(7)
        try await h.store.writer.upsert([TrackRecord(id: seven, title: "Song 7", artistName: "Other", duration: 240, container: "mp3")])
        let manager = try await cachedFiveAndSix(h)
        try await manager.download(DownloadCollection(kind: .album, itemID: H.album))
        try await h.eventually("album pinned") { try await h.snapshot().songs.count == 4 }
        await manager.idle()
        let pinned = try await (1...4).asyncMap { try await h.fileURL(H.track($0), .pinned) }
        // A third song qualifies by its listens but was never planned: nothing is pending
        // (`idle`), and the manager isn't told about these listens.
        for _ in 0..<3 {
            try await h.store.writer.recordListen(ListenEvent(trackID: seven, kind: .meaningful, date: h.now, heardAll: true), reportPlay: false)
        }

        try await manager.clearSmartCache()
        await manager.idle()
        await manager.evaluateSmartCacheNow()
        await manager.idle()
        var snapshot = try await h.snapshot()
        #expect(snapshot.cached.isEmpty)
        #expect(snapshot.jobs.isEmpty, "something was planned again from listens made before the clearing")
        #expect(snapshot.usage.cachedAudio == 0 && snapshot.usage.cachedSongs == 0)
        #expect(h.location.files(in: .cache, scope: h.scope).isEmpty)
        #expect(h.transport.requests(for: seven).isEmpty, "a song listened to before the clearing was cached after it")
        #expect(pinned.allSatisfy(h.exists), "downloads are untouched")
        #expect(snapshot.songs.count == 4)

        // The cache fills again from what is played afterwards.
        h.advance(days: 1)
        try await listen(manager, seven, times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually("7 cached from new listens") { try await cachedIDs(h) == [seven] }
        snapshot = try await h.snapshot()
        #expect(snapshot.songs.count == 4)
    }

    @Test func clearingSmartCacheStopsTheCacheDownloadsOnTheirWay() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(6), [.hang])
        let manager = try await h.started()
        try await listen(manager, H.track(5), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually("5 cached") { try await cachedIDs(h) == [H.track(5)] }
        try await listen(manager, H.track(6), times: 3, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        await h.eventually("6 is being cached") { !h.transport.hangingKeys.isEmpty }

        try await manager.clearSmartCache()
        await h.eventually("its transfer is cancelled") { !h.transport.cancelled.isEmpty }
        // Without the cancel the transfer would hang for good, and `idle` with it.
        try #require(!h.transport.cancelled.isEmpty)
        await manager.idle()
        await manager.evaluateSmartCacheNow()
        await manager.idle()
        let snapshot = try await h.snapshot()
        #expect(snapshot.cached.isEmpty)
        #expect(snapshot.jobs.isEmpty, "the cache download on its way was left, or planned again")
        #expect(h.transport.requests(for: H.track(6)).count == 1)
        #expect(h.location.files(in: .cache, scope: h.scope).isEmpty)
    }

    @Test func aRemovalIsForgottenOnceTheHistoryBeforeItIsTooOldToCount() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await cachedFiveAndSix(h)
        try await manager.removeFromSmartCache([H.track(5)])
        await manager.idle()
        #expect(try removals(h) == [H.track(5)])

        h.advance(days: 89)
        await manager.evaluateSmartCacheNow()
        #expect(try removals(h) == [H.track(5)])
        h.advance(days: 2)
        await manager.evaluateSmartCacheNow()
        #expect(try removals(h).isEmpty, "Smart Cache reads 90 days of history: an older removal changes nothing")
        #expect(try await cachedIDs(h) == [H.track(6)], "nothing else was touched")
    }

    /// Listens from half a song count for Home and the play counts, never for Smart Cache
    /// (the user's rule, Phase 29 round 1).
    @Test func listensThatAreNotWholeNeverFillTheCache() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        for _ in 0..<6 {
            let event = ListenEvent(trackID: H.track(5), kind: .meaningful, date: h.now)
            try await h.store.writer.recordListen(event, reportPlay: false)
            await manager.listened(event)
        }
        try await listen(manager, H.track(6), times: 2, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        await manager.idle()
        #expect(try await h.snapshot().jobs.isEmpty)
        #expect(try await cachedIDs(h).isEmpty, "six half listens, or two whole ones, cached a song")
        #expect(h.transport.audioRequests.isEmpty)

        try await listen(manager, H.track(6), times: 1, at: h.now, store: h.store)
        await manager.evaluateSmartCacheNow()
        try await h.eventually("the third whole listen") { try await cachedIDs(h) == [H.track(6)] }
    }

    @Test func anOlderDatabaseGetsTheNewTableAndColumnAndKeepsItsDownloadsAndHistory() async throws {
        let directory = try TemporaryDirectory()
        let scope = H.scope
        try directory.location.prepare(for: scope)
        let url = directory.location.databaseURL(for: scope)
        do {
            // As Phase 16–26 left it: schema v5 with a download, a cached song and its listens.
            let v5 = try SQLiteConnection(url: url)
            for migration in LibrarySchema.migrations where migration.version <= 5 {
                try v5.execute(migration.sql)
            }
            try v5.setUserVersion(5)
            for n in [1, 5] {
                try v5.run("INSERT INTO track(id, title, sort_name, artist_name) VALUES(?, 'Song', 'Song', 'Artist')", [.text(H.track(n))])
            }
            try v5.run("INSERT INTO download_collection(kind, item_id, requested_at) VALUES('song', ?, 1)", [.text(H.track(1))])
            try v5.run("INSERT INTO download_pin(track_id, kind, item_id) VALUES(?, 'song', ?)", [.text(H.track(1)), .text(H.track(1))])
            try v5.run("""
                INSERT INTO download_file(track_id, partition, relative_path, byte_count, quality, completed_at)
                VALUES(?, 'pinned', 'Pinned/s/u/one.flac', 10, 'original', 1), (?, 'cache', 'SmartCache/s/u/five.m4a', 20, 'aac256', 1)
                """, [.text(H.track(1)), .text(H.track(5))])
            try v5.run("INSERT INTO listen_event(track_id, kind, at) VALUES(?, 'meaningful', 1)", [.text(H.track(5))])
        }
        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try SQLiteConnection(url: url).userVersion == LibrarySchema.currentVersion)
        #expect(LibrarySchema.migrations.map(\.version).prefix(7) == [1, 2, 3, 4, 5, 6, 7], "append-only")
        let snapshot = try await store.reader.downloadsSnapshot()
        #expect(snapshot.songs.map(\.id) == [H.track(1)])
        #expect(snapshot.cached.map(\.track.id) == [H.track(5)])
        #expect(snapshot.files == [H.track(1): "Pinned/s/u/one.flac", H.track(5): "SmartCache/s/u/five.m4a"], "paths byte for byte")
        let db = try DownloadDatabase(url: url)
        #expect(try db.smartCacheRemovals().isEmpty)
        // A listen from before the update is kept, but nobody knows whether it was whole.
        let old = try db.listenEvents(since: .distantPast)
        #expect(old.count == 1 && old[0].kind == .meaningful && old[0].heardAll == false)
        // New listens say so.
        let date = Date(timeIntervalSince1970: 100)
        try await store.writer.recordListen(ListenEvent(trackID: H.track(5), kind: .meaningful, date: date, heardAll: true), reportPlay: false)
        try await store.writer.recordListen(ListenEvent(trackID: H.track(5), kind: .meaningful, date: date.addingTimeInterval(1)), reportPlay: false)
        #expect(try db.listenEvents(since: .distantPast).map(\.heardAll) == [false, true, false])
    }
}

@Suite("Audio quality selection")
struct AudioQualityTests {
    let alias = ServerAlias(url: URL(string: "https://music.example.com")!, allowsInsecureHTTP: false)
    let api = JellyfinAPI(transport: URLSessionTransport(), identity: ClientIdentity(device: "Test", deviceID: "dev", version: "1"))

    func track(_ container: String?) -> Track {
        Track(id: FakeLibraryServer.hex("tr", 1), title: "T", artistName: "A", albumID: nil, albumTitle: nil, trackNumber: 1,
              discNumber: 1, duration: .seconds(200), container: container)
    }

    func query(_ url: URL?) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    @Test func downloadsUseTheOriginalWhenItPlaysAndASingleM4AOtherwise() throws {
        let source = JellyfinDownloadSource(api: api, alias: alias, token: "secret-token", userID: "u", serverID: "s")
        let original = try source.audioRequest(for: track("flac"), quality: .original, forceTranscode: false)
        #expect(original.request.url?.path() == "/Audio/\(FakeLibraryServer.hex("tr", 1))/stream")
        #expect(query(original.request.url)["static"] == "true")
        #expect(!original.isTranscode && original.quality == .original)
        #expect(original.expectedDuration == 200)

        let ogg = try source.audioRequest(for: track("ogg"), quality: .original, forceTranscode: false)
        #expect(ogg.request.url?.lastPathComponent == "stream.m4a")
        #expect(query(ogg.request.url)["audioCodec"] == "aac")
        #expect(query(ogg.request.url)["audioBitRate"] == "256000")
        #expect(query(ogg.request.url)["playSessionId"]?.count == 32)
        #expect(ogg.isTranscode && ogg.quality == .aac256)

        let small = try source.audioRequest(for: track("flac"), quality: .aac128, forceTranscode: false)
        #expect(query(small.request.url)["audioBitRate"] == "128000")
        #expect(small.quality == .aac128)

        let forced = try source.audioRequest(for: track("flac"), quality: .original, forceTranscode: true)
        #expect(forced.request.url?.lastPathComponent == "stream.m4a")

        for request in [original, ogg, small, forced] {
            let url = try #require(request.request.url).absoluteString
            #expect(!url.contains("secret-token"), "the token is only in the header")
            #expect(!url.lowercased().contains("m3u8") && !url.contains("transcodingProtocol"))
            #expect(request.request.value(forHTTPHeaderField: "Authorization")?.contains("secret-token") == true)
        }
        #expect(throws: (any Error).self) {
            try source.audioRequest(for: Track(id: "../x", title: "", artistName: "", albumID: nil, albumTitle: nil, trackNumber: nil,
                                               discNumber: nil, duration: nil), quality: .original, forceTranscode: false)
        }
    }

    @Test func streamingFollowsTheNetworkQuality() throws {
        let client = JellyfinStreamClient(api: api, alias: alias, token: "t", serverIdentifier: "s")
        let wifi = try client.source(for: track("flac"), startAt: 0, forceTranscode: false, quality: .original)
        #expect(wifi.delivery == .direct)
        let cellular = try client.source(for: track("flac"), startAt: 0, forceTranscode: false, quality: .aac128)
        #expect(cellular.url.lastPathComponent == "stream.aac")
        #expect(query(cellular.url)["audioBitRate"] == "128000")
        #expect(cellular.delivery == .transcode(startSeconds: 0))
        #expect(cellular.bitRate == 128_000, "Now Playing shows the real bit rate")
        #expect(wifi.bitRate == nil)
        let legacy = try client.source(for: track("ogg"), startAt: 0, forceTranscode: false)
        #expect(query(legacy.url)["audioBitRate"] == "256000")
    }

    @Test func defaultsMatchTheRequirements() throws {
        let settings = DownloadSettings()
        #expect(settings.wifiStreamingQuality == .original)
        #expect(settings.cellularStreamingQuality == .aac128)
        #expect(settings.downloadQuality == .original)
        #expect(settings.smartCacheQuality == .aac256)
        #expect(settings.smartCacheLimit == 2_000_000_000)
        #expect(settings.smartCacheEnabled && settings.smartCacheWiFiOnly)
        #expect(settings.artworkCacheLimit == 500_000_000)
        #expect(settings.streamingQuality(onExpensiveNetwork: true) == .aac128)
        #expect(settings.streamingQuality(onExpensiveNetwork: false) == .original)
        #expect(settings.quality(for: .cache) == .aac256)
        // Settings saved by an older version (fewer keys) still load.
        let old = try JSONDecoder().decode(DownloadSettings.self, from: Data(#"{"smartCacheEnabled":false,"downloadQuality":"bogus"}"#.utf8))
        #expect(!old.smartCacheEnabled)
        #expect(old.downloadQuality == .original)
        #expect(old.smartCacheLimit == 2_000_000_000)
    }
}

extension Sequence {
    func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var result: [T] = []
        for element in self { result.append(try await transform(element)) }
        return result
    }
}
