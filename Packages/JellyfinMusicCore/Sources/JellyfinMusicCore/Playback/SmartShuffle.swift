import Foundation

/// SplitMix64: a small, fast generator whose output depends only on the seed. Smart Shuffle
/// uses it (and its own Fisher–Yates and unit-interval code below) so a seed gives the same
/// order on every device and Swift version; the standard library promises neither for
/// `shuffled(using:)` or `Double.random(in:using:)`.
struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in `0..<1`.
    mutating func unit() -> Double {
        Double(next() >> 11) * 0x1p-53
    }

    /// Uniform in `0..<bound`.
    mutating func index(below bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func shuffle<T>(_ array: inout [T]) {
        guard array.count > 1 else { return }
        for i in stride(from: array.count - 1, to: 0, by: -1) {
            array.swapAt(i, index(below: i + 1))
        }
    }
}

/// Smart Shuffle: a random order that feels varied rather than uniformly random.
///
/// - **Each song once:** songs are deduplicated by ID, so nothing repeats within a cycle.
/// - **Spread:** songs by the same artist are spaced evenly over the whole order, and an
///   artist's albums alternate. Then a pass places songs so that no two neighbors share an
///   artist (or an album) whenever the mix allows it; when one artist has more than half of
///   the songs, adjacent repeats are kept to the unavoidable minimum.
/// - **Recent songs last:** songs in `recent` (oldest first: e.g. just heard, or the end of
///   the previous cycle) come after all others, roughly in that order, so the songs heard
///   last are the furthest away.
/// - **Deterministic:** the same songs, recent list and seed give the same order.
///
/// This deliberately trades uniform randomness for variety (see the product requirements).
enum SmartShuffle {
    /// The order of `items`; `key` gives each item's song ID, artist and album.
    static func order<Item>(
        _ items: [Item], seed: UInt64, recent: [String] = [],
        key: (Item) -> (trackID: String, artist: String, album: String?)
    ) -> [Item] {
        var seen = Set<String>()
        var unique: [(item: Item, song: Song)] = []
        for item in items {
            let k = key(item)
            guard seen.insert(k.trackID).inserted else { continue }
            unique.append((item, Song(trackID: k.trackID, artist: Self.fold(k.artist), album: k.album.map(Self.fold))))
        }
        guard unique.count > 1 else { return unique.map(\.item) }

        var rng = SeededGenerator(seed: seed)
        // Later in `recent` = heard more recently = later in the order.
        var recency: [String: Int] = [:]
        for (rank, id) in recent.enumerated() { recency[id] = rank }
        let fresh = unique.indices.filter { recency[unique[$0].song.trackID] == nil }
        let stale = unique.indices.filter { recency[unique[$0].song.trackID] != nil }
            .sorted { recency[unique[$0].song.trackID]! < recency[unique[$1].song.trackID]! }

        let freshOrder = spread(fresh, songs: unique.map(\.song), rng: &rng)
        // Recent songs keep their recency order as the main key and are only spread within it.
        let staleOrder = stale
        let candidates = freshOrder + staleOrder
        let arranged = separate(candidates, songs: unique.map(\.song), keepTail: staleOrder.count)
        return arranged.map { unique[$0].item }
    }

    /// The order of queue entries (artist and album from each entry's song).
    static func order(_ items: [QueueItem], seed: UInt64, recent: [String] = []) -> [QueueItem] {
        order(items, seed: seed, recent: recent) { ($0.track.id, $0.track.artistName, $0.track.albumID ?? $0.track.albumTitle) }
    }

    struct Song {
        let trackID: String
        let artist: String
        let album: String?
    }

    static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Evenly spaced artists, alternating albums within each artist ("dithering"): every
    /// group of n songs gets positions (i + offset + jitter) / n with a random offset, and the
    /// merged list is sorted by position. Groups are processed in sorted key order, because
    /// dictionary order differs between processes.
    private static func spread(_ indices: [Int], songs: [Song], rng: inout SeededGenerator) -> [Int] {
        var byArtist: [String: [Int]] = [:]
        for index in indices { byArtist[songs[index].artist, default: []].append(index) }
        var artistGroups: [[Int]] = []
        for artist in byArtist.keys.sorted() {
            var byAlbum: [String: [Int]] = [:]
            for index in byArtist[artist]! { byAlbum[songs[index].album ?? "", default: []].append(index) }
            var albumGroups: [[Int]] = []
            for album in byAlbum.keys.sorted() {
                var group = byAlbum[album]!.sorted { songs[$0].trackID < songs[$1].trackID }
                rng.shuffle(&group)
                albumGroups.append(group)
            }
            artistGroups.append(dither(albumGroups, rng: &rng))
        }
        return dither(artistGroups, rng: &rng)
    }

