import Foundation

/// Finds the frame that holds a sample, asking its caller for one range of bytes at a time.
///
/// Each `fetch` is a round trip of its own, so the seek keeps them few. It works with probes:
/// a probe reads frames from one place in one fetch (`probeLength` bytes: three of the
/// largest frames, at least two frames and the next header) and may take one more fetch.
/// - The first probe is proportional: the target's share of the samples, of the bytes after
///   the audio start. When STREAMINFO has no total, a read at the audio start first learns
///   the bytes per sample.
/// - Every frame read narrows a lower bracket (a frame before the target) or an upper one (a
///   frame after it, at first the end of the file). Each bracket keeps the bytes per sample
///   of the frames read next to it. The next probe aims where those local rates say (where
///   the two lines meet, when the file is louder or quieter on either side), else between the
///   brackets (regula falsi, with the Illinois rule so that one bracket can't stall).
/// - A probe aims one and a half frames before the target, so it rarely lands after it; when
///   the target is near the lower bracket, the probe reads on from that frame instead.
/// - When probes stop teaching anything new, or `maximumGuesses` are spent, a last read goes
///   from the lower bracket to the target: a fetch as far as the estimate says, then one to
///   the upper bracket.
///
/// Fetches per seek, the bounds the tests hold it to (most per seek / most on average):
/// - bytes per second about even (the reference files): 4 / 2; without a total 5 per seek;
/// - one long silent part before a loud one: 4 / 3; without a total 5 / 3.5;
/// - many silent and loud sections of 1 to 50 frames: 10 / 4.5; without a total 13 / 7.5
///   (a simulation of the algorithm gave 8 / 3.7 and 10 / 6.6).
/// The hard limit is `maximumFetches`, 20 (18 with a total): two for the first read without a
/// total, two per probe, two for the last read; a seek that would need more (only damaged
/// bytes do) ends in an error. A range handed over in parts counts once.
///
/// Bytes: a fetch of a probe (or of the first read) asks for at most `probeLength` bytes, or
/// 1.1 × `probeLength` + the largest frame + a header when it reads on from the lower bracket
/// towards a target the estimate puts up to a probe further on. The last read's at most two
/// fetches stay between the lower bracket and the upper one plus two of the largest frames and
/// a header: it reads the stretch between the brackets that the probes left, which is where
/// its bytes go when the probes ended far from the target.
///
/// The result is the frame that holds the target and how many of its samples to drop, so that
/// the first sample played is the asked one. A target past the end (STREAMINFO's total, or the
/// last frame when there is no total) is an error, `sampleOutOfRange`: the caller decides
/// whether that means "the end". Without a total, a target past the end is found out only when
/// the search reaches the last frame. The search assumes the first frame starts with sample 0.
public struct FLACSeek: Sendable {
    public struct Landing: Equatable, Sendable {
        /// The frame to start decoding at: read on with `FLACFrameReader(layout:frameAt:)`.
        public let frame: FLACFrame
        /// Its samples (per channel) before the target, which aren't played.
        public let samplesToDrop: Int
    }

    public enum Step: Equatable, Sendable {
        /// Fetch these bytes and hand them over with `feed`. More is fine; a part is fine too:
        /// the next step asks for the rest, which isn't counted as another fetch.
        case fetch(Range<Int64>)
        case done(Landing)
        case failed(FLACReaderError)
    }

    /// Probes after which the last read starts.
    public static let maximumGuesses = 8
    /// The most fetches a seek asks for: 2 for the first read without a total, 2 per probe, 2
    /// for the last read (18 when STREAMINFO has the total).
    public static let maximumFetches = 2 + 2 * maximumGuesses + 2

    public let target: Int64
    public let layout: FLACLayout
    /// Bytes a probe asks for.
    public let probeLength: Int
    public private(set) var step: Step
    /// Fetches asked for so far (asking for the rest of a range handed over in part isn't one).
    public private(set) var fetches = 0

    /// The last read, once the seek came to it: the index of its first fetch, and the bytes
    /// its fetches stay within (the lower bracket to `lastEnd`). For the tests of the bounds.
    struct LastRead: Equatable, Sendable {
        let firstFetch: Int
        let bounds: Range<Int64>
    }
    private(set) var lastRead: LastRead?

    private struct Bracket: Sendable {
        var offset: Int64
        /// Nil for the end of the file when STREAMINFO has no total.
        var sample: Int64?
        /// Bytes per sample of the frames read next to it.
        var rate: Double?
    }

    private enum Probe: Sendable {
        /// The first read at the audio start, when nothing says the bytes per sample.
        case learn
        /// A search from a byte for the first frame after it.
        case guess(Int64)
        /// Reading on from the lower bracket, one probe's worth.
        case fromLower
        /// Reading on from the lower bracket until the target.
        case last
    }

