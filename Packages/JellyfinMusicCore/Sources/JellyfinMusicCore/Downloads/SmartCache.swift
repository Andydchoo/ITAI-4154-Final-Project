import Foundation

/// One song's listening signals, as Smart Cache sees them.
public struct ListeningStats: Equatable, Sendable {
    public let trackID: String
    public var wholeListens: [Date]
    public var skips: [Date]
    public var isFavorite: Bool

    public init(trackID: String, wholeListens: [Date] = [], skips: [Date] = [], isFavorite: Bool = false) {
        self.trackID = trackID
        self.wholeListens = wholeListens
        self.skips = skips
        self.isFavorite = isFavorite
    }

    /// The history grouped by song (`ListeningHistory`), with each song's favorite flag,
    /// sorted by ID.
    ///
    /// **Only whole listens count** (`ListenEvent.heardAll`; the user's rule of Phase 29): a
    /// song heard from half is a play for Home and the play counts, but not a reason to
    /// keep it on the device. Skips count as before.
    ///
    /// `removedAt`: when the user took a song out of Smart Cache. That song's listens and
    /// skips up to that moment don't count, so only what it is played afterwards can make
    /// it eligible again (by the same rules as any song).
    public static func from(
        _ events: [ListenEvent], favorites: Set<String>, removedAt: [String: Date] = [:]
    ) -> [ListeningStats] {
        let counted = events.filter { event in
            (event.kind == .skip || event.heardAll) && (removedAt[event.trackID].map { event.date > $0 } ?? true)
        }
        return ListeningHistory.bySong(counted).map { id, song in
            ListeningStats(trackID: id, wholeListens: song.listens, skips: song.skips, isFavorite: favorites.contains(id))
        }.sorted { $0.trackID < $1.trackID }
    }
}

/// A Smart Cache file as the planner sees it.
public struct CachedEntry: Equatable, Sendable {
    public let trackID: String
    public let bytes: Int64
    public let lastUsed: Date

    public init(trackID: String, bytes: Int64, lastUsed: Date) {
        self.trackID = trackID
        self.bytes = bytes
        self.lastUsed = lastUsed
    }
}

/// Which songs Smart Cache keeps. Deterministic and pure: the same inputs give the same
/// plan, so every rule is unit-tested and each decision can be explained.
///
/// Rules (tunable proposals from the requirements, not guarantees):
/// - **A listen** here is a whole one: the song played to its end and nearly all of it was
///   heard (`ListeningStats.from`).
/// - **Eligible:** at least `minimumListens` whole listens within `window` (3 in 14 days,
///   the user's numbers), or a favorite with at least one whole listen within `favoriteWindow`.
/// - **Score:** each whole listen counts `0.5^(age / halfLife)` (recent plays weigh
///   more), plus `favoriteBonus` for favorites, minus `skipPenalty` per decayed skip.
///   Songs below `minimumScore` aren't cached.
/// - **Budget:** candidates and cached files compete by usefulness (score, then most
///   recently used, then ID) for `limit` bytes. New downloads are only planned for room
///   left over; a cached file is evicted only when the cache is over its limit, or at
///   commit time when a more useful download needs its room (`DownloadManager`).
/// - **Never pinned:** pinned songs are excluded from planning and from eviction.
public struct SmartCachePolicy: Equatable, Sendable {
    public var minimumListens = 3
    public var window: TimeInterval = 14 * 86_400
    public var favoriteWindow: TimeInterval = 90 * 86_400
    public var halfLife: TimeInterval = 14 * 86_400
    public var favoriteBonus = 1.0
    public var skipPenalty = 0.5
    public var minimumScore = 1.0
    /// History older than this is ignored (and pruned from the database).
    public var historyLimit: TimeInterval = 90 * 86_400

    public init() {}

    public func weight(of date: Date, now: Date) -> Double {
        ListeningHistory.weight(of: date, now: now, halfLife: halfLife)
    }

    public func score(_ stats: ListeningStats, now: Date) -> Double {
        let listens = stats.wholeListens.reduce(0) { $0 + weight(of: $1, now: now) }
        let skips = stats.skips.reduce(0) { $0 + weight(of: $1, now: now) }
        let favorite = stats.isFavorite && !stats.wholeListens.isEmpty ? favoriteBonus : 0
        return listens + favorite - skipPenalty * skips
    }

    public func isEligible(_ stats: ListeningStats, now: Date) -> Bool {
        let recent = stats.wholeListens.filter { now.timeIntervalSince($0) <= window }.count
        if recent >= minimumListens { return true }
        return stats.isFavorite && stats.wholeListens.contains { now.timeIntervalSince($0) <= favoriteWindow }
    }

