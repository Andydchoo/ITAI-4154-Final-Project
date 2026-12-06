import Foundation

/// One song as the player engine sees it. `id` names this player item: it stays the same
/// while the item remains in the look-ahead window, so the engine can keep its buffer.
public struct PlayerItemSpec: Identifiable, Equatable, Sendable {
    public let id: UUID
    /// The queue entry this item plays.
    public let entryID: UUID
    public let source: StreamSource
    /// Normalization volume, `0...1`, applied from the item's first sample.
    public var volume: Float
    /// Seconds to seek to before the item starts (resuming a direct stream mid-song), counted from
    /// the stream's own start; for a converted song 0, or the position inside a conversion that
    /// starts earlier, for an engine that can start inside one (`canStartInsideStream(of:)`).
    public let startPosition: Double

    public init(id: UUID = UUID(), entryID: UUID, source: StreamSource, volume: Float, startPosition: Double = 0) {
        self.id = id
        self.entryID = entryID
        self.source = source
        self.volume = volume
        self.startPosition = startPosition
    }
}

public enum PlayerEngineState: Equatable, Sendable {
    case paused
    /// The player wants to play but is waiting for data.
    case waiting
    case playing
}

/// What the engine reports. It reports only what happened by itself (an item ended or
/// failed, buffering, the system paused it), never the direct result of a command.
public enum PlayerEngineEvent: Equatable, Sendable {
    /// The previous item played to its end and this one is current now (nil: none left).
    case advanced(to: UUID?)
    /// An item can't be played. If it was the current item the engine has stopped and
    /// emptied its queue, so it never moves on to the next song by itself.
    case failed(UUID, PlaybackFailure)
    /// The item opened; `duration` in seconds if the asset knows it.
    case ready(UUID, duration: Double?)
    /// Seconds into the current item's stream, about twice a second while playing.
    case time(UUID, Double)
    case state(PlayerEngineState)
    /// The current item's transfer has just been found dead before its end (a cut while it plays,
    /// a socket error or the grace at the app's return), and a continuation can be made
    /// (`PlayerEngine.continuationPoint()`). Said once per death. Only an engine that continues
    /// transfers says it.
    case transferLost(UUID)
}

/// The audio player behind the coordinator: `OwnPlayerEngine` in the app, a fake in tests.
@MainActor
public protocol PlayerEngine: AnyObject {
    var onEvent: (@MainActor (PlayerEngineEvent) -> Void)? { get set }
    /// Makes `items` the engine's queue; `items[0]` is current. An item already in the
    /// engine (same `id`) is kept with its buffer: if `items[0]` is the engine's next item,
    /// the engine moves on to it instead of reopening it.
    func setItems(_ items: [PlayerItemSpec])
    /// Takes every item out, like `setItems([])`, before the current song is opened again
    /// after a failure. If the engine holds the whole song of item `id` (the next one, a
    /// transcode downloaded ahead), it keeps that song and returns true: the next `setItems`
    /// whose second item is the same spec plays it without asking the server again. Any
    /// other `setItems` lets it go.
    @discardableResult func removeItems(keepingDownloadOf id: UUID?) -> Bool
    func play()
    func pause()
    /// Seeks the current item; returns false if it couldn't.
    func seek(to seconds: Double) async -> Bool
    func setVolume(_ volume: Float, forItem id: UUID)
    /// The system's media services were reset: drop every item and recreate the player.
    func rebuild()
    /// The app came forward again, perhaps after iOS had suspended it: a transfer the engine
    /// keeps open (a converted song's) may have died meanwhile.
    func appBecameActive()
    /// Play or a move to another song was asked for, perhaps while the app is in the
    /// background after a suspension, where no scene comes forward: the engine checks its
    /// transfers, as `appBecameActive`.
    func checkStreams()
    /// When data of the current song last arrived from the server; nil when the engine
    /// doesn't know or the song isn't fetched (a local file). The coordinator's stall watch
    /// asks: a song that is still arriving isn't stalled.
    var lastDataAt: ContinuousClock.Instant? { get }
    /// Whether a seek to `seconds` into the current item's stream (counted as `seek(to:)` and
    /// `.time` count them: from the stream's own start, which for a converted song is its
    /// `startSeconds`) can be made in place although the item's delivery can't seek by itself
    /// (`StreamDelivery.isSeekableInPlace` false): the engine holds that part of the converted
    /// song. The coordinator asks only for such an item, and then calls `seek(to:)` instead of
    /// opening the song again. False (the default): it opens the song again at the position.
    func canSeekInPlace(to seconds: Double) -> Bool
    /// Whether the engine that would play `source` (a converted song) can start it at a position
    /// inside its stream (`PlayerItemSpec.startPosition`), so the coordinator may ask for a
    /// conversion from an earlier start (Phase 35, increment 6b: the server ignores a start in a
    /// song's last seconds). False (the default): a converted song's `startPosition` is 0.
    func canStartInsideStream(of source: StreamSource) -> Bool
    /// The current item's stream second from which a conversion could continue its transfer,
    /// non-nil only when the item is a converted song whose transfer has died before its end and
    /// the engine can join a continuation to what arrived (a little before its end, so the two
    /// overlap). Nil (the default): no continuation.
    func continuationPoint() -> Double?
    /// Joins `source` (a conversion of the current song from `startOffset` + `continuationPoint()`)
    /// to the current item's transfer, after `continuationPoint()` said one can be made. The
    /// default does nothing.
    func continueCurrent(with source: StreamSource)
}

extension PlayerEngine {
    /// Engines that download nothing ahead keep nothing.
    @discardableResult public func removeItems(keepingDownloadOf id: UUID?) -> Bool {
        setItems([])
        return false
    }

    /// Engines that keep nothing open have nothing to check.
    public func appBecameActive() {}

    /// Engines that keep nothing open have nothing to check.
    public func checkStreams() {}

    /// Engines that don't follow their transfers.
    public var lastDataAt: ContinuousClock.Instant? { nil }

    /// Engines that can't seek inside a converted song: the coordinator opens it again.
    public func canSeekInPlace(to seconds: Double) -> Bool { false }

    /// Engines that start a converted song only at its stream's start.
    public func canStartInsideStream(of source: StreamSource) -> Bool { false }

    /// Engines that don't continue transfers.
    public func continuationPoint() -> Double? { nil }

    /// Engines that don't continue transfers.
    public func continueCurrent(with source: StreamSource) {}
}

/// Where the coordinator gets stream clients for the signed-in account.
@MainActor
public protocol PlaybackSourceProvider: AnyObject {
    /// A client for `scope`. With `reverify`, the server's addresses are checked again first
    /// (`ServerId` check and session probe), e.g. after a network change.
    func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient
}
