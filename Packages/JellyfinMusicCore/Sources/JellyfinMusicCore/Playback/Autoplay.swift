import Foundation

/// What the playback coordinator asks for when the queue is about to run out (Phase 38):
/// similar songs for the user's last own song.
public struct AutoplayRequest: Sendable, Equatable {
    public let scope: LibraryScope
    /// The user's last own song (`PlaybackQueue.lastOwnTrack`).
    public let seed: Track
    /// Every track ID in the queue now: none of them may be added again.
    public let queuedTrackIDs: Set<String>
    /// True when the iPhone has no network path: only downloaded songs, no server request.
    public let downloadedOnly: Bool
    /// 0 for the first batch of this queue, then 1, 2 …: a salt for the picker.
    public let batchNumber: Int

    public init(scope: LibraryScope, seed: Track, queuedTrackIDs: Set<String>, downloadedOnly: Bool, batchNumber: Int) {
        self.scope = scope
        self.seed = seed
        self.queuedTrackIDs = queuedTrackIDs
        self.downloadedOnly = downloadedOnly
        self.batchNumber = batchNumber
    }
}

/// The songs picked for an `AutoplayRequest`, best first, and how the server's part went (for
/// the playback log).
public struct AutoplayBatch: Sendable, Equatable {
    public enum Server: Sendable, Equatable {
        case notAsked
        case answered(count: Int)
        case timedOut
        case failed
    }

    public var tracks: [Track]
    public var server: Server
    public var serverMilliseconds: Int?

    public init(tracks: [Track], server: Server, serverMilliseconds: Int? = nil) {
        self.tracks = tracks
        self.server = server
        self.serverMilliseconds = serverMilliseconds
    }
}
