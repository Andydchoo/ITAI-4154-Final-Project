import CoreMedia
import Foundation

/// The engine's one timescale, and the conversions between ticks, samples and `CMTime`.
///
/// Part of the playback engine proof (Phase 33). Every buffer and every clock call of the output
/// is in these ticks, so that the songs of one timeline meet on a whole tick whatever their rates.
enum EngineTime {
    /// Ticks per second: 2¹⁰ · 3² · 5³ · 7², so that every common rate from 8 kHz to 384 kHz
    /// (8, 11.025, 12, 16, 22.05, 24, 32, 44.1, 48, 64, 88.2, 96, 176.4, 192, 352.8, 384 kHz) is a
    /// whole number of ticks per sample (384 kHz: 147). It fits `CMTimeScale`, and an `Int64` of
    /// it lasts thousands of years.
    static let ticksPerSecond: Int64 = 56_448_000
    /// The rates the engine plays; any other fails as `EngineFailure.unsupportedSampleRate`.
    static let sampleRates = 8_000...384_000

    /// Ticks per sample at `sampleRate`; nil for a rate outside `sampleRates` or one the timescale
    /// can't hold in whole ticks.
    static func ticksPerSample(_ sampleRate: Int) -> Int64? {
        guard sampleRates.contains(sampleRate), ticksPerSecond % Int64(sampleRate) == 0 else { return nil }
        return ticksPerSecond / Int64(sampleRate)
    }

    static func seconds(_ ticks: Int64) -> Double {
        Double(ticks) / Double(ticksPerSecond)
    }

    /// Whole ticks of `seconds`, rounded down: 0 for a negative value or one that isn't a number,
    /// and at most `largest` (no trap for a huge one).
    static func ticks(seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let ticks = seconds * Double(ticksPerSecond)
        return ticks < Double(largest) ? Int64(ticks.rounded(.down)) : largest
    }

    /// A bound no position of the engine gets near (about 40,000 years), so that sums of ticks
    /// can't overflow.
    static let largest: Int64 = 1 << 62

    static func time(_ ticks: Int64) -> CMTime {
        CMTime(value: ticks, timescale: CMTimeScale(ticksPerSecond))
    }

    /// The ticks of a `CMTime`, rounded towards zero; nil when it isn't a number.
    static func ticks(_ time: CMTime) -> Int64? {
        guard time.isNumeric else { return nil }
        if Int64(time.timescale) == ticksPerSecond { return time.value }
        return CMTimeConvertScale(time, timescale: CMTimeScale(ticksPerSecond), method: .roundTowardZero).value
    }
}

/// Where each song lies on the output's one timeline: which song a tick belongs to and which of
/// its samples it is. Plain values, so the planner and the tests use it without a renderer.
///
/// A song is placed when its first buffer is about to be enqueued: after a start or a seek at
/// the sample asked for, after the song before it at the tick after that song's last sample.
struct EngineTimeline: Equatable, Sendable {
    struct Segment: Equatable, Sendable {
        /// The output's own id of the song (not the caller's tag).
        let song: Int
        let sampleRate: Int
        let ticksPerSample: Int64
        /// Samples per channel in the song; 0 when STREAMINFO doesn't say.
        let totalSamples: Int64
        /// The tick of the song's sample 0 (before `start` after a seek into the song).
        let origin: Int64
        /// The first tick with this song's audio.
        let start: Int64
        /// The tick after its last sample, once the feed has reached the song's end.
        var end: Int64?

        /// The song's sample at `tick`, rounded down.
        func sample(at tick: Int64) -> Int64 {
            let offset = tick - origin
            return offset >= 0 ? offset / ticksPerSample : -((-offset + ticksPerSample - 1) / ticksPerSample)
        }

        /// The first whole sample at or after `tick`.
        func sample(atOrAfter tick: Int64) -> Int64 {
            let offset = tick - origin
            return offset >= 0 ? (offset + ticksPerSample - 1) / ticksPerSample : -(-offset / ticksPerSample)
        }

        func tick(of sample: Int64) -> Int64 {
            origin + sample * ticksPerSample
        }
    }

    /// In timeline order; at most a few (the song at the clock and the one being fed).
    private(set) var segments: [Segment] = []

    init() {}

    mutating func removeAll() {
        segments.removeAll()
    }

    /// Places `song` so that its `sample` is at `tick`. Segments that start at or after `tick` are
    /// removed (their audio is no longer enqueued), and one that reaches past it loses its end.
    mutating func place(song: Int, sampleRate: Int, ticksPerSample: Int64, totalSamples: Int64, sample: Int64, at tick: Int64) {
        segments.removeAll { $0.start >= tick }
        if let last = segments.indices.last, (segments[last].end ?? .max) > tick {
            segments[last].end = nil
        }
        segments.append(Segment(
            song: song, sampleRate: sampleRate, ticksPerSample: ticksPerSample, totalSamples: totalSamples,
            origin: tick - sample * ticksPerSample, start: tick, end: nil
        ))
    }

    /// The feed has enqueued the last sample of the last segment: its audio ends at `tick`.
    mutating func close(at tick: Int64) {
        guard let last = segments.indices.last else { return }
        segments[last].end = tick
    }

    /// Cuts the timeline at `tick`: what starts at or after it goes, and the segment that holds it
    /// loses its end (its audio from there is enqueued again).
    mutating func cut(at tick: Int64) {
        guard let index = segments.lastIndex(where: { $0.start <= tick }) else { return }
        segments.removeSubrange(segments.index(after: index)...)
        if (segments[index].end ?? .max) > tick { segments[index].end = nil }
    }

    /// Forgets the songs placed at or after `tick` (their audio was flushed); the song before
    /// keeps its end.
    mutating func removeSongs(from tick: Int64) {
        segments.removeAll { $0.start >= tick }
    }

    /// Forgets the songs whose audio ends at or before `tick` (played), keeping at least one.
    /// Returns their tags.
    @discardableResult
    mutating func dropPlayed(before tick: Int64) -> [Int] {
        var dropped: [Int] = []
        while segments.count > 1, let end = segments[0].end, end <= tick {
            dropped.append(segments.removeFirst().song)
        }
        return dropped
    }

    /// The segment that holds `tick`: the last one that starts at or before it; the first one when
    /// the tick is before every start.
    func segment(at tick: Int64) -> Segment? {
        segments.last { $0.start <= tick } ?? segments.first
    }

    func segment(of song: Int) -> Segment? {
        segments.last { $0.song == song }
    }

    /// The song and its sample at `tick`, rounded down.
    func position(at tick: Int64) -> (song: Int, sample: Int64)? {
        guard let segment = segment(at: tick) else { return nil }
        return (segment.song, max(0, segment.sample(at: tick)))
    }
}
