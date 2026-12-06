import Foundation

/// FinMusic's own engine behind the app's player (Phase 34): streamed FLAC originals through one
/// `EngineOutput`, a `RangeFetcher` per item and the FLAC reader, reporting what the coordinator
/// expects of a `PlayerEngine` (`docs/research/ENGINE_PARITY.md` § 1 and § 9). Since Phase 35
/// (increment 4) also streamed WAV, AIFF and CAF originals (the PCM reader) and files on the
/// device (a `LocalFileSource` per item, no fetcher, the reader by the file's extension), and
/// since increment 6 converted songs (a `ProgressiveFetcher` per item, the ADTS reader).
///
/// - **Converted songs** (the user's decision 3, "Keep what arrives"): one request from the
///   stream's first byte, kept as it arrives. The engine's times and seeks are the stream's (the
///   coordinator adds the conversion's start); it says no duration for one (`.ready` with nil:
///   the stream's length is the rest of the song from its start, not the song's). A seek into
///   what has arrived is made in place when the coordinator asks (`canSeekInPlace(to:)`, from the
///   fetcher's progress as the time poll last saw it); anything else it opens again. A transfer
///   that was cut plays to the end of what arrived and then fails as `.network`, for the
///   coordinator to open the song again there. `checkStreams()` and `appBecameActive()` tell
///   the fetchers that the app runs again (`ProgressiveFetcher.noteAppActive()`). Since
///   increment 6b a dead transfer can be continued (`continuationPoint()`, `continueCurrent(with:)`,
///   the fetcher's join; `.transferLost` when the engine first sees the transfer dead), and a
///   converted song starts at any position inside its stream (`canStartInsideStream(of:)`). The next
///   converted song, when it has arrived whole, is kept across a reopen of the current one
///   (`removeItems(keepingDownloadOf:)`).
///
/// - **Items.** The current item is loaded into the output with its start position in seconds (the
///   output turns it into a sample once the header gives the rate, so nothing from 0 is heard
///   first); `items[1]` follows (`EngineOutput.replaceNext`, also when the output has joined
///   the old next in its feed already), later items are ignored. The next song is opened only
///   once the current one has started and its buffer is safe (its file whole, or 30 s of it
///   arrived ahead of the feed) or its end is near (30 s left), and its fill is held until it
///   plays (`EngineOptions.NextOpen.safe`): nothing else competes with the current song, so the
///   coordinator gives the next one at once. Each item gets a song tag
///   of its own (a counter, never the track), so the output's events and a volume change name
///   exactly one item, also when repeat-one queues the same song twice.
/// - **Order.** Every call to the output goes through one chain of tasks (`send`), in the order
///   the commands came, and the time poll's snapshots go through it too, so a time read before a
///   seek can't arrive after the seek has returned.
/// - **Events.** Nothing is emitted inside a command: the output's events come from its stream,
///   and the `.waiting` a command implies is posted with a `Task` (dropped if a start came first).
///   Events of a song that is no longer the current or the next item (a stale tag) are dropped.
/// - **Logging:** the event log gets the engine's lines and its fetchers' (`fetcherLog(for:)`),
///   numbers, enum words and item tags only. Each item made for the output (current or next)
///   logs `item <tag> source <kind> <container>` (C8, `sourceWords`).
/// - **The time** is the clock's sample in the current song over its rate, polled through the
///   output's snapshot every `timePoll` while it plays (none while a start waits: no time before
///   the start position). The poll also keeps `lastDataAt` from the current song's source (nil
///   for a local file).
/// - **Volume.** An item's volume goes with its song from the first sample; `setVolume` later
///   is heard at once: the output enqueues again from the clock at the new level when audio of
///   that song is enqueued already (it scales each song's PCM: attenuation only).
/// - **Recoveries** (`EngineOutput.recover()`, a new renderer, the songs kept): once when the
///   renderer is lost with the media services (`rendererNeedsRebuild`; lost again before audio
///   played on the new one or before a user's Play, the item fails as `.other`), and once per
///   start when the clock doesn't move for `stuckClockLimit` while it should (the watchdog;
///   still stuck after that, the item fails as `.other`, and a retry of its entry isn't
///   `.playing` until its clock moves).
///   The rules are the proof's (`EngineProofRebuild`, `EngineProofWatchdog`). `rebuild()`
///   (after a media-services reset) starts over with a new output.
/// - **The audio session.** With `activateSession`, the output's clock runs only once it has
///   answered, at a Play from paused and at a playing load before one: the output loads paused
///   meanwhile (its bytes come), and the state is `.waiting`, as at any start.
@MainActor
public final class OwnPlayerEngine: PlayerEngine {
    public var onEvent: (@MainActor (PlayerEngineEvent) -> Void)?
    public var eventLog: PlaybackEventLog?
    /// When data of the current song last arrived, from the last time poll.
    public private(set) var lastDataAt: ContinuousClock.Instant?

    /// Four times a second: the coordinator wants a time about twice a second.
    public static let defaultTimePoll: Duration = .milliseconds(250)

    private struct Item {
        var spec: PlayerItemSpec
        let tag: Int
        /// A `RangeFetcher` for a streamed original, a `LocalFileSource` for a file on the device.
        let source: any EngineByteSource
        let reader: EngineReaderKind
        /// From the song's header once it is open.
        var duration: Double?
        /// A converted song's fetcher's progress as the time poll last saw it.
        var arrived: ProgressiveFetcher.Progress?
        /// `.transferLost` was said for the transfer's death that `arrived` shows (cleared while no
        /// continuation can be made: a continuation runs or joined). Set only while the item is
        /// current, so a next song that died ahead is said once it becomes current.
        var lostSaid = false

        var song: EngineSong { EngineSong(tag: tag, source: source, reader: reader, volume: spec.volume) }
        /// A converted song's fetcher.
        var progressive: ProgressiveFetcher? { source as? ProgressiveFetcher }
        var isConverted: Bool { spec.source.delivery != .direct && spec.source.delivery != .local }
    }

    private let cacheFolder: URL
    private let fetcherOptions: RangeFetcher.Options
    private let timePoll: Duration
    private let makeOutput: @MainActor () -> EngineOutput
    private let log: (@Sendable (String) -> Void)?

