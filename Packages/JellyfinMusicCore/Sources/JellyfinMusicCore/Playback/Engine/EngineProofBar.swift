import Foundation

/// The scrub bar's marked parts: the byte ranges the fetcher has cached, mapped onto the song's
/// length from the audio's first byte (`EngineOutput.Event.opened` says where it is). The
/// mapping is **approximate**: it takes time as proportional to the bytes of the audio (a FLAC's
/// frames vary in size), so a mark is off where the music's bitrate varies. It decides nothing:
/// whether a scrub's landing had arrived is exact (`EngineProofMath.hadArrived`).
public enum EngineProofBar {
    /// A marked part, as fractions of the bar (0 to 1).
    public struct Part: Equatable, Sendable {
        public let start: Double
        public let end: Double

        public init(start: Double, end: Double) {
            self.start = start
            self.end = end
        }
    }

    /// The parts of `cached` that lie in the audio's bytes (`audioStart` to `fileLength`), sorted
    /// and merged where they touch; empty when the length is unknown or the audio has no bytes.
    public static func parts(cached: [Range<Int64>], fileLength: Int64, audioStart: Int64 = 0) -> [Part] {
        let first = max(0, audioStart)
        guard fileLength > first else { return [] }
        let span = Double(fileLength - first)
        var parts: [Part] = []
        for range in cached.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let low = min(max(range.lowerBound, first), fileLength)
            let high = min(max(range.upperBound, first), fileLength)
            guard high > low else { continue }
            let part = Part(start: Double(low - first) / span, end: Double(high - first) / span)
            if let last = parts.last, part.start <= last.end {
                parts[parts.count - 1] = Part(start: last.start, end: max(last.end, part.end))
            } else {
                parts.append(part)
            }
        }
        return parts
    }

    /// Whether `fraction` of the bar is inside a marked part.
    public static func covers(_ parts: [Part], fraction: Double) -> Bool {
        guard fraction.isFinite else { return false }
        return parts.contains { fraction >= $0.start && fraction <= $0.end }
    }
}
