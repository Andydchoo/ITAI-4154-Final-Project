import CoreMedia
import Foundation
@testable import JellyfinMusicCore
import Synchronization

/// What the fake renderer was given, and its clock, readable by the test while the output actor
/// owns the renderer. Makes no sound: nothing reaches an audio device.
final class EngineRendererProbe: Sendable {
    /// One buffer as the renderer got it, read back from the `CMSampleBuffer`.
    struct Buffer: Equatable, Sendable {
        let ticks: Int64
        let frameCount: Int
        let sampleRate: Double
        let bitsPerChannel: UInt32
        let channels: UInt32
        /// The format description's channel layout, read back (`CMAudioFormatDescriptionGetChannelLayout`);
        /// `unknown` when it has none.
        let channelLayout: EngineChannelLayout
        let bytes: Data
        /// The clock (or, before a start, where it stood) when the buffer came.
        let clockAtEnqueue: Int64

        var endTicks: Int64? {
            guard let perSample = EngineTime.ticksPerSample(Int(sampleRate)) else { return nil }
            return ticks + Int64(frameCount) * perSample
        }
    }

    enum Entry: Equatable, Sendable {
        case buffer(Buffer)
        case flush
        /// A flush from a time on (`flush(fromTicks:)`) that succeeded.
        case flushFrom(Int64)
    }

    private struct State {
        var entries: [Entry] = []
        var clock: Int64 = 0
        var rate: Float = 0
        var rates: [Float] = []
        /// Ticks the fake holds ahead of the clock before it says it isn't ready; nil: always ready.
        var capacity: Int64?
        var callback: (queue: DispatchQueue, block: @Sendable () -> Void)?
        /// How many times the output's "ready for more" block has run.
        var callbacksRun = 0
        var flushed: (@Sendable (Int64?) -> Void)?
        var configurationChanged: (@Sendable () -> Void)?
        /// The last block the output armed, kept after a disarm or a teardown so a test can play
        /// a late callback (`runLastCallback`).
        var lastCallback: (queue: DispatchQueue, block: @Sendable () -> Void)?
        /// Unknown until the first buffer, then rendering, unless a test sets it.
        var status: EngineRendererStatus = .unknown
        var statusIsSet = false
        var failureCode: Int?
        var isTornDown = false
        /// Answers no to every flush from a time, as the real one does too close to the playhead.
        var refusesPartialFlush = false
        /// Flushes from a time but keeps its answers (`answerWithheld`), for a renderer that is slow.
        var withholdsPartialFlushAnswers = false
        var withheld: [@Sendable () -> Void] = []
        /// The time the clock reads after each rate change to running, until the test moves it
        /// (`setClock`): the iPhone's synchronizer read an earlier, farther time for a while
        /// after `setRate(_:time:)` (Phase 34). Nil: it reads its clock.
        var staleRead: Int64?
        var readsStale = false
        /// The fake's host time: it runs as far as `setClock` moves the clock forward, or as
        /// `advanceHost` says (a clock that jumps ahead is a clock that ran).
        var host: Int64 = 0
    }

    private let state = Mutex(State())

    init(capacity: Int64? = nil) {
        state.withLock { $0.capacity = capacity }
    }

    var entries: [Entry] { state.withLock { $0.entries } }
    var buffers: [Buffer] {
        entries.compactMap { if case .buffer(let buffer) = $0 { buffer } else { nil } }
    }
    var flushCount: Int { entries.filter { $0 == .flush }.count }
    var clock: Int64 { state.withLock { $0.clock } }
    /// What the renderer's clock reads (`clock`, or the stale time while `readsStale`).
    var reportedClock: Int64 { state.withLock { state in state.readsStale ? state.staleRead ?? state.clock : state.clock } }
    var readsStale: Bool { state.withLock { $0.readsStale } }

    var host: Int64 { state.withLock { $0.host } }

    /// From the next rate change to running on (`now`: from now on, also while the clock
    /// stands), the clock reads `ticks` until `setClock` moves it (nil: it reads its clock again).
    func setStaleRead(_ ticks: Int64?, now: Bool = false) {
        state.withLock { state in
            state.staleRead = ticks
            if ticks == nil { state.readsStale = false } else if now { state.readsStale = true }
        }
    }

    /// Host time passes without the clock moving.
    func advanceHost(by ticks: Int64) {
        state.withLock { $0.host += max(0, ticks) }
    }
    var rate: Float { state.withLock { $0.rate } }
    var rates: [Float] { state.withLock { $0.rates } }
    var callbacksRun: Int { state.withLock { $0.callbacksRun } }
    var isTornDown: Bool { state.withLock { $0.isTornDown } }
    var status: EngineRendererStatus { state.withLock { $0.status } }
    var failureCode: Int? { state.withLock { $0.failureCode } }

    /// As if the renderer's status (and its error's code) were this; it stays so.
    func setStatus(_ status: EngineRendererStatus, failureCode: Int? = nil) {
        state.withLock { state in
            state.status = status
            state.statusIsSet = true
            state.failureCode = failureCode
        }
    }

