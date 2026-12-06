import AVFoundation
import CoreMedia
import Foundation

/// The renderer's status as the proof screen and the log say it: Apple's
/// `AVQueuedSampleBufferRenderingStatus` (unknown until a buffer is enqueued, then rendering, or
/// failed).
public enum EngineRendererStatus: String, Equatable, Sendable {
    case unknown, rendering, failed
}

/// What the output actor needs from Apple's sample-buffer output: one renderer on one clock.
/// The real one is `EngineSampleBufferRenderer`; the tests use a recording fake with a clock of
/// their own, so the actor's logic runs without sound or real time.
///
/// Not `Sendable` (the renderer isn't): the output actor creates it, owns it, and calls it only
/// from its own executor.
protocol EngineRendering: AnyObject {
    var isMuted: Bool { get }
    var volume: Float { get }
    /// The renderer's `isReadyForMoreMediaData`.
    var isReadyForMoreMediaData: Bool { get }
    /// The code of the renderer's error once its status is `failed`; nil otherwise.
    var failureCode: Int? { get }
    var status: EngineRendererStatus { get }
    func enqueue(_ buffer: CMSampleBuffer)
    func flush()
    /// Drops the enqueued buffers presented at or after `ticks`, keeping the earlier ones playing;
    /// `completion` (any thread) says whether it did. When it didn't, nothing changed.
    func flush(fromTicks ticks: Int64, completion: @escaping @Sendable (Bool) -> Void)
    /// The renderer calls `block` on `queue` whenever it is ready for more; only the last call counts.
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void)
    func stopRequestingMediaData()

    /// The clock's time in `EngineTime` ticks (0 when it has none yet).
    var clockTicks: Int64 { get }
    /// A monotonic host time in ticks, for how far the clock can have run since a rate change
    /// (the real one: the continuous clock since the renderer was made).
    var hostTicks: Int64 { get }
    /// Sets the clock's rate, and its time when `ticks` isn't nil.
    func setRate(_ rate: Float, atTicks ticks: Int64?)
    /// The clock's rate as the synchronizer has it (iOS sets it to 0 by itself on an interruption).
    var rate: Float { get }

    /// The handlers get the automatic flushes (with the flush time in ticks, when the
    /// notification says it) and the output-configuration changes. They run on any thread.
    func observe(
        flushedAutomatically: @escaping @Sendable (Int64?) -> Void,
        outputConfigurationChanged: @escaping @Sendable () -> Void
    )

    /// Lets the renderer go for good (the output replaces it): it stops asking for data, its
    /// clock stops, it is flushed, its notifications are no longer observed and it leaves its
    /// synchronizer. Once is enough; a second call does nothing.
    func tearDown()
}

/// `AVSampleBufferAudioRenderer` on an `AVSampleBufferRenderSynchronizer`, with the classic
/// calls (deprecated for Swift only from iOS 27, where their replacement starts; the package's
/// targets are iOS 18 and macOS 15).
///
/// Muted first: the mute and the volume are set before the renderer is added to the
/// synchronizer or given a buffer. The synchronizer starts the clock when told, not when the
/// renderer thinks it has enough (`delaysRateChangeUntilHasSufficientMediaData = false`): the
/// engine has its own start rule, and on the Mac the renderer's signal made no difference.
final class EngineSampleBufferRenderer: EngineRendering {
    private let renderer = AVSampleBufferAudioRenderer()
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private var observers: [any NSObjectProtocol] = []
    private var isTornDown = false
    private let born = ContinuousClock.now

    init(muted: Bool) {
        if muted {
            renderer.isMuted = true
            renderer.volume = 0
        }
        synchronizer.delaysRateChangeUntilHasSufficientMediaData = false
        synchronizer.addRenderer(renderer)
    }

    deinit {
        tearDown()
    }