    private enum Side: Sendable { case lower, upper }

    private var lower: Bracket
    /// Where the frame at `lower` ends, once it was read.
    private var lowerEnd: Int64?
    private var upper: Bracket
    private var reader: FLACFrameReader?
    private var probe = Probe.learn
    private var readerFetches = 0
    private var readerFoundFrame = false
    /// The probe found frames after the target: the first is the upper bracket.
    private var readerPassedTarget = false
    private var upperRun: (bytes: Int64, samples: Int64) = (0, 0)
    /// The last frames before the target of this probe, for the lower bracket's rate.
    private var recent: [(bytes: Int, samples: Int)] = []
    private var guesses = 0
    private var lastReadOnly = false
    private var bracketsAtProbe: (lower: Int64, upper: Int64)?
    /// The Illinois rule's weights, and which bracket moved last.
    private var lowerWeight = 1.0
    private var upperWeight = 1.0
    private var lastMoved: Side?
    /// How far the current probe's first fetch should reach; the last read's second fetch.
    private var plannedEnd: Int64 = 0
    private var lastEnd: Int64 = 0
    private var learnedBytes: Int64 = 0
    private var learnedSamples: Int64 = 0
    /// The bytes of the current fetch (and the ones before it that the reader still needs).
    private var buffer = Data()
    private var bufferOffset: Int64 = 0

    public init(target: Int64, layout: FLACLayout) {
        self.target = target
        self.layout = layout
        probeLength = 3 * layout.maxFrameLength + FLACFrameHeader.maximumLength
        let total = layout.streamInfo.totalSamples
        lower = Bracket(offset: layout.audioStart, sample: 0)
        upper = Bracket(offset: layout.fileLength, sample: total > 0 ? total : nil)
        step = .failed(.sampleOutOfRange)
        guard target >= 0, total == 0 || target < total else { return }
        let first = advance()
        step = first
    }

    /// Takes the bytes of the asked range (or more, or a first part: they have to start at or
    /// before its start, and may be a slice) and says what comes next. After a part the step
    /// asks for the rest of the range, and the seek goes on only once it has all of it.
    public mutating func feed(_ bytes: Data, at offset: Int64) -> Step {
        guard case .fetch(let range) = step else { return step }
        guard offset <= range.lowerBound, offset + Int64(bytes.count) > range.lowerBound else { return step }
        let bufferEnd = bufferOffset + Int64(buffer.count)
        if !buffer.isEmpty, bufferEnd == range.lowerBound {
            buffer.append(contentsOf: bytes.dropFirst(Int(bufferEnd - offset)))
        } else {
            buffer = Data(bytes)
            bufferOffset = offset
        }
        let bytesEnd = bufferOffset + Int64(buffer.count)
        if bytesEnd < range.upperBound, bytesEnd < layout.fileLength {
            step = .fetch(bytesEnd..<range.upperBound)
            return step
        }
        let next = advance()
        step = next
        return next
    }

    private var lowerSample: Int64 { lower.sample ?? 0 }

    /// Bytes per sample between the brackets, or of everything read when there is no total.
    private var bytesPerSample: Double? {
        if let sample = upper.sample, sample > lowerSample, upper.offset > lower.offset {
            return Double(upper.offset - lower.offset) / Double(sample - lowerSample)
        }
        if learnedSamples > 0 { return Double(learnedBytes) / Double(learnedSamples) }
        return nil
    }

