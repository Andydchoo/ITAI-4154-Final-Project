import Foundation

/// One copy of a song in a playlist, as the user saw it: the song, which copy (0 = first),
/// and how many copies the playlist had then. Edits name entries this way rather than by
/// `PlaylistItemId`, because entry IDs are the server's and may change, or (Jellyfin 12.1)
/// be shared by every copy of a song; they're looked up again right before each request.
public struct EntryRef: Codable, Hashable, Sendable {
    public var trackID: String
    public var occurrence: Int
    public var copies: Int

    public init(trackID: String, occurrence: Int, copies: Int) {
        self.trackID = trackID
        self.occurrence = occurrence
        self.copies = copies
    }

    /// The reference to the entry at `index` of `trackIDs`.
    public init(at index: Int, in trackIDs: [String]) {
        let trackID = trackIDs[index]
        self.init(
            trackID: trackID,
            occurrence: trackIDs[..<index].count { $0 == trackID },
            copies: trackIDs.count { $0 == trackID }
        )
    }

    /// Its index in `trackIDs`, nil if that list doesn't have this copy (or has a different
    /// number of copies, which makes "which copy" ambiguous).
    public func index(in trackIDs: [String]) -> Int? {
        let positions = trackIDs.indices.filter { trackIDs[$0] == trackID }
        guard positions.count == copies, positions.indices.contains(occurrence) else { return nil }
        return positions[occurrence]
    }
}

/// A change to a Jellyfin playlist, kept until the server confirmed it.
public enum PlaylistEdit: Codable, Hashable, Sendable {
    /// Appends songs (duplicates allowed, as on the server).
    case add(trackIDs: [String])
    /// Removes one copy.
    case remove(EntryRef)
    /// Removes every copy of a song. No longer created (one copy can be removed now); kept
    /// so edits saved by earlier builds still load and replay.
    case removeAll(trackID: String)
    /// Moves one copy to right after `after` (nil: to the top). `after` is resolved in the
    /// list without the moving entry.
    case move(EntryRef, after: EntryRef?)
    case rename(from: String, to: String)
}

/// Why an edit wasn't applied. The edit stays visible until the user discards or retries it.
public enum PlaylistConflict: String, Codable, Sendable {
    /// The playlist changed on the server so that the edit's songs can't be found as they were.
    case changedOnServer
    /// No longer produced (copies are rebuilt instead); kept so conflicts saved by earlier
    /// builds still load. "Try Again" plans them afresh.
    case sharedEntryIDs
    /// The server refused: this account may not edit the playlist.
    case notPermitted
    /// The playlist no longer exists on the server.
    case playlistGone
    /// The playlist was renamed elsewhere meanwhile.
    case renamedElsewhere
    /// The server accepted the request, but the playlist read back afterwards doesn't show it.
    case notApplied
    /// Removing the copies of a song and adding them back couldn't be finished (the playlist
    /// changed elsewhere meanwhile, or the server didn't add a copy back), so some copies of
    /// that song may be missing on the server now. "Try Again" resumes it.
    case interrupted
}

/// What the playlist looked like when a request went out: decides, after an uncertain
/// outcome (e.g. the connection dropped), whether the request already took effect.
public struct PlaylistAttempt: Codable, Equatable, Sendable {
    /// Copies of each affected song before the request.
    public var copiesBefore: [String: Int]
    /// Set while an edit is carried out as several requests (copies with a shared entry ID):
    /// where it started and where it ends, so it resumes after a crash or a lost connection.
    public var rebuild: PlaylistRebuild?

    public init(copiesBefore: [String: Int] = [:], rebuild: PlaylistRebuild? = nil) {
        self.copiesBefore = copiesBefore
        self.rebuild = rebuild
    }
}

/// A request to the server for one edit, with entry IDs taken from a fresh listing.
public enum PlaylistRequest: Equatable, Sendable {
    case add(trackIDs: [String])
    /// One copy of a song at `position` of the server's whole list (`PlaylistSnapshot.itemIDs`,
    /// which also counts entries this account can't see).
    case insert(trackID: String, position: Int)
    case remove(entryIDs: [String])
    /// `newIndex`: the entry's final index (Jellyfin's `Move/{newIndex}`).
    case move(entryID: String, newIndex: Int)
    case rename(String)
}

