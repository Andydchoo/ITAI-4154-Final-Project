import Foundation
import Observation
import os

/// Owns the play queue and drives the player engine. Main-actor isolated (not an actor)
/// because the player engine (main-actor isolated too) and the system's Now Playing and
/// remote-command APIs are main-thread oriented, and SwiftUI reads this state.
///
/// Invariants:
/// - The queue model is the truth. The engine holds only the current song plus the next
///   `lookAhead` songs, recomputed after every skip, edit and repeat change.
/// - A song that fails is never skipped: playback retries it (see `RecoveryPolicy`) and
///   otherwise pauses on it with an error, with the queue unchanged.
/// - Queue and position are saved per account, never with a URL or token.
/// - Playback never starts a library sync: alias failover goes through
///   `PlaybackSourceProvider`, not through the account model's connection state.
@MainActor
@Observable
public final class PlaybackCoordinator {
    public enum Status: Equatable, Sendable {
        /// Nothing queued.
        case idle
        case paused
        /// Opening the current song.
        case loading
        case playing
        /// Waiting for data while playing.
        case buffering
        /// Waiting to retry the current song.
        case recovering(attempt: Int, maxAttempts: Int)
        /// The iPhone has no network and the current song isn't downloaded: it plays as soon
        /// as the network returns (no retries are used up meanwhile).
        case waitingForNetwork
        /// Gave up on the current song; playback is paused on it.
        case failed(PlaybackFailure)
    }

    public static let lookAhead = 2
    /// "Previous" restarts the song instead after this many seconds.
    public static let restartThreshold: Double = 3
    /// A song's last seconds in which a converted song isn't opened at the position itself (the
    /// server answers any start in the last 5 s with the song's last 5.056 s, measured 2026-11-24):
    /// for an engine that can start inside a stream (`PlayerEngine.canStartInsideStream(of:)`) the
    /// conversion starts this long before the library's end and the item at the position in it, and
    /// no continuation is asked from in there (Phase 35, increment 6b; the user's answer of
    /// 2026-11-25, "Fix it").
    static let endZone: Double = 10

    public private(set) var scope: LibraryScope?
    public private(set) var queue = PlaybackQueue()
    public private(set) var status: Status = .idle
    /// Seconds into the current song.
    public private(set) var elapsed: Double = 0
    /// Whether the user wants music playing (what the play/pause button shows).
    public private(set) var wantsToPlay = false
    /// How the current song is delivered, once it was opened.
    public private(set) var delivery: StreamDelivery?
    /// The current song's transcode bit rate, nil for originals and local files.
    public private(set) var transcodeBitRate: Int?
    /// Changes whenever playback gets a new connection to the server (first play, a
    /// recovery with fresh alias checks). Artwork that failed to load, e.g. while the
    /// connection wasn't up yet or through an alias that went away, is requested again then.
    public private(set) var connectionRevision = 0
    /// Whether the current song is asked for at `ConnectionFallback.quality` because its tries
    /// failed for the connection (Phase 36, decision 6). It stays for that song until another one
    /// is current; the next song, and the songs opened ahead, ask for the normal quality.
    public private(set) var playsAtFallbackQuality = false
    public var normalizationEnabled: Bool {
        didSet {
            guard oldValue != normalizationEnabled else { return }
            applyVolumes()
        }
    }

    /// Called after anything the system Now Playing info shows changed: song, play state,
    /// a jump in position. Not called for the regular time updates while playing.
    @ObservationIgnored public var onNowPlayingChange: (@MainActor () -> Void)?
    /// Downloaded files, played instead of streams when present (no server needed).
    @ObservationIgnored public var localFiles: (any LocalFileResolver)?
    /// Quality of streams opened from now on (the app sets it from the network type).
    /// Playback events for problems that can't be reproduced on demand; nil records nothing.
    @ObservationIgnored public var eventLog: PlaybackEventLog?
    @ObservationIgnored public var streamQuality: AudioQuality = .original {
        didSet { if oldValue != streamQuality { eventLog?.record("quality \(streamQuality)") } }
    }
    /// A finished play that counts as a meaningful listen or a skip (Smart Cache signals).
    @ObservationIgnored public var onListen: (@MainActor (ListenEvent) -> Void)?
    /// A downloaded song started playing from its local file.
    @ObservationIgnored public var onLocalPlay: (@MainActor (String) -> Void)?
    /// Whether the iPhone has a usable network path (the app sets it from `NWPathMonitor`).
    /// Without one, a song that isn't downloaded waits for the network instead of retrying.
    @ObservationIgnored public var isNetworkAvailable = true {
        didSet {
            guard oldValue != isNetworkAvailable else { return }
            eventLog?.record(isNetworkAvailable ? "network up" : "network down")
            autoplayNetworkChanged()
        }
    }
    /// Songs heard lately, oldest first (from the listening history). Smart Shuffle places
    /// them last.
    @ObservationIgnored public var recentTrackIDs: (@MainActor () -> [String])?
    /// Seeds for Smart Shuffle; tests use fixed ones.
    @ObservationIgnored public var makeShuffleSeed: @MainActor () -> UInt64 = { UInt64.random(in: .min ... .max) }

    @ObservationIgnored private let engine: any PlayerEngine
    @ObservationIgnored private let sources: any PlaybackSourceProvider
    @ObservationIgnored private let store: PlaybackStateStore?
    @ObservationIgnored private let policy: RecoveryPolicy
    @ObservationIgnored private var slots: [PlayerItemSpec] = []
    /// The next song's slot while the current song is opened again after a failure and the
    /// engine kept that song, downloaded whole. The reopened window uses the slot again, so
    /// the song isn't downloaded a second time.
    @ObservationIgnored private var keptNext: PlayerItemSpec?
    @ObservationIgnored private var client: (any StreamClient)?
    /// Incremented whenever the current song changes or playback restarts, so work started
    /// for an older song can't touch the new one.
    @ObservationIgnored private var generation = 0
    /// Retries made for the current song since it last played. Its failure streak (for
    /// `ConnectionFallback`) starts again with it.
    @ObservationIgnored private var attempt = 0 {
        didSet { if attempt == 0 { streak = ConnectionFallback.Streak() } }
    }
    /// What the current song's failed tries since `attempt` was last 0 were.
    @ObservationIgnored private var streak = ConnectionFallback.Streak()
    /// The fallback song's first sound was logged.
    @ObservationIgnored private var fallbackPlayLogged = false
    @ObservationIgnored private var forceTranscode = false
    /// Whether the current item played since it was last opened. One that never started when
    /// the network changes was probably opened over the old path.
    @ObservationIgnored private var playedSinceLoad = false
    @ObservationIgnored private var transcodeFailed = false
    @ObservationIgnored private var lookAheadSuspended = false
    @ObservationIgnored private var engineDuration: Double?
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    /// Where the current song resumes after a recovery or a wait for the network.
    @ObservationIgnored private var recoveryPosition: Double?
    /// When playback last gave up on a network failure: the network returning soon after
    /// tries the song again.
    @ObservationIgnored private var networkFailureAt: ContinuousClock.Instant?
    @ObservationIgnored private var stallTask: Task<Void, Never>?
    @ObservationIgnored private var saveChain: Task<Void, Never>?
    @ObservationIgnored private var lastSavedElapsed: Double = 0
    @ObservationIgnored private var resumeAfterInterruption = false
    /// An in-place seek that hasn't finished, with the generation it belongs to. Until it
    /// finishes, the player still reports times from before the seek, which would move the
    /// scrubber back to the old position for a moment.
    @ObservationIgnored private var pendingSeek: (id: Int, generation: Int)?
    @ObservationIgnored private var seekCount = 0
    /// The current song's local file failed: use the server for it instead.
    @ObservationIgnored private var skipLocal = false
    @ObservationIgnored private var clientTask: Task<Void, Never>?
    @ObservationIgnored private var lastBackgroundConnect: ContinuousClock.Instant?
    @ObservationIgnored private var listen = ListenTracker()
    /// The saved queue being read by `activate(scope:)`.
    @ObservationIgnored private var restoring: Task<Void, Never>?
    /// The last continuation asked (the item and its start in the song): never asked twice.
    @ObservationIgnored private var continued: (item: UUID, start: Double)?

