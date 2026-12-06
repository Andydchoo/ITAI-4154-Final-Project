import Foundation
import Testing
import UIKit

/// Phase 03 data-store benchmark (opt-in). `scripts/benchmark.sh` sets
/// `TEST_RUNNER_FINMUSIC_BENCHMARK` to a comma-separated list (`sqlite,coredata,swiftdata`) and
/// runs each candidate in its own test process, on the simulator or the iPhone. Results are
/// attached as `benchmark-<name>.txt` and recorded in docs/ARCHITECTURE.md; they are
/// measurements, so only correctness (counts, dedupe) is asserted.
enum BenchmarkSelection {
    static let candidates = Set((ProcessInfo.processInfo.environment["FINMUSIC_BENCHMARK"] ?? "")
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
}

@Suite("Store benchmark", .serialized)
@MainActor
struct StoreBenchmarkTests {

    @Test(.enabled(if: BenchmarkSelection.candidates.contains("sqlite"), "FINMUSIC_BENCHMARK doesn't include sqlite"))
    func sqlite() async throws { try await run(SQLiteCandidate.self) }

    @Test(.enabled(if: BenchmarkSelection.candidates.contains("coredata"), "FINMUSIC_BENCHMARK doesn't include coredata"))
    func coreData() async throws { try await run(CoreDataCandidate.self) }

    @Test(.enabled(if: BenchmarkSelection.candidates.contains("swiftdata"), "FINMUSIC_BENCHMARK doesn't include swiftdata"))
    func swiftData() async throws { try await run(SwiftDataCandidate.self) }

    private func run<C: StoreCandidate>(_ type: C.Type) async throws {
        let clock = ContinuousClock()
        let directory = FileManager.default.temporaryDirectory.appending(path: "store-benchmark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        var report = BenchmarkReport()
        let device = UIDevice.current
        #if DEBUG
        let configuration = "Debug"
        #else
        let configuration = "Release"
        #endif
        report.add("\(C.name) on \(device.model) iOS \(device.systemVersion) (\(configuration) build)")

        let library = BenchmarkLibrary()
        let batches = library.batches
        report.add("dataset: \(library.artists.count) artists, \(library.albums.count) albums, \(library.tracks.count) tracks, \(batches.count) batches of \(BenchmarkLibrary.batchSize)")

        let startMemory = Memory.footprintMB()
        let store = try C(directory: directory)

        // 1. Initial sync: every batch is a background write.
        var peak = startMemory
        var writeTimes: [Duration] = []
        let importStart = clock.now
        for batch in batches {
            let start = clock.now
            try await store.write(batch)
            writeTimes.append(clock.now - start)
            peak = max(peak, Memory.footprintMB())
        }
        let importTime = clock.now - importStart
        let counts = try await store.counts()
        #expect(counts == [library.artists.count, library.albums.count, library.tracks.count])
        report.add("initial sync: \(BenchmarkReport.ms(importTime)) total; per batch \(BenchmarkReport.percentiles(writeTimes))")

        // 2. Re-sync of identical data: upsert/dedupe path, counts must not change.
        let resyncStart = clock.now
        for batch in batches { try await store.write(batch) }
        let resyncTime = clock.now - resyncStart
        #expect(try await store.counts() == counts, "re-sync must not duplicate items")
        report.add("re-sync (unchanged data): \(BenchmarkReport.ms(resyncTime)); counts after: \(try await store.counts())")
        let afterSyncMemory = Memory.footprintMB()

        // 3. As-you-type search, measured on the main actor from request to results.
        _ = try await store.search("warm")
        var searchTimes: [Duration] = []
        var resultCounts: [String] = []
        for query in library.typedQueries {
            let start = clock.now
            let results = try await store.search(query)
            searchTimes.append(clock.now - start)
            resultCounts.append("\(query.count)ch:\(results)")
        }
        report.add("search per keystroke: \(BenchmarkReport.percentiles(searchTimes))")
        report.add("search per keystroke, each: \(searchTimes.map(BenchmarkReport.ms).joined(separator: ", "))")
        report.add("search result counts: \(resultCounts.joined(separator: " "))")

        // 4. Paged browsing of 50k songs sorted by title.
        var start = clock.now
        let firstRows = try await store.page(offset: 0, limit: 100)
        let first = clock.now - start
        start = clock.now
        let middleRows = try await store.page(offset: 25_000, limit: 100)
        let middle = clock.now - start
        #expect(firstRows == 100 && middleRows == 100)
        report.add("songs page of 100 by title: offset 0 \(BenchmarkReport.ms(first)), offset 25000 \(BenchmarkReport.ms(middle))")

        // 5. UI refresh after a background write.
        try await store.startObservingProbe()
        try await waitUntil(timeout: .seconds(5)) { store.observedProbeCount == 0 }
        let refreshStart = clock.now
        try await store.write(BenchmarkLibrary.Batch(tracks: [probeTrack]))
        let refreshed = try await waitUntil(timeout: .seconds(5)) { store.observedProbeCount == 1 }
        report.add(refreshed
            ? "UI refresh after background write: \(BenchmarkReport.ms(clock.now - refreshStart))"
            : "UI refresh after background write: NOT REFRESHED within 5 s (observer still sees \(store.observedProbeCount))")

        let size = directorySizeMB(directory)
        report.add(String(format: "memory footprint MB: start %.0f, peak during sync %.0f, after sync %.0f, end %.0f; store on disk %.1f MB",
                          startMemory, peak, afterSyncMemory, Memory.footprintMB(), size))

        let text = report.lines.map { "BENCH: \(C.name): \($0)" }.joined(separator: "\n")
        print(text)
        Attachment.record(text, named: "benchmark-\(C.name).txt")
    }

    /// Polls `condition` on the main actor (so UI observers can run in between).
    @discardableResult
    private func waitUntil(timeout: Duration, _ condition: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try await Task.sleep(for: .milliseconds(1))
        }
        return true
    }

    private func directorySizeMB(_ url: URL) -> Double {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        var bytes = 0
        while let file = files?.nextObject() as? URL {
            bytes += (try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
        }
        return Double(bytes) / 1_048_576
    }
}
