import Foundation

/// A playlist as shown on this device: the server's version with the edits made here and
/// not confirmed yet applied on top.
public struct PlaylistContents: Equatable, Sendable {
    public struct Row: Identifiable, Hashable, Sendable {
        /// The song and which copy of it (stable while other songs are added, removed or
        /// moved, and from before an edit to after the server confirmed it, so the list
        /// doesn't redraw rows that didn't change).
        public let id: String
        public let track: Track
        /// Added here; the server doesn't have it yet.
        public let isPending: Bool
        /// Copies of this song in the playlist.
        public let copies: Int
        /// Which copy this is (0 = first).
        public let occurrence: Int
        /// Index in the whole playlist (`trackIDs`).
        let position: Int
    }

    public var playlist: Playlist
    /// Songs that are in the library, in playlist order.
    public private(set) var rows: [Row]
    /// Unconfirmed edits (waiting for the server, or a connection).
    public var pendingCount: Int
    /// Edits that couldn't be applied, oldest first.
    public var conflicts: [PlaylistConflict]
    /// Nil until the server was asked (online, when the playlist is opened).
    public var access: PlaylistAccess?
    /// Every entry as shown, including songs missing from the library (edits count copies
    /// over the whole playlist, as the server does).
    private(set) var entries: [PlaylistEditing.ShownEntry]
    /// The library's songs among them.
    private var library: [String: Track]

    var trackIDs: [String] { entries.map(\.trackID) }
    public var tracks: [Track] { rows.map(\.track) }

    /// Whether adding `tracks` should ask first: a single song that the playlist already
    /// shows. Several songs at once (an album) are added without asking.
    public func alreadyHolds(_ tracks: [Track]) -> Bool {
        guard tracks.count == 1, let track = tracks.first else { return false }
        return rows.contains { $0.track.id == track.id }
    }
    public var canEdit: Bool { access?.canEdit ?? false }

    init(playlist: Playlist, entries: [PlaylistEditing.ShownEntry], library: [String: Track], pendingCount: Int,
         conflicts: [PlaylistConflict], access: PlaylistAccess?) {
        self.playlist = Playlist(id: playlist.id, name: playlist.name, trackCount: entries.count, imageTag: playlist.imageTag)
        self.entries = entries
        self.library = library
        self.pendingCount = pendingCount
        self.conflicts = conflicts
        self.access = access
        rows = Self.rows(entries, library)
    }

    /// One row per entry whose song is in the library; linear in the playlist's length.
    private static func rows(_ entries: [PlaylistEditing.ShownEntry], _ library: [String: Track]) -> [Row] {
        var copies: [String: Int] = [:]
        for entry in entries { copies[entry.trackID, default: 0] += 1 }
        var seen: [String: Int] = [:]
        var rows: [Row] = []
        rows.reserveCapacity(entries.count)
        for (position, entry) in entries.enumerated() {
            let occurrence = seen[entry.trackID, default: 0]
            seen[entry.trackID] = occurrence + 1
            guard let track = library[entry.trackID] else { continue }
            rows.append(Row(id: "\(entry.trackID)#\(occurrence)", track: track, isPending: entry.entryID == nil,
                            copies: copies[entry.trackID, default: 1], occurrence: occurrence, position: position))
        }
        return rows
    }

    /// The edit that moves row `from` so it ends at row index `to`, and the playlist as it
    /// looks with it. Nil if nothing would move.
    public func moving(from: Int, to: Int) -> (edit: PlaylistEdit, result: PlaylistContents)? {
        guard rows.indices.contains(from), rows.indices.contains(to), from != to else { return nil }
        var reordered = rows
        reordered.insert(reordered.remove(at: from), at: to)
        let full = rows[from].position
        var rest = trackIDs
        rest.remove(at: full)
        let after: EntryRef? = to == 0 ? nil : {
            let anchor = reordered[to - 1].position
            return EntryRef(at: anchor > full ? anchor - 1 : anchor, in: rest)
        }()
        return applying(.move(EntryRef(at: full, in: trackIDs), after: after))
    }

    /// The edit that removes this copy (only this one), and the playlist without it.
    public func removing(_ row: Row) -> (edit: PlaylistEdit, result: PlaylistContents)? {
        guard entries.indices.contains(row.position), entries[row.position].trackID == row.track.id else { return nil }
        return applying(.remove(EntryRef(at: row.position, in: trackIDs)))
    }

    private func applying(_ edit: PlaylistEdit) -> (edit: PlaylistEdit, result: PlaylistContents)? {
        guard let shown = PlaylistEditing.apply(edit, to: entries) else { return nil }
        let result = PlaylistContents(playlist: playlist, entries: shown, library: library, pendingCount: pendingCount + 1,
                                      conflicts: conflicts, access: access)
        return (edit, result)
    }
}

/// What the Home tab shows besides Recently Added.
public struct HomeContent: Equatable, Sendable {
    public struct SmartPlaylistSummary: Identifiable, Equatable, Sendable {
        public var kind: SmartPlaylistKind
        public var count: Int
        /// A song for the tile's artwork.
        public var cover: Track?
        public var id: SmartPlaylistKind { kind }
    }

    /// The songs listened to last (the Smart Playlist of that name, cut to a shelf).
    public var recentlyPlayed: [Track] = []
    public var heavyRotation: [Album] = []
    /// A few songs of each recommended album (`ListeningInsights.recommendedSongs`).
    public var recommended: [Track] = []
    /// The newest favorites (a few).
    public var favorites: [Track] = []
    public var favoriteCount = 0
    public var smartPlaylists: [SmartPlaylistSummary] = []
    /// Whether anything has been listened to on this device yet.
    public var hasHistory = false

    public init() {}
}

/// Why a playlist change couldn't be made.
public enum PlaylistActionError: Error, Equatable, Sendable {
    /// Needs a connection (create, delete).
    case offline
    /// Not this account's to change.
    case notPermitted
    case failed(String)
}
