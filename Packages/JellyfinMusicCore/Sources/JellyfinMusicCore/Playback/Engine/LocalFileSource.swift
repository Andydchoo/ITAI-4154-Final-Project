import Foundation

/// A song's bytes from a file on the device (a download, the sample library): the byte source
/// (`EngineByteSource`) with nothing to fetch (Phase 35, decision 4).
///
/// - **Opened at init**, which throws when the file can't be opened (missing, unreadable); its
///   length is the file's size then.
/// - **Its snapshot** is the one `EngineByteSource` describes for a local file: `totalLength` the
///   file's, `cachedRanges` `[0..<length]` (none for an empty file), `isComplete` true, no
///   request, no failure, no retry, `bytesReceived` and `bytesFromNetwork` 0, `lastDataAt` nil.
/// - **A read** never waits: it is clamped to the length (one that starts at or past the end
///   returns empty `Data`) and reads the file there, blocking local I/O on this actor. The output
///   reads at most `EngineTrack.chunkLimit` at a time, the header walks 64 KiB. A file that has
///   become shorter since the open gives fewer bytes. A read error throws `PlaybackFailure.other`
///   (as `RangeFetcher`'s cache file does); a cancelled task `CancellationError`.
/// - **`close()`** closes the handle; every later read throws `CancellationError`. The file is
///   never deleted: it belongs to the downloads (unlike a fetcher, which deletes its cache file).
///   A file deleted while it is open stays readable until the close.
/// - **Storage:** it reads the URL it is given (the app's own, under a known base) and builds no
///   file name. It logs nothing (no path).
public actor LocalFileSource: EngineByteSource {
    private var handle: FileHandle?
    public let length: Int64

    public init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        do {
            length = Int64(clamping: try handle.seekToEnd())
        } catch {
            try? handle.close()
            throw error
        }
        self.handle = handle
    }

    public func read(_ range: Range<Int64>, reachAhead: Int64?) async throws -> Data {
        try Task.checkCancellation()
        guard let handle else { throw CancellationError() }
        let start = max(0, range.lowerBound)
        let end = min(range.upperBound, length)
        guard start < end else { return Data() }
        do {
            try handle.seek(toOffset: UInt64(start))
            return try handle.read(upToCount: Int(end - start)) ?? Data()
        } catch {
            throw PlaybackFailure.other
        }
    }

    /// The same at any time (from the length found at the open), so read without the actor.
    public nonisolated var snapshot: EngineByteSnapshot {
        EngineByteSnapshot(
            totalLength: length, cachedRanges: length > 0 ? [0..<length] : [], bytesReceived: 0, bytesFromNetwork: 0,
            requestCount: 0, isFetching: false, isComplete: true, lastFailure: nil, retryCount: 0, pendingRetryDelay: nil,
            lastDataAt: nil
        )
    }

    /// Nothing to fetch.
    public func setFilling(_ enabled: Bool) {}

    public func close() {
        try? handle?.close()
        handle = nil
    }
}