    private mutating func advance() -> Step {
        while true {
            guard var current = reader else {
                choose()
                continue
            }
            let result = current.next(in: buffer, at: bufferOffset)
            reader = current
            switch result {
            case .frame(let frame):
                learnedBytes += Int64(frame.length)
                learnedSamples += Int64(frame.blockSize)
                readerFoundFrame = true
                if frame.samples.contains(target) {
                    return .done(Landing(frame: frame, samplesToDrop: Int(target - frame.firstSample)))
                }
                if frame.firstSample < target {
                    lower = Bracket(offset: frame.offset, sample: frame.firstSample)
                    lowerEnd = frame.end
                    recent.append((frame.length, frame.blockSize))
                    if recent.count > 3 { recent.removeFirst() }
                    lower.rate = Double(recent.reduce(0) { $0 + $1.bytes }) / Double(recent.reduce(0) { $0 + $1.samples })
                } else {
                    // Reading on from the lower bracket can't pass the target: it is before
                    // the first frame.
                    guard case .guess = probe else { return .failed(.sampleOutOfRange) }
                    if !readerPassedTarget {
                        readerPassedTarget = true
                        upper = Bracket(offset: frame.offset, sample: frame.firstSample)
                        upperRun = (0, 0)
                    }
                    upperRun.bytes += Int64(frame.length)
                    upperRun.samples += Int64(frame.blockSize)
                    upper.rate = Double(upperRun.bytes) / Double(upperRun.samples)
                }

            case .needsBytes(let range):
                if case .last = probe {
                    // Its second fetch reaches the upper bracket, which the target's frame
                    // ends before: a third is never needed but for damaged bytes.
                    guard readerFetches < 2 else { return .failed(.badFrame(offset: range.lowerBound)) }
                    let end = readerFetches == 0 ? plannedEnd : lastEnd
                    // Never past `lastEnd`: the target's frame starts before the upper bracket,
                    // so it and the next header end before that.
                    let wanted = min(max(range.upperBound, end, range.lowerBound + Int64(probeLength)), max(range.upperBound, lastEnd))
                    return fetch(range.lowerBound..<wanted)
                }
                // A guess whose whole probe held no frame (three of the largest always hold
                // one) landed in damaged bytes: searching on could fetch to the end of the file.
                if case .guess = probe, !readerFoundFrame, range.lowerBound >= plannedEnd {
                    endProbe()
                    continue
                }
                if readerFetches >= 2 {
                    if bytesPerSample == nil { return .failed(.badFrame(offset: lower.offset)) }
                    endProbe()
                    continue
                }
                // A probe gets a fetch of its own; then it ends when it has read what it got.
                if !readerFoundFrame || readerFetches == 0 {
                    return fetch(range.lowerBound..<max(range.upperBound, plannedEnd, range.lowerBound + Int64(probeLength)))
                }
                endProbe()

            case .endOfStream:
                switch probe {
                case .guess(let guess):
                    if readerPassedTarget {
                        endProbe()
                    } else if readerFoundFrame {
                        // Frames before the target, then the end: the target is past it.
                        return .failed(.sampleOutOfRange)
                    } else {
                        // No frame starts at or after the guess: the target's frame starts before it.
                        upper = Bracket(offset: guess, sample: upper.sample)
                        endProbe()
                    }
                case .learn, .fromLower, .last:
                    return .failed(.sampleOutOfRange)
                }

            case .failed(let error):
                if case .last = probe { return .failed(error) }
                // Without a rate the reader was the first read at the audio start: trying
                // again would read the same damaged bytes again, without end.
                if bytesPerSample == nil { return .failed(error) }
                endProbe()
            }
        }
    }

    /// Ends the current probe. One that moved neither bracket is no help: the last read is next.
    private mutating func endProbe() {
        if let before = bracketsAtProbe {
            let moved: Side? = before.lower != lower.offset ? .lower : before.upper != upper.offset ? .upper : nil
            switch moved {
            case .lower:
                lowerWeight = 1
                if lastMoved == .lower { upperWeight /= 2 }
            case .upper:
                upperWeight = 1
                if lastMoved == .upper { lowerWeight /= 2 }
            case nil:
                lastReadOnly = true
            }
            lastMoved = moved
        }
        bracketsAtProbe = nil
        reader = nil
    }

    private mutating func start(_ kind: Probe, at offset: Int64) {
        probe = kind
        switch kind {
        case .guess: reader = FLACFrameReader(layout: layout, searchingFrom: offset)
        case .learn, .fromLower, .last: reader = FLACFrameReader(layout: layout, frameAt: offset)
        }
        readerFetches = 0
        readerFoundFrame = false
        readerPassedTarget = false
        recent = []
        switch kind {
        case .guess, .fromLower: bracketsAtProbe = (lower.offset, upper.offset)
        case .learn, .last: bracketsAtProbe = nil
        }
    }

    /// Where the target's bytes probably are, and the bytes per sample there.
    private func estimate(rate: Double) -> (offset: Double, slope: Double, fromUpperOnly: Bool) {
        let t = Double(target)
        let lowerOffset = Double(lower.offset)
        let fromLower = lower.rate.map { (lowerOffset + (t - Double(lowerSample)) * $0, $0) }
        var fromUpper: (Double, Double)?
        if let rate = upper.rate, let sample = upper.sample {
            fromUpper = (Double(upper.offset) - (Double(sample) - t) * rate, rate)
        }
        if let fromLower, let fromUpper {
            let (lowerRate, upperRate) = (fromLower.1, fromUpper.1)
            if min(lowerRate, upperRate) <= rate, rate <= max(lowerRate, upperRate) {
                // Where the two lines meet: the later one where the file gets louder, the
                // earlier one where it gets quieter.
                let louder = lowerRate < upperRate
                let pick = (fromLower.0 >= fromUpper.0) == louder ? fromLower : fromUpper
                return (pick.0, pick.1, false)
            }
            // Local rates that contradict the brackets are noise: between the brackets.
            return (regulaFalsi(), rate, false)
        }
        if let fromUpper { return (fromUpper.0, fromUpper.1, true) }
        if let fromLower { return (fromLower.0, fromLower.1, false) }
        return (lowerOffset + (t - Double(lowerSample)) * rate, rate, false)
    }