    /// The output, made at the first item (internal for the tests).
    private(set) var output: EngineOutput?
    private var eventsTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    /// The last command sent to the output; the next one waits for it.
    private var tail: Task<Void, Never>?
    private var current: Item?
    private var next: Item?
    /// Every item given to the output since the last load, by tag: the output may still play
    /// one the coordinator has replaced (`reconcile`).
    private var given: [Int: Item] = [:]
    /// The ids the coordinator asked for last, in order.
    private var lastItemIDs: [UUID] = []
    private var wantsToPlay = false
    private var lastTag = 0
    /// Changed whenever the current item or its position changes: a poll from before is dropped.
    private var epoch = 0
    /// Starts seen: a posted `.waiting` from before the latest start is dropped.
    private var starts = 0
    /// The last state the engine said (`.waiting` or `.playing`).
    private var said: PlayerEngineState?
    /// Asks the app to activate the audio session (true: active). Nil: never waited for.
    private let activateSession: (@MainActor () async -> Bool)?
    /// The wait for the session under way, its number (a pause or a rebuild ends it), and
    /// whether the session has answered since the last pause.
    private var sessionWait: Task<Void, Never>?
    private var sessionWaits = 0
    private var sessionAnswered = false
    private let stuckClockLimit: Duration
    private var watchdog: EngineProofWatchdog
    private var rebuildRule = EngineProofRebuild()
    /// Where a renderer lost with the media services was recovered (song tag, sample), until the
    /// clock has moved on the new one: lost again before that, the item fails.
    private var recoveredLoss: (song: Int, sample: Int64)?
    /// The queue entry whose clock was still stuck after its recovery (its item failed). A load
    /// of it again (the coordinator's retry, a new item id) says no `.playing` until the poll
    /// sees its clock move: without that, each retry's `.playing` would reset the coordinator's
    /// attempts and a renderer that stays stuck would reload the song forever. The clock's first
    /// place seen while it says it plays, to tell a move.
    private var stuckEntry: UUID?
    private var stuckSeen: (song: Int?, sample: Int64)?
    /// The output's clock reads set aside as last logged (`EngineOutput.clockNow()`), and the
    /// tick of the last one: a line per tick the clock was set to, not per read.
    private var setAsideLogged: (count: Int, countedAt: Int64?) = (0, nil)
    /// The output's ended clock checks as last logged: one line per start or resume.
    private var checksLogged = 0
    /// The output's next-song opens as last logged.
    private var nextOpensLogged = 0

    /// The fetcher of an item that left after a network failure or the coordinator's reopen
    /// (`removeItems`), kept for the reload of the same entry and file (`Media`), which goes on
    /// from its cached bytes (`RangeFetcher.adopt`). At most one; closed by any other load, a
    /// rebuild, `setItems([])`, an end, or after `keptFetcherLife`. iPhone run 2: the reload
    /// fetched from 0 again and waited 12 s for its first byte. Its fill goes on for the
    /// coordinator's quick retry (1 s, 2 s; the running request is the point), and is held after
    /// `keptFetcherQuiet` with no reload (the coordinator waits for the network, or paused).
    private var kept: (entryID: UUID, media: Media, fetcher: RangeFetcher, generation: Int)?
    /// The next item, a converted song that has arrived whole, set aside when the current item
    /// failed or was taken out for its reopen (`removeItems(keepingDownloadOf:)`): the next
    /// `setItems` whose second item is the same spec plays it from its file without asking the
    /// server again; any other `setItems`, a rebuild or an end lets it go (closed).
    private var parkedNext: Item?
    private var keptGeneration = 0
    private var keptTimer: Task<Void, Never>?
    private let keptFetcherLife: Duration
    private let keptFetcherQuiet: Duration

    /// The file a source plays, as far as the engine can tell without the URL (which changes when
    /// the server's address is verified again): the server's item, a direct original and its
    /// container. Nil for anything else (nothing is kept).
    struct Media: Equatable {
        let trackID: String
        let container: String

        init?(_ source: StreamSource) {
            guard source.delivery == .direct, source.bitRate == nil, let container = source.container else { return nil }
            trackID = source.trackID
            self.container = container
        }
    }

    /// How long the clock may stand after a start while it should run (decision 7). 2 s since
    /// iPhone run 2 (`clock believed after` up to 681 ms with AirPods); the proof's watchdog
    /// keeps its own 1 s (`EngineProofWatchdog.limit`).
    public static let defaultStuckClockLimit: Duration = .seconds(2)
    /// How long a failed item's fetcher waits for the reload of its entry.
    public static let defaultKeptFetcherLife: Duration = .seconds(60)
    /// How long a kept fetcher's fill goes on with no reload: a little more than the
    /// coordinator's first two retry delays (1 s, 2 s).
    public static let defaultKeptFetcherQuiet: Duration = .seconds(5)

    /// `cacheFolder` is the engine's own (emptied now: nothing in it belongs to a song that plays);
    /// `log` gets the output's and the fetchers' lines (numbers and words only).
    /// `activateSession` is awaited before the output's clock first runs after a pause (nil: no
    /// wait).
    public convenience init(
        cacheFolder: URL, options: EngineOptions = EngineOptions(), timePoll: Duration = OwnPlayerEngine.defaultTimePoll,
        stuckClockLimit: Duration = OwnPlayerEngine.defaultStuckClockLimit,
        activateSession: (@MainActor () async -> Bool)? = nil, log: (@Sendable (String) -> Void)? = nil
    ) {
        let options = Self.appOptions(options)
        self.init(cacheFolder: cacheFolder, fetcherOptions: RangeFetcher.Options(fillsInBackground: false),
                  timePoll: timePoll, stuckClockLimit: stuckClockLimit, activateSession: activateSession, log: log) { [options] in
            EngineOutput(options: options, log: log)
        }
    }

    /// The output options of the app's player: `options` with the next song opened only once the
    /// current one is safe (`NextOpen.safe`), and the slow-link rule on (`StartMargin.app`, Phase
    /// 36, decision 5: a start or resume on a link slower than the song waits for a margin).
    nonisolated static func appOptions(_ options: EngineOptions) -> EngineOptions {
        var options = options
        options.nextOpen = .safe
        options.startMargin = .app
        return options
    }

    /// With another output (the tests' fake renderer) and fetcher options.
    init(
        cacheFolder: URL, fetcherOptions: RangeFetcher.Options, timePoll: Duration = OwnPlayerEngine.defaultTimePoll,
        stuckClockLimit: Duration = OwnPlayerEngine.defaultStuckClockLimit,
        keptFetcherLife: Duration = OwnPlayerEngine.defaultKeptFetcherLife,
        keptFetcherQuiet: Duration = OwnPlayerEngine.defaultKeptFetcherQuiet,
        activateSession: (@MainActor () async -> Bool)? = nil,
        log: (@Sendable (String) -> Void)? = nil, makeOutput: @escaping @MainActor () -> EngineOutput
    ) {
        self.stuckClockLimit = stuckClockLimit
        self.keptFetcherLife = keptFetcherLife
        self.keptFetcherQuiet = keptFetcherQuiet
        watchdog = EngineProofWatchdog(limit: stuckClockLimit)
        self.activateSession = activateSession
        self.cacheFolder = cacheFolder
        var options = fetcherOptions
        // A next song opened ahead fetches nothing beyond its header (`EngineSong`).
        options.fillsInBackground = false
        self.fetcherOptions = options
        self.timePoll = timePoll
        self.log = log
        self.makeOutput = makeOutput
        try? RangeFetcher.emptyCacheFolder(cacheFolder)
    }

    // MARK: - PlayerEngine

