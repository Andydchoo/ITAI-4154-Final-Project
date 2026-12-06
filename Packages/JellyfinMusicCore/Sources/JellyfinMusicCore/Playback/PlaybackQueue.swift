import Foundation

public enum RepeatMode: String, Codable, Sendable, CaseIterable {
    case off, all, one

    /// The order the repeat button cycles through.
    public var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}

/// One entry of the queue. `id` identifies the entry, so the same song can be queued twice.
public struct QueueItem: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let track: Track

    public init(id: UUID = UUID(), track: Track) {
        self.id = id
        self.track = track
    }
}

/// Where the queue came from, shown as "Playing from …" in Now Playing and saved with the
/// queue. Names are display text only, never used in paths or URLs.
public struct QueueSource: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case album, playlist
        /// The library's song list.
        case songs
        /// A search result; `name` is the search text.
        case search
        /// The Downloads tab; `name` is its section (e.g. "Downloaded Songs").
        case downloads
    }

    public let kind: Kind
    /// Album title, playlist name or search text.
    public let name: String?
    /// Album or playlist ID.
    public let id: String?

    public init(kind: Kind, name: String?, id: String? = nil) {
        self.kind = kind
        self.name = name
        self.id = id
    }

    public static func album(id: String, title: String?) -> QueueSource { QueueSource(kind: .album, name: title, id: id) }
    public static func playlist(id: String, name: String) -> QueueSource { QueueSource(kind: .playlist, name: name, id: id) }
    public static let songs = QueueSource(kind: .songs, name: nil)
    public static func search(_ text: String) -> QueueSource { QueueSource(kind: .search, name: text) }
    public static func downloads(_ section: String) -> QueueSource { QueueSource(kind: .downloads, name: section) }
}

/// Smart Shuffle state, saved with the queue so the shuffled order survives a relaunch.
public struct ShuffleState: Codable, Equatable, Sendable {
    public var seed: UInt64
    /// Song IDs in the order before shuffling (album or playlist order), to go back to it
    /// when shuffle is turned off.
    public var originalOrder: [String]
    /// Cycles started after the first one (repeat all); each is shuffled with its own seed.
    public var cycle: Int
    /// The first entry of the current cycle. Entries before it are the previous cycle's.
    public var cycleStart: UUID?

    public init(seed: UInt64, originalOrder: [String], cycle: Int = 0, cycleStart: UUID? = nil) {
        self.seed = seed
        self.originalOrder = originalOrder
        self.cycle = cycle
        self.cycleStart = cycleStart
    }
}

/// The app's play queue: an ordered list of entries, the current one and the repeat mode.
/// A pure value type, so every mutation is unit-testable; the playback coordinator owns it
/// and mirrors only a short look-ahead window into the player engine.
///
/// Order is the order the user chose (album order, playlist order, manual edits), or a
/// Smart Shuffle order (`SmartShuffle`). With shuffle on:
/// - songs the user queued by hand (Play Next, Add to Queue) stay right after the current
///   song, in their order; only the others are shuffled;
/// - with repeat all, reaching the last song appends the next cycle, shuffled again with
///   the songs just heard placed last, so no song repeats before every song played once;
/// - turning shuffle off continues in the original order from the current song.
public struct PlaybackQueue: Codable, Equatable, Sendable {
    public private(set) var items: [QueueItem] = []
    /// Nil exactly when the queue is empty.
    public private(set) var currentIndex: Int?
    /// Repeat all or one drops the autoplayed entries first (`dropAutoplayForRepeat`).
    public var repeatMode: RepeatMode = .off {
        didSet {
            if repeatMode != .off { dropAutoplayForRepeat() }
            prepareNextCycleIfNeeded()
        }
    }
    /// What the queue was started from; kept when songs are added or removed later, nil
    /// for an empty queue. Optional, so queues saved before it existed still load.
    public private(set) var source: QueueSource?
    /// Nil when shuffle is off. Optional in saved queues (older ones have none).
    public private(set) var shuffle: ShuffleState?
    /// Entries queued by hand (Play Next, Add to Queue), which shuffling leaves in place.
    public private(set) var manualEntryIDs: Set<UUID> = []
    /// Entries the app added by itself after the user's own songs (autoplay). The upcoming
    /// ones are always one block at the very end of `items`; a current or past one keeps its
    /// mark until it leaves the queue. Optional in saved queues (older ones have none).
    public private(set) var autoplayEntryIDs: Set<UUID> = []

