import CoreMedia
import Foundation
import Synchronization

/// The engine's audio output: one song after another from their byte sources
/// (`EngineByteSource`; a `RangeFetcher` for a streamed original), decoded to PCM by each song's
/// reader (`EngineTrackReader`, chosen by `EngineSong.reader`) and played through Apple's
/// sample-buffer renderer on one timeline. In the notes below "fetcher" is the song's source.
///
/// Part of the playback engine proof (Phase 33); nothing in the app's own playback uses it. The
/// proof player (`@MainActor`, app target) drives it: `load`, `setNext`, `play`, `pause`,
/// `seek(toSample:)`, `stop`, and reads `snapshot()` and `events`. It doesn't touch the audio
/// session: the proof player activates it and calls `pause()` on an interruption.
///
/// - **One owner.** The renderer isn't `Sendable`; it, the synchronizer's use and every song's
///   decoder belong to this actor. **Its executor is the serial queue the renderer calls back
///   on** (`unownedExecutor`), so the renderer's "ready for more" callback runs the feed directly
///   (`assumeIsolated`), after checking that it really is on that queue; if it ever weren't, the
///   callback hops with a `Task` instead of trapping (`rendererIsReady`).
/// - **The feed** enqueues decoded frames while the renderer asks, never more than
///   `EngineOptions.maximumAhead` ahead of the clock, and waits for the fetcher when the next
///   frame's bytes haven't arrived. Every read is stamped with the planner's generation and its
///   own id, so a read from before a seek, a refill or a load is dropped when it comes back.
/// - **Starts, seeks, stalls and the end** are the planner's decisions (`EnginePlanner`); this
///   actor tells it what happened and does what it answers.
/// - **A network error** while reading is a wait, not a failure, as long as the fetcher retries:
///   the clock stops by the stall rule and the read is made again once the fetcher's retry is
///   due or the first byte the read lacked has arrived. `.server`, `.sessionExpired`, `.other`
///   and a fetcher that has given up are failures.
/// - **A source that can't go on** (`EngineByteSource.isProgressive`: a converted song whose
///   transfer was cut) isn't failed where the feed meets the end of what arrived: the feed stops
///   there, the clock plays what is enqueued to its end, and the output fails then (`playsOut`).
///   When too little is enqueued for a start (less than `startThreshold` at a start, or at a
///   stall), it fails at once, without saying a start. So each time such a song is opened again
///   it goes on from further in, and one that never brings enough never says it plays (a failure
///   at the feed dropped up to `maximumAhead` of arrived audio and, with a transfer cut soon
///   after each start, opened the song at the same position again without end).
/// - **The next song** is opened once the current one has started (with `EngineOptions.NextOpen
///   .whenSafe`, once its buffer is also safe or its end near), or when the feed reaches its
///   end first. One that is refused or fails to open is reported by `nextFailed`; the current
///   song plays to its end, which is `.ended`.
/// - **Fetchers:** once a song is given here, the output owns its fetcher. It switches the fill
///   on for the song that is loaded when its open begins (before the header walk's first
///   read), and for the next song at the join. So the request that reaches the loaded song's
///   audio keeps reading (the header walk, a jump over a small picture within the fetcher's
///   reach-ahead and the first frames ride one request; the iPhone showed each new request
///   costs a new connection), every read of a song that is fed is retried by the fetcher
///   (opening itself isn't: a network error while a song opens fails it), and a song is
///   fetched by one request rather than one per frame. The next song stays held while it opens
///   ahead, so nothing beyond its header is fetched before it is fed; one whose open the feed
///   already waits for (`feedReachedEnd`) has its fill on from its open, as a loaded song (since
///   Phase 35, increment 3). The fill is switched on
///   before the song's first read reaches the fetcher. The output closes the fetcher when it
///   lets the song go (replaced, passed by the clock, failed to open, `stop()`, the output
///   released); the loaded song whose open failed with a network error is let go only at the
///   next load, a stop or the output's release (its fill stays on meanwhile), so that
///   `stop(sparing:)` can hand its fetcher back for a reload: a caller that keeps the output
///   after `.failed` must stop or load it.
/// - **A failed renderer** fails the output for good: playing again takes a new `EngineOutput`.
///   One exception: a renderer that failed with `AVErrorMediaServicesWereReset` (-11819, the
///   audio server restarted) stops the clock without failing (the wish to play is kept) and
///   says `rendererNeedsRebuild`; `recover()` then goes on from there.
/// - **`recover()`** replaces a renderer that is stuck (its clock doesn't move), lost with the
///   audio server, or failed before the output noticed, with a new one from the same factory,
///   and enqueues again from the clock (the last one seen running, when the old clock reads
///   less), from the cached bytes; nothing the old renderer still calls or posts counts
///   afterwards.
/// - **The clock as counted** (`clockNow()`). Apple's header: `setRate(_:time:)` "updates the
///   rate property synchronously, but the timebase is updated asynchronously", and on an iPhone
///   (Phase 34) the synchronizer's `currentTime()` read an earlier, farther time for a while
///   after it, also while the rate was 0 (with AirPods for minutes): the stall rule took it for
///   a clock past the enqueued audio. So the output counts the clock itself where it can: while
///   it stands, at the tick where it was stopped or set (a start's tick is set as soon as the
///   song is placed, `standClock(settingTime:)`, so the time lands during the fetch); after it is
///   told to run, at that tick until a read has moved off it by no more than the time since
///   (`EngineRendering.hostTicks`, plus `clockSlack`). Then the reads are believed.
/// - **Logging:** numbers and words only (song tags, samples, ticks, seconds, bytes).
public actor EngineOutput {
    /// What the proof screen shows.
    public struct Snapshot: Equatable, Sendable {
        public let state: EngineState
        /// The song at the clock (its tag) and the clock's sample in it; while a start waits,
        /// the start position.
        public let song: Int?
        public let sample: Int64?
        public let sampleRate: Int?
        /// Where the enqueued audio ends: the song and its sample just after the last enqueued.
        public let enqueuedSong: Int?
        public let enqueuedSample: Int64?
        /// Seconds of audio enqueued ahead of the clock.
        public let secondsAhead: Double
        /// The song that follows the one at the clock (its tag): joined already, open, or still
        /// opening. Nil when none follows or the one given failed to open.
        public let nextSong: Int?
        /// The renderer as it says it now: its status, its error's code once it has failed, and
        /// the rate of its synchronizer's clock (0 when stopped: also when iOS stopped it).
        public internal(set) var rendererStatus: EngineRendererStatus = .unknown
        public internal(set) var rendererErrorCode: Int?
        public internal(set) var clockRate: Float = 0
        /// How many renderers the output has made: 1 until the first `recover()`.
        public internal(set) var renderersMade = 1
        /// The output's own clock reads set aside so far (`clockNow()`: outside where a clock
        /// just told to run can be), and the last one with the tick it was counted at instead.
        /// A snapshot's read counts nothing and ends nothing.
        public internal(set) var clockReadsSetAside = 0
        public internal(set) var lastSetAsideRead: Int64?
        public internal(set) var lastSetAsideCountedAt: Int64?
        /// The checks ended so far (a read believed after the clock was told to run), and the
        /// last one's milliseconds from the rate change to that read, with its reads set aside.
        public internal(set) var clockChecksEnded = 0
        public internal(set) var lastCheckMilliseconds: Int?
        public internal(set) var lastCheckSetAside: Int?
        /// How many songs given to follow have been opened, and why the last one was.
        public internal(set) var nextOpens = 0
        public internal(set) var lastNextOpen: NextOpenReason?
    }

    /// Why the song given to follow was opened (`EngineOptions.NextOpen`).
    public enum NextOpenReason: String, Equatable, Sendable {
        /// `.atStart`: the current song started.
        case started
        /// `.whenSafe`: the current song's file arrived whole, or far enough past the feed.
        case bufferSafe = "buffer safe"
        /// `.whenSafe`: little of the current song is left to play.
        case nearEnd = "near the end"
        /// The feed reached the current song's end with the next one not open yet.
        case feedReachedEnd = "feed at the end"
    }

    /// One start of the clock after a load, a seek, a refill or a recovery: decision 3 of the phase.
    public struct Start: Equatable, Sendable {
        public enum Reason: Equatable, Sendable { case load, seek, refill, recovery }
        public let reason: Reason
        public let song: Int
        public let askedSample: Int64
        /// The first sample enqueued after the request: the asked one when the seek landed.
        public let resumedAtSample: Int64?
        /// From the request to the clock being told to run with audio enqueued.
        public let seconds: Double
        /// What the song's fetcher had received by then and its requests so far, from the
        /// output's last look at it (a read or the watch; from before the request when nothing
        /// was read since).
        public let bytesReceived: Int64
        public let requests: Int
        /// Where the start landed, as the engine knows it (the facts `resumedAtSample` leaves
        /// out, since that one equals the asked sample by construction). All of the asked song,
        /// nil when nothing was enqueued.
        /// The tick of the asked sample on the timeline: the song's origin + asked × ticks per sample.
        public let askedTick: Int64?
        /// The presentation time (ticks) of the first buffer enqueued after the request.
        public let firstBufferTick: Int64?
        /// The sample just after that buffer's last: the end of the landing frame.
        public let firstBufferEndSample: Int64?
        /// The landing frame's own first sample (from its header) and the samples dropped from
        /// its start, as the reader and the track handed them over.
        public let landingFirstSample: Int64?
        public let samplesDropped: Int64?
        /// The landing frame's bytes in the file (its offset to its end).
        public let landingFrameBytes: Range<Int64>?
        /// How the start met the slow-link rule (`EngineOptions.StartMargin`); nil without it.
        public internal(set) var margin: EngineMargin? = nil
    }

    public enum Event: Equatable, Sendable {
        /// The song's header was read: its format, and where its audio starts in the file of
        /// `fileLength` bytes (0 while the source doesn't know its length). `layout` is the word
        /// of the channel layout the renderer gets (`EngineChannelLayout.word`: `mono`, `stereo`,
        /// `5.1`, …, `none`); `codec` what the audio is coded in (`EngineCodec`).
        case opened(
            song: Int, sampleRate: Int, bitsPerSample: Int, channels: Int, totalSamples: Int64, audioStart: Int64, fileLength: Int64,
            layout: String, codec: EngineCodec
        )
        case started(Start)
        case stalled(song: Int, sample: Int64)
        /// The clock runs again; `stalledSeconds` leaves out time spent paused. `margin`: how the
        /// resume met the slow-link rule (`EngineOptions.StartMargin`); nil without it.
        case resumed(song: Int, sample: Int64, stalledSeconds: Double, margin: EngineMargin?)
        /// The clock went on into the next song, which starts at `joinTick` on the timeline.
        case songChanged(song: Int, joinTick: Int64?)
        case ended(song: Int)
        /// The song's reader learnt its total after the open (`opened` said another, or 0 for
        /// unknown): the frames of an MP3 that end before its tag's count, or every frame counted.
        case totalChanged(song: Int, sampleRate: Int, totalSamples: Int64)
        /// The next song was refused or couldn't be opened: the current one plays to its end,
        /// which is `.ended` as if nothing followed. This event is the failure's only report.
        case nextFailed(song: Int, failure: EngineFailure)
        /// A song given to follow was let go because a seek or a refill went back into an
        /// earlier song (the output keeps one song to follow): give it again with `setNext`.
        case nextDropped(song: Int)
        /// The renderer flushed by itself; where the feed starts again (nil: nothing to do, the
        /// notification came from before a later flush of the output's own, or nothing was lost).
        case flushedAutomatically(song: Int?, sample: Int64?)
        /// The renderer failed with `AVErrorMediaServicesWereReset` (`code`, -11819): the audio
        /// server restarted. Not a failure: the clock stopped (a pause stays a pause, a wish to
        /// play is kept, Play doesn't start it) and nothing is fed until `recover()` makes a new
        /// renderer. Said once per renderer and load (a seek while it waits says nothing again).
        case rendererNeedsRebuild(code: Int)
        /// `recover()` replaced the renderer: the feed starts again at this song (its tag) and
        /// sample, from the bytes cached, and a clock that was meant to run starts there by the
        /// start rule (a `Start` with the reason `.recovery`).
        case recovered(song: Int, sample: Int64)
        /// The playback hardware's format no longer matches the enqueued audio. Apple's header
        /// advises flushing and enqueueing again from the playhead, which sets the hardware up
        /// for the audio's format; this output only reports it, by choice for the proof, to see
        /// how often it comes and what it costs before deciding.
        case outputConfigurationChanged
        case failed(EngineFailure)
    }

    /// Every event, in order. Ends when the output is released.
    public nonisolated let events: AsyncStream<Event>

    /// The renderer calls back on this queue, and the actor runs on it.
    private let queue: DispatchSerialQueue
    /// Set on `queue` only: tells the renderer's callback whether it runs there.
    private nonisolated let queueKey = DispatchSpecificKey<Bool>()
    /// Counts the output's own flushes; an automatic-flush notification stamped with an older
    /// count is from before one of them and is dropped.
    private nonisolated let flushes = EngineCount()
    /// Renderer callbacks that came from off `queue` and hopped with a `Task` (none expected).
    private nonisolated let callbacksOffQueue = EngineCount()
    /// Callbacks and notifications that came from a renderer `recover()` had replaced: ignored.
    private nonisolated let fromReplaced = EngineCount()
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let options: EngineOptions
    private let log: (@Sendable (String) -> Void)?
    private let continuation: AsyncStream<Event>.Continuation
    private let makeRenderer: @Sendable () -> sending any EngineRendering
    private var renderer: any EngineRendering
    /// Also the renderer's stamp: a callback or a notification carries the count of the renderer
    /// it came from, and one from a replaced renderer is ignored.
    private var renderersMade = 1
    /// The renderer (its number) whose loss `rendererNeedsRebuild` has said; forgotten by a load
    /// and a stop.
    private var lostReported: Int?
    private var planner: EnginePlanner

    private struct Request {
        let reason: Start.Reason
        /// The caller's tag, and the output's own id of the song (the start's facts are looked
        /// up by it: the song being fed at the start may be a later one).
        let song: Int
        let id: Int
        /// While the song opens with a start in seconds: 0 until the open resolves it.
        var sample: Int64
        /// When it was asked (a refill's or a recovery's made while paused: the Play after it).
        var at: ContinuousClock.Instant
    }

    /// The song after the one being fed.
    private enum Following {
        case nothing
        /// Given, and opened once the current song has started.
        case given(id: Int, song: EngineSong)
        case opening(id: Int, song: EngineSong)
        case ready(EngineTrack)
        /// Refused or failed to open (its fetcher is closed already; `nextFailed` said so): the
        /// feed ends before it.
        case failed(tag: Int, failure: EngineFailure)
    }

    /// The current song while its header is read, and where it is to start: a sample, or seconds
    /// that become a sample once the header gives the rate.
    private struct Opening {
        let id: Int
        let song: EngineSong
        var start: StartPoint
    }

    private enum StartPoint {
        case sample(Int64)
        case seconds(Double)
    }

    /// The songs on the timeline, in order: the first is at the clock, the last is being fed.
    private var placed: [EngineTrack] = []
    /// A flush from a join tick that the renderer hasn't answered yet (`replaceNext`): the song
    /// to keep (the one at the clock) and the one to feed after it.
    private var partialFlush: PartialFlush?
    private var partialFlushes = 0
    /// A flush from a join tick that a whole flush overtook (a seek, an automatic flush, a
    /// recovery) before the renderer answered: its song still follows the one at the clock, given
    /// once the operation that overtook it has placed the songs again (`giveOvertaken`).
    private var overtaken: PartialFlush?
    /// How long the renderer may take to answer a flush from a join tick, while nothing is
    /// enqueued: then everything is flushed and enqueued again, as when it refuses.
    static let partialFlushDeadline: Duration = .seconds(1)

    private struct PartialFlush {
        let token: Int
        let tick: Int64
        let keep: Int
        var next: EngineSong?
    }
    private var following: Following = .nothing
    private var opening: Opening?
    /// The source of every song the output owns, by song id; each is closed when let go.
    private var owned: [Int: any EngineByteSource] = [:]
    /// Every owned song's tag and the volume its samples are enqueued at, by song id.
    private var levels: [Int: (tag: Int, volume: Float)] = [:]
    private var openTasks: [Int: Task<Void, Never>] = [:]
    /// The songs whose fill is switched on, by id: once each (switching it on again restarts a
    /// fill a failure paused at once, which would cancel the fetcher's own pending retry). A
    /// read of the song waits for its task, so the fetcher fills before it reads.
    private var fillTasks: [Int: Task<Void, Never>] = [:]
    private var nextID = 0

    /// The feed has enqueued the last song's last sample (and none follows).
    private var feedEnded = false
    /// The feed is at the end of its song and the next one is still given or opening.
    private var waitsForNext = false
    /// The clock has started since the load: the next song may open.
    private var hasStarted = false

    private var readTask: Task<Void, Never>?
    private var readID = 0
    /// A read that failed with a network error while the fetcher retries: the feed waits until
    /// `until` or until `byte`, the first byte of the read the fetcher didn't have, has arrived.
    private var blocked: (song: Int, byte: Int64, until: ContinuousClock.Instant)?
    /// The feeding song's source failed for good (`EngineByteSource.isProgressive`): nothing more
    /// is read or enqueued; the clock plays what is enqueued, then the output fails with this.
    private var playsOut: (song: Int, failure: EngineFailure)?
    private var watchTask: Task<Void, Never>?
    private var watchID = 0
    private var watchDue: ContinuousClock.Instant?
    private var isRequesting = false
    private var isObserving = false

    /// The origin of the wall time the planner's slow-link rule measures with (`Feed.wallTime`).
    private let wallOrigin = ContinuousClock.now
    /// The feeding song's fetcher as last looked at.
    private var arrival: (song: Int, snapshot: EngineByteSnapshot)?
    /// Every owned song's fetcher as last looked at, by song id (for a start's report).
    private var lastLook: [Int: EngineByteSnapshot] = [:]
    private var request: Request?
    private var firstEnqueued: Int64?
    /// The first buffer enqueued after the request: its tick, the sample just after it, and the
    /// frame it came from with the samples dropped from that frame.
    private var firstBuffer: (tick: Int64, endSample: Int64, frame: EnginePacket, dropped: Int)?
    /// The stall under way: its time counted before the last pause, and since when it runs
    /// (nil while paused). Nil when the clock isn't stalled.
    private var stall: Stall?

    private struct Stall {
        var before: Duration = .zero
        var since: ContinuousClock.Instant? = ContinuousClock.now
    }
    private var clockSong: Int?
    /// The farthest the clock was seen while it ran, since the last load or seek: a recovery
    /// starts from here when the old clock reads less (after a media services reset it may read
    /// 0), so it doesn't jump back.
    private var lastClock: Int64?
    /// The clock as the output counts it (`clockNow()`).
    private var clockCount = ClockCount.unknown
    private var clockReadsSetAside = 0
    private var lastSetAside: (read: Int64, counted: Int64)?
    private var clockChecksEnded = 0
    private var lastCheck: (milliseconds: Int, setAside: Int)?
    private var nextOpens = 0
    private var lastNextOpen: NextOpenReason?
    /// A source `stop(sparing:)` doesn't close: the caller takes it back.
    private var spared: [any EngineByteSource] = []

    private enum ClockCount {
        /// No stop or start yet on this renderer: its reads are believed.
        case unknown
        /// Stopped (or set) here by the output: reads are not believed while it stands.
        case standing(Int64)
        case running(Run)
    }

    private struct Run {
        /// The tick it was told to run from, the renderer's host time then, and when.
        let from: Int64
        let host: Int64
        let since: ContinuousClock.Instant
        /// Until a read has moved off `from` by no more than the time since.
        var checking = true
        var setAside = 0
    }

    /// How far a read may be ahead of the time since the rate change: the reads, the call and
    /// the conversions differ by a few milliseconds; 50 ms is a fifth of `stallLow`, so a stale
    /// read it lets through can't make a stall (a start has more than `stallLow` enqueued).
    static let clockSlack = EngineTime.ticksPerSecond / 20

    /// `AVErrorMediaServicesWereReset` (`AVError.h`; iOS only, so written as its number here).
    static let mediaServicesWereReset = -11_819

    /// The longest the actor waits before it looks at the clock again while it runs.
    static let longestWatch = 0.5
    /// The farthest sample a seek in a song without a total goes to (so ticks can't overflow).
    static let farthestSample: Int64 = 1 << 40

    public init(options: EngineOptions = EngineOptions(), log: (@Sendable (String) -> Void)? = nil) {
        let muted = options.muted
        self.init(options: options, log: log) { EngineSampleBufferRenderer(muted: muted) }
    }

    /// With another renderer (the tests' recording fake).
    init(options: EngineOptions, log: (@Sendable (String) -> Void)?, renderer makeRenderer: @escaping @Sendable () -> sending any EngineRendering) {
        queue = DispatchSerialQueue(label: "EngineOutput", qos: .userInitiated)
        self.options = options.sanitized
        self.log = log
        self.makeRenderer = makeRenderer
        renderer = makeRenderer()
        planner = EnginePlanner(options: options)
        let stream = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .bufferingNewest(512))
        events = stream.stream
        continuation = stream.continuation
        queue.setSpecific(key: queueKey, value: true)
    }

    deinit {
        readTask?.cancel()
        watchTask?.cancel()
        for task in openTasks.values { task.cancel() }
        // The fetchers also stop and delete their files when released; closing them says so now.
        let fetchers = Array(owned.values)
        if !fetchers.isEmpty {
            Task { for fetcher in fetchers { await fetcher.close() } }
        }
        continuation.finish()
    }

    // MARK: - Requests

    /// Plays `song` from `sample` (by the start rule; `playing: false` loads it paused), and
    /// `next` after it on the same timeline. Everything loaded before is let go (a fetcher given
    /// again here is kept, not closed).
    public func load(_ song: EngineSong, from sample: Int64 = 0, next: EngineSong? = nil, playing: Bool = true) {
        load(song, at: .sample(min(max(0, sample), Self.farthestSample)), next: next, playing: playing)
    }

    /// The same from `seconds` into the song: the sample is worked out from the rate once the
    /// header is read, so nothing before it is enqueued or played (the player's start position,
    /// which is in seconds; not a load from 0 then a seek). Negative, NaN or infinite is 0.
    public func load(_ song: EngineSong, fromSeconds seconds: Double, next: EngineSong? = nil, playing: Bool = true) {
        load(song, at: Self.isUsable(seconds) ? .seconds(seconds) : .sample(0), next: next, playing: playing)
    }

    private func load(_ song: EngineSong, at start: StartPoint, next: EngineSong?, playing: Bool) {
        observeRenderer()
        let previous = owned
        stopFeed()
        let replacement = overtaken?.next
        overtaken = nil
        cancelOpens()
        placed = []
        following = .nothing
        resetFeedState()
        hasStarted = false
        lastClock = nil
        // A loss after this load is said again (the renderer may still be the lost one).
        lostReported = nil
        planner.load(playing: playing)
        // The new songs are owned before the old ones are let go, so that a fetcher given again
        // isn't closed.
        let id = own(song)
        opening = Opening(id: id, song: song, start: start)
        let asked: Int64 = if case .sample(let sample) = start { sample } else { 0 }
        request = Request(reason: .load, song: song.tag, id: id, sample: asked, at: .now)
        let from = switch start {
        case .sample(let sample): "sample \(sample)"
        case .seconds(let seconds): "\(seconds) s"
        }
        note("load song \(song.tag) from \(from)\(next.map { ", then song \($0.tag)" } ?? "")")
        if let next { give(next) }
        for oldID in previous.keys { release(oldID) }
        letGo(replacement)
        // Its fill goes on now, before the header walk: the request that reaches the audio keeps
        // reading instead of ending between the walk's reads and again before the first frame.
        // The walk still jumps over a picture (its reads have a short reach-ahead of their own).
        fill(id)
        startOpen(id, song)
    }

    /// The volume (`0...1`; NaN or infinite: 1) of every song the output holds with `tag`: the one
    /// at the clock, the one being fed, the one following; none held: nothing happens. The level
    /// is read at each enqueue (the renderer's own volume would change every song at once). When
    /// audio of the song is enqueued already (up to `EngineOptions.maximumAhead`, 2 s, on the
    /// timeline), everything is flushed and enqueued again from the clock, as after an automatic
    /// flush, so the change is heard at once (Phase 35, iPhone run 2: Volume Normalization turned on
    /// mid-song changed the level 2 to 3 s later; the user's answer "Fix it now"): a clock that runs
    /// goes on, one that stands starts there by the start rule; the refill decodes again from the
    /// cached bytes, so a short break or a faint click is possible at that moment. A song given
    /// later brings its own `EngineSong.volume`; one still opening has nothing enqueued.
    public func setVolume(_ volume: Float, forSong tag: Int) {
        let volume = EngineVolume.sanitized(volume)
        var changed = false
        for (id, level) in levels where level.tag == tag && level.volume != volume {
            levels[id] = (tag, volume)
            changed = true
        }
        guard changed else { return }
        note("song \(tag) volume \(volume)")
        refillAtTheNewVolume(of: tag)
    }

    /// `setVolume`'s refill: only when a song with `tag` is on the timeline at or after the clock
    /// (its audio may be enqueued at the old level) and something plays or waits to play. Not
    /// while a load's song opens, while a lost renderer waits for `recover()` (whose refill comes
    /// at the current level anyway), or while a cut converted song plays out what arrived (its
    /// remainder, at most `maximumAhead`, keeps the old level; the reopen brings the new one).
    private func refillAtTheNewVolume(of tag: Int) {
        let clock = clockNow()
        let from = planner.pendingStart ?? clock
        guard opening == nil, planner.isActive, !planner.hasEnded, !planner.awaitsRenderer, playsOut == nil,
              placed.contains(where: { track in
                  track.tag == tag && (planner.timeline.segment(of: track.id).map { ($0.end ?? .max) > from } ?? false)
              }),
              let refill = planner.automaticFlush(at: nil, now: clock)
        else { return }
        note("song \(tag) enqueued again from sample \(refill.sample) at its new volume")
        refillFeed(refill, reason: .refill)
    }

    /// The song that follows the one being fed (nil: none). It opens once the current song has
    /// started. One given after the last song has ended isn't played: load it instead.
    public func setNext(_ song: EngineSong?) {
        guard !planner.isIdle else { return }
        if let song, followingSource === song.source { return }
        dropFollowing()
        if let song {
            // A feed that ended before (nothing followed) goes on to this one, and waits for it
            // now: its open is the one the feed waits for (`openFollowingIfDue`).
            let feedWaits = feedEnded && !planner.hasEnded
            if feedWaits { feedEnded = false }
            give(song, feedWaits: feedWaits)
        }
        pump()
    }

    /// The song that follows the one at the clock (nil: none), for a player whose next item can
    /// change at any time; `tag` is the song the caller believes is at the clock (or opening). False,
    /// and nothing changes, when the clock is in another song already (the caller hasn't seen
    /// `songChanged` yet) or nothing plays.
    ///
    /// As `setNext`, unless the song after the clock's has been joined in the feed already (its
    /// audio enqueued after the current song's). Then only that audio is taken out: the renderer
    /// flushes from the join tick (`flush(fromTicks:)`), the current song's tail stays enqueued,
    /// and `song` is fed from there. Until the renderer answers, nothing is enqueued. If it can't
    /// (the join is too close to the playhead, or the clock passed it meanwhile), everything is
    /// flushed and enqueued again from the clock, from the cached bytes, as after an automatic
    /// flush (a clock that runs goes on). The same song as the joined one changes nothing.
    @discardableResult
    public func replaceNext(_ song: EngineSong?, after tag: Int) -> Bool {
        guard !planner.isIdle else { return false }
        if let opening {
            guard opening.song.tag == tag else { return false }
            setNext(song)
            return true
        }
        let clock = planner.pendingStart ?? clockNow()
        guard let atClock = planner.timeline.position(at: clock)?.song,
              let index = placed.firstIndex(where: { $0.id == atClock })
        else { return false }
        guard placed[index].tag == tag else {
            note("next of song \(tag) not replaced: the clock is in song \(placed[index].tag)")
            return false
        }
        if partialFlush != nil {
            // A replacement under way: the newest song is the one fed once it is done.
            let older = partialFlush?.next
            partialFlush?.next = song
            if older?.source !== song?.source { letGo(older) }
            return true
        }
        guard index < placed.count - 1, let join = planner.timeline.segment(of: placed[index + 1].id)?.start else {
            setNext(song)
            return true
        }
        if let song, placed[index + 1].song.source === song.source { return true }
        cancelRead()
        disarm()
        // An automatic-flush notification from before this flush is stale too.
        flushes.advance()
        partialFlushes += 1
        let token = partialFlushes
        partialFlush = PartialFlush(token: token, tick: join, keep: placed[index].id, next: song)
        note("next of song \(tag) replaced after its join: flush from tick \(join)")
        renderer.flush(fromTicks: join) { [weak self] flushed in
            Task { await self?.partialFlushEnded(token, flushed: flushed) }
        }
        let deadline = Self.partialFlushDeadline
        Task { [weak self] in
            try? await Task.sleep(for: deadline)
            await self?.partialFlushOverdue(token)
        }
        return true
    }

    /// The renderer hasn't answered the flush from the join tick in time: the feed doesn't wait
    /// on it any longer (its answer, if it comes, is stale).
    private func partialFlushOverdue(_ token: Int) {
        guard let pending = partialFlush, pending.token == token else { return }
        note("the flush from tick \(pending.tick) wasn't answered in \(Self.partialFlushDeadline)")
        partialFlushEnded(token, flushed: false)
    }

    /// The song of a flush from a join tick that a whole flush overtook follows again, in place
    /// of the one `rearrange` made follow (the joined song it was replacing). Run once the songs
    /// are placed again and before the feed goes on, which would join that song at once (its
    /// bytes are cached); nothing is enqueued here.
    private func giveOvertaken() {
        guard let pending = overtaken else { return }
        overtaken = nil
        note("the flush from tick \(pending.tick) was overtaken: its song follows")
        if let song = pending.next, followingSource === song.source { return }
        dropFollowing()
        if let song = pending.next { give(song) }
    }

    /// The renderer answered the flush from the join tick (`replaceNext`).
    private func partialFlushEnded(_ token: Int, flushed: Bool) {
        guard let pending = partialFlush, pending.token == token else { return }
        partialFlush = nil
        guard flushed, let index = placed.firstIndex(where: { $0.id == pending.keep }) else {
            note("the flush from tick \(pending.tick) didn't happen: everything is enqueued again from the clock")
            // When the clock is already inside the current song's last sample (or past it),
            // `automaticFlush` moves the refill to the joined song's sample 0: that song is then
            // the one at the clock, it stays, and `pending.next` follows it (a window of one
            // sample before the join, or any time after it).
            if let refill = planner.automaticFlush(at: nil, now: planner.pendingStart ?? clockNow()) {
                refillFeed(refill, reason: .refill) { setNext(pending.next) }
            } else {
                setNext(pending.next)
            }
            return
        }
        for track in placed[placed.index(after: index)...] { release(track.id) }
        placed = Array(placed[...index])
        planner.cutEnqueued(at: pending.tick)
        feedEnded = false
        waitsForNext = false
        blocked = nil
        dropFollowing()
        note("the song after song \(placed[index].tag) was flushed from tick \(pending.tick)")
        setNext(pending.next)
    }

    public func play() {
        // A refill's or a recovery's start made while paused is asked by this Play: its time
        // counts from here, not across the pause.
        if planner.isActive, !planner.wantsToPlay, let pending = request, pending.reason == .refill || pending.reason == .recovery {
            request?.at = .now
        }
        apply(planner.play())
        if stall != nil, stall?.since == nil { stall?.since = ContinuousClock.now }
        pump()
    }

    public func pause() {
        if planner.isRunning { seeClock(clockNow()) }
        apply(planner.pause())
        if let since = stall?.since {
            stall?.before += ContinuousClock.now - since
            stall?.since = nil
        }
        scheduleWatch()
    }

    /// Jumps to `sample` of the song at the clock (kept inside the song): the clock stops, the
    /// renderer is flushed, and the clock starts again at that sample by the start rule. A
    /// sample past the end of a song without a total ends it there.
    public func seek(toSample sample: Int64) {
        guard !planner.isIdle else { return }
        if opening != nil {
            let asked = min(max(0, sample), Self.farthestSample)
            opening?.start = .sample(asked)
            request = Request(reason: .seek, song: opening?.song.tag ?? 0, id: opening?.id ?? 0, sample: asked, at: .now)
            return
        }
        let clock = planner.pendingStart ?? clockNow()
        guard let id = planner.timeline.position(at: clock)?.song ?? placed.first?.id,
              let target = placed.first(where: { $0.id == id }),
              let segment = planner.timeline.segment(of: id)
        else { return }
        let asked = clamped(sample, in: target)
        request = Request(reason: .seek, song: target.tag, id: target.id, sample: asked, at: .now)
        note("seek song \(target.tag) to sample \(asked)")
        stopFeed()
        rearrange(around: target, keepingEarlier: false)
        if let pending = overtaken, pending.keep != target.id {
            // The replacement was for the song after another one (the clock has gone on into
            // its joined song): not given here. Its fetcher is the caller's still.
            overtaken = nil
            note("the flush from tick \(pending.tick) was overtaken by a seek in another song: its song isn't given")
        }
        giveOvertaken()
        begin(target, at: asked, origin: segment.origin)
    }

    /// The same in seconds of the song at the clock (negative, NaN or infinite: 0), worked out with
    /// its rate; while the song opens, once its header gives the rate. False when nothing is
    /// loaded or placed (stopped, or failed before a song was open), and, with `tag`, when the
    /// song at the clock (or opening) is another one: the caller hasn't seen `songChanged` yet.
    @discardableResult
    public func seek(toSeconds seconds: Double, inSong tag: Int? = nil) -> Bool {
        guard !planner.isIdle else { return false }
        let seconds = Self.isUsable(seconds) ? seconds : 0
        if let tag, let opening, opening.song.tag != tag { return false }
        if opening != nil {
            opening?.start = .seconds(seconds)
            request = Request(reason: .seek, song: opening?.song.tag ?? 0, id: opening?.id ?? 0, sample: 0, at: .now)
            return true
        }
        let clock = planner.pendingStart ?? clockNow()
        guard let id = planner.timeline.position(at: clock)?.song ?? placed.first?.id,
              let target = placed.first(where: { $0.id == id })
        else { return false }
        if let tag, target.tag != tag {
            note("seek in song \(tag) not made: the clock is in song \(target.tag)")
            return false
        }
        seek(toSample: Self.sample(at: seconds, rate: target.sampleRate))
        return true
    }

    private static func isUsable(_ seconds: Double) -> Bool { seconds.isFinite && seconds > 0 }

    /// The sample at `seconds` (the nearest), kept under `farthestSample`.
    static func sample(at seconds: Double, rate: Int) -> Int64 {
        guard isUsable(seconds), rate > 0 else { return 0 }
        let sample = (seconds * Double(rate)).rounded()
        return sample >= Double(farthestSample) ? farthestSample : Int64(sample)
    }

    /// Stops and lets every song go (their fetchers are closed).
    /// The same, except that `fetcher` (one of the songs') isn't closed: the caller keeps it, to
    /// play the same file again from what it holds (`OwnPlayerEngine`'s reload after a failure).
    public func stop(sparing fetcher: (any EngineByteSource)?) {
        stop(sparing: fetcher.map { [$0] } ?? [])
    }

    /// The same for several (the player's kept fetcher of the current song, and a next converted
    /// song that has arrived whole and is kept across the current one's reopen).
    public func stop(sparing fetchers: [any EngineByteSource]) {
        spared = fetchers
        stop()
        spared = []
    }

    public func stop() {
        stopFeed()
        letGo(overtaken?.next)
        overtaken = nil
        cancelOpens()
        for id in Array(owned.keys) { release(id) }
        placed = []
        following = .nothing
        opening = nil
        resetFeedState()
        hasStarted = false
        lastClock = nil
        lostReported = nil
        planner.stop()
        request = nil
        note("stop")
    }

    public func snapshot() -> Snapshot {
        let clock = planner.pendingStart ?? clockReading().ticks
        let timeline = planner.timeline
        let position = timeline.position(at: clock)
        let end = timeline.position(at: planner.enqueuedEnd)
        let after = placed.drop(while: { $0.id != position?.song }).dropFirst().first?.tag
        return Snapshot(
            state: planner.state, song: position.flatMap { tag(of: $0.song) }, sample: position?.sample,
            sampleRate: timeline.segment(at: clock)?.sampleRate,
            enqueuedSong: end.flatMap { tag(of: $0.song) }, enqueuedSample: end?.sample,
            secondsAhead: EngineTime.seconds(max(0, planner.enqueuedEnd - clock)),
            nextSong: after ?? followingTag,
            rendererStatus: renderer.status, rendererErrorCode: renderer.failureCode, clockRate: renderer.rate,
            renderersMade: renderersMade, clockReadsSetAside: clockReadsSetAside,
            lastSetAsideRead: lastSetAside?.read, lastSetAsideCountedAt: lastSetAside?.counted,
            clockChecksEnded: clockChecksEnded, lastCheckMilliseconds: lastCheck?.milliseconds,
            lastCheckSetAside: lastCheck?.setAside, nextOpens: nextOpens, lastNextOpen: lastNextOpen
        )
    }

    /// Replaces the renderer and its synchronizer with new ones from the output's factory and
    /// enqueues again from the clock (the start position while a start waits), from the cached
    /// bytes, as an automatic flush does. The old renderer stops asking for data, its clock
    /// stops, it is flushed and let go; whatever it still calls or posts is ignored. The songs,
    /// their bytes and their fetchers are kept. Playing stays playing (the clock starts again by
    /// the start rule, a `Start` with the reason `.recovery`); paused stays paused. Also after
    /// `rendererNeedsRebuild`, and for a renderer that failed before the output noticed. The
    /// clock it starts from is the old one's, or the farthest seen running when the old one
    /// reads less. Does nothing (false) while stopped, opening, failed or ended.
    @discardableResult
    public func recover() -> Bool {
        let old = renderer
        let read = clockNow()
        let clock = max(read, lastClock ?? read)
        let status = old.status
        let code = old.failureCode
        let rate = old.rate
        guard planner.isActive, !planner.hasEnded, let refill = planner.recover(now: clock) else {
            note("recover: nothing plays")
            return false
        }
        cancelRead()
        disarm()
        cancelWatch()
        old.setRate(0, atTicks: nil)
        flushRenderer()
        old.tearDown()
        renderer = makeRenderer()
        renderersMade += 1
        // Its reads are believed until the refill sets its time.
        clockCount = .unknown
        isObserving = false
        observeRenderer()
        note("recovered with renderer \(renderersMade): the last one was \(status.rawValue), code \(code.map(String.init) ?? "none"), rate \(rate), clock read \(read), last seen running \(lastClock.map(String.init) ?? "none")")
        emit(.recovered(song: tag(of: refill.song) ?? 0, sample: refill.sample))
        refillFeed(refill, reason: .recovery)
        // The new clock starts here: a second recovery can't go back before it.
        lastClock = refill.tick
        return true
    }

    // MARK: - Songs and their fetchers

    /// A new id for `song`, whose fetcher the output now owns.
    private func own(_ song: EngineSong) -> Int {
        nextID += 1
        owned[nextID] = song.source
        levels[nextID] = (song.tag, song.volume)
        return nextID
    }

    /// Lets the song `id` go: its open is cancelled and its fetcher closed, unless another song
    /// of the output uses the same fetcher (one loaded again).
    private func release(_ id: Int) {
        openTasks.removeValue(forKey: id)?.cancel()
        fillTasks.removeValue(forKey: id)
        lastLook.removeValue(forKey: id)
        levels.removeValue(forKey: id)
        guard let fetcher = owned.removeValue(forKey: id) else { return }
        guard !owned.values.contains(where: { $0 === fetcher }), !spared.contains(where: { $0 === fetcher }) else { return }
        Task { await fetcher.close() }
    }

    /// Closes the fetcher of a song given to the output but never owned (the replacement a flush
    /// from a join tick waited with), unless a song the output owns has it.
    private func letGo(_ song: EngineSong?) {
        guard let fetcher = song?.source, !owned.values.contains(where: { $0 === fetcher }),
              !spared.contains(where: { $0 === fetcher })
        else { return }
        Task { await fetcher.close() }
    }

    /// Whether `fetcher` belongs to a song the output plays or opens now.
    private func isInUse(_ fetcher: any EngineByteSource) -> Bool {
        placed.contains { $0.song.source === fetcher } || opening?.song.source === fetcher
    }

    /// `feedWaits`: the feed is at the end of the song before (all of it enqueued) and waits for
    /// this one.
    private func give(_ song: EngineSong, feedWaits: Bool = false) {
        if isInUse(song.source) {
            note("song \(song.tag) refused: its fetcher is in use")
            following = .failed(tag: song.tag, failure: .fetcherInUse)
            emit(.nextFailed(song: song.tag, failure: .fetcherInUse))
            waitsForNext = false
            return
        }
        following = .given(id: own(song), song: song)
        waitsForNext = feedWaits
        openFollowingIfDue()
    }

    /// Lets the following song go.
    private func dropFollowing() {
        switch following {
        case .given(let id, _), .opening(let id, _): release(id)
        case .ready(let track): release(track.id)
        case .nothing, .failed: break
        }
        following = .nothing
        waitsForNext = false
    }

    private var followingSource: (any EngineByteSource)? {
        switch following {
        case .given(_, let song), .opening(_, let song): song.source
        case .ready(let track): track.song.source
        case .nothing, .failed: nil
        }
    }

    private var followingTag: Int? {
        switch following {
        case .given(_, let song), .opening(_, let song): song.tag
        case .ready(let track): track.tag
        case .nothing, .failed: nil
        }
    }

    private func tag(of id: Int) -> Int? {
        placed.first { $0.id == id }?.tag
    }

    /// Opens the following song once the current one has started, or when the feed already
    /// waits for it (a song shorter than the start threshold).
    /// With `EngineOptions.NextOpen.whenSafe`, also not before the current song's buffer is safe
    /// or its end is near (`nextOpenReason()`), looked at again at every read and every watch
    /// (a seek moves where the feed reads).
    private func openFollowingIfDue() {
        guard case .given(let id, let song) = following, hasStarted || waitsForNext else { return }
        guard let reason = nextOpenReason() else { return }
        following = .opening(id: id, song: song)
        nextOpens += 1
        lastNextOpen = reason
        note("song \(song.tag) opens to follow: \(reason.rawValue)")
        // When the feed already waits for it, its fill goes on before its open, as for a loaded
        // song: the open asks only for its header, and the request that reads it goes on into the
        // first frames (otherwise the held open's request ends after 64 KiB and the join's first
        // read starts a second one). Opened ahead for any other reason, it stays held until the
        // join: nothing waits for it, and nothing beyond its header is fetched before it plays.
        if reason == .feedReachedEnd { fill(id) }
        startOpen(id, song)
    }

    /// Why the song given to follow may open now; nil while it waits (`.whenSafe` only).
    private func nextOpenReason() -> NextOpenReason? {
        if waitsForNext { return .feedReachedEnd }
        guard case .whenSafe(let ahead, let nearEnd) = options.nextOpen else { return .started }
        guard let track = placed.last else { return nil }
        if let snapshot = lastLook[track.id], snapshot.isComplete || track.secondsArrived(in: snapshot) >= ahead {
            return .bufferSafe
        }
        if track.totalSamples > 0, let segment = planner.timeline.segment(of: track.id) {
            let left = segment.tick(of: track.totalSamples) - (planner.pendingStart ?? clockNow())
            if EngineTime.seconds(left) <= nearEnd { return .nearEnd }
        }
        return nil
    }

    /// The song given to follow waits for the current one's buffer: the watch looks at the
    /// current song's fetcher too.
    private var nextWaitsForSafety: Bool {
        guard case .given = following, hasStarted, case .whenSafe = options.nextOpen else { return false }
        return true
    }

    private func cancelOpens() {
        for task in openTasks.values { task.cancel() }
        openTasks.removeAll()
    }

    // MARK: - Opening songs

    private func startOpen(_ id: Int, _ song: EngineSong) {
        let source = song.source
        let reader = song.reader
        // The loaded song's fill is on before the walk's first read reaches the source (the
        // following song has none: it stays held until it is fed). With the fill on, the reader
        // asks only for the bytes its header needs, and the running request reads on into the
        // audio; held, it asks for more at once, so that one request serves the whole header.
        let filling = fillTasks[id]
        openTasks[id] = Task { [weak self] in
            await filling?.value
            let result: Result<any EngineTrackHeader, any Error>
            do {
                result = .success(try await reader.open(source, filling: filling != nil))
            } catch {
                result = .failure(error)
            }
            await self?.opened(id, song, result)
        }
    }

    /// An open came back. Re-checked after the wait: the song may have been let go meanwhile
    /// (its id is no longer the current one or the following one).
    private func opened(_ id: Int, _ song: EngineSong, _ result: Result<any EngineTrackHeader, any Error>) {
        openTasks.removeValue(forKey: id)
        let isCurrent = opening?.id == id
        let isFollowing: Bool = if case .opening(id, _) = following { true } else { false }
        guard isCurrent || isFollowing else { return }
        let track: EngineTrack
        do {
            track = try EngineTrack(id: id, song: song, header: try result.get())
        } catch {
            let failure = EngineFailure(error)
            if isCurrent {
                opening = nil
                // After a network error the song stays owned, its fetcher open (retrying), until
                // the next load or stop: its owner takes it back for the reload of the same file
                // with `stop(sparing:)`, as after a network error once the song plays
                // (`OwnPlayerEngine`'s kept fetcher). Any other failure lets it go now.
                if failure != .playback(.network) { release(id) }
                fail(failure)
            } else {
                // The song before plays on to its end, which is the end.
                note("song \(song.tag) failed to open")
                release(id)
                following = .failed(tag: song.tag, failure: failure)
                emit(.nextFailed(song: song.tag, failure: failure))
                waitsForNext = false
                pump()
            }
            return
        }
        let info = track.trackFormat
        let layout = track.channelLayout.word
        let codec = track.reader.codec
        note("song \(song.tag) open: \(info.sampleRate) Hz, \(info.bitsPerSample) bit, \(info.channels) channels, \(info.totalSamples) samples, audio from byte \(info.audioStart), codec \(codec.rawValue)")
        if let line = track.openNote { note("song \(song.tag) \(line)") }
        emit(.opened(
            song: song.tag, sampleRate: info.sampleRate, bitsPerSample: info.bitsPerSample, channels: info.channels,
            totalSamples: info.totalSamples, audioStart: info.audioStart, fileLength: info.fileLength ?? 0, layout: layout, codec: codec
        ))
        if isCurrent, let current = opening {
            opening = nil
            placed = [track]
            let sample: Int64 = switch current.start {
            case .sample(let sample): sample
            case .seconds(let seconds): Self.sample(at: seconds, rate: track.sampleRate)
            }
            let asked = clamped(sample, in: track)
            // A start in seconds is reported at the sample it became (one in samples as asked).
            if case .seconds = current.start, request?.id == id { request?.sample = asked }
            begin(track, at: asked, origin: 0)
        } else {
            following = .ready(track)
            waitsForNext = false
            pump()
        }
    }

    // MARK: - Starting, rearranging, letting go

    /// A start or a seek in `track`, already the last of `placed`: its `sample` goes at
    /// `origin + sample` on the timeline.
    private func begin(_ track: EngineTrack, at sample: Int64, origin: Int64) {
        cancelRead()
        disarm()
        let tick = origin + sample * track.ticksPerSample
        planner.begin(
            song: track.id, sampleRate: track.sampleRate, ticksPerSample: track.ticksPerSample,
            totalSamples: track.totalSamples, sample: sample, at: tick
        )
        track.start(at: sample)
        resetFeedState()
        clockSong = track.id
        lastClock = nil
        // The time lands while the clock stands, during the fetch before the start (the
        // timebase is updated asynchronously); the start sets it again.
        standClock(settingTime: tick)
        // The song fed from here plays next: its fill is on (the loaded song's since its open
        // began; once only, so this is a no-op for it), so that a network error of a read before
        // the start is retried by the fetcher (a wait) too.
        fill(track.id)
        pump()
    }

    /// Makes `target` the song being fed: the song placed after it goes back to following (from
    /// its start), and with `keepingEarlier: false` the songs before it are let go. The output
    /// keeps one song to follow, so the songs that were after that one (placed, or given to
    /// follow) are let go, each reported by `nextDropped`.
    private func rearrange(around target: EngineTrack, keepingEarlier: Bool) {
        guard let index = placed.firstIndex(where: { $0 === target }) else { return }
        let later = Array(placed[placed.index(after: index)...])
        if let next = later.first {
            if let dropped = followingTag {
                note("song \(dropped) dropped: a song before it follows again")
                emit(.nextDropped(song: dropped))
            }
            dropFollowing()
            next.start(at: 0)
            following = .ready(next)
        }
        for track in later.dropFirst() {
            note("song \(track.tag) dropped: a song before it follows again")
            emit(.nextDropped(song: track.tag))
            release(track.id)
        }
        if keepingEarlier {
            placed = Array(placed[...index])
        } else {
            for track in placed[..<index] { release(track.id) }
            placed = [target]
        }
    }

    private func resetFeedState() {
        feedEnded = false
        waitsForNext = false
        blocked = nil
        playsOut = nil
        arrival = nil
        firstEnqueued = nil
        firstBuffer = nil
        stall = nil
        clockSong = nil
    }

    /// Stops the clock and empties the renderer; no read or callback stays pending.
    private func stopFeed() {
        cancelRead()
        disarm()
        cancelWatch()
        standClock()
        flushRenderer()
    }

    /// The output's own flush: an automatic-flush notification from before it is stale.
    private func flushRenderer() {
        flushes.advance()
        // A flush from a join tick still under way is overtaken: its song is given again by
        // the caller, once the songs are placed again.
        if let partialFlush { overtaken = partialFlush }
        partialFlush = nil
        renderer.flush()
    }

    private func clamped(_ sample: Int64, in track: EngineTrack) -> Int64 {
        let total = track.totalSamples
        return total > 0 ? min(max(0, sample), total - 1) : min(max(0, sample), Self.farthestSample)
    }

    // MARK: - The feed

    /// Enqueues what it can, then lets the planner decide about the clock. Runs on every event
    /// that can change something: the renderer's callback, an arrival, a request, the watch.
    private func pump() {
        guard rendererIsHealthy() else { return }
        // Nothing is enqueued until the renderer has answered a flush from a join tick.
        guard partialFlush == nil else { return }
        guard planner.isActive else {
            disarm()
            return
        }
        passClock(clockNow())
        var waitsForRenderer = false
        var heldByCeiling = false
        feeding: while readTask == nil, blocked == nil, playsOut == nil, !feedEnded, !waitsForNext, let track = placed.last {
            guard renderer.isReadyForMoreMediaData else {
                waitsForRenderer = true
                break
            }
            guard planner.mayEnqueue(ticks: track.largestBlockTicks, now: clockNow()) else {
                heldByCeiling = true
                break
            }
            let step = track.next()
            reportTotal(of: track)
            switch step {
            case .pcm(let pcm):
                guard enqueue(pcm, of: track) else { return }
            case .needs(let range):
                startRead(range, for: track)
            case .end:
                guard join(after: track) else { break feeding }
            case .failed(let failure):
                fail(failure)
                return
            }
        }
        if waitsForRenderer { arm() } else { disarm() }
        // One read of the clock for the play-out check and the planner: with two, the clock could
        // cross the enqueued end between them, and a cut song would end instead of failing (the
        // planner's end, `feedStatus`, while it plays out). With one, time left here means the
        // planner sees time left, so a play-out never reaches the planner's `.stop(.end)`.
        let now = clockNow()
        if let playsOut {
            // Nothing more comes: the failure once the clock has played what is enqueued, and at
            // once when that is too little for a start (so no start is said for a fraction of a
            // second, and a paused or stalled clock isn't started for one).
            let from = planner.pendingStart ?? now
            let left = planner.enqueuedEnd - from
            let standing = planner.pendingStart != nil || planner.isStalled
            if left <= 0 || (standing && EngineTime.seconds(left) < options.startThreshold) {
                fail(playsOut.failure)
                return
            }
        }
        apply(planner.decide(now: now, feed: feedStatus()))
        scheduleWatch(heldByCeiling: heldByCeiling)
    }

    /// False once the renderer has failed: the output fails with it, except for a renderer lost
    /// with the audio server (`mediaServicesWereReset`), which waits for `recover()`.
    private func rendererIsHealthy() -> Bool {
        guard let code = renderer.failureCode else { return true }
        if code == Self.mediaServicesWereReset {
            rendererLost(code: code)
        } else {
            fail(.renderer(code: code))
        }
        return false
    }

    /// The renderer was lost with the audio server: the clock stops (not a failure), nothing is
    /// read or fed, and `rendererNeedsRebuild` says so, once (the planner waits for `recover()`).
    private func rendererLost(code: Int) {
        // Where the clock was, before it stops (the max keeps a dead clock reading 0 harmless).
        if planner.isRunning { seeClock(clockNow()) }
        guard planner.rendererLost() else { return }
        cancelRead()
        disarm()
        cancelWatch()
        // A dead renderer may read 0: stand where it was last seen running, as `recover()` does.
        let read = clockNow()
        standClock(countedAt: max(read, lastClock ?? read))
        // Once per renderer (a load or a seek while it waits stops the clock again, silently).
        guard lostReported != renderersMade else { return }
        lostReported = renderersMade
        note("renderer lost with the media services: code \(code); waits for a rebuild")
        emit(.rendererNeedsRebuild(code: code))
    }

    /// One buffer at the tick where the enqueued audio ends. False after a failure (never
    /// silently: every false path fails the output, or says the renderer was lost).
    private func enqueue(_ pcm: EnginePCM, of track: EngineTrack) -> Bool {
        guard let segment = planner.timeline.segment(of: track.id) else {
            fail(.inconsistent(.songNotPlaced))
            return false
        }
        let tick = segment.tick(of: pcm.firstSample)
        let end = tick + Int64(pcm.frameCount) * track.ticksPerSample
        guard tick == planner.enqueuedEnd, end > tick else {
            fail(.inconsistent(.bufferOutOfPlace))
            return false
        }
        let buffer: CMSampleBuffer
        do {
            // The song's own volume, from its first sample (at 1 the bytes are the decoder's).
            let bytes = EngineVolume.scaled(pcm.bytes, bitsPerChannel: track.bitsPerChannel, by: levels[track.id]?.volume ?? 1)
            buffer = try EngineSampleBuffers.buffer(bytes, frameCount: pcm.frameCount, format: track.format, at: tick)
        } catch {
            fail(EngineFailure(error))
            return false
        }
        guard planner.enqueued(until: end) else {
            fail(.inconsistent(.bufferOutOfPlace))
            return false
        }
        renderer.enqueue(buffer)
        guard rendererIsHealthy() else { return false }
        if firstEnqueued == nil {
            firstEnqueued = pcm.firstSample
            firstBuffer = (tick, pcm.firstSample + Int64(pcm.frameCount), pcm.frame, pcm.dropped)
        }
        return true
    }

    /// A reader that learnt another total than its open said (an MP3 whose frames end before
    /// its tag's count, the user's ruling "End where the audio ends"; a total known only once every
    /// frame is counted): said once per change (`totalChanged`) and logged, as soon as it is known.
    private func reportTotal(of track: EngineTrack) {
        if let line = track.reader.takeNote() { note("song \(track.tag) \(line)") }
        let now = track.totalSamples
        guard now != track.reportedTotal else { return }
        let before = track.reportedTotal
        track.reportedTotal = now
        note(before > 0 ? "song \(track.tag) total \(now) samples, its open said \(before)" : "song \(track.tag) total \(now) samples, from its frames")
        emit(.totalChanged(song: track.tag, sampleRate: track.sampleRate, totalSamples: now))
    }

    /// The song being fed has ended. True when the next one follows on now; otherwise the feed
    /// waits for it to open, or has reached the end.
    private func join(after track: EngineTrack) -> Bool {
        switch following {
        case .ready(let next):
            following = .nothing
            let at = planner.join(song: next.id, sampleRate: next.sampleRate, ticksPerSample: next.ticksPerSample, totalSamples: next.totalSamples)
            next.start(at: 0)
            placed.append(next)
            note("song \(next.tag) follows song \(track.tag) at tick \(at)")
            // Its feed begins: one request fills it from here, and its reads are retried.
            fill(next.id)
            return true
        case .given, .opening:
            waitsForNext = true
            openFollowingIfDue()
            return false
        case .nothing, .failed:
            planner.feedEnded()
            feedEnded = true
            note("song \(track.tag) fully enqueued up to tick \(planner.enqueuedEnd)")
            return false
        }
    }

    private func feedStatus() -> EnginePlanner.Feed {
        guard let track = placed.last else { return EnginePlanner.Feed(waitingForBytes: true) }
        // A source that can't go on: what is enqueued is all there is, so the clock starts and
        // runs as at a song's end (`pump` turns that end into the failure).
        if playsOut != nil { return EnginePlanner.Feed(reachedEnd: true) }
        // At the end of a song whose next one isn't open yet, what has arrived of it doesn't
        // count: the stall holds until the next song joins.
        let snapshot = !waitsForNext && arrival?.song == track.id ? arrival?.snapshot : nil
        return EnginePlanner.Feed(
            arrivedAhead: snapshot.map { track.secondsArrived(in: $0) } ?? 0,
            songArrived: snapshot?.isComplete ?? false,
            waitingForBytes: readTask != nil || blocked != nil || waitsForNext,
            reachedEnd: feedEnded,
            wallTime: options.startMargin == nil ? nil : (ContinuousClock.now - wallOrigin).timeInterval
        )
    }

    private func startRead(_ need: Range<Int64>, for track: EngineTrack) {
        readID += 1
        let id = readID
        let song = track.id
        let generation = planner.generation
        let fetcher = track.song.source
        let filling = fillTasks[song]
        readTask = Task { [weak self] in
            // The fill is switched on before this read reaches the fetcher.
            await filling?.value
            let result: Result<EngineFetched, any Error>
            var after: EngineByteSnapshot?
            do {
                result = .success(try await EngineTrack.fetch(need, from: fetcher))
            } catch {
                result = .failure(error)
                // Taken right after the failure: whether the fetcher retries (it schedules the
                // retry in the same turn as it throws).
                after = await fetcher.snapshot
            }
            await self?.received(result, after: after, need: need, song: song, id: id, generation: generation)
        }
    }

    private func received(
        _ result: Result<EngineFetched, any Error>, after: EngineByteSnapshot?, need: Range<Int64>,
        song: Int, id: Int, generation: UInt64
    ) {
        // Re-checked after the wait: a seek, a refill, a load or a stop may have come in between.
        guard id == readID else { return }
        readTask = nil
        guard generation == planner.generation, planner.isActive, placed.last?.id == song else {
            pump()
            return
        }
        switch result {
        case .success(let fetched):
            do {
                try placed.last?.supply(fetched)
            } catch {
                fail(error)
                return
            }
            looked(at: song, fetched.snapshot)
        case .failure(let error):
            let failure = EngineFailure(error)
            if failure == .playback(.network), let after, after.pendingRetryDelay != nil || after.isFetching {
                let wait = after.pendingRetryDelay ?? options.arrivalPoll
                // The need starts where the frame does, often in bytes cached already: the wait
                // is for the first byte the fetcher lacks, or for the retry's time.
                let missing = Self.firstMissing(in: need, cached: after.cachedRanges)
                blocked = (song, missing, ContinuousClock.now + wait)
                looked(at: song, after)
                note("read at byte \(need.lowerBound) failed with network; waits for byte \(missing); the fetcher retries in \(Int(wait.timeInterval * 1_000)) ms")
            } else if case .playback = failure, placed.last?.song.source.isProgressive == true {
                // The source's failure is final (a converted song's transfer was cut): what is
                // enqueued plays first (`pump`).
                playsOut = (song, failure)
                if let after { looked(at: song, after) }
                note("read at byte \(need.lowerBound) failed with \(failure) for good: what is enqueued plays first")
            } else {
                fail(failure)
                return
            }
        }
        pump()
    }

    /// The feeding song `song`'s fetcher as just looked at.
    private func looked(at song: Int, _ snapshot: EngineByteSnapshot) {
        arrival = (song, snapshot)
        lastLook[song] = snapshot
        openFollowingIfDue()
    }

    /// The first byte of `need` not in `cached` (sorted, apart); `need.upperBound` when all
    /// of it is (then only the retry's time ends the wait).
    static func firstMissing(in need: Range<Int64>, cached: [Range<Int64>]) -> Int64 {
        var byte = need.lowerBound
        for range in cached.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.lowerBound <= byte && range.upperBound > byte {
            byte = range.upperBound
        }
        return min(byte, need.upperBound)
    }

    private func cancelRead() {
        readTask?.cancel()
        readTask = nil
        readID += 1
        blocked = nil
    }

    // MARK: - The renderer's callback

    private func arm() {
        guard !isRequesting else { return }
        isRequesting = true
        let made = renderersMade
        renderer.requestMediaDataWhenReady(on: queue) { [weak self] in
            self?.rendererIsReady(from: made)
        }
    }

    private func disarm() {
        guard isRequesting else { return }
        isRequesting = false
        renderer.stopRequestingMediaData()
    }

    /// Called by the renderer on `queue`, which is this actor's executor: the feed runs at once.
    /// Checked first (the queue's own key), so that a call from anywhere else hops instead of
    /// trapping in `assumeIsolated`.
    private nonisolated func rendererIsReady(from made: Int) {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            assumeIsolated { $0.rendererAsked(from: made) }
        } else {
            callbacksOffQueue.advance()
            log?("engine renderer callback off the queue: hops")
            Task { await self.rendererAsked(from: made) }
        }
    }

    /// A callback of renderer number `made`: one from a renderer replaced since is ignored.
    private func rendererAsked(from made: Int) {
        guard made == renderersMade else {
            fromReplaced.advance()
            return
        }
        pump()
    }

    private func observeRenderer() {
        guard !isObserving else { return }
        isObserving = true
        let flushes = flushes
        let made = renderersMade
        renderer.observe(
            flushedAutomatically: { [weak self] ticks in
                // Stamped where the notification arrives: an output flush after this makes it stale.
                let stamp = flushes.current
                guard let self else { return }
                Task { await self.flushedAutomatically(at: ticks, stamp: stamp, from: made) }
            },
            outputConfigurationChanged: { [weak self] in
                guard let self else { return }
                Task { await self.outputConfigurationChanged(from: made) }
            }
        )
    }

    // MARK: - Automatic flushes

    /// The count of the output's own flushes (for the tests: a notification stamped before one).
    nonisolated var flushStamp: UInt64 { flushes.current }

    /// How many renderer callbacks came from off the queue (for the tests: none).
    nonisolated var callbacksThatHopped: UInt64 { callbacksOffQueue.current }

    /// How many callbacks and notifications of replaced renderers were ignored (for the tests).
    nonisolated var ignoredFromReplacedRenderers: UInt64 { fromReplaced.current }

    /// Renderer number `made` flushed by itself at `ticks` (when the notification says), noticed
    /// when the output's flush count was `stamp`. From a renderer replaced since: ignored, with
    /// no event (it can't touch the new one).
    func flushedAutomatically(at ticks: Int64?, stamp: UInt64, from made: Int) {
        guard made == renderersMade else {
            fromReplaced.advance()
            note("a replaced renderer flushed automatically: ignored")
            return
        }
        let now = clockNow()
        note("renderer flushed automatically at tick \(ticks.map(String.init) ?? "none"), clock \(now)")
        guard stamp == flushes.current, let refill = planner.automaticFlush(at: ticks, now: now) else {
            emit(.flushedAutomatically(song: nil, sample: nil))
            return
        }
        emit(.flushedAutomatically(song: tag(of: refill.song), sample: refill.sample))
        refillFeed(refill, reason: .refill)
    }

    private func outputConfigurationChanged(from made: Int) {
        guard made == renderersMade else {
            fromReplaced.advance()
            return
        }
        note("output configuration changed")
        emit(.outputConfigurationChanged)
    }

    /// Enqueues again from `refill`, after a flush of everything (Apple's advice: flush,
    /// serialized with enqueueing, before enqueueing again). A clock that stood starts again
    /// there by the start rule, reported with `reason` (`.refill`, or `.recovery` for a new
    /// renderer) unless a load's or a seek's start still waits.
    /// `beforeFeeding` runs once the feed is back at the refill point, before anything is
    /// enqueued (`replaceNext` swaps the following song there).
    private func refillFeed(_ refill: EnginePlanner.Refill, reason: Start.Reason, beforeFeeding: () -> Void = {}) {
        cancelRead()
        disarm()
        flushRenderer()
        guard let target = placed.first(where: { $0.id == refill.song }) else {
            fail(.inconsistent(.songNotPlaced))
            return
        }
        rearrange(around: target, keepingEarlier: true)
        target.start(at: refill.sample)
        feedEnded = false
        waitsForNext = false
        // (A source that failed for good is met again where the bytes end.)
        playsOut = nil
        if planner.pendingStart != nil {
            // The stall, if one was running, became a start.
            stall = nil
            if request == nil {
                request = Request(reason: reason, song: target.tag, id: target.id, sample: refill.sample, at: .now)
            }
            // The flush took what was enqueued, so the start's first buffer is the refill's.
            firstEnqueued = nil
            firstBuffer = nil
            // The clock stands: its time lands at the start position before the start.
            if let start = planner.pendingStart { standClock(settingTime: start) }
        }
        // A clock that runs goes on: the planner holds off the stall check until the refill's
        // first buffer is in, so a refill isn't reported as a stall.
        note("refill song \(target.tag) from sample \(refill.sample) at tick \(refill.tick)")
        beforeFeeding()
        giveOvertaken()
        pump()
    }

    // MARK: - The clock

    private func apply(_ action: EnginePlanner.Action) {
        switch action {
        case .none:
            return
        case .start(let tick):
            runClock(from: tick)
            reportStart()
            if !hasStarted {
                hasStarted = true
                openFollowingIfDue()
            }
        case .resume:
            // From where the output stopped it, with that time given again: a read while it
            // stood isn't believed (the iPhone read an old time then too).
            runClock(from: clockNow())
            if let stall {
                self.stall = nil
                let seconds = (stall.before + (stall.since.map { ContinuousClock.now - $0 } ?? .zero)).timeInterval
                let position = planner.timeline.position(at: clockNow())
                let song = position.flatMap { tag(of: $0.song) } ?? 0
                // The rate was measured on the song being fed.
                let report = margin(placed.last)
                note("resumed song \(song) at sample \(position?.sample ?? 0) after \(seconds) s\(report.map { "; \($0.words)" } ?? "")")
                emit(.resumed(song: song, sample: position?.sample ?? 0, stalledSeconds: seconds, margin: report))
            }
        case .stop(let reason):
            let stopped = standClock()
            let position = planner.timeline.position(at: stopped)
            let song = position.flatMap { tag(of: $0.song) } ?? 0
            switch reason {
            case .stall:
                stall = Stall()
                note("stalled song \(song) at sample \(position?.sample ?? 0), \(EngineTime.seconds(planner.enqueuedEnd - stopped)) s enqueued")
                emit(.stalled(song: song, sample: position?.sample ?? 0))
            case .end:
                note("ended song \(song)")
                emit(.ended(song: song))
            case .pause, .failure:
                break
            }
        }
    }

    /// Switches the fill of song `id` on, once: the loaded song's open begins, the open of the
    /// song the feed waits for begins (`openFollowingIfDue`), or a song's feed begins. The song's open and reads wait for the task (`startOpen`, `startRead`). Released
    /// with the song (`release`), whose fetcher is then closed.
    private func fill(_ id: Int) {
        guard fillTasks[id] == nil, let fetcher = owned[id] else { return }
        fillTasks[id] = Task { await fetcher.setFilling(true) }
    }

    private func reportStart() {
        guard let request else { return }
        self.request = nil
        // The asked song's facts, by its id: the song fed at the start may be the next one
        // (a start near the end of a song whose next one joined first).
        let snapshot = lastLook[request.id]
        let first = firstBuffer
        var start = Start(
            reason: request.reason, song: request.song, askedSample: request.sample, resumedAtSample: firstEnqueued,
            seconds: (ContinuousClock.now - request.at).timeInterval,
            bytesReceived: snapshot?.bytesReceived ?? 0, requests: snapshot?.requestCount ?? 0,
            askedTick: planner.timeline.segment(of: request.id)?.tick(of: request.sample),
            firstBufferTick: first?.tick, firstBufferEndSample: first?.endSample,
            landingFirstSample: first?.frame.firstSample, samplesDropped: first.map { Int64($0.dropped) },
            landingFrameBytes: first.map { $0.frame.offset..<$0.frame.end }
        )
        // The rate was measured on the song being fed (the asked one, or the next song when it
        // joined before the start): its bytes per second, with the rate, from that one song.
        start.margin = margin(placed.last)
        func text(_ value: Int64?) -> String { value.map(String.init) ?? "none" }
        note("started song \(start.song): asked sample \(start.askedSample), resumed at \(text(start.resumedAtSample)), \(start.seconds) s, \(start.bytesReceived) bytes, \(start.requests) requests, asked tick \(text(start.askedTick)), first buffer tick \(text(start.firstBufferTick)) ending at sample \(text(start.firstBufferEndSample)), landing frame from sample \(text(start.landingFirstSample)) at byte \(text(start.landingFrameBytes?.lowerBound)), dropped \(text(start.samplesDropped))\(start.margin.map { "; \($0.words)" } ?? "")")
        emit(.started(start))
    }

    /// How the start or resume just made met the slow-link rule, with `track`'s bytes per second
    /// (the song being fed, whose arrivals the planner measured: `feedStatus` counts them).
    private func margin(_ track: EngineTrack?) -> EngineMargin? {
        guard var margin = planner.lastMargin else { return nil }
        margin.songBytesPerSecond = track.map(\.bytesPerSecond).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        return margin
    }

    /// Lets go of the songs the clock has passed and reports the song at the clock.
    private func passClock(_ now: Int64) {
        if planner.isRunning { seeClock(now) }
        let clock = planner.pendingStart ?? now
        for id in planner.clockPassed(clock) {
            if let index = placed.firstIndex(where: { $0.id == id }) { release(placed.remove(at: index).id) }
        }
        guard let id = planner.timeline.position(at: clock)?.song, id != clockSong else { return }
        let changed = clockSong != nil
        clockSong = id
        guard changed, let entered = tag(of: id) else { return }
        let joinTick = planner.timeline.segment(of: id)?.start
        note("song \(entered) at the clock, from tick \(joinTick.map(String.init) ?? "none")")
        emit(.songChanged(song: entered, joinTick: joinTick))
    }

    /// The clock was seen at `now` while it ran.
    private func seeClock(_ now: Int64) {
        lastClock = max(now, lastClock ?? now)
    }

    /// Stops the clock (and sets its time, when given) where the output counts it, and keeps
    /// that tick: while it stands, the clock is counted there (`countedAt` overrides the count
    /// without setting the renderer's time). Returns the tick.
    @discardableResult
    private func standClock(settingTime time: Int64? = nil, countedAt counted: Int64? = nil) -> Int64 {
        let at = time ?? counted ?? clockNow()
        renderer.setRate(0, atTicks: time)
        clockCount = .standing(at)
        return at
    }

    /// Runs the clock from `tick`, its time given with the rate, and checks the reads after it.
    /// `setRate(_:time:atHostTime:)` isn't used: its header says the timebase is updated
    /// asynchronously there too, and the host time it recommends (in the future) would delay
    /// every start.
    private func runClock(from tick: Int64) {
        renderer.setRate(1, atTicks: tick)
        clockCount = .running(Run(from: tick, host: renderer.hostTicks, since: .now))
    }

    private enum Verdict { case believed, unmoved, firstMoved, setAside }

    /// The clock as counted, without changing anything (the snapshot's read): see `clockNow()`.
    private func clockReading() -> (ticks: Int64, read: Int64, verdict: Verdict) {
        let read = renderer.clockTicks
        switch clockCount {
        case .unknown:
            return (read, read, .believed)
        case .standing(let at):
            return (at, read, .believed)
        case .running(let run):
            guard run.checking else { return (read, read, .believed) }
            let lowest = run.from - EngineTime.ticksPerSecond / 1_000
            let highest = run.from + max(0, renderer.hostTicks - run.host) + Self.clockSlack
            guard read >= lowest, read <= highest else { return (run.from, read, .setAside) }
            return (read, read, read > run.from ? .firstMoved : .unmoved)
        }
    }

    /// The clock as the output counts it. While it stands: where the output stopped or set it.
    /// After it was told to run from a tick: that tick, until a read lies between it (less a
    /// millisecond, for a read rounded down) and it plus the renderer's host time since (plus
    /// `clockSlack`), and has moved off it; that read ends the check, and later ones are
    /// believed. A read set aside counts as the clock standing at the tick: no stall, no time,
    /// no ceiling from it; a clock that really stands reads the tick, so the watchdog still sees
    /// it stuck.
    ///
    /// Why: on an iPhone (Phase 34, the first run with the switch on) every start or seek back
    /// read, 60 ms after `setRate(1, time:)`, the farthest time the clock had reached before (the
    /// same sample for song after song), also while the rate was 0, so the stall rule stopped a
    /// clock that was playing; after a pause with AirPods the same old time came back and the
    /// stall and the resume took turns for three minutes. A stale read inside the enqueued audio
    /// (a seek back of under 2 s) is set aside too: it is farther than the time since allows.
    private func clockNow() -> Int64 {
        let (ticks, read, verdict) = clockReading()
        guard case .running(var run) = clockCount else { return ticks }
        switch verdict {
        case .believed, .unmoved:
            break
        case .firstMoved:
            run.checking = false
            let elapsed = ContinuousClock.now - run.since
            let milliseconds = Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            clockChecksEnded += 1
            lastCheck = (milliseconds, run.setAside)
            note("clock read \(read) believed \(milliseconds) ms after it was told to run from tick \(run.from), \(run.setAside) reads set aside")
        case .setAside:
            if run.setAside == 0 {
                note("clock read \(read) set aside: told to run from tick \(run.from), enqueued to \(planner.enqueuedEnd)")
            }
            run.setAside += 1
            clockReadsSetAside += 1
            lastSetAside = (read, run.from)
        }
        clockCount = .running(run)
        return ticks
    }

    // MARK: - The watch

    /// Looks again when the clock reaches a point where the planner may decide otherwise, every
    /// `arrivalPoll` while a start, a stall or a blocked read waits for bytes, and at least every
    /// half second while the clock runs (also to see a failed renderer).
    private func scheduleWatch(heldByCeiling: Bool = false) {
        guard let delay = watchDelay(heldByCeiling: heldByCeiling) else {
            cancelWatch()
            return
        }
        let due = ContinuousClock.now + delay
        if watchTask != nil, let current = watchDue, current <= due + .milliseconds(2) { return }
        cancelWatch()
        watchID += 1
        let id = watchID
        watchDue = due
        watchTask = Task { [weak self] in
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled else { return }
            await self?.watchFired(id)
        }
    }

    private func watchDelay(heldByCeiling: Bool) -> Duration? {
        guard planner.isActive, !planner.hasEnded else { return nil }
        if blocked != nil { return options.arrivalPoll }
        if planner.wantsToPlay, planner.pendingStart != nil || planner.isStalled { return options.arrivalPoll }
        guard planner.isRunning else { return nil }
        let now = clockNow()
        var deadlines: [Int64] = []
        if let check = planner.nextCheck(now: now, feed: feedStatus()) { deadlines.append(check) }
        if heldByCeiling, let track = placed.last, let deadline = planner.enqueueDeadline(ticks: track.largestBlockTicks) {
            deadlines.append(deadline)
        }
        let wait = deadlines.min().map { EngineTime.seconds($0 - now) } ?? Self.longestWatch
        return .seconds(min(max(wait, 0.002), Self.longestWatch))
    }

    private func cancelWatch() {
        watchTask?.cancel()
        watchTask = nil
        watchDue = nil
    }

    private func watchFired(_ id: Int) async {
        guard id == watchID else { return }
        watchTask = nil
        watchDue = nil
        guard rendererIsHealthy() else { return }
        let waits = blocked != nil || (planner.wantsToPlay && (planner.pendingStart != nil || planner.isStalled))
        if waits || nextWaitsForSafety, let track = placed.last {
            let song = track.id
            let generation = planner.generation
            let fetcher = track.song.source
            let snapshot = await fetcher.snapshot
            // Re-checked after the wait.
            guard generation == planner.generation, placed.last?.id == song else {
                pump()
                return
            }
            looked(at: song, snapshot)
            if let blocked, blocked.song == song,
               ContinuousClock.now >= blocked.until || snapshot.cachedRanges.contains(where: { $0.contains(blocked.byte) }) {
                note("reading again at byte \(blocked.byte)")
                self.blocked = nil
            }
        }
        pump()
    }

    /// For the tests: what `watchFired` does, now (the fake clock doesn't move by itself).
    func lookAgain() async {
        cancelWatch()
        watchID += 1
        await watchFired(watchID)
    }

    // MARK: - Failing, events, log

    private func fail(_ failure: EngineFailure) {
        let action = planner.fail(failure)
        guard action != .none else { return }
        cancelRead()
        disarm()
        cancelWatch()
        apply(action)
        note("failed: \(failure)")
        emit(.failed(failure))
    }

    private func emit(_ event: Event) {
        continuation.yield(event)
    }

    private func note(_ text: String) {
        log?("engine \(text)")
    }
}

/// A count read and moved from any thread (where an automatic-flush notification or a
/// renderer callback arrives), so it is atomic rather than the actor's: the output's own
/// flushes, and the callbacks that came from off its queue.
final class EngineCount: Sendable {
    private let count = Atomic<UInt64>(0)

    var current: UInt64 { count.load(ordering: .acquiring) }

    func advance() {
        count.wrappingAdd(1, ordering: .releasing)
    }
}