    /// Why a song is (or isn't) cached, for the UI and the log.
    public func explain(_ stats: ListeningStats, now: Date) -> String {
        let recent = stats.wholeListens.filter { now.timeIntervalSince($0) <= window }.count
        var parts = ["\(recent) whole listen\(recent == 1 ? "" : "s") in \(Int(window / 86_400)) days"]
        if stats.isFavorite { parts.append("favorite") }
        if !stats.skips.isEmpty { parts.append("\(stats.skips.count) skip\(stats.skips.count == 1 ? "" : "s")") }
        parts.append(String(format: "score %.2f", score(stats, now: now)))
        return parts.joined(separator: ", ")
    }

    public struct Plan: Equatable, Sendable {
        /// Songs to download, most useful first.
        public var download: [String] = []
        /// Cached songs to delete now (the cache is over its limit).
        public var evict: [String] = []
        /// Scores of every song considered, for commit-time decisions.
        public var scores: [String: Double] = [:]
    }

    /// Plans Smart Cache for the current signals.
    /// - `estimatedBytes`: the expected size of a not-yet-cached song.
    /// - `inFlight`: songs already queued or downloading (they keep their place).
    public func plan(
        stats: [ListeningStats], pinned: Set<String>, cached: [CachedEntry], inFlight: Set<String>,
        limit: Int64, now: Date, estimatedBytes: (String) -> Int64?
    ) -> Plan {
        var plan = Plan()
        let statsByID = Dictionary(stats.map { ($0.trackID, $0) }, uniquingKeysWith: { a, _ in a })
        for entry in stats where !pinned.contains(entry.trackID) {
            plan.scores[entry.trackID] = score(entry, now: now)
        }

        struct Item {
            let id: String
            let bytes: Int64
            let score: Double
            let recency: Date
            let isCached: Bool
        }
        var items: [Item] = []
        let cachedIDs = Set(cached.map(\.trackID))
        for entry in cached where !pinned.contains(entry.trackID) {
            let score = statsByID[entry.trackID].map { self.score($0, now: now) } ?? 0
            let lastListen = statsByID[entry.trackID]?.wholeListens.max() ?? .distantPast
            items.append(Item(id: entry.trackID, bytes: entry.bytes, score: score, recency: max(entry.lastUsed, lastListen), isCached: true))
        }
        for entry in stats where !pinned.contains(entry.trackID) && !cachedIDs.contains(entry.trackID) {
            guard isEligible(entry, now: now) else { continue }
            let score = self.score(entry, now: now)
            guard score >= minimumScore, let bytes = estimatedBytes(entry.trackID), bytes > 0 else { continue }
            items.append(Item(id: entry.trackID, bytes: bytes, score: score,
                              recency: entry.wholeListens.max() ?? .distantPast, isCached: false))
        }
        items.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.recency != b.recency { return a.recency > b.recency }
            return a.id < b.id
        }

        // Cached files are already paid for: they're evicted only while over the limit,
        // least useful first.
        var cachedTotal = cached.filter { !pinned.contains($0.trackID) }.reduce(0) { $0 + $1.bytes }
        for item in items.reversed() where item.isCached && cachedTotal > limit {
            plan.evict.append(item.id)
            cachedTotal -= item.bytes
        }
        // New downloads take the room that is left, most useful first.
        var used = cachedTotal
        for item in items where !item.isCached && !inFlight.contains(item.id) {
            guard used + item.bytes <= limit else { continue }
            plan.download.append(item.id)
            used += item.bytes
        }
        return plan
    }

    /// Which cached files to delete so that `needed` more bytes fit in `limit`, taking only
    /// files less useful than `score`. Nil if that can't make enough room.
    public func makeRoom(
        needed: Int64, score: Double, cached: [CachedEntry], scores: [String: Double], pinned: Set<String>, limit: Int64
    ) -> [String]? {
        let candidates = cached.filter { !pinned.contains($0.trackID) }
        var total = candidates.reduce(0) { $0 + $1.bytes }
        guard total + needed > limit else { return [] }
        let ordered = candidates.sorted { a, b in
            let sa = scores[a.trackID] ?? 0, sb = scores[b.trackID] ?? 0
            if sa != sb { return sa < sb }
            if a.lastUsed != b.lastUsed { return a.lastUsed < b.lastUsed }
            return a.trackID < b.trackID
        }
        var evict: [String] = []
        for entry in ordered where total + needed > limit {
            guard (scores[entry.trackID] ?? 0) < score else { break }
            evict.append(entry.trackID)
            total -= entry.bytes
        }
        return total + needed <= limit ? evict : nil
    }

    /// Expected size of a song transcoded at `bitRate`, with a little container overhead.
    public static func estimatedBytes(duration: Double?, bitRate: Int) -> Int64? {
        guard let duration, duration > 0 else { return nil }
        return Int64((duration * Double(bitRate) / 8 * 1.03).rounded()) + 16_384
    }
}