    public func setItems(_ items: [PlayerItemSpec]) {
        lastItemIDs = items.map(\.id)
        // A next song set aside is taken over only as the same spec in the same place.
        var parked: Item?
        if let item = parkedNext, items.count > 1, items[1].id == item.spec.id, items[1].source == item.spec.source {
            parked = item
            parkedNext = nil
            record("\(Self.tag(item)) taken over from before the reopen")
        } else {
            dropParkedNext()
        }
        guard let first = items.first else { return clear() }
        let output = outputMade()
        var load = false
        if current?.spec.id != first.id {
            if let next, next.spec.id == first.id {
                // A move to the next item asked by the coordinator: not an `.advanced`. Its
                // fetcher, given again in the load, keeps what it holds.
                current = next
                self.next = nil
            } else {
                current = item(for: first)
            }
            load = true
        }
        var wanted: Item? = next
        if let second = items.dropFirst().first {
            if let parked {
                wanted = parked
                wanted?.spec.volume = second.volume
            } else if next?.spec.id != second.id {
                wanted = item(for: second)
            }
        } else {
            wanted = nil
        }
        let nextChanged = wanted?.tag != next?.tag
        next = wanted
        let nextSong = wanted?.song
        // Any other load lets a kept fetcher go.
        if load { dropKept() }
        if load {
            epoch += 1
            lastDataAt = nil
            guard let item = current else {
                // The current item has no source (its failure is posted): nothing is given, and
                // the next item's source, made for nothing, is closed.
                if let wanted {
                    next = nil
                    let source = wanted.source
                    Task { await source.close() }
                }
                let dropped = given.values.map(\.source)
                given = [:]
                return send {
                    await output.stop()
                    for source in dropped { await source.close() }
                }
            }
            record("\(Self.tag(item)) open at \(PlaybackEventLog.seconds(item.spec.startPosition))\(wanted.map { ", next \(Self.tag($0))" } ?? "")")
            loadItem(item, next: wanted, on: output)
        } else if nextChanged, let item = current {
            if let wanted { given[wanted.tag] = wanted }
            giveNext(nextSong, after: item)
        }
    }

    /// The next song after `item` (`EngineOutput.replaceNext`). Refused when the output's clock
    /// is in another song already, whose `songChanged` hasn't reached the engine yet: `reconcile`
    /// then plays the item that is wanted.
    private func giveNext(_ song: EngineSong?, after item: Item) {
        guard let output else { return }
        let tag = item.tag
        let accepted = send { await output.replaceNext(song, after: tag) }
        Task { [weak self] in
            guard await !accepted.value else { return }
            self?.record("\(Self.tag(item)) is no longer at the clock: its next waits")
        }
    }

    public func play() {
        let starting = !wantsToPlay
        wantsToPlay = true
        // A user's Play: a renderer lost again may be recovered once more.
        rebuildRule.userPlayed()
        guard let output else { return }
        if holdsClock {
            // The output stays paused until the session has answered (`waitForSession`).
            guard current != nil else { return }
            if starting { postWaiting() }
            return waitForSession()
        }
        guard starting, current != nil else { return send { await output.play() } }
        postWaiting()
        runClock(on: output)
    }

    public func pause() {
        wantsToPlay = false
        endSessionWait()
        watchdog.disarm()
        guard let output else { return }
        send { await output.pause() }
    }

    /// While the session is awaited the output is paused (`holdsClock`): the seek lands paused and
    /// the clock runs from there once the session has answered.
    public func seek(to seconds: Double) async -> Bool {
        guard let output, let item = current else { return false }
        epoch += 1
        // Armed again at the seek's start.
        watchdog.disarm()
        record("\(Self.tag(item)) seek to \(PlaybackEventLog.seconds(seconds))")
        if wantsToPlay { postWaiting() }
        let tag = item.tag
        // Refused when the clock has gone on into another song the engine hasn't seen yet. No
        // start follows then: if the clock goes on, the `.waiting` posted above is answered.
        let (done, state) = await send { () -> (Bool, EngineState?) in
            let done = await output.seek(toSeconds: seconds, inSong: tag)
            return (done, done ? nil : await output.snapshot().state)
        }.value
        if !done, self.output === output, wantsToPlay, state == .playing { sayPlaying() }
        return done && current?.tag == item.tag
    }

    /// The current or the next item's volume, heard at once (`EngineOutput.setVolume` enqueues
    /// again from the clock when that song's audio is enqueued already), kept with the item for a
    /// song made from it again. Attenuation only (`0...1`, as `EngineVolume` clamps it). Another
    /// id: nothing.
    public func setVolume(_ volume: Float, forItem id: UUID) {
        let tag: Int
        if current?.spec.id == id, let item = current {
            tag = item.tag
            current?.spec.volume = volume
        } else if next?.spec.id == id, let item = next {
            tag = item.tag
            next?.spec.volume = volume
        } else {
            return
        }
        given[tag]?.spec.volume = volume
        guard let output else { return }
        send { await output.setVolume(volume, forSong: tag) }
    }

    /// After a media-services reset (the coordinator has paused): the old output stops and lets
    /// every song go (their fetchers closed, their cache files deleted), a new output (a new
    /// renderer) takes its place, and the engine no longer wants to play, as a player made
    /// anew. Nothing is said; whatever the old output still posts is dropped (its events by
    /// `output === made`, its polls and posted states by the epoch and the empty items); a seek
    /// in flight returns false. The next `setItems` plays on the new one.
    public func rebuild() {
        record("rebuild")
        // `clear()` also ends the engine's wish to play and any wait for the session.
        clear()
        // An engine that never played has no renderer to make anew.
        if output != nil { replaceOutput() }
    }

    /// Like `setItems([])`, except that the current item's fetcher is kept for the reload of the
    /// same entry (`kept`), and that the next item `id`, when it is a converted song that has
    /// arrived whole, is set aside with its file (`parkedNext`): true then, and the next
    /// `setItems` whose second item is the same spec plays it without asking the server again.
    /// (After a failure the engine has emptied itself already and set that song aside then.)
    @discardableResult public func removeItems(keepingDownloadOf id: UUID?) -> Bool {
        lastItemIDs = []
        clear(keepingCurrent: true, parkingNext: true)
        if let parked = parkedNext, parked.spec.id == id {
            record("\(Self.tag(parked)) kept for the reopen")
            return true
        }
        dropParkedNext()
        return false
    }

    /// Whether the seek can be made in place in a converted song: the fetcher has that part (it
    /// arrived whole, or the target lies `seekMargin` before the end of what had arrived at the
    /// last time poll, at most `timePoll` ago; what arrived only grows). Any other item: false
    /// (the coordinator doesn't ask for those).
    public func canSeekInPlace(to seconds: Double) -> Bool {
        guard let item = current, item.isConverted, let arrived = item.arrived, seconds.isFinite, seconds >= 0 else { return false }
        return arrived.isComplete || seconds < arrived.seconds - Self.seekMargin
    }

    /// How far before the end of what has arrived an in-place seek's target has to lie: room for
    /// the output's start threshold (0.5 s) and a little more, so the seek starts without waiting.
    static let seekMargin: Double = 2

    /// The app runs again, perhaps after a suspension: a converted song's transfer that died in it
    /// is ended now (`ProgressiveFetcher.noteAppActive()`), so that its failure is there when
    /// playback reaches the end of what arrived, instead of a wait for the idle timeout.
    public func appBecameActive() { noteFetchersTheAppIsActive() }

    /// Play or a move to another song was asked, perhaps in the background after a suspension.
    public func checkStreams() { noteFetchersTheAppIsActive() }