    /// Runs the last block the output armed on its queue, even after a disarm or a teardown: a
    /// callback that comes late.
    func runLastCallback() {
        guard let call = state.withLock({ $0.lastCallback }) else { return }
        call.queue.async(execute: call.block)
    }

    /// Every flush from a time refused from now on (or accepted again).
    func setRefusesPartialFlush(_ refuses: Bool) {
        state.withLock { $0.refusesPartialFlush = refuses }
    }

    /// Every flush from a time made from now on keeps its answer until `answerWithheld`.
    func setWithholdsPartialFlushAnswers(_ withholds: Bool) {
        state.withLock { $0.withholdsPartialFlushAnswers = withholds }
    }

    /// Gives the answers kept so far, now.
    func answerWithheld() {
        let answers = state.withLock { state in
            defer { state.withheld = [] }
            return state.withheld
        }
        for answer in answers { answer() }
    }

    /// The flushes from a time that succeeded, by their time.
    var partialFlushes: [Int64] {
        entries.compactMap { if case .flushFrom(let ticks) = $0 { ticks } else { nil } }
    }

    /// What the renderer holds now: the buffers since the last whole flush, without those a
    /// flush from a time took.
    var enqueued: [Buffer] { Self.enqueued(entries) }

    private static func enqueued(_ entries: [Entry]) -> [Buffer] {
        var held: [Buffer] = []
        for entry in entries {
            switch entry {
            case .buffer(let buffer): held.append(buffer)
            case .flush: held = []
            case .flushFrom(let ticks): held.removeAll { $0.ticks >= ticks }
            }
        }
        return held
    }

    /// The buffers since the last flush.
    var buffersSinceFlush: [Buffer] {
        let all = entries
        let start = (all.lastIndex(of: .flush).map { all.index(after: $0) }) ?? all.startIndex
        return all[start...].compactMap { if case .buffer(let buffer) = $0 { buffer } else { nil } }
    }

    /// Moves the fake clock (it never moves by itself) and calls the renderer's callback if the
    /// fake is ready again.
    func setClock(_ ticks: Int64) {
        let call = state.withLock { state -> (DispatchQueue, @Sendable () -> Void)? in
            state.host += max(0, ticks - state.clock)
            state.clock = ticks
            state.readsStale = false
            return Self.isReady(state) ? state.callback : nil
        }
        if let call { call.0.async(execute: call.1) }
    }

    /// As if the renderer had flushed itself from `ticks` on.
    func flushAutomatically(at ticks: Int64?) {
        let handler = state.withLock { state -> (@Sendable (Int64?) -> Void)? in
            state.entries.append(.flush)
            return state.flushed
        }
        handler?(ticks)
    }

    fileprivate var isReady: Bool { state.withLock { Self.isReady($0) } }

    private static func isReady(_ state: State) -> Bool {
        guard let capacity = state.capacity else { return true }
        let end = enqueued(state.entries).last?.endTicks ?? state.clock
        return end - state.clock < capacity
    }

    fileprivate func record(_ buffer: CMSampleBuffer) {
        let ticks = EngineTime.ticks(CMSampleBufferGetPresentationTimeStamp(buffer)) ?? -1
        let frameCount = CMSampleBufferGetNumSamples(buffer)
        var bytes = Data()
        if let block = CMSampleBufferGetDataBuffer(buffer) {
            let length = CMBlockBufferGetDataLength(block)
            bytes = Data(count: length)
            bytes.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base) }
            }
        }
        let format = CMSampleBufferGetFormatDescription(buffer)
        let description = format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let layout = format.map(EngineSampleBuffers.channelLayout(of:)) ?? .unknown
        state.withLock { state in
            state.entries.append(.buffer(Buffer(
                ticks: ticks, frameCount: frameCount, sampleRate: description?.mSampleRate ?? 0,
                bitsPerChannel: description?.mBitsPerChannel ?? 0, channels: description?.mChannelsPerFrame ?? 0,
                channelLayout: layout, bytes: bytes, clockAtEnqueue: state.clock
            )))
            if !state.statusIsSet { state.status = .rendering }
        }
    }

    fileprivate func flush() {
        state.withLock { $0.entries.append(.flush) }
    }

    /// Like the real one: refused for a time at or before the clock (or when told to), and
    /// answered on another queue.
    fileprivate func flush(fromTicks ticks: Int64, completion: @escaping @Sendable (Bool) -> Void) {
        let (flushed, withheld) = state.withLock { state -> (Bool, Bool) in
            guard !state.refusesPartialFlush, ticks > state.clock else { return (false, false) }
            state.entries.append(.flushFrom(ticks))
            guard state.withholdsPartialFlushAnswers else { return (true, false) }
            state.withheld.append { completion(true) }
            return (true, true)
        }
        guard !withheld else { return }
        DispatchQueue.global().async { completion(flushed) }
    }

    /// Keeps the block like the renderer does, run on `queue` whenever the fake is ready (now,
    /// or when `setClock` makes room), and counts its runs.
    fileprivate func arm(_ queue: DispatchQueue, _ block: @escaping @Sendable () -> Void) {
        let counted: @Sendable () -> Void = { [self] in
            state.withLock { $0.callbacksRun += 1 }
            block()
        }
        let ready = state.withLock { state -> Bool in
            state.callback = (queue, counted)
            state.lastCallback = (queue, counted)
            return Self.isReady(state)
        }
        if ready { queue.async(execute: counted) }
    }

    fileprivate func disarm() {
        state.withLock { $0.callback = nil }
    }

    fileprivate func setRate(_ rate: Float, atTicks ticks: Int64?) {
        state.withLock { state in
            state.rate = rate
            state.rates.append(rate)
            if let ticks { state.clock = ticks }
            if rate > 0, state.staleRead != nil { state.readsStale = true }
        }
    }

    fileprivate func observe(_ flushed: @escaping @Sendable (Int64?) -> Void, _ changed: @escaping @Sendable () -> Void) {
        state.withLock { state in
            state.flushed = flushed
            state.configurationChanged = changed
        }
    }

    /// Like the real one, it stops asking for data and its clock stops; unlike it, it keeps the
    /// notification handlers, so a test can post a late one (`flushAutomatically`).
    fileprivate func tearDown() {
        state.withLock { state in
            state.isTornDown = true
            state.callback = nil
            state.rate = 0
        }
    }
}

