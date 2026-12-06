import Foundation
@testable import JellyfinMusicCore

/// A source of unknown length whose bytes grow, as a converted song arrives (Phase 35, increment
/// 6): `arrive` adds bytes, `finish` ends it (its length is known from then on), `fail` cuts it.
/// A read waits for all of its bytes while the length is unknown and is clamped to it afterwards;
/// one that reaches past what arrived on a cut source throws the failure. It records its reads.
actor GrowingByteSource: EngineByteSource {
    let data: Data
    private var arrived = 0
    private var length: Int?
    private var failure: PlaybackFailure?
    private var closed = false
    private(set) var reads: [Range<Int64>] = []
    /// What `EngineByteSource.isProgressive` says (true: its end is its own to check, as a
    /// converted song's fetcher; false: a source that merely doesn't know its length).
    nonisolated let isProgressive: Bool
    /// The transfer ends (every byte there, the length known) the moment a read asks past what
    /// has arrived: the order "asked first, ended then" without a timer.
    private let endsWhenAskedPast: Bool

    init(_ data: Data, arrived: Int = 0, isProgressive: Bool = true, endsWhenAskedPast: Bool = false) {
        self.data = data
        self.arrived = min(arrived, data.count)
        self.isProgressive = isProgressive
        self.endsWhenAskedPast = endsWhenAskedPast
    }

    /// `count` more bytes are there.
    func arrive(_ count: Int) { arrived = min(data.count, arrived + count) }

    /// Every byte up to `total` (all of them by default) is there, and the length is known.
    func finish(at total: Int? = nil) {
        let end = min(total ?? data.count, data.count)
        arrived = end
        length = end
    }

    /// The transfer is cut: what arrived stays readable.
    func fail(_ failure: PlaybackFailure = .network) { self.failure = failure }

    var arrivedBytes: Int { arrived }

    func read(_ range: Range<Int64>, reachAhead: Int64?) async throws -> Data {
        reads.append(range)
        if endsWhenAskedPast, length == nil, Int(clamping: range.upperBound) > arrived { finish() }
        while true {
            if closed { throw CancellationError() }
            try Task.checkCancellation()
            let upper = min(Int(clamping: range.upperBound), length ?? Int.max)
            let lower = min(max(0, Int(clamping: range.lowerBound)), upper)
            if upper <= arrived { return data.subdata(in: lower..<upper) }
            if let failure { throw failure }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    var snapshot: EngineByteSnapshot {
        EngineByteSnapshot(
            totalLength: length.map(Int64.init), cachedRanges: arrived > 0 ? [0..<Int64(arrived)] : [], bytesReceived: Int64(arrived),
            bytesFromNetwork: Int64(arrived), requestCount: 1, isFetching: length == nil && failure == nil, isComplete: length != nil,
            lastFailure: failure, retryCount: 0, pendingRetryDelay: nil, lastDataAt: nil
        )
    }

    func setFilling(_ enabled: Bool) {}
    func close() { closed = true }
}