    private static func dither(_ groups: [[Int]], rng: inout SeededGenerator) -> [Int] {
        var keyed: [(position: Double, tie: UInt64, index: Int)] = []
        for group in groups {
            let count = Double(group.count)
            let offset = rng.unit()
            for (i, index) in group.enumerated() {
                let jitter = (rng.unit() - 0.5) * 0.2
                keyed.append(((Double(i) + offset + jitter) / count, rng.next(), index))
            }
        }
        keyed.sort { $0.position != $1.position ? $0.position < $1.position : $0.tie < $1.tie }
        return keyed.map(\.index)
    }

    /// Takes songs in `candidates` order, each time the first one whose artist (and, if
    /// possible, album) differs from the previous song's. When one artist has so many songs
    /// left that skipping it now would force two of them together later, that artist goes
    /// next. The last `keepTail` candidates (recent songs) are placed after all others.
    private static func separate(_ candidates: [Int], songs: [Song], keepTail: Int) -> [Int] {
        let headCount = candidates.count - keepTail
        var result: [Int] = []
        result.reserveCapacity(candidates.count)
        var previous: Song?
        for range in [0..<headCount, headCount..<candidates.count] where !range.isEmpty {
            var arranger = Arranger(Array(candidates[range]), songs: songs)
            while let next = arranger.take(after: previous) {
                result.append(next)
                previous = songs[next]
            }
        }
        return result
    }

    /// Greedy arrangement with per-artist queues, so each step is close to O(1) even for a
    /// whole large library.
    private struct Arranger {
        let songs: [Song]
        let order: [Int]
        var taken: [Bool]
        var head = 0
        var remaining: Int
        var queues: [String: [Int]] = [:]
        var queueHeads: [String: Int] = [:]
        var counts: [String: Int] = [:]
        /// Artists by remaining count, so the most frequent one is found quickly.
        var buckets: [Int: Set<String>] = [:]
        var maxCount = 0

        init(_ order: [Int], songs: [Song]) {
            self.songs = songs
            self.order = order
            taken = Array(repeating: false, count: order.count)
            remaining = order.count
            for (position, index) in order.enumerated() {
                queues[songs[index].artist, default: []].append(position)
            }
            for (artist, positions) in queues {
                counts[artist] = positions.count
                buckets[positions.count, default: []].insert(artist)
                maxCount = max(maxCount, positions.count)
                queueHeads[artist] = 0
            }
        }

        mutating func take(after previous: Song?) -> Int? {
            guard remaining > 0 else { return nil }
            while head < order.count, taken[head] { head += 1 }
            let position: Int
            if let critical = criticalArtist(), critical != previous?.artist {
                position = firstPosition(of: critical)
            } else {
                position = firstPosition(notMatching: previous)
            }
            taken[position] = true
            remaining -= 1
            let artist = songs[order[position]].artist
            let count = counts[artist]!
            buckets[count]?.remove(artist)
            counts[artist] = count - 1
            if count > 1 { buckets[count - 1, default: []].insert(artist) }
            while maxCount > 0, buckets[maxCount]?.isEmpty ?? true { maxCount -= 1 }
            return order[position]
        }

        /// The artist that must come next: more than half of what is left. Placing anything
        /// else first would force two of its songs together later.
        private func criticalArtist() -> String? {
            guard maxCount * 2 > remaining else { return nil }
            return buckets[maxCount]?.min()
        }

        private mutating func firstPosition(of artist: String) -> Int {
            var cursor = queueHeads[artist]!
            let positions = queues[artist]!
            while taken[positions[cursor]] { cursor += 1 }
            queueHeads[artist] = cursor
            return positions[cursor]
        }

        /// First untaken song with another artist and album; else another artist; else the first.
        /// Spreading already placed other artists close by, so a short look from `head`
        /// usually finds one; otherwise the earliest song of any other artist is used (each
        /// artist's queue head is already the first untaken song of that artist).
        private mutating func firstPosition(notMatching previous: Song?) -> Int {
            guard let previous else { return head }
            guard counts[previous.artist, default: 0] < remaining else {
                // Only this artist is left: at least change albums.
                var position = head
                var looked = 0
                while position < order.count, looked < Self.window {
                    if !taken[position] {
                        looked += 1
                        if songs[order[position]].album != previous.album { return position }
                    }
                    position += 1
                }
                return head
            }
            var otherArtist: Int?
            var position = head
            var looked = 0
            while position < order.count, looked < Self.window {
                if !taken[position] {
                    looked += 1
                    let song = songs[order[position]]
                    if song.artist != previous.artist {
                        if song.album == nil || song.album != previous.album { return position }
                        if otherArtist == nil { otherArtist = position }
                    }
                }
                position += 1
            }
            if let otherArtist { return otherArtist }
            var best: Int?
            for artist in queues.keys where artist != previous.artist && counts[artist, default: 0] > 0 {
                let candidate = firstPosition(of: artist)
                if best.map({ candidate < $0 }) ?? true { best = candidate }
            }
            return best ?? head
        }

        private static let window = 16
    }
}
