import Foundation

/// Which bytes of a file are there: sorted ranges that neither overlap nor touch (two ranges
/// that meet are merged into one). The range fetcher keeps one for its cache file, and the proof
/// screen draws the loaded parts from `ranges`.
///
/// Part of the playback engine proof (Phase 33); nothing in the app's own playback uses it.
public struct ByteRangeSet: Equatable, Sendable {
    /// Sorted by start, merged, none empty.
    public private(set) var ranges: [Range<Int64>] = []

    public init() {}

    public init(_ ranges: [Range<Int64>]) {
        for range in ranges { insert(range) }
    }

    /// How many bytes the set holds.
    public var byteCount: Int64 {
        ranges.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
    }

    public var isEmpty: Bool { ranges.isEmpty }

    /// Adds `range`, merging it with every range it overlaps or touches. An empty range changes nothing.
    public mutating func insert(_ range: Range<Int64>) {
        guard !range.isEmpty else { return }
        var lower = range.lowerBound
        var upper = range.upperBound
        // The first range that ends at or after the new start can be merged or comes after it.
        let first = ranges.firstIndex { $0.upperBound >= lower } ?? ranges.endIndex
        var last = first
        while last < ranges.endIndex, ranges[last].lowerBound <= upper {
            lower = min(lower, ranges[last].lowerBound)
            upper = max(upper, ranges[last].upperBound)
            last += 1
        }
        ranges.replaceSubrange(first..<last, with: [lower..<upper])
    }

    /// Whether every byte of `range` is in the set. True for an empty range.
    public func contains(_ range: Range<Int64>) -> Bool {
        guard !range.isEmpty else { return true }
        return ranges.contains { $0.lowerBound <= range.lowerBound && range.upperBound <= $0.upperBound }
    }

    public func contains(_ offset: Int64) -> Bool {
        ranges.contains { $0.contains(offset) }
    }

    /// The first byte at or after `offset` and below `bound` that isn't in the set; nil when
    /// all of them are (or `offset` isn't below `bound`).
    public func firstMissing(from offset: Int64, below bound: Int64) -> Int64? {
        var position = offset
        for range in ranges {
            if range.upperBound <= position { continue }
            if range.lowerBound > position { break }
            position = range.upperBound
        }
        return position < bound ? position : nil
    }

    /// Where the next part of the set starts after `offset`, nil when none does. For a byte that
    /// is missing, it is where the hole around it ends.
    public func nextStart(after offset: Int64) -> Int64? {
        ranges.first { $0.lowerBound > offset }?.lowerBound
    }
}
