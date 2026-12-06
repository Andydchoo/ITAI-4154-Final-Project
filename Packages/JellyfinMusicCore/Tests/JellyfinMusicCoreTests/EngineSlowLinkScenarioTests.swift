import Foundation
@testable import JellyfinMusicCore
import Testing

/// The slow-link start (Phase 36, decision 5; `EngineOptions.StartMargin`) under the iPhone's slow
/// networks (`NetworkProfile`, scaled to 0.2), through the real `PlaybackCoordinator`,
/// `OwnPlayerEngine` and `EngineOutput` on the fake renderer, the clock played by `ScenarioClock`
/// (5 song seconds a second), with the generated 5.6 s song of `EngineScenarioTests`.
///
/// The rule's own times are song seconds (`NetworkProfile.startMargin`): the cap of 8 s is 1.6
/// wall seconds here. Each test prints `SLOW-LINK: <profile> start <s> s, first stall at song
/// <s> s, stalls <n>, waits <s> s, margin <words>`, in the iPhone's seconds.
@MainActor
@Suite("Engine slow-link scenarios")
struct EngineSlowLinkScenarioTests {
    /// How one start played: from the output's own lines and the coordinator's events.
    struct Played {
        /// Real seconds (the scale undone) from the pick to the first `.playing`.
        let start: Double?
        /// The first start's margin: its reason word and the seconds waited past the start rule.
        let reason: String?
        let waited: Double?
        /// Song seconds at each stall (the clock's sample), and the waits after the first start.
        let stalls: [Double]
        let waits: Double
    }

    /// The margin in an output line (`; margin <reason>: …, waited <s> s`).
    static func margin(in line: String) -> (reason: String, waited: Double)? {
        guard let range = line.range(of: "; margin ") else { return nil }
        let words = line[range.upperBound...]
        let reason = String(words.prefix { $0 != ":" })
        guard let waited = words.range(of: "waited ") else { return nil }
        return (reason, Double(words[waited.upperBound...].prefix { $0 != " " }) ?? -1)
    }

    static func played(_ h: EngineScenarioTests.Harness, began: ContinuousClock.Instant, playing: ScenarioEvents.Entry?) -> Played {
        let lines = h.log.all
        let first = lines.first { $0.contains("engine started song") }.flatMap(margin(in:))
        let stalls = lines.filter { $0.contains("engine stalled song") }.compactMap { line -> Double? in
            guard let range = line.range(of: "at sample ") else { return nil }
            return Double(line[range.upperBound...].prefix { $0.isNumber }).map { $0 / 44_100 }
        }
        return Played(
            start: playing.map { ($0.at - began).timeInterval / NetworkProfile.timeScale }, reason: first?.reason, waited: first?.waited,
            stalls: stalls, waits: h.events.waited().seconds / NetworkProfile.timeScale
        )
    }

    static func report(_ profile: NetworkProfile, _ p: Played, _ h: EngineScenarioTests.Harness) {
        let margin = h.log.all.first { $0.contains("engine started song") }.flatMap { line in line.range(of: "; margin ").map { String(line[$0.upperBound...]) } } ?? "none"
        print("SLOW-LINK: \(profile.name) start \(p.start.map { String(format: "%.2f", $0) } ?? "none") s, first stall at song \(p.stalls.first.map { String(format: "%.2f", $0) } ?? "-") s, stalls \(p.stalls.count), waits \(String(format: "%.2f", p.waits)) s, margin \(margin)")
    }

