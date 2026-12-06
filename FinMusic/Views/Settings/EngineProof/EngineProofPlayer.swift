#if DEBUG
import Foundation
import JellyfinMusicCore
import Network
import Observation

/// The proof player of Phase 33: the song that is current in the app's player, played through
/// the engine's own output (`EngineOutput`), with the measurements of decision 3.
///
/// It is **not** a `PlayerEngine` and isn't wired to the coordinator, the queue, Now Playing or
/// the remote commands. The only things it does to the app's player: it pauses it with the public
/// `PlaybackCoordinator.pause()` when the proof starts, and it stops itself as soon as the app's
/// player wants to play again, so the two never sound together.
///
/// - **Source:** `AccountsModel` as `PlaybackSourceProvider`, the original (`.direct`) of a FLAC.
///   Anything else is said on the screen (`EngineProofNotice`) and nothing plays. A metered
///   network (the app's rule: expensive or constrained) refuses.
/// - **Storage:** one fixed folder in the temporary folder, emptied when the screen opens and
///   when it closes; the fetchers name their files themselves (`<UUID>.rangecache`).
/// - **Log:** number-only lines (`EngineProofLog`) through the coordinator's playback log. A song's
///   title is shown on the screen only.
/// - **Runs:** every `await` is followed by a check of `runID`: the user may have stopped, left
///   the screen or started again meanwhile, and a late answer must not touch the newer run.
/// - **The watchdog** (`EngineProofWatchdog`, after the iPhone's first timer test): armed after
///   each Play and each start of the engine's clock; when the output says it plays with audio
///   enqueued and its clock hasn't moved for 1 s, it logs `stuck` and rebuilds the output's
///   renderer (`EngineOutput.recover()`), once; stuck again after that, it logs
///   `stuckAfterRecovery` and the screen says so.
/// - **A media services reset** rebuilds the renderer too, once (`EngineProofRebuild`): between
///   the lost and the reset notifications the engine's `rendererNeedsRebuild` (-11819) only
///   logs and the reset rebuilds; without a lost notification the engine's saying so rebuilds
///   once (again only after a reset or a Play), and a reset within 5 s of that only sets the
///   session up again. A reset whose activation fails while the proof plays pauses it instead;
///   the next Play rebuilds.
@MainActor
@Observable
final class EngineProofPlayer {
    enum Phase: Equatable {
        case idle
        /// Getting the source and the audio session; nothing plays yet.
        case preparing
        case running
        /// Letting go of the output and the fetchers; a new start waits for it.
        case stopping
    }

    /// A start the user asked for (a pick or a scrub), waiting for the engine's `started` of the
    /// same song and sample.
    private struct Pending {
        let id: Int
        let kind: EngineProofSound.Kind
        let song: Int
        let sample: Int64
        /// The tap, or the end of the scrub.
        let tappedAt: ContinuousClock.Instant
        /// The song's fetcher as looked at right after the release, before the seek (a pick's
        /// fetcher is new: no requests, nothing cached).
        var requestsBefore: Int?
        var cachedBefore: [Range<Int64>]?
        /// A pick's parts: the source known, the session active, the load sent.
        var sourceReady: ContinuousClock.Instant?
        var sessionActive: ContinuousClock.Instant?
        var loadSent: ContinuousClock.Instant?
    }

    /// A start the engine reported, waiting for the clock to be seen moving.
    private struct Measuring {
        var sound: EngineProofSound
        /// The tap it is measured from (nil for a start the engine made by itself), and the
        /// fetcher's request count then.
        let tappedAt: ContinuousClock.Instant?
        let requestsBefore: Int?
        /// When the proof handled the engine's `started`.
        let startedAt: ContinuousClock.Instant
    }

    private struct Opened {
        let sampleRate: Int
        let total: Int64
        let audioStart: Int64
        let fileLength: Int64
    }

    /// What the join of two songs showed.
    struct Join: Equatable {
        let song: Int
        let clockSample: Int64?
        let tick: Int64?
    }

    // MARK: - What the screen shows

    private(set) var phase: Phase = .idle
    /// The current song's title: on the screen only, never in a log line.
    private(set) var title: String?
    private(set) var nextTitle: String?
    private(set) var format: String?
    /// Nil until the path monitor has said.
    private(set) var network: EngineProofNetwork?
    /// The app's rule: the path is expensive (cellular, a Personal Hotspot) or constrained (Low
    /// Data Mode).
    private(set) var isMetered = false
    private(set) var notice: EngineProofNotice?
    private(set) var failureText: String?
    private(set) var engineState: EngineState?
    /// What the user last asked: play (true) or pause.
    private(set) var wantsToPlay = false
    private(set) var positionSeconds = 0.0
    private(set) var durationSeconds = 0.0
    private(set) var fraction = 0.0
    /// The arrived parts of the song's file, by bytes (approximate in time).
    private(set) var parts: [EngineProofBar.Part] = []
    private(set) var sounds: [EngineProofSound] = []
    private(set) var join: Join?
    private(set) var stalls = 0
    private(set) var nextQueued = false
    /// The output's renderer rebuilds in this run, and its renderer's status as last seen.
    private(set) var recoveries = 0
    private(set) var rendererStatus: EngineRendererStatus?
    /// The latest numbers-only lines (without the prefix), newest last.
    private(set) var lines: [String] = []