/// A playlist as the server has it now.
public struct PlaylistSnapshot: Equatable, Sendable {
    public var name: String
    /// The entries this account can see, in order.
    public var entries: [PlaylistEntryRecord]
    /// Every item of the playlist in order, including items this account can't see
    /// (Jellyfin's `GET /Playlists/{id}` → `ItemIds`). Nil when not read.
    public var itemIDs: [String]?

    public init(name: String, entries: [PlaylistEntryRecord], itemIDs: [String]? = nil) {
        self.name = name
        self.entries = entries
        self.itemIDs = itemIDs
    }

    var trackIDs: [String] { entries.map(\.trackID) }

    /// Jellyfin 12.1: an entry's ID is its song's ID, so the copies of a song share it.
    var entryIDsAreSongIDs: Bool { entries.contains { $0.entryID == $0.trackID } }

    func uses(_ entryID: String) -> Int { entries.count { $0.entryID == entryID } }
}

/// One edit carried out as several requests, for a song whose copies share one entry ID
/// (Jellyfin 12.1, where removing an entry removes every copy and a move takes the first):
/// every copy of the song is removed, then the copies that stay are added back one at a
/// time at their positions. The next request is always derived from the playlist as read
/// back from the server, so the same rules resume an interrupted rebuild.
public struct PlaylistRebuild: Codable, Equatable, Sendable {
    public var trackID: String
    /// The songs this account saw before the first request.
    public var before: [String]
    /// ... and when it's done.
    public var target: [String]

    public init(trackID: String, before: [String], target: [String]) {
        self.trackID = trackID
        self.before = before
        self.target = target
    }

    public enum Step: Equatable, Sendable {
        case send(PlaylistRequest)
        case done
        case conflict(PlaylistConflict)
    }

    /// The next request, given the playlist as it is now.
    public func next(in playlist: PlaylistSnapshot) -> Step {
        let ids = playlist.trackIDs
        if ids == target { return .done }
        if ids == before {
            var entryIDs: [String] = []
            for entry in playlist.entries where entry.trackID == trackID && !entryIDs.contains(entry.entryID) {
                entryIDs.append(entry.entryID)
            }
            // An entry ID that also names another song's entry would remove that one too.
            if playlist.entries.contains(where: { $0.trackID != trackID && entryIDs.contains($0.entryID) }) {
                return .conflict(.changedOnServer)
            }
            return .send(.remove(entryIDs: entryIDs))
        }
        guard let copies = copiesBack(in: ids) else {
            // Neither where it started nor on the way: changed elsewhere meanwhile.
            let started = ids.count { $0 == trackID } != before.count { $0 == trackID }
            return .conflict(started ? .interrupted : .changedOnServer)
        }
        // Add copy number `copies` (0-based) after the entry that precedes it in the target;
        // everything before it in the target is on the server already, in the same order.
        let index = target.indices.filter { target[$0] == trackID }[copies]
        guard index > 0 else { return .send(.insert(trackID: trackID, position: 0)) }
        // The server counts positions over all its items, including ones this account
        // can't see, which never share a song with the visible ones.
        let all = playlist.itemIDs ?? ids
        let visible = Set(before + target)
        let positions = all.indices.filter { visible.contains(all[$0]) }
        guard positions.map({ all[$0] }) == ids else { return .conflict(.changedOnServer) }
        return .send(.insert(trackID: trackID, position: positions[index - 1] + 1))
    }

    /// How many copies are back, if `ids` is a step of this rebuild after the removal: the
    /// target with only its first copies of the song.
    func copiesBack(in ids: [String]) -> Int? {
        let count = ids.count { $0 == trackID }
        guard count < target.count(where: { $0 == trackID }) else { return nil }
        var seen = 0
        let step = target.filter { id in
            guard id == trackID else { return true }
            seen += 1
            return seen <= count
        }
        return step == ids ? count : nil
    }