    /// The same as if the app ran again at `now` (the tests': the idle time needn't pass for real).
    func checkStreams(at now: ContinuousClock.Instant) { noteFetchersTheAppIsActive(at: now) }

    /// Tells the fetchers; when the current song's transfer is then ended by its grace (found dead
    /// only now), says `.transferLost` once the item's progress shows a continuation can be made.
    private func noteFetchersTheAppIsActive(at now: ContinuousClock.Instant? = nil) {
        let fetchers = [current, next, parkedNext].compactMap { $0?.progressive }
        guard !fetchers.isEmpty else { return }
        let watched = current.flatMap { item in item.progressive.map { (fetcher: $0, tag: item.tag) } }
        send { [weak self] in
            for fetcher in fetchers {
                if let now { await fetcher.noteAppActive(at: now) } else { await fetcher.noteAppActive() }
            }
            // Not in the command chain: the grace takes a second.
            guard let watched else { return }
            Task { await self?.watchGrace(of: watched.fetcher, tag: watched.tag) }
        }
    }

    private func watchGrace(of fetcher: ProgressiveFetcher, tag: Int) async {
        guard await fetcher.appActiveGraceEnded() else { return }
        let progress = await fetcher.progress
        // Re-checked after the waits: the item may have been replaced.
        guard current?.tag == tag else { return }
        noteProgress(progress, of: tag)
    }

    /// The current item's fetcher's progress as just read (re-checked: still that item): kept for
    /// `canSeekInPlace(to:)` and `continuationPoint()`, and `.transferLost` said when a
    /// continuation has just become possible (the transfer died, whatever the cause: a cut while
    /// it plays, a socket error found at the app's return, the grace; the user's answer of
    /// 2026-11-25, "Yes, also while playing").
    private func noteProgress(_ progress: ProgressiveFetcher.Progress, of tag: Int) {
        guard let item = current, item.tag == tag else { return }
        current?.arrived = progress
        guard progress.continuesFrom != nil else {
            current?.lostSaid = false
            return
        }
        guard !item.lostSaid else { return }
        current?.lostSaid = true
        record("\(Self.tag(item)) transfer lost")
        emit(.transferLost(item.spec.id))
    }

    /// A converted song starts at any position inside its stream (the output turns the seconds into
    /// a sample).
    public func canStartInsideStream(of source: StreamSource) -> Bool {
        if case .transcode = source.delivery { true } else { false }
    }

    /// From the current converted song's fetcher's progress as the time poll (or the grace's
    /// watch) last saw it; the fetcher checks again when the continuation comes.
    public func continuationPoint() -> Double? {
        guard let item = current, item.isConverted else { return nil }
        return item.arrived?.continuesFrom
    }

    /// To the current converted song's fetcher (`ProgressiveFetcher.continueTransfer(with:)`), in
    /// the command chain (so a close of the item comes after it), with a fresh `playSessionId`.
    public func continueCurrent(with source: StreamSource) {
        guard let item = current, item.isConverted, let fetcher = item.progressive, case .transcode = source.delivery,
              source.trackID == item.spec.source.trackID else { return }
        let fresh = Self.withFreshPlaySession(source)
        record("\(Self.tag(item)) continues from \(PlaybackEventLog.seconds(source.delivery.startOffset))")
        send { _ = await fetcher.continueTransfer(with: fresh) }
    }

    // MARK: - Items

    /// Makes the item the output opens for `spec` (as the current or the next song), and logs
    /// its source's kind and container (C8: `source <kind> <container>`). Its bytes come from a
    /// `RangeFetcher` (a streamed original, the kept one for a reload of its entry) or, for a file
    /// on the device, a `LocalFileSource`, or for a converted song a `ProgressiveFetcher`; its
    /// reader by `readerKind(for:)`. Nil, with the failure posted, when no reader takes the source
    /// (`.unsupportedFormat`) or its file or cache file can't be opened (`.other`).
    private func item(for spec: PlayerItemSpec) -> Item? {
        let tag = PlaybackEventLog.tag(spec.id)
        record("item \(tag) source \(Self.sourceWords(spec.source))")
        lastTag &+= 1
        let id = spec.id
        guard let reader = Self.readerKind(for: spec.source) else {
            record("item \(tag) has no reader for its format")
            Task { [weak self] in self?.emit(.failed(id, .unsupportedFormat)) }
            return nil
        }
        if spec.source.delivery == .local {
            do {
                return Item(spec: spec, tag: lastTag, source: try LocalFileSource(url: spec.source.url), reader: reader)
            } catch {
                record("item \(tag) local file can't be opened")
                Task { [weak self] in self?.emit(.failed(id, .other)) }
                return nil
            }
        }
        if case .transcode = spec.source.delivery {
            do {
                // A fresh `playSessionId` for every request (first open, a next song made again, a
                // hand-over): the server replays the job of a repeated one (`docs/ARCHITECTURE.md`).
                let source = Self.withFreshPlaySession(spec.source)
                let fetcher = try ProgressiveFetcher(source: source, cacheFolder: cacheFolder, options: fetcherOptions, log: fetcherLog(for: spec.id))
                return Item(spec: spec, tag: lastTag, source: fetcher, reader: reader)
            } catch {
                record("item \(tag) has no cache file")
                Task { [weak self] in self?.emit(.failed(id, .other)) }
                return nil
            }
        }
        if let kept, kept.entryID == spec.entryID, kept.media == Media(spec.source) {
            dropKept(closing: false)
            let fetcher = kept.fetcher
            let source = spec.source
            let log = fetcherLog(for: spec.id)
            // In the command chain, so that the fetcher has the new source before the load.
            send { await fetcher.adopt(source, log: log) }
            record("item \(tag) goes on from the bytes its entry's last item fetched")
            return Item(spec: spec, tag: lastTag, source: fetcher, reader: reader)
        }
        do {
            let fetcher = try RangeFetcher(source: spec.source, cacheFolder: cacheFolder, options: fetcherOptions, log: fetcherLog(for: spec.id))
            return Item(spec: spec, tag: lastTag, source: fetcher, reader: reader)
        } catch {
            record("item \(tag) has no cache file")
            Task { [weak self] in self?.emit(.failed(id, .other)) }
            return nil
        }
    }

    /// `source` with a new `playSessionId` (32 lowercase hex digits, as `JellyfinStreamClient`
    /// makes one), every other query item and the headers as they were; unchanged when its URL
    /// has no `playSessionId`.
    static func withFreshPlaySession(_ source: StreamSource) -> StreamSource {
        guard var parts = URLComponents(url: source.url, resolvingAgainstBaseURL: false),
              let items = parts.percentEncodedQueryItems,
              items.contains(where: { $0.name == "playSessionId" }) else { return source }
        let id = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        parts.percentEncodedQueryItems = items.map { $0.name == "playSessionId" ? URLQueryItem(name: $0.name, value: id) : $0 }
        guard let url = parts.url else { return source }
        return StreamSource(trackID: source.trackID, url: url, headers: source.headers, delivery: source.delivery,
                            bitRate: source.bitRate, container: source.container)
    }

