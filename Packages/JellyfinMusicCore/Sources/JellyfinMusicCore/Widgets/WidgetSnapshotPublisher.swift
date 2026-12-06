// The app sees the shared widget types through this package, so it links one product.
@_exported import JellyfinMusicShared
import CryptoKit
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

extension LibraryScope {
    /// The opaque ID widgets and deep links carry instead of the server and user IDs.
    public var widgetID: WidgetScopeID { WidgetScopeID(serverID: serverID, userID: userID) }
}

/// What the widget snapshot is made from: the playback coordinator's state at one moment.
public struct WidgetPlaybackState: Equatable, Sendable {
    public var scope: LibraryScope?
    public var track: Track?
    public var source: QueueSource?
    public var isPlaying: Bool
    public var elapsed: Double
    public var duration: Double?

    public init(scope: LibraryScope?, track: Track?, source: QueueSource?, isPlaying: Bool,
                elapsed: Double, duration: Double?) {
        self.scope = scope
        self.track = track
        self.source = source
        self.isPlaying = isPlaying
        self.elapsed = elapsed
        self.duration = duration
    }
}

extension PlaybackCoordinator {
    public var widgetState: WidgetPlaybackState {
        WidgetPlaybackState(scope: scope, track: current?.track, source: queue.source,
                            isPlaying: wantsToPlay, elapsed: elapsed, duration: duration)
    }

    /// iOS may launch the app in the background just for the button, before any view
    /// activated the account: the saved queue is restored first (paused), then the command
    /// runs. Previous restarts a song past its first seconds, as in the app. Unlike the
    /// in-app buttons, a skip from a widget always starts playing, also after a force-quit;
    /// next at the end of the queue does nothing.
    public func perform(_ command: WidgetCommand, scope: LibraryScope?) async {
        await activate(scope: scope)
        switch command {
        case .togglePlayPause:
            togglePlayPause()
        case .next:
            guard canSkipForward else { return }
            next()
            if !wantsToPlay { play() }
        case .previous:
            guard canSkipBack else { return }
            previous()
            if !wantsToPlay { play() }
        }
    }
}

extension WidgetSnapshot {
    /// Only display text, the play state, the opaque scope and deep links; never a URL other
    /// than `finmusic://`, a token or a raw ID of the server or user.
    public init(_ state: WidgetPlaybackState, artwork: String?, at date: Date) {
        let scope = state.scope?.widgetID
        let nowPlaying = state.scope == nil ? nil : state.track.map { track in
            NowPlaying(
                title: track.title, artist: track.artistName, album: track.albumTitle,
                isPlaying: state.isPlaying, elapsed: max(0, state.elapsed), duration: state.duration,
                artwork: artwork, playingFrom: scope.flatMap { Self.playingFrom(state.source, scope: $0) }
            )
        }
        self.init(updatedAt: date, scope: scope, nowPlaying: nowPlaying)
    }

    /// Albums and playlists, with a link; the library's songs, search text and Downloads
    /// sections aren't shown.
    static func playingFrom(_ source: QueueSource?, scope: WidgetScopeID) -> PlayingFrom? {
        guard let source, let id = source.id, DeepLink.isItemID(id) else { return nil }
        switch source.kind {
        case .album: return PlayingFrom(name: source.name, link: .album(id: id, scope: scope))
        case .playlist: return PlayingFrom(name: source.name, link: .playlist(id: id, scope: scope))
        case .songs, .search, .downloads: return nil
        }
    }
}

/// The widget's artwork: a small JPEG named after a hash of the item and its image tag.
enum WidgetArtwork {
    /// Larger than the medium widget's artwork at 3× (about 90 pt), and a few tens of KB.
    static let maxPixelSize = 300

