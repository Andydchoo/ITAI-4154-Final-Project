import Foundation
@testable import JellyfinMusicCore
import Testing

/// `EngineProofRebuild`: when the proof rebuilds the output's renderer after the audio server
/// went away (one at a time, none while the services are lost, one per reset).
@Suite("Engine proof rebuild")
struct EngineProofRebuildTests {
    static let base = ContinuousClock.now

    static func at(_ milliseconds: Int) -> ContinuousClock.Instant {
        base + .milliseconds(milliseconds)
    }

    @Test func whileTheServicesAreLostTheEngineOnlyLogsAndTheResetRebuildsOnce() {
        var rule = EngineProofRebuild()
        rule.servicesWereLost()
        // Every renderer made while the server is down fails again: no rebuild, however often.
        let first = rule.rendererNeedsRebuild(at: Self.at(0))
        let second = rule.rendererNeedsRebuild(at: Self.at(100))
        let stuck = rule.watchdogStuck()
        #expect(!first)
        #expect(!second)
        #expect(!stuck)
        #expect(!rule.isClaimed)

        let reset = rule.servicesWereReset(at: Self.at(200))
        #expect(reset)
        #expect(rule.isClaimed)
        #expect(!rule.servicesLost)
        // The engine saying so during the reset's activation asks nothing more.
        let during = rule.rendererNeedsRebuild(at: Self.at(250))
        #expect(!during)
        rule.rebuildEnded()
        #expect(!rule.isClaimed)
    }

    @Test func withoutALostNotificationTheEngineRebuildsOnceUntilAResetOrAPlay() {
        var rule = EngineProofRebuild()
        let first = rule.rendererNeedsRebuild(at: Self.at(0))
        #expect(first)
        #expect(rule.isClaimed)
        rule.rebuildEnded()
        // The new renderer fails too: no second rebuild yet.
        let second = rule.rendererNeedsRebuild(at: Self.at(100))
        #expect(!second)

        // A user's Play allows one more.
        rule.userPlayed()
        let afterPlay = rule.rendererNeedsRebuild(at: Self.at(200))
        #expect(afterPlay)
        rule.rebuildEnded()

        // A reset that follows at once belongs to that rebuild: no rebuild of its own, but the
        // engine may rebuild once more after it.
        let reset = rule.servicesWereReset(at: Self.at(300))
        #expect(!reset)
        #expect(!rule.isClaimed)
        let afterReset = rule.rendererNeedsRebuild(at: Self.at(400))
        #expect(afterReset)
    }

    @Test func aStaleRebuildOfTheEngineDoesntSuppressALaterReset() {
        var rule = EngineProofRebuild()
        let event = rule.rendererNeedsRebuild(at: Self.at(0))
        #expect(event)
        rule.rebuildEnded()
        // Past the window: this reset is a reset of its own.
        let reset = rule.servicesWereReset(at: Self.at(6_000))
        #expect(reset)
        rule.rebuildEnded()
        // And a reset right after one that has passed rebuilds as well (nothing belongs to it).
        let again = rule.servicesWereReset(at: Self.at(6_100))
        #expect(again)
    }

    @Test func oneRebuildAtATime() {
        var rule = EngineProofRebuild()
        let stuck = rule.watchdogStuck()
        #expect(stuck)
        let event = rule.rendererNeedsRebuild(at: Self.at(0))
        let reset = rule.servicesWereReset(at: Self.at(100))
        let stuckAgain = rule.watchdogStuck()
        #expect(!event)
        #expect(!reset)
        #expect(!stuckAgain)
        // The output did nothing (or its `recovered` came): the next need may ask.
        rule.rebuildEnded()
        let later = rule.watchdogStuck()
        #expect(later)
    }

    @Test func aResetWhoseActivationFailedRebuildsAtTheNextPlay() {
        var rule = EngineProofRebuild()
        rule.servicesWereLost()
        let reset = rule.servicesWereReset(at: Self.at(0))
        #expect(reset)
        rule.activationFailedWhilePlaying(rebuilding: reset)
        #expect(!rule.isClaimed)
        #expect(rule.rebuildsAtPlay)
        // Paused until then: neither the engine nor the watchdog rebuilds into the inactive session.
        let event = rule.rendererNeedsRebuild(at: Self.at(100))
        let stuck = rule.watchdogStuck()
        #expect(!event)
        #expect(!stuck)

        rule.userPlayed()
        let atPlay = rule.playActivated()
        #expect(atPlay)
        #expect(rule.isClaimed)
        #expect(!rule.rebuildsAtPlay)
        rule.rebuildEnded()
        let nextPlay = rule.playActivated()
        #expect(!nextPlay)

        // A failure of a reset that didn't rebuild puts nothing off.
        var other = EngineProofRebuild()
        other.activationFailedWhilePlaying(rebuilding: false)
        #expect(!other.rebuildsAtPlay)
    }
}