    /// The reader of a source: a streamed original's by its container (`flac`; `wav`, `aif`,
    /// `aiff` for PCM; `caf`; `mp3`; `aac` for ADTS; `m4a`, `m4b`, `mp4`, `mov` for MP4; none given:
    /// FLAC, the engine's reader before Phase 35), a file on
    /// the device's by its extension (`EngineReaderKind.forLocalFile`, C4), a converted song the
    /// ADTS reader's (the app asks the server for `stream.aac` only). Nil: no reader takes it.
    static func readerKind(for source: StreamSource) -> EngineReaderKind? {
        switch source.delivery {
        case .local:
            return EngineReaderKind.forLocalFile(source.url)
        case .direct:
            guard let container = source.container else { return .flac }
            return EngineReaderKind.forContainer(container)
        case .transcode:
            return .adts
        }
    }

    /// `setItems([])`, an end, a failure: stops at once and lets every song go. The output closes
    /// the sources it owns; the engine closes every one it made too, after the stop (one it gave
    /// that the output refused, the clock having gone on, has no other owner). A fetcher's close
    /// deletes its cache file; a local file's leaves the file. Like a player at its end, the
    /// engine no longer wants to play, and the session is asked again: the coordinator says
    /// `play()` after every window it opens to play.
    /// With `keepingCurrent`, the current item's fetcher is kept (`keep(_:)`) instead, if its
    /// file can be told again (`Media`); with no current item, a fetcher kept before stays.
    /// Otherwise a kept fetcher is closed too.
    /// With `parkingNext`, the next item is set aside instead of closed when it is a converted
    /// song that has arrived whole (`parkedNext`; one set aside before stays); without, a song
    /// set aside is let go.
    private func clear(keepingCurrent: Bool = false, parkingNext: Bool = false) {
        if keepingCurrent {
            if let item = current, let media = Media(item.spec.source), let fetcher = item.source as? RangeFetcher {
                keep(item, media, fetcher)
            }
        } else {
            dropKept()
        }
        if parkingNext {
            if let item = next, item.progressive != nil, item.arrived?.isComplete == true {
                dropParkedNext()
                parkedNext = item
            }
        } else {
            dropParkedNext()
        }
        let spared: [any EngineByteSource] = [kept?.fetcher, parkedNext?.source].compactMap { $0 }
        let sources = ([current, next] + given.values.map(Optional.some)).compactMap { $0?.source }.filter { source in !spared.contains { $0 === source } }
        wantsToPlay = false
        endSessionWait()
        current = nil
        next = nil
        given = [:]
        epoch += 1
        lastDataAt = nil
        recoveredLoss = nil
        watchdog.disarm()
        pollTask?.cancel()
        pollTask = nil
        let output = output
        send {
            await output?.stop(sparing: spared)
            for source in sources { await source.close() }
        }
    }

    private func keep(_ item: Item, _ media: Media, _ fetcher: RangeFetcher) {
        if kept?.fetcher !== fetcher { dropKept() }
        keptGeneration += 1
        let generation = keptGeneration
        kept = (item.spec.entryID, media, fetcher, generation)
        record("\(Self.tag(item)) fetcher kept for a reload, \(Int(keptFetcherLife.timeInterval)) s")
        keptTimer?.cancel()
        let life = keptFetcherLife
        let quiet = min(keptFetcherQuiet, life)
        keptTimer = Task { [weak self] in
            try? await Task.sleep(for: quiet)
            guard !Task.isCancelled, let fetcher = self?.kept?.fetcher, self?.kept?.generation == generation else { return }
            self?.record("kept fetcher's fill held: no reload in \(Int(quiet.timeInterval)) s")
            // In the command chain, before any later load's (which switches the fill on again).
            self?.send { await fetcher.setFilling(false) }
            try? await Task.sleep(for: life - quiet)
            guard !Task.isCancelled, let self, self.kept?.generation == generation else { return }
            self.record("kept fetcher closed: no reload")
            self.dropKept()
        }
    }

    /// Lets the kept fetcher go (closed, unless an item takes it over).
    private func dropKept(closing: Bool = true) {
        keptTimer?.cancel()
        keptTimer = nil
        guard let fetcher = kept?.fetcher else { return }
        kept = nil
        if closing { Task { await fetcher.close() } }
    }

    /// The kept fetcher, for the tests.
    var keptFetcher: RangeFetcher? { kept?.fetcher }
    /// Whether the next item is a converted song that had arrived whole at the last time poll (for the tests).
    var nextHasArrivedWhole: Bool { next?.arrived?.isComplete == true }

    /// Lets the next song set aside go (its fetcher closed, its file deleted).
    private func dropParkedNext() {
        guard let item = parkedNext else { return }
        parkedNext = nil
        let source = item.source
        Task { await source.close() }
    }

    /// Loads `item` from its start position, the clock to run if the engine wants to play and
    /// the session doesn't hold it (then the output loads paused, its bytes come, and the clock
    /// runs once the session has answered).
    /// The items given before that the load doesn't keep are let go: their fetchers are closed
    /// after it (the output's own are closed by the load already; one it refused has no owner).
    private func loadItem(_ item: Item, next wanted: Item?, on output: EngineOutput) {
        let keeps = [item.source] + (wanted.map { [$0.source] } ?? [])
        let dropped = given.values.map(\.source).filter { source in !keeps.contains { $0 === source } }
        given = [item.tag: item]
        if let wanted { given[wanted.tag] = wanted }
        // Armed again at the load's start.
        watchdog.disarm()
        stuckSeen = nil
        if stuckEntry != item.spec.entryID { stuckEntry = nil }
        let playing = wantsToPlay && !holdsClock
        if wantsToPlay { postWaiting() }
        let song = item.song
        let next = wanted?.song
        let start = item.spec.startPosition
        send {
            await output.load(song, fromSeconds: start, next: next, playing: playing)
            for source in dropped { await source.close() }
        }
        startPolling()
        if wantsToPlay, holdsClock { waitForSession() }
    }

    /// The output's Play. A clock that only stood (paused) runs again without a start of the
    /// output's: its snapshot says so (and the watchdog counts it as a start).
    private func runClock(on output: EngineOutput) {
        let epoch = epoch
        let state = send { () -> EngineState in
            await output.play()
            return await output.snapshot().state
        }
        Task { [weak self] in
            let state = await state.value
            guard let self, self.output === output, self.epoch == epoch, self.wantsToPlay, self.current != nil, state == .playing else { return }
            self.watchdog.arm(byUser: true)
            self.starts += 1
            self.emit(.state(.playing))
        }
    }

    // MARK: - The audio session

    /// The output's clock waits for the session: one is given, and it hasn't answered since the
    /// last pause.
    private var holdsClock: Bool { activateSession != nil && !sessionAnswered }

    /// Asks for the session once (a wait under way is shared), then lets the clock run if the
    /// engine still wants to play something. An answer of false is logged and the clock runs
    /// anyway (`PlaybackSystem` asks again at the next Play): a pause or a failure here would
    /// stop the music for an answer that is often transient.
    private func waitForSession() {
        guard sessionWait == nil, let activateSession else { return }
        sessionWaits += 1
        let wait = sessionWaits
        record("waits for the audio session")
        sessionWait = Task { [weak self] in
            let active = await activateSession()
            guard let self, self.sessionWaits == wait else { return }
            self.sessionWait = nil
            self.sessionAnswered = true
            self.record(active ? "audio session active" : "audio session not active: plays anyway")
            guard self.wantsToPlay, self.current != nil, let output = self.output else { return }
            self.runClock(on: output)
        }
    }