    static func name(for item: ArtworkItem, scope: LibraryScope) -> String? {
        guard let tag = item.tag else { return nil }
        let digest = SHA256.hash(data: Data("\(scope.serverID)\n\(item.itemID)\n\(tag)".utf8))
        return "Artwork-" + digest.prefix(8).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    /// Downsampled and re-encoded, so no metadata of the original file is kept. Call it off
    /// the main thread.
    static func thumbnail(from data: Data, maxPixelSize: Int = maxPixelSize) -> Data? {
        guard let image = ArtworkDecoder.image(from: data, maxPixelSize: maxPixelSize) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// Keeps the widget snapshot in step with playback: writes only meaningful changes (see
/// `WidgetSnapshot.differsMeaningfully`), one write at a time with bursts coalesced, off the
/// main thread, then asks WidgetKit to reload. The artwork thumbnail is made once per cover.
@MainActor
public final class WidgetSnapshotPublisher {
    private let store: WidgetSnapshotStore
    private let artworkData: @MainActor (Track) async -> Data?
    private let reload: @MainActor () -> Void
    private let now: @MainActor () -> Date
    private var desired: WidgetPlaybackState?
    private var desiredRevision = 0
    private var written: WidgetSnapshot?
    /// The cover that couldn't be loaded, and the connection revision it was tried with.
    private var failedArtwork: (name: String, revision: Int)?
    /// One write at a time; a state published while one runs is written after it.
    private let writes = CoalescingTask()
    /// Set when the app is being terminated: nothing is written after the final snapshot.
    private var isTerminating = false
    /// Writes so far (tests).
    public private(set) var writeCount = 0
    private static let logger = Logger.finMusic("widget")

    /// - Parameters:
    ///   - artworkData: the cover's bytes (pinned, cached or from the server), nil if unavailable.
    ///   - reload: asks WidgetKit to reload the widgets' timelines.
    public init(store: WidgetSnapshotStore, artworkData: @escaping @MainActor (Track) async -> Data?,
                reload: @escaping @MainActor () -> Void, now: @escaping @MainActor () -> Date = { Date() }) {
        self.store = store
        self.artworkData = artworkData
        self.reload = reload
        self.now = now
        if case .snapshot(let snapshot) = store.read() {
            written = snapshot
        }
    }

    /// Records the new state; the write (if any) follows shortly. `revision` is the
    /// coordinator's connection revision: a cover that failed is tried again when it changes.
    public func publish(_ state: WidgetPlaybackState, revision: Int = 0) {
        desired = state
        desiredRevision = revision
        writes.schedule { [weak self] in await self?.writeDesired() }
    }

    /// Waits until the latest state is written (or found unchanged).
    public func flush() async {
        await writes.wait()
    }

    /// The app is about to be terminated, e.g. swiped away in the app switcher while it plays
    /// in the background: the music stops, and when the app opens again it restores the song
    /// paused. Writes that paused state at once, on this thread (nothing runs after the
    /// notification returns), with the thumbnail already on disk, and reloads the widgets.
    /// Without this, a widget would show the song as playing until it turns stale.
    public func appWillTerminate(_ state: WidgetPlaybackState) {
        isTerminating = true
        desired = nil
        var state = state
        state.isPlaying = false
        let name = state.scope.flatMap { scope in state.track.flatMap { WidgetArtwork.name(for: $0.artwork, scope: scope) } }
        let snapshot = WidgetSnapshot(state, artwork: name.flatMap { store.hasArtwork($0) ? $0 : nil }, at: now())
        guard snapshot.differsMeaningfully(from: written) else { return }
        do {
            try store.write(snapshot)
            written = snapshot
            writeCount += 1
            reload()
        } catch {
            Self.logger.error("Widget snapshot not written at termination: \(Redactor.describe(error), privacy: .public)")
        }
    }

    private func writeDesired() async {
        guard let state = desired else { return }
        desired = nil
        await write(state, revision: desiredRevision)
    }

    private func write(_ state: WidgetPlaybackState, revision: Int) async {
        let name = state.scope.flatMap { scope in state.track.flatMap { WidgetArtwork.name(for: $0.artwork, scope: scope) } }
        var artwork: Data?
        var shownName = name
        if let name, let track = state.track, written?.nowPlaying?.artwork != name, !store.hasArtwork(name) {
            if let failed = failedArtwork, failed.name == name, failed.revision == revision {
                shownName = nil
            } else if let data = await artworkData(track), let thumbnail = await Self.thumbnail(data) {
                artwork = thumbnail
                failedArtwork = nil
            } else {
                failedArtwork = (name, revision)
                shownName = nil
            }
        }
        let snapshot = WidgetSnapshot(state, artwork: shownName, at: now())
        guard !isTerminating, snapshot.differsMeaningfully(from: written) else { return }
        do {
            try await Self.write(snapshot, artwork: artwork, to: store)
            written = snapshot
            writeCount += 1
            reload()
        } catch {
            Self.logger.error("Widget snapshot not written: \(Redactor.describe(error), privacy: .public)")
        }
    }

    @concurrent
    private static func thumbnail(_ data: Data) async -> Data? {
        WidgetArtwork.thumbnail(from: data)
    }

    @concurrent
    private static func write(_ snapshot: WidgetSnapshot, artwork: Data?, to store: WidgetSnapshotStore) async throws {
        try store.write(snapshot, artwork: artwork)
    }
}
