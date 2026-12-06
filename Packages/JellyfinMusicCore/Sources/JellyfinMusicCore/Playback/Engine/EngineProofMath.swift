import Foundation

/// Small pure decisions of the engine proof screen (Phase 33), kept out of the app target so
/// they are tested on the Mac: where the slider is in a song, whether the output's clock has
/// moved, whether a landing frame's bytes had arrived.
///
/// Nothing here touches the network, the audio session or the song's text.
public enum EngineProofMath {
    /// The sample the slider's `fraction` (0 to 1) asks for in a song of `totalSamples`: the
    /// nearest sample, kept inside the song (0 to the last sample). 0 for a song of unknown
    /// length or a fraction that isn't a number.
    public static func sample(atFraction fraction: Double, totalSamples: Int64) -> Int64 {
        guard totalSamples > 0, fraction.isFinite else { return 0 }
        let clamped = min(max(fraction, 0), 1)
        // The last sample, without turning a huge total into a Double that doesn't fit an Int64.
        guard clamped < 1 else { return totalSamples - 1 }
        return min(Int64((clamped * Double(totalSamples)).rounded()), totalSamples - 1)
    }

    /// Where `sample` is in the song, 0 to 1 (0 for a song of unknown length).
    public static func fraction(ofSample sample: Int64, totalSamples: Int64) -> Double {
        guard totalSamples > 0 else { return 0 }
        return min(max(Double(sample) / Double(totalSamples), 0), 1)
    }

    /// Seconds in `samples` at `sampleRate` (0 when the rate is unknown).
    public static func seconds(ofSamples samples: Int64, sampleRate: Int) -> Double {
        sampleRate > 0 ? Double(samples) / Double(sampleRate) : 0
    }

    /// Whether the output's clock has moved with audio enqueued: the clock is running (the
    /// output says `.playing`), it is in `song`, its sample is past `sample` (where the start
    /// began), and audio is enqueued ahead of it. This is how "to sound" is measured: the
    /// moment this first holds after a start (the user's ear confirms it).
    public static func clockHasMoved(_ snapshot: EngineOutput.Snapshot, song: Int, pastSample sample: Int64) -> Bool {
        guard snapshot.state == .playing, snapshot.song == song, let now = snapshot.sample else { return false }
        return now > sample && snapshot.secondsAhead > 0
    }

    /// Whether all of `bytes` (a landing frame's) had arrived in `cached` (the fetcher's cached
    /// ranges, sorted and merged): exact, unlike the scrub bar. False for an empty range.
    public static func hadArrived(_ bytes: Range<Int64>, in cached: [Range<Int64>]) -> Bool {
        guard !bytes.isEmpty else { return false }
        return cached.contains { $0.lowerBound <= bytes.lowerBound && $0.upperBound >= bytes.upperBound }
    }

    /// Seconds as a number with millisecond precision, e.g. `0.153`; `none` for nil or a value
    /// that isn't a number.
    public static func text(seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "none" }
        return String(format: "%.3f", seconds)
    }
}