    public init() {}

    public init(tracks: [Track], startAt index: Int = 0, repeatMode: RepeatMode = .off, source: QueueSource? = nil) {
        self.repeatMode = repeatMode
        replace(with: tracks, startAt: index, source: source)
    }

    public var isEmpty: Bool { items.isEmpty }

    public var current: QueueItem? {
        currentIndex.map { items[$0] }
    }

    /// Entries after the current one, in order (what "Up Next" shows).
    public var upNext: ArraySlice<QueueItem> {
        guard let currentIndex else { return [] }
        return items[(currentIndex + 1)...]
    }

    /// Entries before the current one.
    public var history: ArraySlice<QueueItem> {
        guard let currentIndex else { return [] }
        return items[..<currentIndex]
    }

    /// The upcoming autoplayed entries: the block at the end of the queue (empty if none).
    public var upcomingAutoplay: ArraySlice<QueueItem> {
        guard let start = autoplayStart else { return [] }
        return items[start...]
    }

    /// Up Next without the autoplayed entries: the user's own upcoming songs.
    public var ownUpNext: ArraySlice<QueueItem> {
        guard let currentIndex, let start = autoplayStart else { return [] }
        return items[(currentIndex + 1)..<start]
    }

    /// The song of the last entry that isn't autoplayed: the seed for picking similar songs.
    public var lastOwnTrack: Track? {
        items.last { !autoplayEntryIDs.contains($0.id) }?.track
    }

    /// Where the upcoming autoplay block starts (`items.count` when there is none); nil for
    /// an empty queue.
    private var autoplayStart: Int? {
        guard let currentIndex else { return nil }
        var start = items.count
        while start > currentIndex + 1, autoplayEntryIDs.contains(items[start - 1].id) {
            start -= 1
        }
        return start
    }

    // MARK: - Editing

    /// Replaces the whole queue, e.g. "play this album from song 3". Shuffle turns off.
    public mutating func replace(with tracks: [Track], startAt index: Int = 0, source: QueueSource? = nil) {
        items = tracks.map { QueueItem(track: $0) }
        currentIndex = items.isEmpty ? nil : min(max(index, 0), items.count - 1)
        self.source = items.isEmpty ? nil : source
        shuffle = nil
        manualEntryIDs = []
        autoplayEntryIDs = []
    }

    /// Replaces the whole queue with `tracks` in a Smart Shuffle order and starts at its
    /// first song. `recent` are songs heard lately (oldest first), placed last.
    public mutating func replaceShuffled(with tracks: [Track], seed: UInt64, recent: [String] = [], source: QueueSource? = nil) {
        let ordered = SmartShuffle.order(tracks.map { QueueItem(track: $0) }, seed: seed, recent: recent)
        items = ordered
        currentIndex = ordered.isEmpty ? nil : 0
        self.source = ordered.isEmpty ? nil : source
        manualEntryIDs = []
        autoplayEntryIDs = []
        shuffle = ordered.isEmpty ? nil : ShuffleState(seed: seed, originalOrder: tracks.map(\.id), cycleStart: ordered.first?.id)
        prepareNextCycleIfNeeded()
    }