    private static let logger = Logger.finMusic("playback")

    public init(
        engine: any PlayerEngine, sources: any PlaybackSourceProvider, store: PlaybackStateStore?,
        policy: RecoveryPolicy = RecoveryPolicy(), normalizationEnabled: Bool = true
    ) {
        self.engine = engine
        self.sources = sources
        self.store = store
        self.policy = policy
        self.normalizationEnabled = normalizationEnabled
        engine.onEvent = { [weak self] event in self?.handle(event) }
    }

    // MARK: - Derived state

    public var current: QueueItem? { queue.current }

    /// The engine item of the current song (the tests tell a reopen apart by it).
    var currentItemID: UUID? { slots.first?.id }

    /// The song's duration: the opened file's own for originals, otherwise the server's.
    public var duration: Double? {
        if let engineDuration, delivery == .direct || delivery == .local { return engineDuration }
        return current?.track.duration.map(\.timeInterval)
    }

    public var progress: PlaybackProgress { PlaybackProgress(elapsed: elapsed, duration: duration) }

    public var canSkipForward: Bool {
        guard let index = queue.currentIndex else { return false }
        return queue.index(after: index, manual: true) != nil
    }

    public var canSkipBack: Bool { queue.current != nil }

    /// The song's artwork from the current account's server, nil if unavailable. Failures
    /// are logged (kind only) and not remembered: views ask again when `connectionRevision`
    /// changes.
    public func artwork(for track: Track, size: ArtworkRequest.Size) async -> Data? {
        guard let scope else { return nil }
        if let file = localFiles?.localArtwork(for: track, in: scope),
           let data = try? await Task.detached(priority: .userInitiated, operation: { try Data(contentsOf: file) }).value {
            return data
        }
        do {
            guard let client = try await mediaClient(for: scope) else { return nil }
            return try await client.artwork(for: track, size: size)
        } catch {
            Self.logger.error("Artwork failed: \(String(describing: PlaybackFailure.classify(error)), privacy: .public)")
            return nil
        }
    }

    /// Any item's artwork (albums, artists, playlists in lists) from the current account's
    /// server, through playback's connection (no pinned files, no cache: `ArtworkPipeline`
    /// handles those). Throws when there is no connection; nil when the server has no image
    /// or the request belongs to another server.
    public func fetchArtwork(_ request: ArtworkRequest) async throws -> Data? {
        guard let scope, request.serverID == JellyfinID.normalize(scope.serverID) else { return nil }
        guard let client = try await mediaClient(for: scope) else { return nil }
        return try await client.artwork(request)
    }

    /// The song's lyrics from the current account's server; nil when it has none. Throws when
    /// the server can't be reached (the caller then uses what it cached).
    public func fetchLyrics(for track: Track) async throws -> Lyrics? {
        guard let scope else { throw ConnectionError.cancelled }
        guard let client = try await mediaClient(for: scope) else { throw ConnectionError.cancelled }
        return try await client.lyrics(for: track)
    }

    /// Playback's client, or a new one for artwork and lyrics before anything played (a restored queue).
    private func mediaClient(for scope: LibraryScope) async throws -> (any StreamClient)? {
        var client = self.client
        if client == nil {
            client = try await sources.streamClient(for: scope, reverify: false)
            if self.client == nil, scope == self.scope { self.client = client }
        }
        return scope == self.scope ? client : nil
    }

    // MARK: - Account scope

    /// Shows the saved queue of the signed-in account (paused), or nothing. Saves the
    /// previous account's state first. Called whenever the active account changes.
    /// A second call for the same account waits until the saved queue is in place (e.g. the
    /// widget's play button and the UI both activating at a cold launch).
    public func activate(scope newScope: LibraryScope?) async {
        guard newScope != scope else {
            await restoring?.value
            return
        }
        if scope != nil {
            save()
        }
        finishListen(.interrupted)
        tearDown(droppingAutoplay: "scope")
        scope = newScope
        resetQueue()
        let restore = Task { await restoreSavedQueue(newScope) }
        restoring = restore
        await restore.value
        notify()
    }

    private func restoreSavedQueue(_ newScope: LibraryScope?) async {
        guard let newScope, let store, let snapshot = await store.load(newScope), scope == newScope, queue.isEmpty else {
            return
        }
        queue = snapshot.queue
        autoplayHeld = true
        elapsed = snapshot.position
        lastSavedElapsed = snapshot.position
        status = .paused
        startListen()
    }

    /// Forgets everything of a removed server, including its saved queues.
    public func deleteData(forServer serverID: String) async {
        if scope?.serverID == JellyfinID.normalize(serverID) {
            listen = ListenTracker()
            tearDown(droppingAutoplay: "scope")
            resetQueue()
            scope = nil
            notify()
        }
        await saveChain?.value
        await store?.deleteData(serverID: serverID)
    }

    // MARK: - Starting playback

    /// Replaces the queue and plays from `index`. `source` is what Now Playing shows as
    /// "Playing from …".
    public func play(_ tracks: [Track], startAt index: Int = 0, from source: QueueSource? = nil) {
        guard !tracks.isEmpty else { return }
        Signposts.poi.emitEvent("Play")
        autoplayQueueReplaced()
        finishListen(.interrupted)
        queue.replace(with: tracks, startAt: index, source: source)
        startCurrent(at: 0, play: true)
        save()
        considerAutoplay()
    }

    /// Most songs one shuffled queue holds (the queue is saved with every change).
    public static let shuffleLimit = 5_000

    /// Replaces the queue with `tracks` in a Smart Shuffle order and plays it. Of a longer
    /// list, the first `shuffleLimit` songs are shuffled.
    public func playShuffled(_ tracks: [Track], from source: QueueSource? = nil) {
        guard !tracks.isEmpty else { return }
        autoplayQueueReplaced()
        finishListen(.interrupted)
        let tracks = Array(tracks.prefix(Self.shuffleLimit))
        queue.replaceShuffled(with: tracks, seed: makeShuffleSeed(), recent: recentTrackIDs?() ?? [], source: source)
        startCurrent(at: 0, play: true)
        save()
        considerAutoplay()
    }

    public var isShuffled: Bool { queue.shuffle != nil }

    /// Smart Shuffle on or off; the current song keeps playing (see `PlaybackQueue.setShuffle`).
    public func setShuffle(_ on: Bool) {
        guard on != isShuffled, queue.current != nil else { return }
        let seed = makeShuffleSeed()
        let recent = recentTrackIDs?() ?? []
        editQueue { $0.setShuffle(on, seed: seed, recent: recent) }
    }

