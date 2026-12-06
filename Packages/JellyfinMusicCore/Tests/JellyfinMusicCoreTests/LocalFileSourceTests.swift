import Foundation
@testable import JellyfinMusicCore
import Testing

/// The byte source of a file on the device (Phase 35, increment 4): the snapshot
/// `EngineByteSource` describes for a local file, clamped reads, the close, and the file left in
/// place.
@Suite("Local file source")
struct LocalFileSourceTests {
    static let bytes = Data((0..<10_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })

    @Test func itsSnapshotIsAWholeFileWithNothingToFetch() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "song.wav")
            try Self.bytes.write(to: url)
            let source = try LocalFileSource(url: url)
            let snapshot = source.snapshot
            #expect(snapshot.totalLength == Int64(10_000))
            #expect(snapshot.cachedRanges == [0..<10_000])
            #expect(snapshot.isComplete)
            #expect(snapshot.bytesReceived == 0)
            #expect(snapshot.bytesFromNetwork == 0)
            #expect(snapshot.requestCount == 0)
            #expect(!snapshot.isFetching)
            #expect(snapshot.lastFailure == nil)
            #expect(snapshot.retryCount == 0)
            #expect(snapshot.pendingRetryDelay == nil)
            #expect(snapshot.lastDataAt == nil)
            await source.setFilling(true)
            #expect(source.snapshot == snapshot, "the fill changes nothing")
            await source.close()

            let empty = folder.appending(path: "empty.wav")
            try Data().write(to: empty)
            let none = try LocalFileSource(url: empty)
            #expect(none.snapshot.totalLength == Int64(0))
            #expect(none.snapshot.cachedRanges.isEmpty)
            #expect(none.snapshot.isComplete)
            #expect(try await none.read(0..<10, reachAhead: nil).isEmpty)
            await none.close()
        }
    }

    @Test func readsAreClampedToTheLengthAndEmptyAtTheEnd() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "song.caf")
            try Self.bytes.write(to: url)
            let source = try LocalFileSource(url: url)
            #expect(try await source.read(100..<200, reachAhead: nil) == Self.bytes[100..<200])
            #expect(try await source.read(9_990..<20_000, reachAhead: 64) == Self.bytes[9_990..<10_000])
            #expect(try await source.read(10_000..<10_100, reachAhead: nil).isEmpty)
            #expect(try await source.read(50_000..<50_001, reachAhead: nil).isEmpty)
            #expect(try await source.read(-5..<3, reachAhead: nil) == Self.bytes[0..<3])
            #expect(try await source.read(0..<10_000, reachAhead: nil) == Self.bytes)
            await source.close()
        }
    }

    @Test func aClosedSourceThrowsCancellationAndLeavesTheFile() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "song.flac")
            try Self.bytes.write(to: url)
            let source = try LocalFileSource(url: url)
            await source.close()
            await #expect(throws: CancellationError.self) { _ = try await source.read(0..<10, reachAhead: nil) }
            // Closing again is harmless.
            await source.close()
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), "never deleted")
            #expect(try Data(contentsOf: url) == Self.bytes)
        }
    }

    @Test func aMissingFileFailsAtTheOpen() async throws {
        try await TemporaryFolder.with { folder in
            #expect(throws: (any Error).self) { _ = try LocalFileSource(url: folder.appending(path: "missing.wav")) }
        }
    }

    /// A file deleted while it is open stays readable through the handle until the close.
    @Test func aFileDeletedWhileOpenIsReadToTheClose() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "gone.wav")
            try Self.bytes.write(to: url)
            let source = try LocalFileSource(url: url)
            try FileManager.default.removeItem(at: url)
            #expect(try await source.read(5_000..<6_000, reachAhead: nil) == Self.bytes[5_000..<6_000])
            await source.close()
        }
    }
}
