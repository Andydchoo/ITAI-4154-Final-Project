import Foundation

/// One song's bytes as the engine reads them (Phase 35, the byte-source seam).
///
/// `RangeFetcher` is the first source: a remote original fetched by byte ranges. Two more, and the
/// output (`EngineOutput`) and the track (`EngineTrack`) need nothing else from them:
/// - **a local file** (a download; `LocalFileSource`, increment 4): whole and complete from the
///   start, its length known, no network. Its snapshot: `totalLength` the file's, `cachedRanges`
///   `[0..<length]`, `isComplete` true, no request, no failure, no retry, `lastDataAt` nil. A read
///   never waits.
/// - **a progressive stream** (a converted song; `ProgressiveFetcher`, increment 6): status 200,
///   `Range` ignored, the bytes only grow from 0, one request ever. Its length is unknown until
///   the last byte has arrived (`totalLength` nil until then), so `cachedRanges` is
///   `[0..<arrived]` or empty. A cut is a failure (`.network`, kept as `lastFailure` for good),
///   never an end: the stream can't go on from where it stopped, so no retry is pending
///   (`pendingRetryDelay` nil, `isFetching` false) and the output fails the song when its feed
///   reaches the end of what arrived, for the coordinator to reopen it at its position. What
///   arrived stays readable. `setFilling` does nothing for it (its one answer can't be held back
///   and asked again): opened ahead, it is fetched whole.
///
/// **Length unknown** is `EngineByteSnapshot.totalLength == nil`. Then `isComplete` is false, a
/// read waits for all of its bytes (it is never cut short to a guessed end), and only once the
/// length is known is a read clamped to it: one that starts at or past the end returns empty
/// `Data`, one that runs over it returns the bytes up to it. An empty read is the end; a source
/// whose bytes stop without an end throws instead. A reader that needs the length to open (FLAC's
/// header walk) fails with `EngineFailure.unknownLength`; one that doesn't (ADTS) reads on, and
/// learns the length from the snapshot that comes with each fetch (`EngineTrack.supply(_:)`,
/// `EngineTrackReader.learn(fileLength:)`).
///
/// **Ownership.** Once a song is given to the output, the output owns its source: it switches the
/// fill on (`setFilling(true)`) for the song it loads before the open's first read and for the
/// next song at the join, and closes the source when it lets the song go. Sources are told apart
/// by identity (`===`): the same source given twice at once is refused
/// (`EngineFailure.fetcherInUse`).
///
/// A source logs numbers and words only, never a URL, header or token.
public protocol EngineByteSource: Actor {
    /// The bytes of `range` once all of them are there (clamped to the length once it is known).
    /// Throws a `PlaybackFailure` or `CancellationError` (the source was closed, or the task
    /// cancelled). `reachAhead`, when given, is how far ahead of what a running transfer has got
    /// to the read may start and still be served by it; a source without transfers ignores it.
    func read(_ range: Range<Int64>, reachAhead: Int64?) async throws -> Data

    /// What has arrived and how the transfer stands (`EngineByteSnapshot`).
    var snapshot: EngineByteSnapshot { get }

    /// Holds back (`false`) or starts (`true`) fetching the rest once no read waits. A source
    /// with nothing to fetch ignores it.
    func setFilling(_ enabled: Bool)

    /// Ends every transfer and every waiting read (`CancellationError`) and lets go of what is
    /// kept for the song (a cache file). The source can't be read afterwards.
    func close()

    /// Whether the source is one answer from its first byte whose end the source itself checks,
    /// and whose failure is final (a converted song, `ProgressiveFetcher`). False by default (a
    /// range fetcher, a local file). Two things follow from true:
    /// - a reader may open it **without a length** (the ADTS reader's open; any other source that
    ///   doesn't know its length fails as `EngineFailure.unknownLength` as before: a range fetcher
    ///   takes the error-free end of a body without a length as the file's length, and a cut can
    ///   look like that);
    /// - the output **plays out what it has enqueued** when a read of it fails, and fails only
    ///   then (nothing more will ever arrive, so failing at the feed would drop audio that has
    ///   arrived and open the song again where it was).
    nonisolated var isProgressive: Bool { get }

    /// The bytes of `need` as `read(_:reachAhead:)` gives them, and those after it up to `end` that
    /// are there already (`EngineTrack.fetch`'s look ahead, `end` at most what is cached). A
    /// converted song's fetcher hands over the look ahead's whole frames only (Phase 35, increment
    /// 6b: a continuation never replaces bytes a reader has); every other source reads
    /// `need.lowerBound..<end`.
    func read(_ need: Range<Int64>, aheadTo end: Int64) async throws -> Data
}

extension EngineByteSource {
    public nonisolated var isProgressive: Bool { false }

    public func read(_ need: Range<Int64>, aheadTo end: Int64) async throws -> Data {
        try await read(need.lowerBound..<max(need.upperBound, end), reachAhead: nil)
    }
}

/// What a byte source has and how its transfer stands: what the output reads to decide (the
/// arrived parts, completeness, the retry), and the numbers its log and the player report.
///
/// For a source with nothing to fetch (a local file) the transfer fields are zeros and nils.
public struct EngineByteSnapshot: Equatable, Sendable {
    /// The file's length; nil while unknown (`EngineByteSource` says when that is).
    public let totalLength: Int64?
    /// The parts that have arrived, sorted and merged.
    public let cachedRanges: [Range<Int64>]
    /// Body bytes written to the cache so far (each byte once).
    public let bytesReceived: Int64
    /// Body bytes the running requests handed over, including any past what was wanted and
    /// then dropped. What a request still delivers after it was stopped isn't seen.
    public let bytesFromNetwork: Int64
    /// Requests started so far.
    public let requestCount: Int
    /// Whether a request is running.
    public let isFetching: Bool
    /// Whether every byte of the file is there (never while the length is unknown).
    public let isComplete: Bool
    /// The last request's failure; nil again once bytes arrive.
    public let lastFailure: PlaybackFailure?
    /// Retries made so far (after `.network` failures).
    public let retryCount: Int
    /// The wait of the retry that is pending, nil when none is. The output waits through a
    /// network failure only while a retry is pending or a request runs.
    public let pendingRetryDelay: Duration?
    /// When bytes last arrived from the network; nil before any (and always for a local file).
    /// What the player's `lastDataAt` reports, so the coordinator can tell a quiet download.
    public let lastDataAt: ContinuousClock.Instant?
}

extension RangeFetcher: EngineByteSource {}