    public func toggleShuffle() {
        setShuffle(!isShuffled)
    }

    public func playNext(_ tracks: [Track]) {
        editQueue { $0.playNext(tracks) }
    }

    public func addToQueue(_ tracks: [Track]) {
        editQueue { $0.append(tracks) }
    }

    // MARK: - Transport

    public func togglePlayPause() {
        wantsToPlay ? pause() : play()
    }

    public func play() {
        // While the end of the queue waits for a late autoplay batch, playback is already wanted.
        guard queue.current != nil, autoplayWait == nil else { return }
        // A resume from the Lock Screen or a headset brings no scene forward, so nothing has
        // told the engine since the app was suspended: a converted song's transfer that died
        // meanwhile is ended now (`OwnPlayerEngine.checkStreams()`), not after its idle timeout.
        engine.checkStreams()
        wantsToPlay = true
        resumeAfterInterruption = false
        // Sound at once from what arrived while a converted song's dead transfer is continued.
        continueCurrentIfLost()
        if slots.isEmpty {
            let reverify: Bool
            if case .failed = status { reverify = true } else { reverify = false }
            cancelRecovery()
            attempt = 0
            status = .loading
            load(at: elapsed, reverify: reverify)
        } else {
            engine.play()
            if status == .paused { status = .loading }
        }
        notify()
        considerAutoplay()
    }

    public func pause() {
        endAutoplayWait("user", stop: true)
        wantsToPlay = false
        networkFailureAt = nil
        cancelRecovery()
        cancelStallWatch()
        engine.pause()
        if queue.current == nil {
            status = .idle
        } else if case .failed = status {
            // Keep showing why it stopped.
        } else {
            status = .paused
        }
        save()
        notify()
    }

    /// Next song; does nothing at the end of the queue with repeat off.
    public func next() {
        guard queue.advance(manual: true) else { return }
        finishListen(.skipped)
        moveToCurrent(play: wantsToPlay)
    }

    /// Restarts the song after `restartThreshold` seconds (or at the start of the queue),
    /// otherwise goes to the previous song.
    public func previous() {
        if autoplayWait != nil {
            // During a wait for a late autoplay batch (Loading at 0:00): the previous song plays,
            // or the last one again when there is none.
            endAutoplayWait("user", stop: false)
            if queue.goBack() {
                moveToCurrent(play: true)
            } else {
                startCurrent(at: 0, play: true)
                save()
                considerAutoplay()
            }
            return
        }
        guard queue.current != nil else { return }
        if elapsed > Self.restartThreshold {
            seek(to: 0)
            return
        }
        guard queue.goBack() else {
            seek(to: 0)
            return
        }
        finishListen(.skipped)
        moveToCurrent(play: wantsToPlay)
    }

    /// Plays an entry from Up Next or history.
    public func jump(to entryID: UUID) {
        let previous = queue.current?.id
        guard queue.jump(to: entryID) else { return }
        if previous != entryID { finishListen(.skipped) }
        moveToCurrent(play: true)
    }

    public func seek(to seconds: Double) {
        eventLog?.record("seek \(PlaybackEventLog.seconds(elapsed)) -> \(PlaybackEventLog.seconds(seconds))")
        guard queue.current != nil, seconds.isFinite else { return }
        let target = max(0, duration.map { min(seconds, $0) } ?? seconds)
        elapsed = target
        listen.moved(to: target)
        if let slot = slots.first {
            // The engine's seeks and times are the item's stream's: for a converted song that is
            // the song's time less where its conversion starts (0 for an original and a file).
            let inStream = target - slot.source.delivery.startOffset
            let seeksInPlace = slot.source.delivery.isSeekableInPlace
            // A converted song can't seek by itself, but an engine that keeps what has arrived of
            // it can seek inside that part (Phase 35, C3; asked only for such a song, and only
            // for a target inside its stream).
            if seeksInPlace || (inStream >= 0 && engine.canSeekInPlace(to: inStream)) {
                let generation = generation
                seekCount += 1
                let seek = (id: seekCount, generation: generation)
                pendingSeek = seek
                Task {
                    let done = await engine.seek(to: inStream)
                    if pendingSeek?.id == seek.id {
                        pendingSeek = nil
                    }
                    if !done, generation == self.generation {
                        Self.logger.debug("Seek was not completed")
                        // A converted song the engine couldn't seek in after all (it was replaced
                        // meanwhile, say) is opened again, as without the engine's yes: once, for
                        // the latest seek only (an earlier one's place is no longer wanted), at
                        // the position as it stands now.
                        if !seeksInPlace, seek.id == seekCount, slots.first?.id == slot.id { reopenCurrent(at: elapsed) }
                    }
                }
            } else {
                // A transcode can't seek in place: request a new one from the target.
                reopenCurrent(at: target)
            }
        }
        save()
        notify()
    }

    public func setRepeatMode(_ mode: RepeatMode) {
        guard queue.repeatMode != mode else { return }
        if mode != .off {
            // The queue drops the autoplayed entries itself; a refill that is out is dropped too.
            dropAutoplayRefill("repeat")
            endAutoplayWait("dropped", stop: true)
        }
        editQueue { $0.repeatMode = mode }
    }

    public func cycleRepeatMode() {
        setRepeatMode(queue.repeatMode.next)
    }

    // MARK: - Editing Up Next

    public func remove(_ entryIDs: Set<UUID>) {
        editQueue { $0.remove(entryIDs) }
    }

    public func moveUpNext(fromOffsets source: IndexSet, toOffset destination: Int) {
        editQueue { $0.moveUpNext(fromOffsets: source, toOffset: destination) }
    }

    public func clearUpNext() {
        editQueue { $0.clearUpNext() }
    }

    // MARK: - System events (forwarded by the app's audio session and network observers)

    /// A call, alarm or other app took the audio session.
    public func interruptionBegan() {
        resumeAfterInterruption = false
        guard wantsToPlay else { return }
        // A wait for a late autoplay batch ends as the queue's end (nothing to resume).
        let waitedForAutoplay = autoplayWait != nil
        pause()
        resumeAfterInterruption = !waitedForAutoplay
    }

    /// The interruption ended; `shouldResume` is the system's hint.
    public func interruptionEnded(shouldResume: Bool) {
        let resume = resumeAfterInterruption && shouldResume
        resumeAfterInterruption = false
        if resume { play() }
    }

    /// The system's media services were reset (e.g. Settings › Developer › Reset Media
    /// Services, or a crash of the audio server): the player and its items are orphaned. Pause
    /// with the queue and position kept; the next play opens the song again on a new player.
    public func mediaServicesWereReset() {
        pause()
        tearDown()
        engine.rebuild()
        notify()
    }

    /// Headphones were unplugged or a Bluetooth device disconnected: pause, as iOS expects.
    public func outputRouteLost() {
        if wantsToPlay { pause() }
    }