    /// What the user sees while it's under way: the target, as long as the server's list is
    /// a step of it (copies not back yet show as unsent). Nil otherwise.
    func shown(over entries: [PlaylistEditing.ShownEntry]) -> [PlaylistEditing.ShownEntry]? {
        let ids = entries.map(\.trackID)
        guard ids == before || ids == target || copiesBack(in: ids) != nil else { return nil }
        var others = entries.filter { $0.trackID != trackID }.makeIterator()
        var copies = entries.filter { $0.trackID == trackID }.makeIterator()
        return target.map { id in
            if id == trackID { return copies.next() ?? PlaylistEditing.ShownEntry(trackID: id, entryID: nil) }
            return others.next() ?? PlaylistEditing.ShownEntry(trackID: id, entryID: nil)
        }
    }
}

/// Pure rules for replaying playlist edits safely. Every request is planned against the
/// playlist as just fetched from the server, and checked against it again afterwards; an
/// edit that can't be matched to the current playlist becomes a conflict instead of being
/// applied somewhere else.
enum PlaylistEditing {
    enum Plan: Equatable, Sendable {
        case send(PlaylistRequest, PlaylistAttempt)
        /// Several requests (`PlaylistRebuild`), for copies that share an entry ID.
        case rebuild(PlaylistRebuild)
        /// Already true on the server (e.g. the copy was removed elsewhere too).
        case done
        case conflict(PlaylistConflict)
    }

    /// `rebuildMoves`: carry a move out as a rebuild even where a single Move request looks
    /// safe (after the server didn't apply one).
    static func plan(_ edit: PlaylistEdit, against playlist: PlaylistSnapshot, rebuildMoves: Bool = false) -> Plan {
        let ids = playlist.trackIDs
        switch edit {
        case .add(let trackIDs):
            guard !trackIDs.isEmpty else { return .done }
            return .send(.add(trackIDs: trackIDs), PlaylistAttempt(copiesBefore: copies(of: trackIDs, in: ids)))

        case .remove(let ref):
            let count = ids.count { $0 == ref.trackID }
            if count == 0 { return .done }
            guard let index = ref.index(in: ids) else { return .conflict(.changedOnServer) }
            let entryID = playlist.entries[index].entryID
            if playlist.uses(entryID) > 1 {
                // Removing the shared ID would remove every copy: rebuild.
                var target = ids
                target.remove(at: index)
                return .rebuild(PlaylistRebuild(trackID: ref.trackID, before: ids, target: target))
            }
            return .send(.remove(entryIDs: [entryID]), PlaylistAttempt(copiesBefore: [ref.trackID: count]))

        case .removeAll(let trackID):
            let entries = playlist.entries.filter { $0.trackID == trackID }
            guard !entries.isEmpty else { return .done }
            var entryIDs: [String] = []
            for entry in entries where !entryIDs.contains(entry.entryID) { entryIDs.append(entry.entryID) }
            // An entry ID that also names another song's entry would remove that one too.
            if playlist.entries.contains(where: { $0.trackID != trackID && entryIDs.contains($0.entryID) }) {
                return .conflict(.changedOnServer)
            }
            return .send(.remove(entryIDs: entryIDs), PlaylistAttempt(copiesBefore: [trackID: entries.count]))

        case .move(let ref, let after):
            guard let from = ref.index(in: ids) else { return .conflict(.changedOnServer) }
            var rest = ids
            rest.remove(at: from)
            let target: Int
            if let after {
                guard let anchor = after.index(in: rest) else { return .conflict(.changedOnServer) }
                target = anchor + 1
            } else {
                target = 0
            }
            if target == from { return .done }
            if !rebuildMoves, singleMoveFits(from: from, to: target, in: playlist) {
                return .send(.move(entryID: playlist.entries[from].entryID, newIndex: target), PlaylistAttempt())
            }
            rest.insert(ref.trackID, at: target)
            return .rebuild(PlaylistRebuild(trackID: ref.trackID, before: ids, target: rest))

        case .rename(let from, let to):
            if playlist.name == to { return .done }
            guard playlist.name == from else { return .conflict(.renamedElsewhere) }
            return .send(.rename(to), PlaylistAttempt())
        }
    }

