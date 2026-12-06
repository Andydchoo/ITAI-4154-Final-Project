import Testing

/// The parent of the converted-song suites that use loopback servers and sessions (Phase 35,
/// increment 6, and 6b's continuations): **one test of all of them at a time**. Measured: with these suites running beside
/// each other and the rest of the parallel run, two older wall-clock tests failed in 7 of 30 full
/// runs (the coordinator's 300 ms stall watch on the main actor, and a paced cut that a read has
/// to meet), and in none of 10 runs without them, though each was already serialized by itself;
/// what they add is load in the run's busiest seconds. Under one serialized parent they take turns.
@Suite("Converted songs", .serialized)
struct ConvertedSongSuites {}

typealias ProgressiveFetcherTests = ConvertedSongSuites.ProgressiveFetcherTests
typealias EngineConvertedOutputTests = ConvertedSongSuites.EngineConvertedOutputTests
typealias EngineConvertedPlayOutTests = ConvertedSongSuites.EngineConvertedPlayOutTests
typealias EngineConvertedStreamReaderTests = ConvertedSongSuites.EngineConvertedStreamReaderTests
typealias ConvertedContinuationTests = ConvertedSongSuites.ConvertedContinuationTests
typealias OwnPlayerEngineConvertedTests = OwnPlayerEngineTests.OwnPlayerEngineConvertedTests