    /// The network came back or changed: a recovery, a wait for the network, a song still
    /// connecting, or a network failure of the last few minutes tries the current song again
    /// now, with fresh alias checks (e.g. LAN → Tailscale). A connection attempt still running
    /// is ignored.
    public func networkBecameAvailable() {
        eventLog?.record("network changed, status \(status)")
        // Loading while the end of the queue waits for a late autoplay batch opens nothing.
        guard autoplayWait == nil else { return }
        let position: Double
        switch status {
        case .recovering, .waitingForNetwork:
            guard wantsToPlay else { return }
            position = recoveryPosition ?? elapsed
        case .loading where wantsToPlay && slots.isEmpty:
            // Still connecting, perhaps over the network that just went away.
            position = recoveryPosition ?? elapsed
        case .buffering where wantsToPlay && !playedSinceLoad && slots.first?.source.delivery != .local:
            // Opened but never started, over the network that just changed (e.g. cellular
            // while Wi-Fi was coming back after Airplane Mode): open it again on the new one
            // instead of waiting for the 20 s stall timeout (seen on the iPhone).
            position = recoveryPosition ?? elapsed
        case .failed(.network), .failed(.server):
            guard let failedAt = networkFailureAt, ContinuousClock.now - failedAt < Self.networkRetryWindow,
                  let resume = recoveryPosition
            else { return }
            position = resume
            wantsToPlay = true
        default:
            return
        }
        generation += 1
        cancelRecovery()
        cancelStallWatch()
        networkFailureAt = nil
        attempt = 0
        client = nil
        status = .loading
        load(at: position, reverify: true)
        notify()
    }

    /// The account moved to another verified address (e.g. LAN → Tailscale after leaving
    /// home): songs opened from now on use it. The current song keeps playing; if its stream
    /// breaks, the recovery asks for a client and gets the new address too.
    public func serverAddressChanged() {
        eventLog?.record("server address changed")
        guard client != nil else { return }
        client = nil
        lastBackgroundConnect = nil
        connectInBackground()
    }

    /// A scene of the app came forward (see `PlayerEngine.appBecameActive`).
    public func appBecameActive() {
        // With the lines around it, this shows how long the app was away (suspended).
        eventLog?.record("app active, status \(status)")
        engine.appBecameActive()
        continueCurrentIfLost()
    }

    /// Asks the engine to continue the current converted song's transfer when it has died
    /// (`PlayerEngine.continuationPoint()`): a conversion from where what arrived ends, less the
    /// engine's overlap (Phase 35, increment 6b; the user's answer of 2026-11-25, "Join inside the
    /// fetcher"). Not when the library's length isn't known, when that start lies in the song's
    /// last `endZone` seconds (the song plays out, fails and is opened again there), when the
    /// stream client would give another kind or bit rate, or for the same item and start again.
    private func continueCurrentIfLost() {
        guard let slot = slots.first, case .transcode(let offset) = slot.source.delivery,
              let point = engine.continuationPoint(), point > 0, let entry = queue.current, entry.id == slot.entryID else { return }
        let start = offset + point
        let tag = PlaybackEventLog.tag(slot.id)
        guard continued?.item != slot.id || continued?.start != start else { return }
        guard let runTime = entry.track.duration?.timeInterval else {
            eventLog?.record("no continuation of \(tag) from \(PlaybackEventLog.seconds(start)): the song's length isn't known")
            return
        }
        guard start < runTime - Self.endZone else {
            eventLog?.record("no continuation of \(tag) from \(PlaybackEventLog.seconds(start)): the song's last seconds")
            return
        }
        guard let client, let source = try? client.source(for: entry.track, startAt: start, forceTranscode: true, quality: currentQuality),
              source.delivery == .transcode(startSeconds: start), source.bitRate == slot.source.bitRate else {
            eventLog?.record("no continuation of \(tag) from \(PlaybackEventLog.seconds(start)): no source like the first")
            return
        }
        // Asked once per item and start (the engine says the same point until it has joined).
        continued = (slot.id, start)
        eventLog?.record("continue \(tag) from \(PlaybackEventLog.seconds(start))")
        engine.continueCurrent(with: source)
    }

    /// The outcome of asking for a stream client, for the playback log: the kind of address
    /// (a word, never a host) or the failure, how long it took, and whether the server's
    /// addresses were checked again for it. Address checks and streams use different
    /// connections, so this tells a server that doesn't answer from a stream that doesn't.
    private func recordAddress(_ result: Result<any StreamClient, any Error>, since started: ContinuousClock.Instant, _ how: String) {
        guard let eventLog else { return }
        let milliseconds = Int(((ContinuousClock.now - started).timeInterval * 1_000).rounded())
        let outcome = switch result {
        case .success(let client): client.route.map { "\($0)" } ?? "unknown"
        case .failure(let error): "failed (\(PlaybackFailure.classify(error)))"
        }
        eventLog.record("address \(outcome) in \(milliseconds) ms\(how)")
    }

    /// How long after giving up a returning network still restarts the song by itself.
    static let networkRetryWindow: Duration = .seconds(600)

    /// Saves now and waits for it, e.g. when the app moves to the background.
    public func flush() async {
        save()
        await saveChain?.value
    }

    // MARK: - Loading

    private func editQueue(_ edit: (inout PlaybackQueue) -> Void) {
        let wasEmpty = queue.isEmpty
        edit(&queue)
        if autoplayWait != nil, queue.advance(manual: false) {
            // A song now follows the one that ended while a late autoplay batch was awaited: it plays.
            endAutoplayWait("user", stop: false)
            startCurrent(at: 0, play: true)
            save()
            notify()
            considerAutoplay()
            return
        }
        if wasEmpty, queue.current != nil {
            startCurrent(at: 0, play: true)
        } else {
            refreshWindow(rebuildCurrent: false)
        }
        save()
        notify()
        considerAutoplay()
    }

    /// The queue's current entry changed by a command: reuse the engine's buffered item if
    /// it is the next one, otherwise open it.
    private func moveToCurrent(play: Bool) {
        endAutoplayWait("user", stop: false)
        // As in `play()`: a skip from the Lock Screen brings no scene forward.
        engine.checkStreams()
        if let entry = queue.current, slots.count > 1, slots[1].entryID == entry.id, !lookAheadSuspended {
            beginSong()
            slots.removeFirst()
            elapsed = slots[0].startPosition + slots[0].source.delivery.startOffset
            delivery = slots[0].source.delivery
            transcodeBitRate = slots[0].source.bitRate
            startListen()
            reportLocalPlay(slots[0])
            wantsToPlay = play
            refreshWindow(rebuildCurrent: false)
            if play {
                engine.play()
                // A player that keeps playing into the buffered item reports nothing new, so
                // "Loading…" would stay (and hide a later system pause).
                if status != .playing, status != .buffering { status = .loading }
            } else {
                engine.pause()
                status = .paused
            }
            save()
            notify()
        } else {
            startCurrent(at: 0, play: play)
            save()
        }
        considerAutoplay()
    }

    private func beginSong() {
        generation += 1
        cancelRecovery()
        cancelStallWatch()
        attempt = 0
        forceTranscode = false
        transcodeFailed = false
        lookAheadSuspended = false
        skipLocal = false
        engineDuration = nil
        recoveryPosition = nil
        networkFailureAt = nil
        playsAtFallbackQuality = false
        fallbackPlayLogged = false
    }

    /// The quality the current song is asked for: the fallback's for a song that failed for the
    /// connection (`playsAtFallbackQuality`), otherwise `streamQuality`.
    private var currentQuality: AudioQuality {
        playsAtFallbackQuality ? ConnectionFallback.quality : streamQuality
    }

