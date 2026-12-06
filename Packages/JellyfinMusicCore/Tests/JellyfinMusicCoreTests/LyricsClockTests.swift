import Foundation
import Testing
@testable import JellyfinMusicCore

/// The time the word sweep draws with, between the player's half-second reports (Phase 19).
@Suite("Lyrics clock")
struct LyricsClockTests {
    func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    @Test func carriesTheTimeBetweenReportsAndStartsOverAfterASeek() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var clock = LyricsClock(elapsed: 50, reportedAt: start)
        #expect(close(clock.time(at: start.addingTimeInterval(0.3), isPlaying: true), 50.3))
        #expect(close(clock.time(at: start.addingTimeInterval(5), isPlaying: true), 50 + LyricsClock.maximumCarry),
                "never carried past a late report")
        #expect(clock.time(at: start.addingTimeInterval(0.3), isPlaying: false) == 50, "paused: the reported time")
        #expect(clock.time(at: start.addingTimeInterval(-1), isPlaying: true) == 50)
        clock = LyricsClock(elapsed: 12, reportedAt: start.addingTimeInterval(1))
        #expect(close(clock.time(at: start.addingTimeInterval(1.1), isPlaying: true), 12.1), "a seek back starts from the new time")
        clock = LyricsClock(elapsed: 120, reportedAt: start.addingTimeInterval(2))
        #expect(clock.time(at: start.addingTimeInterval(2), isPlaying: true) == 120, "a seek forward too")
    }
}