    /// Plays the song from its start until its end (or, with `toTheEnd` false, its first stall
    /// after the start), the coordinator's stall timeout at the scale (20 s → 4 s): a song that
    /// waits for its margin while bytes arrive must not be failed by it.
    static func play(
        _ profile: NetworkProfile, toTheEnd: Bool = true, timeout: Duration = .seconds(20), _ body: (EngineScenarioTests.Harness, Played) -> Void
    ) async throws {
        let file = await EngineScenarioTests.loadFile()
        try await EngineTestRig.withMainRig { rig in
            let song = try await EngineScenarioTests.song(rig, tag: 1, profile, file: file)
            let h = await EngineScenarioTests.harness(rig, [song], policy: NetworkProfile.recoveryPolicy(scalesStallTimeout: true))
            let clock = ScenarioClock()
            let began = ContinuousClock.now
            h.coordinator.play(h.tracks, startAt: 0)
            clock.start(h.engine, h.factory)
            let playing = await h.events.wait(timeout: timeout) { $0 == .state(.playing) }
            let after = h.events.entries.firstIndex { $0.event == .state(.playing) }.map { $0 + 1 } ?? h.events.entries.count
            let ended = await h.events.wait(timeout: timeout, after: after) { toTheEnd ? $0 == .advanced(to: nil) : $0 == .state(.waiting) }
            clock.stop()
            #expect(playing != nil, "\(h.log.text)")
            #expect(ended != nil, "the song played to its end, or to a stall: \(h.log.text)")
            #expect(h.events.failures.isEmpty, "no failure, also not the stall watch's while the start waited: \(h.events.failures) \(h.log.text)")
            for segment in EngineScenarioTests.segments(h.probe.entries) {
                #expect(EngineScenarioTests.writtenProblem(segment) == nil, "\(EngineScenarioTests.writtenProblem(segment) ?? "")")
            }
            let coverage = clock.coverage
            if toTheEnd {
                #expect(coverage == [0..<file.totalSamples * EngineScenarioTests.cdTick], "every sample once, nothing skipped: \(coverage)")
            } else {
                #expect(coverage.count == 1 && coverage.first?.lowerBound == 0, "nothing skipped: \(coverage)")
            }
            let p = played(h, began: began, playing: playing)
            report(profile, p, h)
            body(h, p)
            h.finish()
        }
    }

    /// `slowLink` (94 KB/s against a song of 135 KB/s, every first byte after 5 s): the margin
    /// (the rest of the 5.6 s song at 90 % of the measured rate) arrives well inside the cap, and
    /// the song then plays to its end, or nearly: what the rule promises holds only while the link
    /// keeps the rate it was measured at, and a loaded Mac's paced server slows down at times (the
    /// review of increment 4 saw, before the headroom, 4 of about 17 runs stall at song 4.3 to
    /// 5.4 s, waiting 0 to 1.8 s). So: no stall in the first 4 s of the song, at most one, and
    /// under 2.5 s of waits after the start. Before the rule: a stall 0.5 s in, 6.8 s waited.
    @Test func aLinkTheMarginCoversPlaysWithoutAnEarlyStall() async throws {
        try await Self.play(.slowLink) { h, p in
            #expect(p.reason == "slow", "the rate was measured and the margin waited for: \(h.log.text)")
            #expect((p.waited ?? 99) < NetworkProfile.startMargin.cap, "\(String(describing: p.waited))")
            #expect((p.stalls.first ?? 99) >= 4, "no stall in the song's first 4 s: \(p.stalls) \(h.log.text)")
            #expect(p.stalls.count <= 1, "\(p.stalls) \(h.log.text)")
            #expect(p.waits < 2.5, "waits after the start: \(p.waits) s \(h.log.text)")
        }
    }

    /// `cellular` (run 2's 40 KB/s against 113 KB/s) and `nearlyStalled` (6 KB/s): the margin can't
    /// arrive within the cap, so the start comes at the cap (8 song seconds after the start rule,
    /// with room for a loaded Mac's late timers), and nothing fails while it waits. On cellular the
    /// song then plays longer before its first stall than the start rule alone gave (0.33 s in the
    /// baseline before the rule). On the nearly stalled link the cap's buffer (the start rule's
    /// 0.5 s plus 8 s at about 0.04: about 0.8 s) can't be told from the start rule's by the first
    /// stall (the review measured song 0.46 s without the rule, 0.50 to 0.93 s with it), so there
    /// only the `capped` start and its wait are checked. Cellular plays to its end; the nearly
    /// stalled link (25 wall seconds for the whole song) to its first stall.
    @Test(arguments: [NetworkProfile.cellular, .nearlyStalled])
    func aLinkThatNeverKeepsUpStartsAtTheCapAndPlaysLongerFirst(_ profile: NetworkProfile) async throws {
        try await Self.play(profile, toTheEnd: profile.name == "cellular", timeout: .seconds(20)) { h, p in
            let cap = NetworkProfile.startMargin.cap
            #expect(p.reason == "capped", "\(h.log.text)")
            // 0.5 wall seconds of room: 2.5 song seconds.
            #expect((p.waited ?? 99) >= cap && (p.waited ?? 99) < cap + 2.5, "\(String(describing: p.waited))")
            // On cellular the buffer at the cap is the start rule's 0.5 s plus 8 s at about 0.3:
            // about 2.9 s, so about 4 s of playing.
            if profile.name == "cellular" {
                #expect((p.stalls.first ?? 99) >= 2, "the first stall at song \(String(describing: p.stalls.first)) s: \(h.log.text)")
            }
        }
    }
}