    /// The current song is asked for as the server's conversion: after its original failed to
    /// decode, or at the fallback quality.
    private var currentForcesTranscode: Bool { forceTranscode || playsAtFallbackQuality }

    /// The server's addresses answered for a retry: from the third try on, a song whose tries all
    /// failed for the network is asked for at the fallback quality (`ConnectionFallback`).
    private func fallBackIfTheConnection() {
        guard ConnectionFallback.applies(attempt: attempt, streak: streak, addressAnswered: true,
                                         networkAvailable: isNetworkAvailable, asked: currentQuality) else { return }
        playsAtFallbackQuality = true
        eventLog?.record("fallback \(ConnectionFallback.quality) chosen (connection), try \(attempt + 1), network failures \(attempt)")
    }

    /// Opens the current entry from `position`. Paused, it opens lazily on `play()`.
    private func startCurrent(at position: Double, play: Bool) {
        beginSong()
        elapsed = position
        delivery = nil
        transcodeBitRate = nil
        wantsToPlay = play
        dropItems()
        guard queue.current != nil else {
            status = .idle
            notify()
            return
        }
        startListen()
        if play {
            status = .loading
            load(at: position, reverify: false)
        } else {
            status = .paused
        }
        notify()
    }

    private func reopenCurrent(at position: Double) {
        guard let client else {
            load(at: position, reverify: false)
            return
        }
        openOrRecover(client, at: position, rebuildCurrent: true)
    }

    /// Opens the window from `position`; a failure goes through recovery.
    private func openOrRecover(_ client: (any StreamClient)?, at position: Double, rebuildCurrent: Bool) {
        do {
            try openWindow(client, at: position, rebuildCurrent: rebuildCurrent)
        } catch {
            handleFailure(PlaybackFailure.classify(error))
        }
    }

    /// Takes every item out of the engine.
    private func dropItems() {
        slots = []
        keptNext = nil
        engine.setItems([])
    }

    /// The same before the current song is opened again after a failure, except that a next
    /// song the engine has downloaded whole stays with it (`keptNext`).
    private func dropItemsForReopen() {
        let next = slots.dropFirst().first ?? keptNext
        slots = []
        keptNext = engine.removeItems(keepingDownloadOf: next?.id) ? next : nil
    }

    /// An empty queue for another account (or none): no rule of the last song stays (a forced
    /// transcode, a failed download, the fallback quality).
    private func resetQueue() {
        beginSong()
        queue = PlaybackQueue()
        resetAutoplayForNewQueue()
        elapsed = 0
        status = .idle
    }

    /// Gets a client (cached unless `reverify`) and opens the window at `position`.
    private func load(at position: Double, reverify: Bool) {
        eventLog?.record("load at \(PlaybackEventLog.seconds(position))\(reverify ? ", reverify" : "")")
        playedSinceLoad = false
        let currentIsLocal = !skipLocal && !forceTranscode && queue.current.map { localSource(for: $0.track) != nil } == true
        if !currentIsLocal, !isNetworkAvailable {
            waitForNetwork(at: position)
            return
        }
        if let client, !reverify {
            openOrRecover(client, at: position, rebuildCurrent: true)
            return
        }
        // A downloaded song plays at once, without waiting for (or needing) the server.
        if currentIsLocal {
            openOrRecover(client, at: position, rebuildCurrent: true)
            connectInBackground()
            return
        }
        guard let scope else {
            handleFailure(.noServer)
            return
        }
        let generation = generation
        let started = ContinuousClock.now
        let how = reverify ? ", checked again" : ""
        Task {
            do {
                let fresh = try await sources.streamClient(for: scope, reverify: reverify)
                recordAddress(.success(fresh), since: started, how)
                guard generation == self.generation, scope == self.scope else { return }
                client = fresh
                connectionRevision += 1
                if reverify { fallBackIfTheConnection() }
                openOrRecover(fresh, at: position, rebuildCurrent: true)
            } catch {
                recordAddress(.failure(error), since: started, how)
                guard generation == self.generation, scope == self.scope else { return }
                handleFailure(PlaybackFailure.classify(error))
            }
        }
    }

    /// Recomputes the engine's window from the queue. Existing items are kept (with their
    /// buffers) where the same entry stays at the same place; `rebuildCurrent` reopens the
    /// current song from `position`.
    private func openWindow(_ client: (any StreamClient)?, at position: Double, rebuildCurrent: Bool) throws {
        let entries = queue.window(lookAhead: lookAheadSuspended ? 0 : Self.lookAhead)
        guard !entries.isEmpty else {
            dropItems()
            return
        }
        var newSlots: [PlayerItemSpec] = []
        var cursor = slots.startIndex
        for (index, entry) in entries.enumerated() {
            if !(index == 0 && rebuildCurrent),
               let match = slots[cursor...].firstIndex(where: { $0.entryID == entry.id }),
               index > 0 || match == slots.startIndex {
                newSlots.append(slots[match])
                cursor = match + 1
                continue
            }
            if index == 1, var kept = keptNext, kept.entryID == entry.id {
                // Kept by the engine across the reopen, downloaded whole.
                kept.volume = volume(for: entry.track)
                newSlots.append(kept)
                continue
            }
            let start = index == 0 ? position : 0
            do {
                var source: StreamSource
                var inStream: Double = 0
                // The current song's own rules (a forced transcode, the fallback quality) stay on it.
                let forced = index == 0 && currentForcesTranscode
                var quality = index == 0 ? currentQuality : streamQuality
                // A download plays even at the fallback (it finished while the song was current):
                // the fallback ends for the song.
                if let local = (index == 0 && (skipLocal || forceTranscode)) ? nil : localSource(for: entry.track) {
                    source = local
                    if index == 0, playsAtFallbackQuality {
                        playsAtFallbackQuality = false
                        fallbackPlayLogged = false
                        quality = streamQuality
                        eventLog?.record("fallback \(ConnectionFallback.quality) ended (local)")
                    }
                } else if let client {
                    source = try client.source(for: entry.track, startAt: start, forceTranscode: forced, quality: quality)
                    // In a song's last seconds the server ignores the start: a conversion from
                    // `endZone` before the end, the item at the position in it (an engine that can).
                    if case .transcode = source.delivery, let runTime = entry.track.duration?.timeInterval,
                       case let earlier = max(0, runTime - Self.endZone), earlier < start, engine.canStartInsideStream(of: source) {
                        let moved = try client.source(for: entry.track, startAt: earlier, forceTranscode: forced, quality: quality)
                        if moved.delivery == .transcode(startSeconds: earlier) {
                            source = moved
                            inStream = min(start, runTime) - earlier
                        }
                    }
                } else {
                    // Not downloaded and no connection yet.
                    throw PlaybackFailure.network
                }
                newSlots.append(PlayerItemSpec(
                    entryID: entry.id, source: source, volume: volume(for: entry.track),
                    startPosition: source.delivery.isSeekableInPlace ? start : inStream
                ))
                if index == 0 {
                    eventLog?.record("open \(PlaybackEventLog.tag(newSlots[0].id)) \(source.delivery) at \(PlaybackEventLog.seconds(start)) quality \(quality)")
                }
            } catch where index > 0 {
                break
            }
        }
        let currentChanged = newSlots.first?.id != slots.first?.id
        slots = newSlots
        keptNext = nil
        engine.setItems(newSlots)
        if currentChanged {
            delivery = newSlots[0].source.delivery
            transcodeBitRate = newSlots[0].source.bitRate
            engineDuration = nil
            reportLocalPlay(newSlots[0])
        }
        if wantsToPlay {
            engine.play()
        }
    }