    /// Whether one `Move/{to}` request moves the entry at `from` to `to`. Its entry ID must be
    /// its own. Jellyfin 12.1 (entry ID = song ID) also finds the new neighbor by its ID (the
    /// first copy of that song) and counts positions over entries this account can't see,
    /// so there the neighbor must have one copy and nothing may be hidden.
    static func singleMoveFits(from: Int, to: Int, in playlist: PlaylistSnapshot) -> Bool {
        guard playlist.uses(playlist.entries[from].entryID) == 1 else { return false }
        guard playlist.entryIDsAreSongIDs else { return true }
        let neighbor = playlist.entries[max(to - 1, 0)]
        return playlist.uses(neighbor.entryID) == 1 && (playlist.itemIDs ?? playlist.trackIDs) == playlist.trackIDs
    }

    /// Whether `playlist` (fetched after a request) shows `edit` as done.
    static func isApplied(_ edit: PlaylistEdit, attempt: PlaylistAttempt, in playlist: PlaylistSnapshot) -> Bool {
        let ids = playlist.trackIDs
        if let rebuild = attempt.rebuild { return ids == rebuild.target }
        switch edit {
        case .add(let trackIDs):
            var expected = attempt.copiesBefore
            for id in trackIDs { expected[id, default: 0] += 1 }
            return expected.allSatisfy { id, count in ids.count { $0 == id } == count }
        case .remove(let ref):
            guard let before = attempt.copiesBefore[ref.trackID] else { return false }
            return ids.count { $0 == ref.trackID } == before - 1
        case .removeAll(let trackID):
            return !ids.contains(trackID)
        case .move(let ref, let after):
            guard let position = ref.index(in: ids) else { return false }
            var rest = ids
            rest.remove(at: position)
            guard let after else { return position == 0 }
            return after.index(in: rest).map { $0 + 1 == position } ?? false
        case .rename(_, let to):
            return playlist.name == to
        }
    }

    /// One entry of a playlist as shown on this device: the server's entry, or a song added
    /// here that the server doesn't have yet (`pending`).
    struct ShownEntry: Hashable, Sendable {
        var trackID: String
        /// The server's `PlaylistItemId`; nil for songs added here and not yet sent.
        var entryID: String?

        init(trackID: String, entryID: String?) {
            self.trackID = trackID
            self.entryID = entryID
        }
    }

    /// `entries` with an unconfirmed edit applied; a rebuild under way shows its target.
    static func apply(_ edit: PlaylistEdit, attempt: PlaylistAttempt?, to entries: [ShownEntry]) -> [ShownEntry]? {
        if let shown = attempt?.rebuild?.shown(over: entries) { return shown }
        return apply(edit, to: entries)
    }

    /// `entries` with `edit` applied, for display before the server confirms it. Nil when
    /// the edit doesn't fit the list (it is shown as not applied then).
    static func apply(_ edit: PlaylistEdit, to entries: [ShownEntry]) -> [ShownEntry]? {
        let ids = entries.map(\.trackID)
        var result = entries
        switch edit {
        case .add(let trackIDs):
            result += trackIDs.map { ShownEntry(trackID: $0, entryID: nil) }
        case .remove(let ref):
            guard let index = ref.index(in: ids) else { return nil }
            result.remove(at: index)
        case .removeAll(let trackID):
            guard ids.contains(trackID) else { return nil }
            result.removeAll { $0.trackID == trackID }
        case .move(let ref, let after):
            guard let from = ref.index(in: ids) else { return nil }
            let moving = result.remove(at: from)
            let target: Int
            if let after {
                guard let anchor = after.index(in: result.map(\.trackID)) else { return nil }
                target = anchor + 1
            } else {
                target = 0
            }
            result.insert(moving, at: target)
        case .rename:
            break
        }
        return result
    }

    /// The edit that moves the entry at `from` so that it ends up at index `to` of the result.
    static func move(from: Int, to: Int, in trackIDs: [String]) -> PlaylistEdit? {
        guard trackIDs.indices.contains(from), trackIDs.indices.contains(to), from != to else { return nil }
        let ref = EntryRef(at: from, in: trackIDs)
        var rest = trackIDs
        rest.remove(at: from)
        let after = to == 0 ? nil : EntryRef(at: to - 1, in: rest)
        return .move(ref, after: after)
    }

    private static func copies(of trackIDs: [String], in ids: [String]) -> [String: Int] {
        var result: [String: Int] = [:]
        for id in Set(trackIDs) { result[id] = ids.count { $0 == id } }
        return result
    }
}