/// A renderer that records instead of playing; the output actor owns it like the real one.
final class EngineFakeRenderer: EngineRendering {
    let probe: EngineRendererProbe

    init(probe: EngineRendererProbe) {
        self.probe = probe
    }

    var isMuted: Bool { true }
    var volume: Float { 0 }
    var isReadyForMoreMediaData: Bool { probe.isReady }
    var failureCode: Int? { probe.failureCode }
    var status: EngineRendererStatus { probe.status }
    var rate: Float { probe.rate }
    func enqueue(_ buffer: CMSampleBuffer) { probe.record(buffer) }
    func flush() { probe.flush() }
    func flush(fromTicks ticks: Int64, completion: @escaping @Sendable (Bool) -> Void) { probe.flush(fromTicks: ticks, completion: completion) }
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) { probe.arm(queue, block) }
    func stopRequestingMediaData() { probe.disarm() }
    var clockTicks: Int64 { probe.reportedClock }
    var hostTicks: Int64 { probe.host }
    func setRate(_ rate: Float, atTicks ticks: Int64?) { probe.setRate(rate, atTicks: ticks) }

    func observe(
        flushedAutomatically: @escaping @Sendable (Int64?) -> Void,
        outputConfigurationChanged: @escaping @Sendable () -> Void
    ) {
        probe.observe(flushedAutomatically, outputConfigurationChanged)
    }

    func tearDown() { probe.tearDown() }
}

/// The output's renderer factory for the tests: a new fake renderer with a probe of its own
/// each time the output asks (the first at its init, one more per `recover()`), counted.
final class EngineRendererFactory: Sendable {
    private let made = Mutex<[EngineRendererProbe]>([])
    private let capacity: Int64?

    init(capacity: Int64? = nil) {
        self.capacity = capacity
    }

    /// Every probe made so far, oldest first.
    var probes: [EngineRendererProbe] { made.withLock { $0 } }
    var count: Int { probes.count }

    func make() -> sending EngineFakeRenderer {
        let probe = EngineRendererProbe(capacity: capacity)
        made.withLock { $0.append(probe) }
        return EngineFakeRenderer(probe: probe)
    }
}

/// Collects an output's events so a test can wait for one.
final class EngineEventLog: Sendable {
    private let events = Mutex<[EngineOutput.Event]>([])

    static func collecting(_ output: EngineOutput) -> EngineEventLog {
        let log = EngineEventLog()
        let stream = output.events
        Task {
            for await event in stream { log.events.withLock { $0.append(event) } }
        }
        return log
    }

    var all: [EngineOutput.Event] { events.withLock { $0 } }

    /// The tags of the songs in `opened` events, in order.
    var openedSongs: [Int] {
        all.compactMap { if case .opened(let song, _, _, _, _, _, _, _, _) = $0 { song } else { nil } }
    }

    /// The first event that matches, waiting for it up to `timeout` (the output's work is
    /// asynchronous: reads from a loopback server). Nil at once after a failure that doesn't
    /// match: nothing else comes after one.
    func first(timeout: Duration = .seconds(5), where match: (EngineOutput.Event) -> Bool) async -> EngineOutput.Event? {
        let deadline = ContinuousClock.now + timeout
        while true {
            let events = all
            if let event = events.first(where: match) { return event }
            if events.contains(where: { if case .failed = $0 { true } else { false } }) { return nil }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    var starts: [EngineOutput.Start] {
        all.compactMap { if case .started(let start) = $0 { start } else { nil } }
    }

    var failure: EngineFailure? {
        all.lazy.compactMap { if case .failed(let failure) = $0 { failure } else { nil } }.first
    }
}