    var isActive: Bool { phase == .preparing || phase == .running }
    var canStart: Bool { phase == .idle && network != nil }
    var canControl: Bool { phase == .running }
    /// Pause also works while the run prepares: the load is then sent paused.
    var canPause: Bool { isActive && wantsToPlay }
    var canScrub: Bool { phase == .running && (opened[currentTag]?.total ?? 0) > 0 }
    var picks: [EngineProofSound] { sounds.filter { $0.kind == .pick } }
    var scrubs: [EngineProofSound] { sounds.filter { $0.kind == .scrub } }
    var recoverySounds: [EngineProofSound] { sounds.filter { $0.kind == .recovery } }

    // MARK: - Private state

    @ObservationIgnored private let coordinator: PlaybackCoordinator
    @ObservationIgnored private let sources: any PlaybackSourceProvider
    @ObservationIgnored private let session = EngineProofSession()
    @ObservationIgnored private var output: EngineOutput?
    /// The fetcher of each song of the run, by the tag the engine knows it by (1, then 2).
    @ObservationIgnored private var fetchers: [Int: RangeFetcher] = [:]
    private var opened: [Int: Opened] = [:]
    @ObservationIgnored private var runID = 0
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// The latest stop's clean-up (the output, the fetchers, the folder).
    @ObservationIgnored private var stopTask: Task<Void, Never>?
    /// The scrubs' look at the fetcher and their seeks, one after another in order.
    @ObservationIgnored private var scrubTask: Task<Void, Never>?
    @ObservationIgnored private var monitor: NWPathMonitor?
    /// Oldest first; a `started` that matches one drops it and the older ones (superseded).
    @ObservationIgnored private var pendings: [Pending] = []
    @ObservationIgnored private var pendingCount = 0
    @ObservationIgnored private var measuring: Measuring?
    @ObservationIgnored private var joinPending: (song: Int, tick: Int64?)?
    /// The song at the clock as last seen.
    @ObservationIgnored private var currentTag = 1
    /// Where a scrub asked to go, held until the engine has started there (so the slider doesn't
    /// jump back to the old position meanwhile).
    @ObservationIgnored private var scrubFraction: Double?
    @ObservationIgnored private var watchdog = EngineProofWatchdog()
    /// When it was last armed: only a look begun after that counts (an older one may show the
    /// clock from before a seek, which would pass for a move).
    @ObservationIgnored private var watchdogArmedAt: ContinuousClock.Instant?
    /// When the proof last asked the output to rebuild its renderer: a recovery's "to sound"
    /// counts from here.
    @ObservationIgnored private var recoveryAskedAt: ContinuousClock.Instant?
    /// When to rebuild the output's renderer after the audio server went away (one at a time,
    /// none while the services are lost, one per reset): `EngineProofRebuild`.
    @ObservationIgnored private var rebuildRule = EngineProofRebuild()

    /// How often the output is looked at while a start or a join waits to be seen, and otherwise.
    /// Setting what waits restarts the loop, so a look comes at once rather than after a slow wait.
    private static let fastPoll = Duration.milliseconds(20)
    private static let slowPoll = Duration.milliseconds(100)
    private static let screenLineLimit = 40

    init(coordinator: PlaybackCoordinator, sources: any PlaybackSourceProvider) {
        self.coordinator = coordinator
        self.sources = sources
        session.onInterruptionBegan = { [weak self] reason in self?.interruptionBegan(reason: reason) }
        session.onInterruptionEnded = { [weak self] shouldResume in self?.interruptionEnded(shouldResume: shouldResume) }
        session.onOutputRouteLost = { [weak self] in self?.outputRouteLost() }
        session.onRouteChange = { [weak self] reason in self?.routeChanged(reason) }
        session.onMediaServicesLost = { [weak self] in self?.mediaServicesLost() }
        session.onMediaServicesReset = { [weak self] in self?.mediaServicesReset() }
        session.onAppTransition = { [weak self] transition in self?.appTransition(transition) }
    }

    // MARK: - The screen opens and closes