    /// Turns Smart Shuffle on or off; the current song keeps playing.
    /// - On: the songs queued by hand stay next, then every other song of the queue follows
    ///   in a Smart Shuffle order (`recent` and the current song placed last).
    /// - Off: the songs queued by hand stay next, then the queue continues in the original
    ///   order after the current song (songs before it in that order become history).
    ///
    /// Autoplayed entries take no part in either order: the upcoming ones stay last, in their
    /// order. Turning shuffle on drops the autoplayed entries already heard (they would
    /// otherwise be shuffled in with the user's songs); turning it off keeps them as history,
    /// right before the current song. A current autoplayed song stays current; turning shuffle
    /// off then puts every own song of the cycle in history, since autoplay comes after them.
    public mutating func setShuffle(_ on: Bool, seed: UInt64, recent: [String] = []) {
        guard on != (shuffle != nil), let current else { return }
        let manualUpcoming = upNext.filter { manualEntryIDs.contains($0.id) }
        let manualIDs = Set(manualUpcoming.map(\.id))
        let autoplayUpcoming = Array(upcomingAutoplay)
        if on {
            let own = items.filter { !autoplayEntryIDs.contains($0.id) }
            let pool = own.filter { $0.id != current.id && !manualIDs.contains($0.id) }
            let shuffled = SmartShuffle.order(pool, seed: seed, recent: recent + [current.track.id])
            shuffle = ShuffleState(seed: seed, originalOrder: own.map(\.track.id), cycleStart: current.id)
            items = [current] + manualUpcoming + shuffled + autoplayUpcoming
            currentIndex = 0
            settleAutoplay()
            prepareNextCycleIfNeeded()
        } else {
            guard let state = shuffle else { return }
            // Only the current cycle: earlier cycles hold the same songs again.
            let start = state.cycleStart.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
            let cycle = items[min(start, currentIndex ?? 0)...]
            var rank: [String: Int] = [:]
            for (index, id) in state.originalOrder.enumerated() where rank[id] == nil { rank[id] = index }
            let heardAutoplay = cycle.prefix { $0.id != current.id }.filter { autoplayEntryIDs.contains($0.id) }
            let others = cycle.enumerated()
                .filter { $0.element.id != current.id && !manualIDs.contains($0.element.id) && !autoplayEntryIDs.contains($0.element.id) }
                .sorted { (rank[$0.element.track.id] ?? .max, $0.offset) < (rank[$1.element.track.id] ?? .max, $1.offset) }
                .map(\.element)
            let pivot = autoplayEntryIDs.contains(current.id) ? Int.max : rank[current.track.id]
            let before = pivot.map { pivot in others.filter { (rank[$0.track.id] ?? .max) < pivot } } ?? []
            let beforeIDs = Set(before.map(\.id))
            let after = others.filter { !beforeIDs.contains($0.id) }
            items = before + heardAutoplay + [current] + manualUpcoming + after + autoplayUpcoming
            currentIndex = before.count + heardAutoplay.count
            shuffle = nil
            settleAutoplay()
        }
    }

    /// Inserts songs right after the current one. On an empty queue the first becomes current.
    public mutating func playNext(_ tracks: [Track]) {
        let new = tracks.map { QueueItem(track: $0) }
        manualEntryIDs.formUnion(new.map(\.id))
        guard let currentIndex else {
            items = new
            self.currentIndex = new.isEmpty ? nil : 0
            return
        }
        items.insert(contentsOf: new, at: currentIndex + 1)
    }

    /// Adds songs after the user's own songs, before the upcoming autoplayed ones (at the end
    /// when there are none). On an empty queue the first becomes current.
    public mutating func append(_ tracks: [Track]) {
        let new = tracks.map { QueueItem(track: $0) }
        manualEntryIDs.formUnion(new.map(\.id))
        items.insert(contentsOf: new, at: autoplayStart ?? items.count)
        if currentIndex == nil, !items.isEmpty {
            currentIndex = 0
        }
    }

    /// Adds autoplayed songs at the end, marked as such. Autoplay never starts a queue and
    /// never runs with Repeat on, so on an empty queue or with Repeat all or one this does nothing.
    public mutating func appendAutoplay(_ tracks: [Track]) {
        guard currentIndex != nil, repeatMode == .off else { return }
        let new = tracks.map { QueueItem(track: $0) }
        autoplayEntryIDs.formUnion(new.map(\.id))
        items.append(contentsOf: new)
    }

    /// Removes the upcoming autoplayed entries; the current entry and history stay. Returns
    /// whether anything was removed.
    @discardableResult
    public mutating func removeUpcomingAutoplay() -> Bool {
        guard let start = autoplayStart, start < items.count else { return false }
        items.removeSubrange(start...)
        settleAutoplay()
        return true
    }

    /// For Repeat all or one: removes every autoplayed entry but the current one, upcoming and
    /// heard alike, and makes a current autoplayed entry an ordinary one (the user chose to
    /// repeat while it played). Setting `repeatMode` to all or one does this by itself; a
    /// second call changes nothing. Returns whether there were autoplayed entries.
    ///
    /// With shuffle on, a kept current song joins the original order (last), and a cycle that
    /// started at a removed entry starts at its first remaining one.
    @discardableResult
    public mutating func dropAutoplayForRepeat() -> Bool {
        guard let current, !autoplayEntryIDs.isEmpty else { return false }
        let start = shuffle?.cycleStart.flatMap { id in items.firstIndex { $0.id == id } }
        let cycle = start.map { items[$0...].map(\.id) } ?? []
        let dropped = autoplayEntryIDs.subtracting([current.id])
        if var state = shuffle {
            if autoplayEntryIDs.contains(current.id), !state.originalOrder.contains(current.track.id) {
                state.originalOrder.append(current.track.id)
            }
            if let id = state.cycleStart, dropped.contains(id) {
                state.cycleStart = cycle.first { !dropped.contains($0) }
            }
            shuffle = state
        }
        items.removeAll { dropped.contains($0.id) }
        autoplayEntryIDs = []
        currentIndex = items.firstIndex { $0.id == current.id }
        return true
    }