    /// A pause or a rebuild: an answer still to come lets nothing run, and the next Play asks again.
    private func endSessionWait() {
        sessionWaits += 1
        sessionWait = nil
        sessionAnswered = false
    }

    // MARK: - Recoveries

    /// `EngineOutput.recover()`; the rule's claim ends at `.recovered`, or now if nothing played.
    private func recover(_ output: EngineOutput) {
        let done = send { await output.recover() }
        Task { [weak self] in
            guard await !done.value, let self, self.output === output else { return }
            self.record("recover: nothing plays")
            self.rebuildRule.rebuildEnded()
        }
    }

    /// The renderer was lost with the media services: recovered once; lost again before audio
    /// played on the new one (and before a user's Play), the current item fails, so the
    /// coordinator's retries open it again on a new output instead of a loop of rebuilds.
    private func rendererLost(code: Int, from output: EngineOutput) {
        guard let item = current else { return record("renderer lost (\(code)) with nothing current") }
        if rebuildRule.rendererNeedsRebuild(at: .now) {
            record("\(Self.tag(item)) renderer lost (\(code)): recover")
            if wantsToPlay { postWaiting() }
            recover(output)
        } else if rebuildRule.isClaimed {
            record("\(Self.tag(item)) renderer lost (\(code)) while a recovery is under way")
        } else {
            record("\(Self.tag(item)) renderer lost again (\(code)) before audio played on the new one: fails")
            clear()
            replaceOutput()
            emit(.failed(item.spec.id, Self.playbackFailure(.renderer(code: code))))
        }
    }

    /// One look of the poll: clock reads the output set aside, audio played on a recovered
    /// renderer, and the watchdog.
    private func look(at snapshot: EngineOutput.Snapshot, on output: EngineOutput) {
        if snapshot.clockReadsSetAside > setAsideLogged.count {
            if snapshot.lastSetAsideCountedAt != setAsideLogged.countedAt {
                record("clock read tick \(snapshot.lastSetAsideRead.map(String.init) ?? "?") set aside, counted at tick \(snapshot.lastSetAsideCountedAt.map(String.init) ?? "?"), \(snapshot.clockReadsSetAside) reads so far")
            }
            setAsideLogged = (snapshot.clockReadsSetAside, snapshot.lastSetAsideCountedAt)
        }
        if snapshot.nextOpens > nextOpensLogged {
            nextOpensLogged = snapshot.nextOpens
            record("\(next.map(Self.tag) ?? "next item") opens ahead: \(snapshot.lastNextOpen?.rawValue ?? "?")")
        }
        if snapshot.clockChecksEnded > checksLogged {
            // How long the synchronizer's time took to be believed after a start or a resume: a
            // number the stuck-clock limit (2 s) has to stay above.
            checksLogged = snapshot.clockChecksEnded
            record("clock believed after \(snapshot.lastCheckMilliseconds.map(String.init) ?? "?") ms, \(snapshot.lastCheckSetAside.map(String.init) ?? "?") reads set aside")
        }
        if let at = recoveredLoss, snapshot.state == .playing, snapshot.song != at.song || snapshot.sample != at.sample {
            recoveredLoss = nil
            rebuildRule.audioPlayed()
        }
        if let entry = stuckEntry, current?.spec.entryID == entry, snapshot.state == .playing, let sample = snapshot.sample {
            if let seen = stuckSeen, seen.song != snapshot.song || seen.sample != sample {
                stuckEntry = nil
                stuckSeen = nil
                record("clock of the item that was stuck moves: it plays")
                if wantsToPlay { sayPlaying() }
            } else if stuckSeen == nil {
                stuckSeen = (snapshot.song, sample)
            }
        }
        let place = "song \(snapshot.song.map(String.init) ?? "none") sample \(snapshot.sample.map(String.init) ?? "none")"
        switch watchdog.look(snapshot, wantsToPlay: wantsToPlay, at: .now) {
        case .stuck:
            guard rebuildRule.watchdogStuck() else { return record("clock stuck at \(place); a recovery is under way") }
            record("clock stuck at \(place) for \(stuckClockLimit): recover")
            recover(output)
        case .stuckAfterRecovery:
            // The user's answer: the song fails (`.other`, which the coordinator retries a few
            // times). Its entry is marked so that a retry that stays stuck isn't `.playing`.
            guard let item = current else { return }
            record("\(Self.tag(item)) clock still stuck at \(place) after its recovery: fails")
            stuckEntry = item.spec.entryID
            clear()
            replaceOutput()
            emit(.failed(item.spec.id, .other))
        case .idle, .watching, .moving:
            break
        }
    }

    private func itemID(_ tag: Int) -> UUID? {
        if current?.tag == tag { return current?.spec.id }
        if next?.tag == tag { return next?.spec.id }
        return nil
    }

    // MARK: - The output

    private func outputMade() -> EngineOutput {
        if let output { return output }
        return replaceOutput()
    }

    @discardableResult
    private func replaceOutput() -> EngineOutput {
        if let old = output { send { await old.stop() } }
        let made = makeOutput()
        output = made
        watchdog = EngineProofWatchdog(limit: stuckClockLimit)
        rebuildRule = EngineProofRebuild()
        recoveredLoss = nil
        setAsideLogged = (0, nil)
        checksLogged = 0
        nextOpensLogged = 0
        eventsTask?.cancel()
        let events = made.events
        eventsTask = Task { [weak self, weak made] in
            for await event in events {
                guard let self, let made, self.output === made else { return }
                await self.handle(event, from: made)
            }
        }
        return made
    }

    /// Queues `work` after every command sent before it.
    @discardableResult
    private func send<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> Task<T, Never> {
        let previous = tail
        let task = Task {
            await previous?.value
            return await work()
        }
        tail = Task { _ = await task.value }
        return task
    }

    private func send(_ work: @escaping @Sendable () async -> Void) {
        let _: Task<Void, Never> = send(work)
    }

    // MARK: - Events

    private func emit(_ event: PlayerEngineEvent) {
        var event = event
        if event == .state(.playing), let entry = stuckEntry, current?.spec.entryID == entry {
            // A retry of the entry whose clock stayed stuck: nothing is audible until it moves.
            guard said != .waiting else { return }
            event = .state(.waiting)
        }
        if case .state(let state) = event { said = state }
        onEvent?(event)
    }

    /// The output plays (its snapshot says so) though no start of its will say it: a refused
    /// seek, or a song reached that the engine had replaced. A `.waiting` said or posted for
    /// that start would otherwise leave the coordinator buffering while the music plays.
    private func sayPlaying() {
        starts += 1
        if said != .playing { emit(.state(.playing)) }
    }

    /// `.waiting` for a command that wants audio it doesn't have yet; dropped if a start came
    /// before it runs.
    private func postWaiting() {
        let starts = starts
        Task { [weak self] in
            guard let self, self.starts == starts, self.wantsToPlay, self.current != nil else { return }
            self.emit(.state(.waiting))
        }
    }

