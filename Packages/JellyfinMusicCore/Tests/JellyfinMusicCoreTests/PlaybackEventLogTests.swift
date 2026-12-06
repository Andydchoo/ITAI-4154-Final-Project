import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

@MainActor
@Suite("Playback event log", .serialized)
struct PlaybackEventLogTests {
    typealias F = PlaybackFixtures

    static func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "PlaybackEventLog-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    static func text(_ url: URL) -> String {
        (try? String(decoding: Data(contentsOf: url), as: UTF8.self)) ?? ""
    }

    @Test func linesAreAppendedAndTwoSmallFilesAreKept() throws {
        let log = PlaybackEventLog(directory: Self.directory(), maxBytes: 300,
                                   now: { Date(timeIntervalSince1970: 1_800_000_000) })
        log.record("open 1234ABCD direct at 0.0 quality original")
        log.flush()
        let first = Self.text(log.fileURL)
        #expect(first.hasSuffix(" open 1234ABCD direct at 0.0 quality original\n"))
        #expect(first.hasPrefix("2027-01-15T"), "a full date and time: \(first)")

        for n in 0..<40 {
            log.record("player playing at \(n).0")
        }
        log.flush()
        let current = try #require(try? Data(contentsOf: log.fileURL))
        let previous = try #require(try? Data(contentsOf: log.previousFileURL))
        #expect(current.count <= 300 && previous.count <= 300)
        #expect(Self.text(log.fileURL).hasSuffix("player playing at 39.0\n"), "the newest line is kept")
        let names = try FileManager.default.contentsOfDirectory(atPath: log.directory.path).sorted()
        #expect(names == [PlaybackEventLog.previousFileName, PlaybackEventLog.fileName])
    }

    /// `record` only queues the line; the file is written elsewhere. Lines recorded from
    /// several threads at once must still be in the file in the order they were recorded,
    /// each whole, none lost. The clock here counts the records, so the order shows.
    @Test func linesRecordedFromSeveralThreadsAreWrittenInTheOrderTheyWereRecorded() async throws {
        let ticks = Mutex(0)
        let log = PlaybackEventLog(directory: Self.directory(), maxBytes: 10_000_000, now: {
            let tick = ticks.withLock { tick -> Int in
                tick += 1
                return tick
            }
            return Date(timeIntervalSince1970: 1_800_000_000 + Double(tick))
        })
        let writers = 8
        let each = 250
        await withTaskGroup(of: Void.self) { group in
            for writer in 0..<writers {
                group.addTask {
                    for n in 0..<each {
                        log.record("writer \(writer) line \(n)")
                    }
                }
            }
        }
        log.flush()

        let lines = Self.text(log.fileURL).split(separator: "\n").map(String.init)
        #expect(lines.count == writers * each)
        let stamps = lines.map { String($0.prefix { $0 != " " }) }
        #expect(stamps == stamps.sorted(), "written in the order of their times")
        #expect(Set(stamps).count == stamps.count, "one line per record")
        for writer in 0..<writers {
            let own = lines.filter { $0.contains(" writer \(writer) line ") }.compactMap { Int($0.split(separator: " ").last ?? "") }
            #expect(own == Array(0..<each), "writer \(writer): every line, in its own order")
        }
        #expect(!FileManager.default.fileExists(atPath: log.previousFileURL.path), "no rotation at this size")
    }

    /// The coordinator, the engine and Diagnostics each hold a copy of the log:
    /// the copies write through one queue.
    @Test func copiesOfALogShareOneWriter() throws {
        let log = PlaybackEventLog(directory: Self.directory(), now: { Date(timeIntervalSince1970: 1_800_000_000) })
        let copy = log
        for n in 0..<50 {
            (n % 2 == 0 ? log : copy).record("line \(n)")
        }
        copy.flush()
        let lines = Self.text(log.fileURL).split(separator: "\n")
        #expect(lines.count == 50)
        #expect(lines.enumerated().allSatisfy { $1.hasSuffix(" line \($0)") }, "in the order recorded, whichever copy recorded")
    }

    /// Phase 30: what the iPhone's log couldn't say about the requests that got no answer.
    @Test func theCoordinatorRecordsAddressChecksAndTheAppComingForward() async throws {
        let log = PlaybackEventLog(directory: Self.directory())
        let h = CoordinatorHarness()
        h.coordinator.eventLog = log
        await h.activate()
        h.coordinator.play(F.tracks(2), startAt: 0)
        await h.eventually("loaded") { !h.engine.items.isEmpty }
        h.coordinator.appBecameActive()
        // The first retry uses the client it has; the second checks the addresses again,
        // and here that check fails.
        h.engine.fail(0, .network)
        await h.eventually("reopened") { !h.engine.items.isEmpty }
        h.sources.error = URLError(.timedOut)
        h.engine.fail(0, .network)
        await h.eventually("the failed check is in the log") {
            log.flush()
            return Self.text(log.fileURL).contains("address failed")
        }

        let text = Self.text(log.fileURL)
        #expect(text.contains(/\ address unknown in \d+ ms\n/), "a client without a kind of address (a fixture)\n\(text)")
        #expect(text.contains(/\ address failed \(network\) in \d+ ms, checked again\n/), "\(text)")
        #expect(text.contains(" app active, status loading\n"), "\(text)")
        #expect(h.engine.becameActive == 1, "and the engine was told")
    }

    @Test func theCoordinatorRecordsOpensRecoveriesAndSeeksButNoSecrets() async throws {
        let log = PlaybackEventLog(directory: Self.directory())
        let h = CoordinatorHarness()
        h.coordinator.eventLog = log
        await h.activate()
        h.coordinator.play(F.tracks(3), startAt: 0)
        await h.eventually("loaded") { !h.engine.items.isEmpty }
        h.engine.report(.playing)
        h.engine.time(50)
        // The stream breaks: the recovery opens the song again at 50 s.
        h.engine.fail(0, .network)
        await h.eventually("reopened") { !h.engine.items.isEmpty }
        h.engine.report(.playing)
        h.coordinator.seek(to: 90)
        h.coordinator.isNetworkAvailable = false
        h.coordinator.streamQuality = .aac128

        log.flush()
        let text = Self.text(log.fileURL)
        for expected in ["load at 0.0", "open ", "player playing at 0.0", "failure network at 50.0",
                         "decision retry(attempt: 1", "load at 50.0", "seek 50.0 -> 90.0", "network down", "quality aac128"] {
            #expect(text.contains(expected), "\(expected)")
        }
        // The sources carry `Authorization: MediaBrowser Token=…` and server URLs.
        #expect(h.engine.items.first?.source.headers["Authorization"]?.contains("Token") == true)
        for forbidden in ["Token", "Authorization", "MediaBrowser", "http", "example.com", "/Audio/",
                          CoordinatorHarness.scope.serverID, CoordinatorHarness.scope.userID,
                          F.track(1).id, F.track(1).title] {
            #expect(!text.contains(forbidden), "\(forbidden)")
        }
    }
}