    /// The cache folder is emptied and the network watched.
    func open() {
        Self.emptyCache()
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let kind = EngineProofNetwork.kind(
                isSatisfied: path.status == .satisfied, usesWiFi: path.usesInterfaceType(.wifi),
                usesWired: path.usesInterfaceType(.wiredEthernet), usesCellular: path.usesInterfaceType(.cellular)
            )
            // The app's rule for a metered network (`PlaybackSystem`).
            let metered = path.isExpensive || path.isConstrained
            Task { @MainActor in self?.networkChanged(kind, isMetered: metered) }
        }
        monitor.start(queue: DispatchQueue(label: "com.AC.FinMusic.engineproof.path"))
        self.monitor = monitor
    }

    /// Stops the proof, closes the fetchers and empties the cache folder (once they are closed).
    /// The emptying doesn't need this player: the view lets go of it right after this call.
    func close() {
        session.stopObserving()
        monitor?.cancel()
        monitor = nil
        switch phase {
        case .idle:
            Self.emptyCache()
        case .stopping:
            // A stop under way empties the folder when it ends; this one makes sure of it.
            let previous = stopTask
            Task {
                await previous?.value
                Self.emptyCache()
            }
        case .preparing, .running:
            stop(reason: .screen)
        }
    }

    private func networkChanged(_ kind: EngineProofNetwork, isMetered metered: Bool) {
        guard kind != network || metered != isMetered else { return }
        network = kind
        isMetered = metered
        record(EngineProofLog.network(kind, isMetered: metered))
        // The proof stays off metered networks: a run that finds itself on one ends. (Until it has
        // ended, the fetcher's requests may go over cellular for a moment: its session allows it.)
        if metered || kind == .cellular, isActive {
            notice = .metered
            stop(reason: .network)
        }
    }

    // MARK: - Start and stop

    func start() {
        guard canStart, let network else { return }
        let tappedAt = ContinuousClock.now
        let item = coordinator.current
        let scope = coordinator.scope
        notice = nil
        failureText = nil
        if let refusal = EngineProofGate.evaluate(
            hasSong: item != nil, hasAccount: scope != nil, container: item?.track.container, delivery: nil, network: network,
            isMetered: isMetered
        ) {
            refuse(refusal)
            return
        }
        guard let item, let scope else { return }
        record(EngineProofLog.user(.start))
        resetRun()
        title = item.track.title
        phase = .preparing
        // Wanted from the tap: a pause while the run prepares sends the load paused.
        wantsToPlay = true
        runID += 1
        let run = runID
        // The app's player is paused (public API); the proof stops itself if it wants to play again.
        if coordinator.wantsToPlay { coordinator.pause() }
        watchAppPlayer(run)
        session.startObserving()
        startTask = Task { [weak self] in await self?.begin(item, in: scope, run: run, tappedAt: tappedAt) }
    }

    private func begin(_ item: QueueItem, in scope: LibraryScope, run: Int, tappedAt: ContinuousClock.Instant) async {
        // The session activates while the source is asked for: both are part of "pick to sound".
        let session = session
        let activation = Task { () async throws -> ContinuousClock.Instant in
            try await session.activate()
            return .now
        }
        do {
            let client = try await sources.streamClient(for: scope, reverify: false)
            guard run == runID else { return }
            let source = try client.source(for: item.track, startAt: 0, forceTranscode: false, quality: .original)
            let sourceReady = ContinuousClock.now
            if let refusal = EngineProofGate.evaluate(
                hasSong: true, hasAccount: true, container: item.track.container, delivery: source.delivery,
                network: network ?? .other, isMetered: isMetered
            ) {
                // Nothing was made yet: back to idle, and this run's watchers end.
                runID += 1
                phase = .idle
                wantsToPlay = false
                refuse(refusal)
                return
            }
            // No await from here to the registration: a stop in between can't miss these.
            try prepareFolder()
            let fetcher = try RangeFetcher(
                source: source, cacheFolder: Self.cacheFolder, options: RangeFetcher.Options(fillsInBackground: false),
                log: makeSink("fetcher")
            )
            let output = EngineOutput(options: EngineOptions(), log: makeSink(nil))
            self.output = output
            fetchers[1] = fetcher
            var pick = newPending(kind: .pick, song: 1, sample: 0, tappedAt: tappedAt)
            pick.requestsBefore = 0
            pick.cachedBefore = []
            pick.sourceReady = sourceReady
            startEvents(of: output, run: run)
            startPolling(run: run)
            let sessionActive = try await activation.value
            guard run == runID else { return }
            record(EngineProofLog.sessionActivated)
            phase = .running
            // Paused while it prepared: loaded paused, and nothing is measured.
            let playing = wantsToPlay
            pick.sessionActive = sessionActive
            pick.loadSent = .now
            if playing { pendings.append(pick) }
            func since(_ instant: ContinuousClock.Instant?) -> Double? { instant.map { Self.seconds($0 - tappedAt) } }
            record(EngineProofLog.pickParts(source: since(pick.sourceReady), session: since(pick.sessionActive), loadSent: since(pick.loadSent)))
            await output.load(EngineSong(tag: 1, fetcher: fetcher), from: 0, next: nil, playing: playing)
        } catch {
            guard run == runID else { return }
            fail(EngineFailure(error))
        }
    }

    /// The user stops, the app's player wants to play, the screen closes, the network became
    /// metered, or the engine failed. The session is left as it is (see `EngineProofSession`).
    func stop(reason: EngineProofLog.StopReason = .user) {
        guard phase == .preparing || phase == .running else { return }
        record(EngineProofLog.stop(reason: reason))
        runID += 1
        phase = .stopping
        startTask?.cancel()
        eventsTask?.cancel()
        pollTask?.cancel()
        startTask = nil
        eventsTask = nil
        pollTask = nil
        scrubTask?.cancel()
        scrubTask = nil
        pendings = []
        measuring = nil
        joinPending = nil
        scrubFraction = nil
        watchdog.disarm()
        recoveryAskedAt = nil
        rebuildRule = EngineProofRebuild()
        wantsToPlay = false
        engineState = nil
        let output = output
        let closing = Array(fetchers.values)
        self.output = nil
        fetchers = [:]
        // The output closes the fetchers it owns; the ones it was never given are closed here.
        // The folder is emptied after (without this player, which may be gone by then: the
        // screen closing lets go of it), and only then may a new run start.
        stopTask = Task { [weak self] in
            await output?.stop()
            for fetcher in closing { await fetcher.close() }
            Self.emptyCache()
            self?.phase = .idle
        }
    }

    private func refuse(_ refusal: EngineProofNotice) {
        notice = refusal
        record(EngineProofLog.refused(refusal))
    }

    private func fail(_ failure: EngineFailure) {
        notice = EngineProofGate.notice(for: failure)
        failureText = notice == nil ? EngineProofLog.failureText(failure) : nil
        record(EngineProofLog.failed(failure))
        stop(reason: .engineFailure)
    }

    private func resetRun() {
        title = nil
        nextTitle = nil
        format = nil
        engineState = nil
        wantsToPlay = false
        positionSeconds = 0
        durationSeconds = 0
        fraction = 0
        parts = []
        sounds = []
        join = nil
        stalls = 0
        nextQueued = false
        lines = []
        opened = [:]
        pendings = []
        measuring = nil
        joinPending = nil
        currentTag = 1
        scrubFraction = nil
        recoveries = 0
        rendererStatus = nil
        watchdog = EngineProofWatchdog()
        watchdogArmedAt = nil
        recoveryAskedAt = nil
        rebuildRule = EngineProofRebuild()
    }

    // MARK: - Play, pause, scrub, next

    /// Pauses; while the run prepares, the load is then sent paused (`begin`).
    func pause() {
        guard isActive, wantsToPlay else { return }
        record(EngineProofLog.user(.pause))
        wantsToPlay = false
        // A measurement under way can't finish while paused, nor can the clock be stuck.
        pendings = []
        measuring = nil
        scrubFraction = nil
        watchdog.disarm()
        guard phase == .running, let output else { return }
        Task { await output.pause() }
    }

    /// Plays from the screen, also after an interruption (the session is activated again first).
    func play() {
        guard phase == .running, let output, !wantsToPlay else { return }
        record(EngineProofLog.user(.play))
        record(EngineProofLog.sessionFacts(session.facts))
        wantsToPlay = true
        // The engine's `rendererNeedsRebuild` may rebuild once more from here.
        rebuildRule.userPlayed()
        let run = runID
        Task { [weak self] in
            do {
                try await self?.session.activate()
            } catch {
                guard let self, run == self.runID else { return }
                self.record(EngineProofLog.activation(errorCode: (error as NSError).code))
                self.fail(EngineFailure(error))
                return
            }
            // Re-checked after the wait: a pause, an interruption or a lost route meanwhile wins
            // (otherwise sound would come from the speaker after headphones were pulled).
            guard let self, run == self.runID else { return }
            self.record(EngineProofLog.activation(errorCode: nil))
            guard self.wantsToPlay else { return }
            // After a reset whose activation failed: the renderer is rebuilt now, in the active
            // session (while paused; the Play below starts it).
            if self.rebuildRule.playActivated() {
                await self.rebuild(output, run: run)
                guard run == self.runID, self.wantsToPlay else { return }
            }
            await output.play()
            guard run == self.runID, self.wantsToPlay else { return }
            // The clock should move from here: watched, at the fast pace.
            self.armWatchdog(byUser: true)
            self.restartPolling()
        }
    }

    /// A seek on release of the slider; measured from this moment. The song's fetcher is looked
    /// at first (what had arrived, its requests), then the seek is sent: so whether the landing
    /// frame's bytes had arrived before the scrub is exact. Scrubs go to the engine in order.
    func scrub(toFraction target: Double) {
        guard canScrub, let output, let info = opened[currentTag] else { return }
        let lifted = ContinuousClock.now
        let tag = currentTag
        let sample = EngineProofMath.sample(atFraction: target, totalSamples: info.total)
        record(EngineProofLog.scrub(song: tag, sample: sample))
        // The slider stays where it was released until the next look at the output.
        fraction = target
        let measured: Int?
        if wantsToPlay {
            scrubFraction = target
            let pending = newPending(kind: .scrub, song: tag, sample: sample, tappedAt: lifted)
            pendings.append(pending)
            measured = pending.id
        } else {
            // Paused: nothing sounds, so nothing is measured; the position just moves.
            pendings = []
            measuring = nil
            scrubFraction = nil
            measured = nil
        }
        let fetcher = fetchers[tag]
        let run = runID
        let previous = scrubTask
        scrubTask = Task { [weak self] in
            await previous?.value
            if let measured {
                let before = await fetcher?.snapshot
                guard let self, run == self.runID else { return }
                if let index = self.pendings.firstIndex(where: { $0.id == measured }) {
                    self.pendings[index].requestsBefore = before?.requestCount
                    self.pendings[index].cachedBefore = before?.cachedRanges
                }
            }
            guard let self, run == self.runID else { return }
            await output.seek(toSample: sample)
        }
        restartPolling()
    }

    /// The next entry of the app's queue plays after this song, on the same timeline. Not skipped
    /// ahead when it isn't FLAC: the notice says so and this song plays alone.
    func queueNext() {
        guard phase == .running, let output, !nextQueued, let scope = coordinator.scope else { return }
        notice = nil
        guard let item = coordinator.queue.upNext.first else {
            refuse(.nextUnavailable)
            return
        }
        if let refusal = EngineProofGate.evaluateNext(container: item.track.container, delivery: nil) {
            refuse(refusal)
            return
        }
        nextQueued = true
        nextTitle = item.track.title
        let run = runID
        Task { [weak self] in await self?.prepareNext(item, in: scope, run: run, output: output) }
    }

    private func prepareNext(_ item: QueueItem, in scope: LibraryScope, run: Int, output: EngineOutput) async {
        do {
            let client = try await sources.streamClient(for: scope, reverify: false)
            guard run == runID else { return }
            let source = try client.source(for: item.track, startAt: 0, forceTranscode: false, quality: .original)
            if let refusal = EngineProofGate.evaluateNext(container: item.track.container, delivery: source.delivery) {
                nextQueued = false
                refuse(refusal)
                return
            }
            // Registered with no await in between, so a stop closes it.
            try prepareFolder()
            let fetcher = try RangeFetcher(
                source: source, cacheFolder: Self.cacheFolder, options: RangeFetcher.Options(fillsInBackground: false),
                log: makeSink("fetcher")
            )
            fetchers[2] = fetcher
            await output.setNext(EngineSong(tag: 2, fetcher: fetcher))
            guard run == runID else { return }
            record(EngineProofLog.nextQueued(song: 2))
        } catch {
            guard run == runID else { return }
            nextQueued = false
            refuse(.nextUnavailable)
        }
    }

    // MARK: - The app's player, the session, the network

    /// Calls `appPlayerChanged` when the app's player's "wants to play" changes (once per
    /// registration: the observation is registered again after each change).
    private func watchAppPlayer(_ run: Int) {
        withObservationTracking {
            _ = coordinator.wantsToPlay
        } onChange: { [weak self] in
            Task { @MainActor in self?.appPlayerChanged(run: run) }
        }
    }

    private func appPlayerChanged(run: Int) {
        guard run == runID, isActive else { return }
        if coordinator.wantsToPlay {
            stop(reason: .appPlayer)
        } else {
            watchAppPlayer(run)
        }
    }

    /// Pauses, also while the run prepares.
    private func interruptionBegan(reason: EngineProofInterruptionReason?) {
        guard isActive else { return }
        record(EngineProofLog.interruptionBegan(reason: reason))
        pause()
    }

    /// Stays paused: the user plays again from the screen.
    private func interruptionEnded(shouldResume: Bool) {
        guard isActive else { return }
        record(EngineProofLog.interruptionEnded(shouldResume: shouldResume))
    }

    private func outputRouteLost() {
        guard isActive else { return }
        record(EngineProofLog.routeLost)
        pause()
    }

    /// Every route change, by its reason (a lost device also pauses: `outputRouteLost`).
    private func routeChanged(_ reason: EngineProofRouteReason) {
        record(EngineProofLog.routeChange(reason))
    }

    private func appTransition(_ transition: EngineProofAppTransition) {
        record(EngineProofLog.app(transition))
        // Back in front or about to leave: what the renderer says then.
        if transition == .becameActive || transition == .enteredBackground { logRenderer() }
    }

    /// Until the reset, a renderer made would fail again: the engine's `rendererNeedsRebuild`
    /// only logs, and the reset rebuilds (`EngineProofRebuild`).
    private func mediaServicesLost() {
        record(EngineProofLog.mediaServicesLost)
        rebuildRule.servicesWereLost()
    }

    /// The audio server restarted: everything made with it is gone. The category is set again
    /// (and the session activated while the proof plays), then the output rebuilds its renderer
    /// from the cached bytes; a paused proof stays paused. One rebuild per reset (none when the
    /// engine's `rendererNeedsRebuild` rebuilt just before it; the engine's saying so during the
    /// activation doesn't ask a second one: the rebuild is claimed here), by `EngineProofRebuild`.
    /// When the activation fails while playing, the proof pauses instead of rebuilding into an
    /// inactive session; the next Play activates and rebuilds.
    private func mediaServicesReset() {
        record(EngineProofLog.mediaServicesReset)
        let rebuilds = rebuildRule.servicesWereReset(at: .now)
        guard phase == .running, output != nil else {
            if rebuilds { rebuildRule.rebuildEnded() }
            return
        }
        let run = runID
        let playing = wantsToPlay
        Task { [weak self] in
            guard let self else { return }
            do {
                if playing {
                    try await self.session.activate()
                } else {
                    try await self.session.setCategory()
                }
                guard run == self.runID else { return }
                self.record(playing ? EngineProofLog.activation(errorCode: nil) : EngineProofLog.categorySet)
            } catch {
                guard run == self.runID else { return }
                self.record(EngineProofLog.activation(errorCode: (error as NSError).code))
                if playing {
                    self.rebuildRule.activationFailedWhilePlaying(rebuilding: rebuilds)
                    self.pause()
                    return
                }
            }
            if rebuilds { self.sendRebuild() }
        }
    }

    /// Asks the output to rebuild its renderer (the watchdog), unless a rebuild is under way or
    /// the services are lost; what follows comes as its events (`recovered`, then a start of the
    /// reason `.recovery`).
    private func recoverOutput() {
        guard phase == .running, output != nil, rebuildRule.watchdogStuck() else { return }
        sendRebuild()
    }

    /// Sends the rebuild `rebuildRule` claimed.
    private func sendRebuild() {
        guard phase == .running, let output else {
            rebuildRule.rebuildEnded()
            return
        }
        let run = runID
        Task { [weak self] in await self?.rebuild(output, run: run) }
    }

    /// The output rebuilds its renderer; when it did nothing (nothing plays), a later need may
    /// ask again (otherwise its `recovered` lets go of the claim).
    private func rebuild(_ output: EngineOutput, run: Int) async {
        recoveryAskedAt = .now
        let rebuilt = await output.recover()
        guard run == runID, !rebuilt else { return }
        rebuildRule.rebuildEnded()
        recoveryAskedAt = nil
    }

    /// One line with the renderer's status, code and rate, from a fresh snapshot.
    private func logRenderer() {
        guard phase == .running, let output else { return }
        let run = runID
        Task { [weak self] in
            let snapshot = await output.snapshot()
            guard let self, run == self.runID else { return }
            self.record(EngineProofLog.renderer(snapshot))
        }
    }

    // MARK: - The engine's events and the output's clock

    private func startEvents(of output: EngineOutput, run: Int) {
        eventsTask = Task { [weak self] in
            for await event in output.events {
                guard let self, run == self.runID else { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: EngineOutput.Event) {
        switch event {
        case .opened(let song, let sampleRate, let bits, let channels, let total, let audioStart, let fileLength, _, _):
            opened[song] = Opened(sampleRate: sampleRate, total: total, audioStart: audioStart, fileLength: fileLength)
            if song == 1 {
                format = "\(sampleRate) Hz, \(bits) bit, \(channels) channels"
            }
            record(EngineProofLog.opened(
                song: song, sampleRate: sampleRate, bitsPerSample: bits, channels: channels, totalSamples: total,
                audioStart: audioStart, fileLength: fileLength
            ))
        case .started(let start):
            started(start)
        case .stalled(let song, let sample):
            stalls += 1
            record(EngineProofLog.stalled(song: song, sample: sample))
        case .resumed(let song, let sample, let seconds, _):
            record(EngineProofLog.resumed(song: song, sample: sample, stalledSeconds: seconds))
        case .songChanged(let song, let joinTick):
            joinPending = (song, joinTick)
            restartPolling()
        case .ended(let song):
            record(EngineProofLog.ended(song: song))
        case .totalChanged:
            // The proof plays FLAC, whose total STREAMINFO gives at the open: never said.
            break
        case .nextFailed(let song, let failure):
            nextQueued = false
            notice = failure == .reader(.notFLAC) ? .nextNotFLAC : .nextUnavailable
            record(EngineProofLog.nextFailed(song: song, failure: failure))
        case .nextDropped(let song):
            nextQueued = false
            record(EngineProofLog.nextDropped(song: song))
        case .flushedAutomatically(let song, let sample):
            record(EngineProofLog.flushedAutomatically(song: song, sample: sample))
            logRenderer()
        case .rendererNeedsRebuild(let code):
            record(EngineProofLog.rendererNeedsRebuild(code: code))
            logRenderer()
            // Rebuilt now only outside a lost/reset window, once until a reset or a Play, and not
            // while another rebuild is under way or waits for the next Play (`EngineProofRebuild`).
            guard phase == .running, output != nil, rebuildRule.rendererNeedsRebuild(at: .now) else { return }
            sendRebuild()
        case .recovered(let song, let sample):
            // Every event the old renderer led to came before this one: the claim ends.
            rebuildRule.rebuildEnded()
            recoveries += 1
            record(EngineProofLog.recovered(song: song, sample: sample))
            // Measured from the moment it was asked, while the proof plays (while paused, the
            // start comes with the next Play and is measured without a tap, as a refill is).
            if wantsToPlay {
                pendings.append(newPending(kind: .recovery, song: song, sample: sample, tappedAt: recoveryAskedAt ?? .now))
            }
            recoveryAskedAt = nil
            logRenderer()
            restartPolling()
        case .outputConfigurationChanged:
            record(EngineProofLog.outputConfigurationChanged)
        case .failed(let failure):
            fail(failure)
        }
    }

    /// The engine's start of the clock: matched to the tap that asked for it (same kind, song
    /// and sample; older taps were superseded), or measured without one (a start the engine made
    /// by itself, or one whose tap was dropped by a pause). A newer start replaces one still
    /// measured.
    private func started(_ start: EngineOutput.Start) {
        let kind: EngineProofSound.Kind = switch start.reason {
        case .load: .pick
        case .seek: .scrub
        case .refill: .refill
        case .recovery: .recovery
        }
        // The clock should move from here. The user's pick and scrub start the watchdog over;
        // the engine's own starts keep what it tried (one recovery per Play or start).
        if wantsToPlay { armWatchdog(byUser: start.reason == .load || start.reason == .seek) }
        var sound = EngineProofSound(kind: kind, start: start)
        var asked: Pending?
        if let index = pendings.firstIndex(where: { $0.kind == kind && $0.song == start.song && $0.sample == start.askedSample }) {
            asked = pendings[index]
            pendings.removeFirst(index + 1)
        }
        // A recovery's measurement that this start didn't match never will: dropped, so it
        // can't keep the poll fast.
        pendings.removeAll { $0.kind == .recovery }
        if let asked {
            if let cached = asked.cachedBefore, let bytes = start.landingFrameBytes, kind == .scrub {
                sound.landingArrivedBefore = EngineProofMath.hadArrived(bytes, in: cached)
            }
            func since(_ instant: ContinuousClock.Instant?) -> Double? { instant.map { Self.seconds($0 - asked.tappedAt) } }
            sound.sourceReadySeconds = since(asked.sourceReady)
            sound.sessionActiveSeconds = since(asked.sessionActive)
            sound.loadSentSeconds = since(asked.loadSent)
        }
        measuring = Measuring(sound: sound, tappedAt: asked?.tappedAt, requestsBefore: asked?.requestsBefore, startedAt: .now)
        // The slider follows the clock again once no later scrub waits.
        if !pendings.contains(where: { $0.kind == .scrub }) { scrubFraction = nil }
        restartPolling()
    }

    private func newPending(kind: EngineProofSound.Kind, song: Int, sample: Int64, tappedAt: ContinuousClock.Instant) -> Pending {
        pendingCount += 1
        return Pending(id: pendingCount, kind: kind, song: song, sample: sample, tappedAt: tappedAt)
    }

    /// A look at once, then on at the fast pace (see `fastPoll`).
    private func restartPolling() {
        guard pollTask != nil, isActive else { return }
        pollTask?.cancel()
        startPolling(run: runID)
    }

    private func startPolling(run: Int) {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.poll(run: run) else { return }
                try? await Task.sleep(for: delay)
            }
        }
    }

    /// One look at the output and the song's fetcher: the position, the arrived parts, and the
    /// two things that wait to be seen (the clock moving after a start, a join). Returns how long
    /// to wait before the next look; nil ends the loop.
    private func poll(run: Int) async -> Duration? {
        guard run == runID, let output else { return nil }
        // Before the look: a look begun before a start was handled can't end its measurement.
        let lookedAt = ContinuousClock.now
        let snapshot = await output.snapshot()
        let seenAt = ContinuousClock.now
        guard run == runID else { return nil }
        let tag = snapshot.song ?? currentTag
        let fetcher = fetchers[tag]
        let fetched = await fetcher?.snapshot
        guard run == runID else { return nil }

        currentTag = tag
        if engineState != snapshot.state { engineState = snapshot.state }
        if rendererStatus != snapshot.rendererStatus { rendererStatus = snapshot.rendererStatus }
        // Mapped from the audio's first byte, which `opened` says (embedded art doesn't shift it).
        if let fetched, let info = opened[tag] {
            let marked = EngineProofBar.parts(cached: fetched.cachedRanges, fileLength: fetched.totalLength ?? info.fileLength, audioStart: info.audioStart)
            if marked != parts { parts = marked }
        }
        if let info = opened[tag], info.total > 0, info.sampleRate > 0 {
            durationSeconds = EngineProofMath.seconds(ofSamples: info.total, sampleRate: info.sampleRate)
            if let scrubFraction {
                fraction = scrubFraction
            } else if let sample = snapshot.sample {
                fraction = EngineProofMath.fraction(ofSample: sample, totalSamples: info.total)
            }
            positionSeconds = fraction * durationSeconds
        }
        finishSound(snapshot, fetched, lookedAt: lookedAt, seenAt: seenAt)
        finishJoin(snapshot)
        if let armedAt = watchdogArmedAt, lookedAt >= armedAt { watch(snapshot, at: seenAt) }
        return !pendings.isEmpty || measuring != nil || joinPending != nil || watchdog.isArmed ? Self.fastPoll : Self.slowPoll
    }

    private func armWatchdog(byUser: Bool) {
        watchdog.arm(byUser: byUser)
        watchdogArmedAt = .now
    }

    /// The watchdog's look: a clock that should run and hasn't moved for 1 s is rebuilt once,
    /// then given up on with a notice.
    private func watch(_ snapshot: EngineOutput.Snapshot, at now: ContinuousClock.Instant) {
        switch watchdog.look(snapshot, wantsToPlay: wantsToPlay, at: now) {
        case .stuck:
            record(EngineProofLog.stuck(snapshot, app: session.appState, route: session.routeKind, facts: session.facts, afterRecovery: false))
            recoverOutput()
        case .stuckAfterRecovery:
            record(EngineProofLog.stuck(snapshot, app: session.appState, route: session.routeKind, facts: session.facts, afterRecovery: true))
            notice = .outputNotStarted
        case .idle, .watching, .moving:
            break
        }
    }

    /// The moment the clock is first seen moving with audio enqueued after a start ends its
    /// measurement ("to sound", `phase 33` decision 3). Only a look begun after the start was
    /// handled counts: an older one (a poll suspended at the fetcher) may show the clock from
    /// before the seek, which a backward scrub would take for a move.
    private func finishSound(
        _ snapshot: EngineOutput.Snapshot, _ fetched: RangeFetcher.Snapshot?,
        lookedAt: ContinuousClock.Instant, seenAt: ContinuousClock.Instant
    ) {
        guard let current = measuring, lookedAt >= current.startedAt,
              EngineProofMath.clockHasMoved(snapshot, song: current.sound.song, pastSample: current.sound.resumedAtSample ?? current.sound.askedSample)
        else { return }
        var sound = current.sound
        sound.toSoundSeconds = current.tappedAt.map { Self.seconds(seenAt - $0) }
        sound.clockSampleAtFirstMove = snapshot.sample
        sound.sampleRate = snapshot.sampleRate
        sound.sinceStartedSeconds = Self.seconds(seenAt - current.startedAt)
        sound.bytesAtSound = fetched?.bytesReceived
        // Only from a known count (a start without a tap has none to count from).
        if let before = current.requestsBefore, let fetched { sound.requestsSinceRequest = fetched.requestCount - before }
        measuring = nil
        sounds.append(sound)
        record(EngineProofLog.sound(sound))
    }

    /// The clock went on into the next song: its sample as first seen, and the join's tick on the
    /// timeline as the engine said it.
    private func finishJoin(_ snapshot: EngineOutput.Snapshot) {
        guard let pending = joinPending, snapshot.song == pending.song else { return }
        joinPending = nil
        join = Join(song: pending.song, clockSample: snapshot.sample, tick: pending.tick)
        record(EngineProofLog.join(song: pending.song, clockSample: snapshot.sample, joinTick: pending.tick))
    }

    // MARK: - Log, storage

    /// A line for the playback log (Diagnostics carries it) and the screen.
    private func record(_ line: String) {
        coordinator.eventLog?.record(line)
        lines.append(String(line.dropFirst(EngineProofLog.prefix.count + 1)))
        if lines.count > Self.screenLineLimit { lines.removeFirst(lines.count - Self.screenLineLimit) }
    }

    /// A log function for the engine or a fetcher: their lines hold numbers, tags and words
    /// only (their own rule), written under the proof's prefix.
    private func makeSink(_ source: String?) -> @Sendable (String) -> Void {
        guard let log = coordinator.eventLog else { return { _ in } }
        let head = source.map { "\(EngineProofLog.prefix) \($0) " } ?? "\(EngineProofLog.prefix) "
        return { line in log.record(head + line) }
    }

    nonisolated static var cacheFolder: URL {
        FileManager.default.temporaryDirectory.appending(path: "EngineProof", directoryHint: .isDirectory)
    }

    /// The folder holds the cache files, readable with the screen locked (complete until the
    /// first unlock); the fetcher gives each file the same protection.
    private func prepareFolder() throws {
        let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        try FileManager.default.createDirectory(at: Self.cacheFolder, withIntermediateDirectories: true, attributes: attributes)
        try? FileManager.default.setAttributes(attributes, ofItemAtPath: Self.cacheFolder.path(percentEncoded: false))
    }

    /// Static, so that a clean-up after the player is gone still empties it.
    private static func emptyCache() {
        try? RangeFetcher.emptyCacheFolder(cacheFolder)
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}
#endif
