import Foundation

/// One start of sound the proof measured (decision 3 of Phase 33): a pick, a scrub or a refill.
///
/// The engine's `Start` says when the clock was told to run; this adds what only the proof can
/// see: the time from the tap (or the end of the scrub) to the clock moving with audio enqueued
/// (`EngineProofMath.clockHasMoved`), the bytes fetched by then and whether a request was needed.
/// Numbers only: no song text is ever part of it.
public struct EngineProofSound: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case pick, scrub
        /// The engine started again by itself (an automatic flush): no tap to measure from.
        case refill
        /// The engine started on a new renderer after `EngineOutput.recover()`: measured from
        /// the moment the proof asked for the recovery while it played (none while paused).
        case recovery
    }

    /// Whether the value is within the phase's pass line for its kind (one measurement; the
    /// line itself is a median of five).
    public enum PassLine: Equatable, Sendable {
        case met, missed, unknown
    }

    /// The phase's lines: a pick sounds in 2 s or less; a scrub into a part that hasn't arrived
    /// in 2 s or less; a scrub into a part that has arrived makes no request and sounds in 0.5 s
    /// or less. "No request" is the arrived fact itself: the landing frame's bytes were cached.
    public static let pickLimit = 2.0
    public static let scrubLimit = 2.0
    public static let arrivedScrubLimit = 0.5

    public let kind: Kind
    public let song: Int
    public let askedSample: Int64
    /// The first sample enqueued: equal to `askedSample` by construction, so it proves nothing
    /// alone. What says where the seek really landed: the landing frame (below), and the clock's
    /// sample when it was first seen moving against the time it had run (`clockRanSeconds`).
    public let resumedAtSample: Int64?
    /// The landing frame's own first sample (from its header), the samples dropped from its
    /// start, and its bytes in the file, as the engine handed them over.
    public let landingFirstSample: Int64?
    public let samplesDropped: Int64?
    public let landingFrameBytes: Range<Int64>?
    /// The timeline tick of the asked sample, and of the first enqueued buffer (equal by
    /// construction: both are the segment's tick of the same sample).
    public let askedTick: Int64?
    public let firstBufferTick: Int64?
    public let firstBufferEndSample: Int64?
    /// The engine's own time from the request to the clock being told to run (`setRate`).
    public let engineSeconds: Double
    public let bytesAtStart: Int64
    public let requestsAtStart: Int

    /// From the tap or the end of the scrub to the clock moving; nil while it hasn't moved yet.
    public var toSoundSeconds: Double?
    /// The output's sample when the clock was first seen moving, and the song's sample rate.
    public var clockSampleAtFirstMove: Int64?
    public var sampleRate: Int?
    /// From the proof's handling of the engine's `started` to the clock first seen moving: the
    /// clock can't have run longer than this (plus the event's way to the screen).
    public var sinceStartedSeconds: Double?
    public var bytesAtSound: Int64?
    /// Requests the song's fetcher started between the release (or the tap) and the sound, the
    /// fill's own included, so information only: the fill hops over cached parts with requests
    /// of its own, and the pass line doesn't use this.
    public var requestsSinceRequest: Int?
    /// Whether every byte of the landing frame had arrived before the scrub, from the fetcher's
    /// cached ranges taken at the release, before the seek (exact; `EngineProofMath.hadArrived`).
    public var landingArrivedBefore: Bool?
    /// The parts of a pick's "to sound", from the tap: the source known, the audio session
    /// active (it activates while the source is asked for), the load sent to the engine.
    public var sourceReadySeconds: Double?
    public var sessionActiveSeconds: Double?
    public var loadSentSeconds: Double?

    public init(kind: Kind, start: EngineOutput.Start) {
        self.kind = kind
        song = start.song
        askedSample = start.askedSample
        resumedAtSample = start.resumedAtSample
        landingFirstSample = start.landingFirstSample
        samplesDropped = start.samplesDropped
        landingFrameBytes = start.landingFrameBytes
        askedTick = start.askedTick
        firstBufferTick = start.firstBufferTick
        firstBufferEndSample = start.firstBufferEndSample
        engineSeconds = start.seconds
        bytesAtStart = start.bytesReceived
        requestsAtStart = start.requests
    }

    /// Whether the first enqueued sample is the asked one (true by construction: see above).
    public var resumedOnAsked: Bool? { resumedAtSample.map { $0 == askedSample } }

    /// Whether the first buffer's tick is origin + asked × ticks per sample (true by
    /// construction: see above; shown so a change that breaks it is seen).
    public var bufferOnAskedTick: Bool? {
        guard let askedTick, let firstBufferTick else { return nil }
        return askedTick == firstBufferTick
    }

    /// Whether the landing frame holds the asked sample and the dropped samples lead to it: the
    /// frame's own first sample (its header) + dropped = asked. An independent check of the
    /// seek, from the reader's frame rather than the asked number.
    public var landingHoldsAsked: Bool? {
        guard let landingFirstSample, let samplesDropped else { return nil }
        return landingFirstSample + samplesDropped == askedSample
    }

    /// The seconds the clock had run past the asked sample when it was first seen moving:
    /// close to `sinceStartedSeconds` when the clock started at the asked sample.
    public var clockRanSeconds: Double? {
        guard let clockSampleAtFirstMove, let sampleRate, sampleRate > 0 else { return nil }
        return Double(clockSampleAtFirstMove - askedSample) / Double(sampleRate)
    }

    public var withinPassLine: PassLine {
        guard let seconds = toSoundSeconds else { return .unknown }
        switch kind {
        case .pick:
            return seconds <= Self.pickLimit ? .met : .missed
        case .scrub:
            guard let arrived = landingArrivedBefore else { return .unknown }
            // Arrived means the landing needed no request, so time alone decides.
            return seconds <= (arrived ? Self.arrivedScrubLimit : Self.scrubLimit) ? .met : .missed
        case .refill, .recovery:
            return .unknown
        }
    }

    public struct Row: Equatable, Sendable {
        public let label: String
        public let value: String
    }

    /// What the screen shows for this measurement, in order.
    public var rows: [Row] {
        func number(_ value: Int64?) -> String { value.map(String.init) ?? "none" }
        func yesNo(_ value: Bool?) -> String { value.map { $0 ? "yes" : "no" } ?? "none" }
        func seconds(_ value: Double?) -> String { EngineProofMath.text(seconds: value) + " s" }
        let soundLabel = switch kind {
        case .pick: "Pick to first sound"
        case .scrub: "Scrub end to sound"
        case .refill: "Refill to sound"
        case .recovery: "Recovery to sound"
        }
        var rows = [
            Row(label: soundLabel, value: seconds(toSoundSeconds)),
            Row(label: "Engine's start call", value: seconds(engineSeconds))
        ]
        if kind == .pick {
            rows += [
                Row(label: "Source ready", value: seconds(sourceReadySeconds)),
                Row(label: "Session active", value: seconds(sessionActiveSeconds)),
                Row(label: "Load sent", value: seconds(loadSentSeconds))
            ]
        }
        rows += [
            Row(label: "Bytes fetched by then", value: number(bytesAtSound)),
            Row(label: "Requests since (includes the fill)", value: requestsSinceRequest.map(String.init) ?? "none")
        ]
        if kind == .scrub {
            rows.append(Row(label: "Landing bytes had arrived", value: yesNo(landingArrivedBefore)))
        }
        rows += [
            Row(label: "Asked sample", value: String(askedSample)),
            Row(label: "Landing frame starts at", value: number(landingFirstSample)),
            Row(label: "Samples dropped from it", value: number(samplesDropped)),
            Row(label: "Landing frame at byte", value: number(landingFrameBytes?.lowerBound)),
            Row(label: "Frame + dropped = asked", value: yesNo(landingHoldsAsked)),
            Row(label: "First buffer's tick", value: number(firstBufferTick)),
            Row(label: "Asked sample's tick", value: number(askedTick)),
            Row(label: "Buffer on the asked tick (by construction)", value: yesNo(bufferOnAskedTick)),
            Row(label: "Clock's sample at first move", value: number(clockSampleAtFirstMove)),
            Row(label: "Clock had run past the asked", value: seconds(clockRanSeconds)),
            Row(label: "Since the engine's start event", value: seconds(sinceStartedSeconds))
        ]
        switch withinPassLine {
        case .met: rows.append(Row(label: "Pass line", value: "met"))
        case .missed: rows.append(Row(label: "Pass line", value: "missed"))
        case .unknown: break
        }
        return rows
    }
}