    func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        // The header: releasing a renderer that still requests media data is undefined behaviour.
        renderer.stopRequestingMediaData()
        synchronizer.setRate(0, time: .invalid)
        renderer.flush()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        // An invalid time removes it at once (the header); nothing waits for the removal.
        synchronizer.removeRenderer(renderer, at: .invalid, completionHandler: nil)
    }

    var isMuted: Bool { renderer.isMuted }
    var volume: Float { renderer.volume }
    var isReadyForMoreMediaData: Bool { renderer.isReadyForMoreMediaData }

    var failureCode: Int? {
        guard renderer.status == .failed else { return nil }
        return (renderer.error as NSError?)?.code ?? -1
    }

    var status: EngineRendererStatus {
        switch renderer.status {
        case .rendering: .rendering
        case .failed: .failed
        case .unknown: .unknown
        @unknown default: .unknown
        }
    }

    var rate: Float { synchronizer.rate }

    func enqueue(_ buffer: CMSampleBuffer) {
        renderer.enqueue(buffer)
    }

    func flush() {
        renderer.flush()
    }

    /// `flushFromSourceTime:completionHandler:` (iOS 11, deprecated for Swift only from iOS 27):
    /// it fails when the time is too close to the playhead or the configuration can't.
    func flush(fromTicks ticks: Int64, completion: @escaping @Sendable (Bool) -> Void) {
        renderer.flush(fromSourceTime: EngineTime.time(ticks), completionHandler: completion)
    }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) {
        renderer.requestMediaDataWhenReady(on: queue, using: block)
    }

    func stopRequestingMediaData() {
        renderer.stopRequestingMediaData()
    }

    var clockTicks: Int64 {
        EngineTime.ticks(synchronizer.currentTime()) ?? 0
    }

    var hostTicks: Int64 {
        let elapsed = ContinuousClock.now - born
        return EngineTime.ticks(seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18)
    }

    func setRate(_ rate: Float, atTicks ticks: Int64?) {
        synchronizer.setRate(rate, time: ticks.map(EngineTime.time) ?? .invalid)
    }

    func observe(
        flushedAutomatically: @escaping @Sendable (Int64?) -> Void,
        outputConfigurationChanged: @escaping @Sendable () -> Void
    ) {
        let center = NotificationCenter.default
        // Delivered on an arbitrary thread: only the flush time, as ticks, leaves the handler.
        observers.append(center.addObserver(forName: .AVSampleBufferAudioRendererWasFlushedAutomatically, object: renderer, queue: nil) { note in
            let value = note.userInfo?[AVSampleBufferAudioRendererFlushTimeKey] as? NSValue
            flushedAutomatically(value.flatMap { EngineTime.ticks($0.timeValue) })
        })
        observers.append(center.addObserver(forName: .AVSampleBufferAudioRendererOutputConfigurationDidChange, object: renderer, queue: nil) { _ in
            outputConfigurationChanged()
        })
    }
}

/// Builds the PCM sample buffers the renderer is given.
enum EngineSampleBuffers {
    /// The format description of the decoder's PCM with its channel layout as `resolved(channels:)`
    /// makes it from `layout`, the reader's: mono and stereo with their tags (as before Phase 36),
    /// 3 to 8 channels with the layout the reader found when Apple's check takes it, otherwise
    /// with none (layout size 0, the header: "0 if layout is NULL").
    static func format(_ description: AudioStreamBasicDescription, layout: EngineChannelLayout) throws(EngineFailure) -> CMAudioFormatDescription {
        var asbd = description
        let resolved = layout.resolved(channels: Int(asbd.mChannelsPerFrame))
        var made: CMAudioFormatDescription?
        // The header: the layout is copied, so its memory is needed only for the call.
        let status = resolved.withAudioChannelLayout { pointer, size in
            CMAudioFormatDescriptionCreate(
                allocator: nil, asbd: &asbd, layoutSize: size, layout: pointer, magicCookieSize: 0, magicCookie: nil, extensions: nil,
                formatDescriptionOut: &made
            )
        } ?? CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &made
        )
        guard status == noErr, let made else { throw EngineFailure.output(status) }
        return made
    }

    /// The channel layout a format description carries (`CMAudioFormatDescriptionGetChannelLayout`),
    /// `unknown` when it has none: the proof and the tests read back what the renderer gets.
    static func channelLayout(of format: CMAudioFormatDescription) -> EngineChannelLayout {
        var size = 0
        guard let layout = CMAudioFormatDescriptionGetChannelLayout(format, sizeOut: &size), size > 0 else { return .unknown }
        return EngineChannelLayout.reading(UnsafeRawBufferPointer(start: layout, count: size))
    }

    /// `frameCount` samples per channel of `pcm` (interleaved, in `format`), presented at `ticks`.
    static func buffer(_ pcm: Data, frameCount: Int, format: CMAudioFormatDescription, at ticks: Int64) throws(EngineFailure) -> CMSampleBuffer {
        guard frameCount > 0, !pcm.isEmpty else { throw EngineFailure.output(kCMSampleBufferError_RequiredParameterMissing) }
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: pcm.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: pcm.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        guard status == noErr, let block else { throw EngineFailure.output(status) }
        status = pcm.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: raw.count)
        }
        guard status == noErr else { throw EngineFailure.output(status) }
        var buffer: CMSampleBuffer?
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frameCount,
            presentationTimeStamp: EngineTime.time(ticks), packetDescriptions: nil, sampleBufferOut: &buffer
        )
        guard status == noErr, let buffer else { throw EngineFailure.output(status) }
        return buffer
    }
}