    private func handle(_ event: EngineOutput.Event, from output: EngineOutput) async {
        switch event {
        case .opened(let tag, let sampleRate, let bitsPerSample, let channels, let totalSamples, _, let fileLength, let layout, let codec):
            guard let id = itemID(tag) else { return }
            // A converted song says no duration: its stream's length is the rest of the song from
            // where the conversion starts, and the coordinator shows the library's for it.
            let isConverted = (current?.tag == tag ? current : next)?.isConverted == true
            let duration = totalSamples > 0 && sampleRate > 0 && !isConverted ? Double(totalSamples) / Double(sampleRate) : nil
            if current?.tag == tag { current?.duration = duration } else { next?.duration = duration }
            given[tag]?.duration = duration
            record("item \(PlaybackEventLog.tag(id)) opened: \(sampleRate) Hz, \(bitsPerSample) bit, \(channels) channels, layout \(layout), \(duration.map(PlaybackEventLog.seconds) ?? "?") s, \(fileLength) bytes, codec \(codec.rawValue)")
            emit(.ready(id, duration: duration))
        case .totalChanged(let tag, let sampleRate, let totalSamples):
            // A total learnt late: the duration said again (the coordinator takes a repeated
            // `.ready` as it takes the one at a join).
            guard let id = itemID(tag), totalSamples > 0, sampleRate > 0 else { return }
            let duration = Double(totalSamples) / Double(sampleRate)
            if (current?.tag == tag ? current : next)?.isConverted == true {
                // The stream's own length, for the log only (see `.opened`).
                record("item \(PlaybackEventLog.tag(id)) stream \(PlaybackEventLog.seconds(duration)) s, learnt from its frames")
                return
            }
            if current?.tag == tag { current?.duration = duration } else if next?.tag == tag { next?.duration = duration }
            given[tag]?.duration = duration
            record("item \(PlaybackEventLog.tag(id)) duration \(PlaybackEventLog.seconds(duration)) s, learnt from its frames")
            emit(.ready(id, duration: duration))
        case .started(let start):
            guard let item = current, item.tag == start.song else { return }
            starts += 1
            // A start the user asked for (a load, a seek) may be recovered once more; the
            // engine's own (a refill, a recovery) don't undo a recovery tried.
            watchdog.arm(byUser: start.reason == .load || start.reason == .seek)
            // The slow-link rule's line first (numbers and words only), then the start's.
            if let margin = start.margin { record("\(Self.tag(item)) \(margin.words) (\(start.reason))") }
            record("\(Self.tag(item)) started (\(start.reason)) at sample \(start.askedSample): \(String(format: "%.2f", start.seconds)) s, \(start.requests) requests, \(start.bytesReceived) bytes")
            if wantsToPlay { emit(.state(.playing)) }
        case .resumed(let tag, let sample, let stalledSeconds, let margin):
            guard let item = current, item.tag == tag else { return }
            starts += 1
            watchdog.arm(byUser: false)
            if let margin { record("\(Self.tag(item)) \(margin.words) (resume)") }
            record("\(Self.tag(item)) resumed at sample \(sample) after \(String(format: "%.2f", stalledSeconds)) s")
            if wantsToPlay { emit(.state(.playing)) }
        case .stalled(let tag, let sample):
            guard let item = current, item.tag == tag else { return }
            record("\(Self.tag(item)) stalled at sample \(sample)")
            if wantsToPlay { emit(.state(.waiting)) }
        case .songChanged(let tag, let joinTick):
            guard let joined = next, joined.tag == tag else {
                if current?.tag != tag { await reconcile(tag, ended: false, from: output) }
                return
            }
            current = joined
            next = nil
            epoch += 1
            lastDataAt = nil
            record("\(Self.tag(joined)) joined at tick \(joinTick.map(String.init) ?? "?")")
            emit(.advanced(to: joined.spec.id))
            if let duration = joined.duration { emit(.ready(joined.spec.id, duration: duration)) }
        case .ended(let tag):
            guard let item = current else { return }
            guard item.tag == tag else { return await reconcile(tag, ended: true, from: output) }
            record("\(Self.tag(item)) ended")
            clear()
            emit(.advanced(to: nil))
        case .nextFailed(let tag, let failure):
            guard let failed = next, failed.tag == tag else { return }
            next = nil
            record("\(Self.tag(failed)) failed ahead: \(failure)")
            recordRefusal(of: failed, failure, ahead: true)
            emit(.failed(failed.spec.id, Self.playbackFailure(failure)))
        case .nextDropped(let tag):
            // A seek went back into an earlier song: the next song is given again (its fetcher
            // was closed with it).
            guard let dropped = next, dropped.tag == tag, let item = current else { return }
            next = self.item(for: dropped.spec)
            if let next { given[next.tag] = next }
            record("\(Self.tag(dropped)) given again")
            giveNext(next?.song, after: item)
        case .failed(let failure):
            await failed(failure, from: output)
        case .flushedAutomatically(let tag, let sample):
            record("flushed automatically, song \(tag.map(String.init) ?? "none") at sample \(sample.map(String.init) ?? "none")")
        case .rendererNeedsRebuild(let code):
            rendererLost(code: code, from: output)
        case .recovered(let tag, let sample):
            record("recovered song \(tag) at sample \(sample)")
            rebuildRule.rebuildEnded()
            recoveredLoss = (tag, sample)
            stuckSeen = nil
        case .outputConfigurationChanged:
            record("output configuration changed")
        }
    }

    /// The output's clock reached (or ended in) song `tag`, which isn't the engine's current or next
    /// item: one the coordinator replaced after the output had joined it (the replacement came
    /// in the moment before the engine saw the join). Checked against the output first: a newer
    /// load makes the event stale. For the coordinator, its current item played to its end:
    /// - the song reached is still in its items: that is the move (`.advanced` to it);
    /// - otherwise the next item it asked for plays, loaded now (`.advanced` to it, after the load
    ///   is sent, so the window the coordinator sends back reaches the output after it);
    /// - none: the end (`.advanced(to: nil)`).
    private func reconcile(_ tag: Int, ended: Bool, from output: EngineOutput) async {
        guard let reached = given[tag], let before = current else { return }
        let snapshot = await send { await output.snapshot() }.value
        let isThere = ended ? snapshot.state == .ended : snapshot.song == tag
        guard self.output === output, current?.tag == before.tag, isThere else { return }
        epoch += 1
        lastDataAt = nil
        if !ended, lastItemIDs.contains(reached.spec.id) {
            current = reached
            if next?.tag == tag { next = nil }
            record("\(Self.tag(reached)) joined after \(Self.tag(before)), though replaced")
            // The next item was given after the song before (maybe refused, the clock had gone
            // on): given again after this one, so the coordinator's window, which keeps it, has
            // it there too. The output changes nothing for the song it already follows with.
            if let next { giveNext(next.song, after: reached) }
            emit(.advanced(to: reached.spec.id))
            if let duration = reached.duration { emit(.ready(reached.spec.id, duration: duration)) }
            if wantsToPlay, snapshot.state == .playing { sayPlaying() }
            return
        }
        guard let wanted = next else {
            record("\(Self.tag(before)) ended")
            clear()
            emit(.advanced(to: nil))
            return
        }
        current = wanted
        next = nil
        record("\(Self.tag(before)) ended into a replaced song: \(Self.tag(wanted)) opens instead")
        loadItem(wanted, next: nil, on: output)
        emit(.advanced(to: wanted.spec.id))
    }