    /// Removes upcoming or past entries. The current entry can't be removed (skip it instead).
    /// Returns whether anything was removed.
    @discardableResult
    public mutating func remove(_ ids: Set<UUID>) -> Bool {
        guard let current else { return false }
        let removable = ids.subtracting([current.id])
        let before = items.count
        items.removeAll { removable.contains($0.id) }
        manualEntryIDs.subtract(removable)
        autoplayEntryIDs.subtract(removable)
        currentIndex = items.firstIndex { $0.id == current.id }
        return items.count != before
    }

    /// Reorders Up Next. Offsets are positions within `upNext`, as SwiftUI's `onMove` gives them.
    /// A move stays within the user's own songs or within the autoplayed ones; a move that
    /// would mix them changes nothing.
    public mutating func moveUpNext(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard let currentIndex else { return }
        var upcoming = Array(items[(currentIndex + 1)...])
        guard source.allSatisfy(upcoming.indices.contains), (0...upcoming.count).contains(destination) else { return }
        let moving = source.map { upcoming[$0] }
        let insertAt = destination - source.count(where: { $0 < destination })
        for offset in source.sorted(by: >) {
            upcoming.remove(at: offset)
        }
        upcoming.insert(contentsOf: moving, at: insertAt)
        if let first = upcoming.firstIndex(where: { autoplayEntryIDs.contains($0.id) }),
           !upcoming[first...].allSatisfy({ autoplayEntryIDs.contains($0.id) }) {
            return
        }
        items.replaceSubrange((currentIndex + 1)..., with: upcoming)
    }

    /// Removes everything after the current entry.
    public mutating func clearUpNext() {
        guard let currentIndex else { return }
        items.removeSubrange((currentIndex + 1)...)
        settleAutoplay()
    }

    public mutating func clear() {
        items = []
        currentIndex = nil
        source = nil
        shuffle = nil
        manualEntryIDs = []
        autoplayEntryIDs = []
    }

    // MARK: - Moving through the queue

    /// Makes an entry current, e.g. after tapping it in Up Next. Returns false if it isn't queued.
    @discardableResult
    public mutating func jump(to id: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        currentIndex = index
        settleAutoplay()
        prepareNextCycleIfNeeded()
        return true
    }

    /// The index that follows `index`.
    /// - Automatic advance (a song ended): repeat one stays, repeat all wraps, off stops at the end.
    /// - Manual skip: always moves to another song; wraps unless repeat is off.
    public func index(after index: Int, manual: Bool) -> Int? {
        guard items.indices.contains(index) else { return nil }
        if repeatMode == .one, !manual {
            return index
        }
        if index + 1 < items.count {
            return index + 1
        }
        return repeatMode == .off ? nil : 0
    }

    /// Moves to the next entry. Returns false at the end of the queue (repeat off).
    @discardableResult
    public mutating func advance(manual: Bool) -> Bool {
        guard let currentIndex, let next = index(after: currentIndex, manual: manual) else { return false }
        self.currentIndex = next
        settleAutoplay()
        prepareNextCycleIfNeeded()
        return true
    }

    /// Moves to the previous entry; wraps to the last one with repeat all. Returns false at
    /// the start of the queue otherwise.
    @discardableResult
    public mutating func goBack() -> Bool {
        guard let currentIndex else { return false }
        if currentIndex > 0 {
            self.currentIndex = currentIndex - 1
            settleAutoplay()
            return true
        }
        guard repeatMode != .off, items.count > 1 else { return false }
        self.currentIndex = items.count - 1
        prepareNextCycleIfNeeded()
        return true
    }

    /// The current entry followed by the next `count` entries that would play automatically,
    /// honoring repeat (repeat one repeats the current entry). This is the window the player
    /// pre-buffers; it is recomputed after every edit, skip or repeat change.
    public func window(lookAhead count: Int) -> [QueueItem] {
        guard let currentIndex else { return [] }
        var result = [items[currentIndex]]
        var index = currentIndex
        while result.count <= count, let next = self.index(after: index, manual: false) {
            result.append(items[next])
            index = next
        }
        return result
    }