    private func refreshWindow(rebuildCurrent: Bool) {
        guard !slots.isEmpty else { return }
        openOrRecover(client, at: elapsed, rebuildCurrent: rebuildCurrent)
    }

    private func volume(for track: Track) -> Float {
        VolumeNormalization.volume(for: track, enabled: normalizationEnabled)
    }

    private func applyVolumes() {
        for index in slots.indices {
            let track = queue.items.first { $0.id == slots[index].entryID }?.track
            let volume = track.map(volume(for:)) ?? 1
            slots[index].volume = volume
            engine.setVolume(volume, forItem: slots[index].id)
        }
    }

    // MARK: - Engine events

    private func handle(_ event: PlayerEngineEvent) {
        switch event {
        case .advanced(let id):
            advanced(to: id)
            considerAutoplay()
        case .failed(let id, let failure):
            if id == slots.first?.id {
                handleFailure(failure)
            } else if let index = slots.firstIndex(where: { $0.id == id }) {
                // A look-ahead item failed (e.g. no network while buffering it). Don't
                // reopen it now; the next song is opened when the current one ends.
                slots.removeSubrange(index...)
                lookAheadSuspended = true
            }
        case .ready(let id, let duration):
            if id == slots.first?.id, let duration, duration.isFinite, duration > 0 {
                engineDuration = duration
                listen.updateDuration(duration, entryID: slots[0].entryID)
            }
        case .time(let id, let seconds):
            guard id == slots.first?.id, seconds.isFinite else { return }
            if let pendingSeek, pendingSeek.generation == generation { return }
            elapsed = slots[0].source.delivery.startOffset + seconds
            listen.observe(position: elapsed, entryID: slots[0].entryID)
            if abs(elapsed - lastSavedElapsed) >= 10 {
                save()
            }
        case .state(let state):
            engineState(state)
        case .transferLost(let id):
            if id == slots.first?.id { continueCurrentIfLost() }
        }
    }

    private func advanced(to id: UUID?) {
        guard let id, let index = slots.firstIndex(where: { $0.id == id }), index > 0 else {
            if id == nil || slots.isEmpty { reachedEnd() }
            return
        }
        slots.removeFirst(index)
        finishListen(.completed)
        if !queue.jump(to: slots[0].entryID) {
            // The entry was removed from the queue while it was buffered.
            startCurrent(at: 0, play: wantsToPlay)
            return
        }
        beginSong()
        elapsed = slots[0].source.delivery.startOffset
        delivery = slots[0].source.delivery
        transcodeBitRate = slots[0].source.bitRate
        eventLog?.record("next \(PlaybackEventLog.tag(slots[0].id)) \(slots[0].source.delivery)")
        startListen()
        reportLocalPlay(slots[0])
        refreshWindow(rebuildCurrent: false)
        save()
        notify()
    }

    /// The engine has nothing left to play.
    private func reachedEnd() {
        slots = []
        finishListen(.completed)
        if queue.advance(manual: false) {
            // The next song wasn't buffered (its look-ahead failed): open it now.
            startCurrent(at: 0, play: wantsToPlay)
        } else if waitForLateAutoplay() {
            // Loading until the batch being picked is queued; the end as below if it isn't in time.
        } else {
            stopAtEndOfQueue()
        }
        save()
    }

    /// Paused on the last song at 0:00, nothing in the engine.
    private func stopAtEndOfQueue() {
        wantsToPlay = false
        elapsed = 0
        status = .paused
        delivery = nil
        transcodeBitRate = nil
        notify()
    }

    private func engineState(_ state: PlayerEngineState) {
        eventLog?.record("player \(state) at \(PlaybackEventLog.seconds(elapsed))")
        switch state {
        case .playing:
            cancelStallWatch()
            playedSinceLoad = true
            if wantsToPlay {
                if status != .playing { Signposts.poi.emitEvent("Playing") }
                status = .playing
                attempt = 0
                if playsAtFallbackQuality, !fallbackPlayLogged, let slot = slots.first {
                    fallbackPlayLogged = true
                    eventLog?.record("fallback \(ConnectionFallback.quality) plays \(PlaybackEventLog.tag(slot.id))")
                }
            }
        case .waiting:
            // A retry that only waits for data must still end, or "Reconnecting… (1 of 5)"
            // would stay forever (seen on the iPhone, offline).
            if wantsToPlay {
                if !isRecovering { status = .buffering }
                startStallWatch()
            }
        case .paused:
            cancelStallWatch()
            // The system paused the player by itself (e.g. a route change), also while the
            // song is still opening.
            if wantsToPlay, !slots.isEmpty, status == .playing || status == .buffering || status == .loading {
                wantsToPlay = false
                status = .paused
                save()
            }
        }
        notify()
    }

    private var isRecovering: Bool {
        if case .recovering = status { true } else { false }
    }

    // MARK: - Recovery