    /// The output failed: if it still has (the snapshot says failed, so no newer load came) and
    /// the item is still current, the engine empties itself, then says so, once.
    private func failed(_ failure: EngineFailure, from output: EngineOutput) async {
        guard let item = current else { return }
        let state = await send { await output.snapshot().state }.value
        guard self.output === output, current?.tag == item.tag, case .failed = state else { return }
        record("\(Self.tag(item)) failed: \(failure)")
        recordRefusal(of: item, failure)
        // After a network failure the reload of its entry goes on from its bytes. A next converted
        // song that has arrived whole is set aside: the coordinator may ask to keep it for the
        // reopen (`removeItems(keepingDownloadOf:)`); any other `setItems` lets it go.
        clear(keepingCurrent: failure == .playback(.network), parkingNext: true)
        // A failed renderer stays failed: the next item gets a new one.
        if case .renderer = failure { replaceOutput() }
        emit(.failed(item.spec.id, Self.playbackFailure(failure)))
    }

    /// A failure the coordinator takes as `.unsupportedFormat` (and brings back as a converted song,
    /// or waits for the network with, offline): one more line with its reason in enum words
    /// (`refusalWords`), for the export's count of songs the engine couldn't read. A song refused
    /// while opened ahead says `unsupported format ahead:`: the coordinator drops it from the
    /// look-ahead and opens it again, as another item, at its turn, which is then the refusal.
    private func recordRefusal(of item: Item, _ failure: EngineFailure, ahead: Bool = false) {
        guard Self.playbackFailure(failure) == .unsupportedFormat else { return }
        record("\(Self.tag(item)) unsupported format\(ahead ? " ahead" : ""): \(Self.refusalWords(failure))")
    }

    /// The reason of a failure that is `.unsupportedFormat` in two words: the reader's kind and
    /// its problem (`pcm unsupportedEncoding`, `mp4 damagedHeader`), `flac reader`, `flac decoder`,
    /// or `any sampleRate`; enum words only.
    nonisolated static func refusalWords(_ failure: EngineFailure) -> String {
        switch failure {
        case .unreadable(let kind, let problem): "\(kind.rawValue) \(problem.rawValue)"
        case .reader: "flac reader"
        case .decoder: "flac decoder"
        case .unsupportedSampleRate: "any sampleRate"
        default: "any other"
        }
    }

    /// The engine's failures as the coordinator's, on purpose: what the reader or the decoder
    /// can't play is `.unsupportedFormat`, which the coordinator retries as a transcode.
    nonisolated static func playbackFailure(_ failure: EngineFailure) -> PlaybackFailure {
        switch failure {
        case .playback(let failure): failure
        case .reader, .decoder, .unreadable, .unsupportedSampleRate: .unsupportedFormat
        case .unknownLength: .server
        case .frameOutOfOrder, .output, .renderer, .cancelled, .fetcherInUse, .inconsistent: .other
        }
    }

    // MARK: - The time

    private func startPolling() {
        guard pollTask == nil else { return }
        let interval = timePoll
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard await self?.poll() == true else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// One look: the time while the current song plays, and when its data last arrived. False
    /// when nothing is current (the loop ends; the next load starts it again).
    private func poll() async -> Bool {
        guard let output, let item = current else {
            if !Task.isCancelled { pollTask = nil }
            return false
        }
        let epoch = epoch
        let snapshot = await send { await output.snapshot() }.value
        if epoch == self.epoch, current?.tag == item.tag, wantsToPlay, snapshot.state == .playing,
           snapshot.song == item.tag, let sample = snapshot.sample, let rate = snapshot.sampleRate, rate > 0 {
            emit(.time(item.spec.id, Double(sample) / Double(rate)))
        }
        if epoch == self.epoch, self.output === output, current?.tag == item.tag { look(at: snapshot, on: output) }
        // Nil for a local file: nothing arrives (the coordinator's stall watch reads it as an
        // engine that doesn't follow transfers).
        let arrived = await item.source.snapshot.lastDataAt
        if current?.tag == item.tag { lastDataAt = arrived }
        // A converted song's progress, for `canSeekInPlace(to:)`, and the next one's, for
        // `removeItems(keepingDownloadOf:)` (whether it has arrived whole). Re-checked after each wait.
        if let fetcher = item.progressive {
            let progress = await fetcher.progress
            noteProgress(progress, of: item.tag)
        }
        if let following = next, let fetcher = following.progressive {
            let progress = await fetcher.progress
            if next?.tag == following.tag { next?.arrived = progress }
        }
        return !Task.isCancelled
    }

    // MARK: - Log

    private static func tag(_ item: Item) -> String { "item \(PlaybackEventLog.tag(item.spec.id))" }

    /// `<kind> <container>` for the source line (C8), fixed words only: the delivery (`direct`,
    /// `transcode`, `local`) and the container (one the app streams directly,
    /// `DirectPlayPolicy.containers`, as it is, or `mp4` for a list that names the MP4 family
    /// (`ContainerWord`); any other `other`; `none` when the source has none), so the pass-line
    /// script can split its table by kind of song. A local file has no container (C4): its
    /// word is the file's extension when it is one the downloads use
    /// (`AudioFileExtension.allowed`, chosen by the app, never server text), else `other`.
    static func sourceWords(_ source: StreamSource) -> String {
        let kind = switch source.delivery {
        case .direct: "direct"
        case .transcode: "transcode"
        case .local: "local"
        }
        if source.delivery == .local {
            let ext = source.url.pathExtension.lowercased()
            return "\(kind) \(AudioFileExtension.allowed.contains(ext) ? ext : "other")"
        }
        let container = ContainerWord.canonical(source.container).map { DirectPlayPolicy.containers.contains($0) ? $0 : "other" } ?? "none"
        return "\(kind) \(container)"
    }

    private func record(_ line: String) {
        eventLog?.record("own engine: \(line)")
    }

    /// An item's fetcher lines go to `log` and to the event log, with the item's tag: each
    /// request's start, answer, first byte, end or failure, as offsets, bytes and milliseconds
    /// (`RangeFetcher` writes no URL or header). The iPhone run of Phase 34 had no way to tell
    /// a slow first byte over the tailnet from a request that never started.
    private func fetcherLog(for id: UUID) -> @Sendable (String) -> Void {
        let log = log
        let eventLog = eventLog
        let tag = PlaybackEventLog.tag(id)
        return { line in
            log?(line)
            eventLog?.record("own engine: item \(tag) \(line)")
        }
    }

    // MARK: - For the tests

    /// Returns once every command sent so far has reached the output.
    func commandsDone() async {
        _ = await send { () -> Bool in true }.value
    }

    /// The song the engine made for item `id` (current or next).
    func song(for id: UUID) -> EngineSong? {
        if current?.spec.id == id { return current?.song }
        if next?.spec.id == id { return next?.song }
        return nil
    }
}
