import Foundation
import Testing
@testable import JellyfinMusicCore

/// A touch that scrolls the lyrics isn't a tap on the line under it (Phase 27, R27-19).
@Suite("Lyric tap guard")
struct LyricTapGuardTests {
    let start = Date(timeIntervalSinceReferenceDate: 2_000)

    @Test func aTapWithoutAScrollCounts() {
        var taps = LyricTapGuard()
        #expect(taps.allowsTap(at: start))
        // A finger that rests on the lyrics without moving them.
        taps.scrollChanged(isDragging: false, at: start)
        #expect(taps.allowsTap(at: start.addingTimeInterval(0.6)), "a long press that didn't scroll is still a tap")
    }

    @Test func theTapThatEndsAScrollIsDropped() {
        var taps = LyricTapGuard()
        taps.scrollChanged(isDragging: true, at: start)
        #expect(!taps.allowsTap(at: start.addingTimeInterval(1)), "the button's tap arrives before the scroll reports its end")
        taps.scrollChanged(isDragging: false, at: start.addingTimeInterval(1))
        #expect(!taps.allowsTap(at: start.addingTimeInterval(1)), "or with it")
        #expect(!taps.allowsTap(at: start.addingTimeInterval(1 + LyricTapGuard.settle)), "or just after it")
    }

    @Test func aTapAfterTheScrollHasSettledCountsAgain() {
        var taps = LyricTapGuard()
        taps.scrollChanged(isDragging: true, at: start)
        taps.scrollChanged(isDragging: false, at: start.addingTimeInterval(1))
        // The scroll view goes on by itself after the finger left; that isn't a drag.
        taps.scrollChanged(isDragging: false, at: start.addingTimeInterval(1.2))
        #expect(taps.allowsTap(at: start.addingTimeInterval(1 + LyricTapGuard.settle + 0.01)))
        #expect(taps.allowsTap(at: start.addingTimeInterval(30)))
    }
}