    private func handleFailure(_ failure: PlaybackFailure) {
        cancelStallWatch()
        // Originals and local files can be seeked in place; transcodes can't.
        let wasDirect = slots.first?.source.delivery.isSeekableInPlace ?? !currentForcesTranscode
        let fromDownload = slots.first?.source.delivery == .local
        if fromDownload, localFiles != nil {
            // A downloaded file that doesn't play: the retry uses the server.
            skipLocal = true
        }
        if failure == .unsupportedFormat, !wasDirect {
            transcodeFailed = true
        }
        if !isNetworkAvailable, failure != .unsupportedFormat, failure != .sessionExpired, failure != .noServer {
            waitForNetwork(at: elapsed)
            return
        }
        // A try spent (offline spends none): what it failed with counts for the fallback.
        streak.note(failure, fromDownload: fromDownload)
        let decision = policy.decide(failure, attempt: attempt, wasDirect: wasDirect, transcodeTried: transcodeFailed)
        Self.logger.notice("Playback failed (\(String(describing: failure), privacy: .public)), decision \(String(describing: decision), privacy: .public)")
        eventLog?.record("failure \(failure) at \(PlaybackEventLog.seconds(elapsed)) \(slots.first.map { "\($0.source.delivery)" } ?? "no item"), decision \(decision)")
        if case .retry = decision { dropItemsForReopen() } else { dropItems() }
        let resumeAt = elapsed
        switch decision {
        case .giveUp(let reason):
            if playsAtFallbackQuality {
                eventLog?.record("fallback \(ConnectionFallback.quality) gave up (\(reason)), try \(attempt + 1)")
            }
            wantsToPlay = false
            status = .failed(reason)
            recoveryPosition = resumeAt
            networkFailureAt = reason == .network || reason == .server ? .now : nil
            save()
        case .retry where !wantsToPlay:
            // Nothing is waiting for this song: it was paused, perhaps while it was still
            // opening, and failed later (on the iPhone 11 hours later, when the app next
            // ran). A recovery would never run (its retry and a returning network both need
            // `wantsToPlay`) and the player would show "Reconnecting…" until the next play.
            // It stays paused; the next play opens the song again where it was, through a
            // fresh stream client (the address in use then).
            eventLog?.record("paused, no retry")
            attempt = 0
            client = nil
            status = queue.current == nil ? .idle : .paused
            save()
        case .retry(let next, let delay, let reverify, let transcode):
            attempt = next
            // A transcode forced after the original failed to decode stays forced.
            forceTranscode = forceTranscode || transcode
            status = .recovering(attempt: next, maxAttempts: policy.maxAttempts)
            recoveryPosition = resumeAt
            let generation = generation
            recoveryTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, generation == self.generation, self.wantsToPlay else { return }
                self.load(at: resumeAt, reverify: reverify)
            }
        }
        notify()
    }

    private func cancelRecovery() {
        recoveryTask?.cancel()
        recoveryTask = nil
    }

    /// No network and the song isn't downloaded: show it and wait for `networkBecameAvailable()`.
    private func waitForNetwork(at position: Double) {
        cancelStallWatch()
        dropItemsForReopen()
        recoveryPosition = position
        status = .waitingForNetwork
        notify()
    }

    /// Too long without data while playing counts as a network failure. A song whose data
    /// is still arriving isn't stalled, however long the player takes to start it: the
    /// timeout counts from the last data the engine knows of (`PlayerEngine.lastDataAt`), so a
    /// start that waits for its bytes on a slow link (the own engine's start margin) isn't
    /// ended. (The rule came from the iPhone in 2026-11: a 90 MB original took 20 s to arrive
    /// over a remote address, as Apple's player then read such a file whole before it played,
    /// and was ended here at 20 s and fetched again.)
    private func startStallWatch() {
        guard stallTask == nil else { return }
        let generation = generation
        let timeout = policy.stallTimeout
        stallTask = Task {
            var wait = timeout
            while true {
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled, generation == self.generation, self.status == .buffering || self.isRecovering else { return }
                guard let last = self.engine.lastDataAt else { break }
                let quiet = ContinuousClock.now - last
                guard quiet < timeout else { break }
                wait = timeout - quiet
            }
            self.stallTask = nil
            self.handleFailure(.network)
        }
    }

    private func cancelStallWatch() {
        stallTask?.cancel()
        stallTask = nil
    }

    private func tearDown(droppingAutoplay reason: String = "stopped") {
        dropAutoplayRefill(reason)
        endAutoplayWait("dropped", stop: false)
        generation += 1
        cancelRecovery()
        cancelStallWatch()
        clientTask?.cancel()
        clientTask = nil
        slots = []
        keptNext = nil
        client = nil
        wantsToPlay = false
        delivery = nil
        transcodeBitRate = nil
        engineDuration = nil
        engine.setItems([])
    }

    // MARK: - Downloads and listening

    private func localSource(for track: Track) -> StreamSource? {
        guard let scope, let url = localFiles?.localFile(for: track.id, in: scope) else { return nil }
        return StreamSource(trackID: track.id, url: url, delivery: .local)
    }

    /// Playing a downloaded song needs no connection, but the songs after it might: connect
    /// in the background (at most every 30 s) and fill the look-ahead when it works.
    private func connectInBackground() {
        guard client == nil, clientTask == nil, let scope else { return }
        let window = queue.window(lookAhead: Self.lookAhead)
        guard window.contains(where: { localSource(for: $0.track) == nil }) else { return }
        if let last = lastBackgroundConnect, ContinuousClock.now - last < .seconds(30) { return }
        lastBackgroundConnect = .now
        let started = ContinuousClock.now
        clientTask = Task {
            defer { clientTask = nil }
            let result: Result<any StreamClient, any Error>
            do {
                result = .success(try await sources.streamClient(for: scope, reverify: false))
            } catch {
                result = .failure(error)
            }
            recordAddress(result, since: started, ", in the background")
            guard let fresh = try? result.get(), scope == self.scope, client == nil, !Task.isCancelled
            else { return }
            client = fresh
            connectionRevision += 1
            refreshWindow(rebuildCurrent: false)
        }
    }

    private func reportLocalPlay(_ slot: PlayerItemSpec) {
        if slot.source.delivery == .local, localFiles != nil {
            onLocalPlay?(slot.source.trackID)
        }
    }

    private func startListen() {
        guard let entry = queue.current else { return }
        listen.start(entryID: entry.id, trackID: entry.track.id, duration: duration, at: elapsed)
    }

    private func finishListen(_ ending: ListenTracker.Ending) {
        if let event = listen.finish(ending, at: Date()) {
            onListen?(event)
        }
    }

    // MARK: - Persistence and observers

    private func save() {
        guard let store, let scope else { return }
        let snapshot = PlaybackSnapshot(queue: queue, position: elapsed)
        lastSavedElapsed = elapsed
        let previous = saveChain
        saveChain = Task {
            await previous?.value
            do {
                try await store.save(snapshot, for: scope)
            } catch {
                Self.logger.error("Couldn't save the queue: \(Redactor.describe(error), privacy: .public)")
            }
        }
    }

    private func notify() {
        onNowPlayingChange?()
    }

    // MARK: - Autoplay
    //
    // When the user's queue is about to run out with Repeat off, similar songs for the user's
    // last own song are asked of `autoplayProvider` and appended as autoplayed entries (Phase 38).
    // At most one valid refill is out. Whatever makes it stale (a new queue, another account,
    // the switch, Repeat, another seed) drops it at once, so a new one can be asked; when a
    // dropped call returns, its answer is ignored. The engine is told nothing new: the appended
    // songs reach it through the window, as any queue edit does.

    /// A refill is asked when this many songs or fewer follow the current one.
    public static let autoplayThreshold = 2
    /// The most songs one batch adds.
    public static let autoplayBatchLimit = 10

    /// The user's switch (Settings, Up Next). Off removes the upcoming autoplayed songs; the
    /// current song keeps playing.
    public var autoplayEnabled = true {
        didSet {
            guard oldValue != autoplayEnabled else { return }
            autoplayEmpty = nil
            if autoplayEnabled {
                considerAutoplay()
            } else {
                dropAutoplayRefill("off")
                endAutoplayWait("dropped", stop: true)
                if !queue.upcomingAutoplay.isEmpty { editQueue { $0.removeUpcomingAutoplay() } }
            }
        }
    }

    /// Picks similar songs (the app sets it); nil: no autoplay. It should return within its own
    /// deadline, and promptly once its task is cancelled (a dropped refill is cancelled): the
    /// coordinator never waits for it longer than `autoplayLateWait` at the end of the queue.
    @ObservationIgnored public var autoplayProvider: (@MainActor (AutoplayRequest) async -> AutoplayBatch)? {
        didSet { considerAutoplay() }
    }

    /// How long the end of the queue waits for a batch that is being picked (tests shorten it).
    @ObservationIgnored var autoplayLateWait: Duration = .seconds(5)
    /// How the late-batch wait sleeps `autoplayLateWait` (tests fire it by hand). A cancelled
    /// wait's sleep may still return: the wait checks for its cancellation after it.
    @ObservationIgnored var autoplaySleep: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    /// Refills asked so far: each one's identity.
    @ObservationIgnored private var autoplayRefills = 0
    /// The valid refill that is out: its identity, its task and what it asked.
    @ObservationIgnored private var autoplayRefill: (id: Int, task: Task<Void, Never>, request: AutoplayRequest)?
    /// Batches applied since the queue was last replaced.
    @ObservationIgnored private var autoplayBatches = 0
    /// The seed and network state whose last answer added nothing: not asked again for them.
    @ObservationIgnored private var autoplayEmpty: (seedID: String, downloadedOnly: Bool)?
    /// A restored queue asks nothing until the user plays it.
    @ObservationIgnored private var autoplayHeld = false
    /// The end of the queue waiting for a batch (gotcha 8): since when, and its timeout.
    @ObservationIgnored private var autoplayWait: (started: ContinuousClock.Instant, timeout: Task<Void, Never>)?

    /// Asks for a batch when every condition holds. Called after anything that changes the
    /// queue, the current entry or the inputs below.
    private func considerAutoplay() {
        if let refill = autoplayRefill, let reason = autoplayDropReason(refill.request) {
            dropAutoplayRefill(reason)
            endAutoplayWait("dropped", stop: true)
        }
        guard autoplayEnabled, let provider = autoplayProvider, let scope, queue.current != nil,
              queue.repeatMode == .off, queue.upNext.count <= Self.autoplayThreshold,
              let seed = queue.lastOwnTrack, autoplayRefill == nil else { return }
        if autoplayHeld {
            guard wantsToPlay else { return }
            autoplayHeld = false
        }
        let downloadedOnly = !isNetworkAvailable
        if let empty = autoplayEmpty {
            if empty.seedID == seed.id, empty.downloadedOnly == downloadedOnly { return }
            autoplayEmpty = nil
        }
        let request = AutoplayRequest(scope: scope, seed: seed, queuedTrackIDs: Set(queue.items.map(\.track.id)),
                                      downloadedOnly: downloadedOnly, batchNumber: autoplayBatches)
        autoplayRefills += 1
        let id = autoplayRefills
        let started = ContinuousClock.now
        eventLog?.record("autoplay ask left \(queue.upNext.count) batch \(autoplayBatches) offline \(downloadedOnly ? 1 : 0)")
        let task = Task { [weak self] in
            let batch = await provider(request)
            self?.finishAutoplayRefill(batch, id: id, started: started)
        }
        autoplayRefill = (id, task, request)
    }

    /// The provider answered: applied only if nothing it was asked for has changed meanwhile.
    private func finishAutoplayRefill(_ batch: AutoplayBatch, id: Int, started: ContinuousClock.Instant) {
        // A refill dropped while it was out was logged then; its answer is ignored.
        guard let refill = autoplayRefill, refill.id == id else { return }
        autoplayRefill = nil
        let request = refill.request
        // Every change that makes a refill stale drops it at once; this only guards against one missed.
        if let reason = autoplayDropReason(request) {
            eventLog?.record("autoplay drop \(reason)")
            endAutoplayWait("dropped", stop: true)
            considerAutoplay()
            return
        }
        var queued = Set(queue.items.map(\.track.id))
        var added: [Track] = []
        for track in batch.tracks where added.count < Self.autoplayBatchLimit && queued.insert(track.id).inserted {
            added.append(track)
        }
        eventLog?.record("autoplay \(added.isEmpty ? "none" : "add \(added.count)") of \(batch.tracks.count) "
            + "in \(Self.milliseconds(since: started)) ms, server \(Self.describe(batch))")
        guard !added.isEmpty else {
            autoplayEmpty = (request.seed.id, request.downloadedOnly)
            endAutoplayWait("none", stop: true)
            return
        }
        autoplayBatches += 1
        queue.appendAutoplay(added)
        if let wait = autoplayWait {
            // The last song ended while this batch was picked: its first song starts now.
            wait.timeout.cancel()
            autoplayWait = nil
            eventLog?.record("autoplay late start \(Self.milliseconds(since: wait.started)) ms")
            if queue.advance(manual: false) {
                startCurrent(at: 0, play: true)
            } else {
                stopAtEndOfQueue()
            }
        } else {
            refreshWindow(rebuildCurrent: false)
            // A downloaded song may be playing without a connection: the streamed songs of the
            // batch need one to be opened ahead (guarded and throttled there).
            connectInBackground()
            notify()
        }
        save()
        considerAutoplay()
    }

    /// Why a refill's batch must not be applied now, or nil.
    private func autoplayDropReason(_ request: AutoplayRequest) -> String? {
        if request.scope != scope { return "scope" }
        if !autoplayEnabled { return "off" }
        if queue.repeatMode != .off { return "repeat" }
        if queue.lastOwnTrack?.id != request.seed.id { return "seed" }
        return nil
    }

    /// Drops the refill that is out, if any: logged now, cancelled, and its answer ignored
    /// when it comes. A new refill can be asked at once.
    private func dropAutoplayRefill(_ reason: String) {
        guard let refill = autoplayRefill else { return }
        autoplayRefill = nil
        refill.task.cancel()
        eventLog?.record("autoplay drop \(reason)")
    }

    /// A new queue: its batches count from 0 and nothing is remembered of the old one.
    private func resetAutoplayForNewQueue() {
        autoplayBatches = 0
        autoplayEmpty = nil
        autoplayHeld = false
    }

    private func autoplayQueueReplaced() {
        dropAutoplayRefill("replaced")
        endAutoplayWait("user", stop: false)
        resetAutoplayForNewQueue()
    }

    private func autoplayNetworkChanged() {
        autoplayEmpty = nil
        considerAutoplay()
    }

    /// The last song ended with nothing after it. While a refill for this queue is out (one is
    /// asked now if it can be), playback shows Loading for up to `autoplayLateWait` instead of
    /// stopping; returns false when there is nothing to wait for. A wait already running goes on
    /// (the engine said the end twice).
    ///
    /// A refill made stale by a seed change is dropped by the queue edit that changed the seed,
    /// and a new one is asked then; `considerAutoplay()` here drops any stale one left and asks
    /// anew, so the end waits only for a valid refill (review item 6).
    private func waitForLateAutoplay() -> Bool {
        if autoplayWait != nil { return true }
        guard wantsToPlay else { return false }
        considerAutoplay()
        guard autoplayRefill != nil else { return false }
        status = .loading
        elapsed = 0
        delivery = nil
        transcodeBitRate = nil
        let wait = autoplayLateWait
        let sleep = autoplaySleep
        let timeout = Task { [weak self] in
            await sleep(wait)
            guard !Task.isCancelled else { return }
            self?.endAutoplayWait("timeout", stop: true)
        }
        autoplayWait = (.now, timeout)
        eventLog?.record("autoplay wait")
        notify()
        return true
    }

    /// Ends a wait for a late batch; with `stop`, in the end of the queue as without autoplay.
    private func endAutoplayWait(_ reason: String, stop: Bool) {
        guard let wait = autoplayWait else { return }
        wait.timeout.cancel()
        autoplayWait = nil
        eventLog?.record("autoplay wait ended \(reason)")
        if stop {
            stopAtEndOfQueue()
            save()
        }
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        Int(((ContinuousClock.now - start).timeInterval * 1_000).rounded())
    }

    /// The server's part of a batch for the log: a fixed word, a count and milliseconds.
    private static func describe(_ batch: AutoplayBatch) -> String {
        let word = switch batch.server {
        case .notAsked: "notAsked"
        case .answered(let count): "answered \(count)"
        case .timedOut: "timedOut"
        case .failed: "failed"
        }
        return batch.serverMilliseconds.map { "\(word) in \($0) ms" } ?? word
    }
}
