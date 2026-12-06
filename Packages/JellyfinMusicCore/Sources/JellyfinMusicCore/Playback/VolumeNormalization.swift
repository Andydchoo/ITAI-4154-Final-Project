import Foundation

/// Volume normalization from Jellyfin's per-song `NormalizationGain`: the server's loudness
/// analysis (Jellyfin 10.9+), in dB, equivalent in purpose to a ReplayGain track gain. It is
/// not read from tags in the files.
///
/// The player can only attenuate (the own engine scales each song's PCM, `EngineVolume` clamps to
/// `0...1`), so a positive gain (a quiet song) plays at 1.0, i.e. it is not boosted. The gain
/// goes with the player item, so it starts with the song's first sample.
enum VolumeNormalization {
    /// The linear factor for a gain in dB: `10^(dB/20)`, clamped to `0...1`. Missing or
    /// non-finite gains mean 1 (unchanged).
    static func linearFactor(dB: Double?) -> Float {
        guard let dB, dB.isFinite else { return 1 }
        let factor = pow(10, dB / 20)
        return Float(min(max(factor, 0), 1))
    }

    /// The gain to use for a song: its own, otherwise its album's.
    static func gain(for track: Track) -> Double? {
        track.normalizationGain ?? track.albumNormalizationGain
    }

    /// The player-item volume for a song.
    static func volume(for track: Track, enabled: Bool) -> Float {
        enabled ? linearFactor(dB: gain(for: track)) : 1
    }
}

/// Elapsed time against duration, for the progress bar and Now Playing info.
public struct PlaybackProgress: Equatable, Sendable {
    /// Seconds into the song, never negative.
    public let elapsed: Double
    /// Seconds; nil when unknown.
    public let duration: Double?

    public init(elapsed: Double, duration: Double?) {
        self.elapsed = elapsed.isFinite ? max(elapsed, 0) : 0
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    /// `0...1`; 0 when the duration is unknown.
    public var fraction: Double {
        guard let duration else { return 0 }
        return min(elapsed / duration, 1)
    }

    public var remaining: Double? {
        duration.map { max($0 - elapsed, 0) }
    }

    /// The time a progress-bar position stands for, kept a little before the end so a seek
    /// doesn't land past the last sample.
    public static func seekTarget(fraction: Double, duration: Double?) -> Double? {
        guard let duration, duration > 0, fraction.isFinite else { return nil }
        let clamped = min(max(fraction, 0), 1)
        return min(clamped * duration, max(duration - 0.5, 0))
    }

    /// `m:ss`, or `h:mm:ss` from one hour.
    public static func format(_ seconds: Double) -> String {
        let total = seconds.isFinite ? Int(max(seconds, 0).rounded(.down)) : 0
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}