    // MARK: - Shuffle cycles

    /// With shuffle and repeat all, on the last song: appends the next cycle (every song of
    /// this cycle again, shuffled with its own seed, the last few songs heard placed last)
    /// and drops the cycle before this one, so the queue holds at most two cycles.
    /// Autoplayed entries are never copied into the next cycle: it holds the user's own songs only.
    private mutating func prepareNextCycleIfNeeded() {
        guard var state = shuffle, repeatMode == .all, let currentIndex, currentIndex == items.count - 1, items.count > 1
        else { return }
        let start = state.cycleStart.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
        let ending = Array(items[min(start, currentIndex)...])
        let own = ending.filter { !autoplayEntryIDs.contains($0.id) }
        let recent = own.suffix(max(1, min(3, own.count / 2))).map(\.track.id)
        state.cycle += 1
        let seed = state.seed &+ UInt64(state.cycle) &* 0x9E37_79B9_7F4A_7C15
        let next = SmartShuffle.order(own.map { QueueItem(track: $0.track) }, seed: seed, recent: recent)
        guard !next.isEmpty else { return }
        let kept = Set(ending.map(\.id))
        manualEntryIDs = manualEntryIDs.intersection(kept)
        autoplayEntryIDs = autoplayEntryIDs.intersection(kept)
        items = ending + next
        self.currentIndex = ending.count - 1
        state.cycleStart = next.first?.id
        shuffle = state
    }

    // MARK: - Autoplay marks

    /// Keeps the autoplay marks consistent after the queue or the current entry changed:
    /// marks of entries no longer queued are dropped, and an upcoming autoplayed entry that
    /// is followed by one of the user's own entries becomes an own entry, so the upcoming
    /// autoplayed entries stay one block at the end. That un-marking happens when the current
    /// entry moves back before a song the user added while autoplay played (going back,
    /// jumping back, a Repeat-all wrap) and when a saved queue is loaded.
    private mutating func settleAutoplay() {
        guard !autoplayEntryIDs.isEmpty else { return }
        autoplayEntryIDs.formIntersection(items.map(\.id))
        guard let currentIndex,
              let lastOwn = items.lastIndex(where: { !autoplayEntryIDs.contains($0.id) }), lastOwn > currentIndex + 1
        else { return }
        autoplayEntryIDs.subtract(items[(currentIndex + 1)..<lastOwn].map(\.id))
    }

    // MARK: - Saving

    private enum CodingKeys: String, CodingKey {
        case items, currentIndex, repeatMode, source, shuffle, manualEntryIDs, autoplayEntryIDs
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decode([QueueItem].self, forKey: .items)
        currentIndex = try container.decodeIfPresent(Int.self, forKey: .currentIndex)
        repeatMode = try container.decode(RepeatMode.self, forKey: .repeatMode)
        source = try container.decodeIfPresent(QueueSource.self, forKey: .source)
        shuffle = try container.decodeIfPresent(ShuffleState.self, forKey: .shuffle)
        manualEntryIDs = try container.decodeIfPresent(Set<UUID>.self, forKey: .manualEntryIDs) ?? []
        autoplayEntryIDs = try container.decodeIfPresent(Set<UUID>.self, forKey: .autoplayEntryIDs) ?? []
        autoplayEntryIDs.subtract(manualEntryIDs)
        settleAutoplay()
        // Not written by this code, but a damaged file may hold marks with Repeat on.
        // Then the next cycle is prepared, as when Repeat is set (only for such a file).
        if repeatMode != .off, dropAutoplayForRepeat() { prepareNextCycleIfNeeded() }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        try container.encodeIfPresent(currentIndex, forKey: .currentIndex)
        try container.encode(repeatMode, forKey: .repeatMode)
        try container.encodeIfPresent(source, forKey: .source)
        try container.encodeIfPresent(shuffle, forKey: .shuffle)
        if !manualEntryIDs.isEmpty {
            try container.encode(manualEntryIDs, forKey: .manualEntryIDs)
        }
        if !autoplayEntryIDs.isEmpty {
            try container.encode(autoplayEntryIDs, forKey: .autoplayEntryIDs)
        }
    }
}