    /// Between the brackets, each side weighted by the Illinois rule.
    private func regulaFalsi() -> Double {
        guard let upperSample = upper.sample, upperSample > lowerSample else { return Double(lower.offset) }
        let below = Double(lowerSample - target) * lowerWeight
        let above = Double(upperSample - target) * upperWeight
        return Double(lower.offset) + (-below) / (above - below) * Double(upper.offset - lower.offset)
    }

    /// Sets up the next probe, or the last read.
    private mutating func choose() {
        let maxFrame = Double(layout.maxFrameLength)
        let probeBytes = Int64(probeLength)
        guard let rate = bytesPerSample else {
            start(.learn, at: lower.offset)
            plannedEnd = lower.offset + probeBytes
            return
        }
        let guessed = estimate(rate: rate)
        let estimated = min(max(guessed.offset, Double(lower.offset)), Double(upper.offset))
        let ahead = estimated - Double(lower.offset)
        if !lastReadOnly, guesses < Self.maximumGuesses {
            guesses += 1
            let floor = lowerEnd ?? lower.offset + 1
            let margin = min(1.5 * guessed.slope * Double(layout.streamInfo.maxBlockSize), 2 * maxFrame)
            let isNear = ahead <= 2 * maxFrame
            // The upper bracket's rate puts the target at or before the lower one, which has
            // no rate of its own: reading there teaches it.
            let learnsLower = guessed.fromUpperOnly && lower.rate == nil
                && (isNear || Self.byteCount(estimated - margin) <= floor)
            if !learnsLower, !isNear, upper.offset - lower.offset > probeBytes {
                let ceiling = upper.offset - probeBytes / 2
                let guess = min(Self.byteCount(estimated - margin), ceiling)
                if guess > floor {
                    start(.guess(guess), at: guess)
                    plannedEnd = guess + probeBytes
                    return
                }
            }
            start(.fromLower, at: lower.offset)
            plannedEnd = lower.offset + (learnsLower ? probeBytes : max(probeBytes, Self.byteCount(ahead * 1.1 + maxFrame) + Int64(FLACFrameHeader.maximumLength)))
            return
        }
        start(.last, at: lower.offset)
        let distance = Self.byteCount(Double(target - lowerSample) * rate * 1.1)
        plannedEnd = lower.offset + max(probeBytes, distance + Int64(maxFrame) + Int64(FLACFrameHeader.maximumLength))
        lastEnd = min(layout.fileLength, upper.offset + 2 * Int64(maxFrame) + Int64(FLACFrameHeader.maximumLength))
        lastRead = LastRead(firstFetch: fetches, bounds: lower.offset..<max(lower.offset, lastEnd))
    }

    /// An estimate in bytes as a whole number, kept in a range no file reaches, so that odd
    /// brackets in damaged files can't overflow.
    private static func byteCount(_ estimate: Double) -> Int64 {
        guard estimate.isFinite else { return 0 }
        return Int64(max(-1e15, min(1e15, estimate)))
    }

    /// Asks for the bytes of `wanted` that the buffer doesn't hold yet. It keeps the lower
    /// bracket's frame when the buffer holds it, and one byte before the reader's need: a
    /// search asks from one byte after the frame it is checking, and that frame may become
    /// the lower bracket that the next probe reads on from. Neither costs a fetch again.
    private mutating func fetch(_ wanted: Range<Int64>) -> Step {
        let end = min(wanted.upperBound, layout.fileLength)
        var start = wanted.lowerBound
        let bufferEnd = bufferOffset + Int64(buffer.count)
        if !buffer.isEmpty, start >= bufferOffset, start <= bufferEnd {
            var keep = max(bufferOffset, start - 1)
            if lower.offset >= bufferOffset, lower.offset < keep { keep = lower.offset }
            let drop = Int(keep - bufferOffset)
            if drop > 0 {
                buffer = buffer.subdata(in: buffer.startIndex + drop..<buffer.endIndex)
                bufferOffset = keep
            }
            start = bufferEnd
        } else {
            buffer = Data()
            bufferOffset = start
        }
        guard start < end else { return .failed(.badFrame(offset: wanted.lowerBound)) }
        // The plan never asks for more; this guard keeps the bound a hard one all the same.
        guard fetches < Self.maximumFetches else { return .failed(.badFrame(offset: wanted.lowerBound)) }
        fetches += 1
        readerFetches += 1
        return .fetch(start..<end)
    }
}
