import Foundation
@testable import JellyfinMusicCore
import Testing

/// The networks the iPhone measured (Phase 34, `docs/research/FAST_START.md` § 13), as the test
/// server's slow modes (`RangeTestServer.Shape`, `RangeTestServer.Interruption`), for the
/// scenario tests of Phase 35.
///
/// **Real numbers.** Each profile is written in the iPhone's own seconds and bytes per second:
/// - `home`: every first byte about 0.1 s, the body as fast as loopback goes;
/// - `tailnet`: a song's first request answered in about 0.4 s, every later one (the request at
///   the offset after the picture, a seek's, a retry's) after about 5 s (a seek's measured first
///   byte; the second request's waited 2 to 15 s); about 580 KB/s (Phase 34 run 1: 5.8 MB in
///   10 s; Phase 33 measured 78 to 120 kB/s on an evening, and run 3's 94 KB/s is `slowLink`);
/// - `slowLink` (Phase 34, run 3): every first byte about 5 s, about 94 KB/s, below a FLAC song's
///   own rate (about 120 to 150 KB/s);
/// - `nearlyStalled` (Phase 34, run 2): the first request answered in about 0.4 s at about
///   21 KB/s (96 KB in about 4.6 s), every later one after 7.5 s at about 6 KB/s.
/// - `cellular` (Phase 35, run 2: a FLAC original over the tailnet on cellular): about 40 KB/s
///   against the song's 113 KB/s (written as that share of `realSongBytesPerSecond`), every first
///   byte after about 1 s (the first sound came at 2.48 s with 48 KB).
///
/// **The scale.** The generated test songs are 5.6 s long and verbatim (about 176 KB/s), so the
/// profiles are played `timeScale` (0.2) times as long: every wait is multiplied by 0.2, and
/// every rate is first taken relative to a real song's (`realSongBytesPerSecond`, 135 KB/s) and
/// then divided by 0.2, against the test song's own bytes per second. So within any wait the same
/// share of a song arrives as on the iPhone, a rate below the song's own stays below it, and a
/// test that plays the song (`ScenarioClock`) plays it 5 times as fast. The fetcher's and the
/// coordinator's own times are scaled the same way (`fetcherOptions`, `recoveryPolicy`), so a
/// first byte stays on the same side of the idle timeout as in the app (15 s real, 3 s here).
///
/// **Not scaled:** the output's next-open rule (`EngineOptions.NextOpen.safe`: 30 s ahead or
/// 30 s before the end) and the engine's kept-fetcher times (60 s life, 5 s quiet). A 5.6 s test
/// song is always within 30 s of its end, so the next song opens as soon as the current one
/// starts: the join tests don't exercise the next song's wait for a safe buffer.
struct NetworkProfile: Sendable, CustomTestStringConvertible {
    /// Requests from number `fromRequest` on (1-based, per server) until the next step's.
    struct Step: Sendable {
        let fromRequest: Int
        /// Real seconds before the status line.
        let firstByte: Duration
        /// Real bytes per second; nil: as fast as loopback goes.
        let bytesPerSecond: Double?
    }

    let name: String
    let steps: [Step]
    /// At bytes of the test song's file; the durations in real seconds.
    let interruptions: [(fileByte: Int, interruption: RangeTestServer.Interruption)]

    var testDescription: String { name }

    static let timeScale = 0.2
    /// A real FLAC song's bytes per second (44.1 kHz, 16 bit: about 120 to 150 KB/s).
    static let realSongBytesPerSecond = 135_000.0

    static let home = NetworkProfile(name: "home", steps: [Step(fromRequest: 1, firstByte: .milliseconds(100), bytesPerSecond: nil)])
    static let tailnet = NetworkProfile(name: "tailnet", steps: [
        Step(fromRequest: 1, firstByte: .milliseconds(400), bytesPerSecond: 580_000),
        Step(fromRequest: 2, firstByte: .seconds(5), bytesPerSecond: 580_000),
    ])
    static let slowLink = NetworkProfile(name: "slowLink", steps: [Step(fromRequest: 1, firstByte: .seconds(5), bytesPerSecond: 94_000)])
    static let nearlyStalled = NetworkProfile(name: "nearlyStalled", steps: [
        Step(fromRequest: 1, firstByte: .milliseconds(400), bytesPerSecond: 21_000),
        Step(fromRequest: 2, firstByte: .milliseconds(7_500), bytesPerSecond: 6_000),
    ])
    static let cellular = NetworkProfile(name: "cellular", steps: [
        Step(fromRequest: 1, firstByte: .seconds(1), bytesPerSecond: 40_000 / 113_000 * realSongBytesPerSecond),
    ])

    /// The app's slow-link rule (`EngineOptions.StartMargin.app`) at the scale: its times are song
    /// seconds, and the scenario clock plays 5 song seconds a wall second.
    static let startMargin = EngineOptions.StartMargin(clockSpeed: 1 / timeScale)

    init(name: String, steps: [Step], interruptions: [(fileByte: Int, interruption: RangeTestServer.Interruption)] = []) {
        self.name = name
        self.steps = steps
        self.interruptions = interruptions
    }

    /// A pause of `realSeconds` (scaled like the rest) in every body that crosses `fileByte`.
    func pausing(atFileByte fileByte: Int, for real: Duration) -> NetworkProfile {
        NetworkProfile(name: name, steps: steps, interruptions: interruptions + [(fileByte, .pause(real))])
    }

    /// The connection dropped at `fileByte` in every body that crosses it. The client may lose
    /// bytes before it under load (`RangeTestServer.Interruption.cut`); for a drop where the client
    /// has them all, hang there and end the hang with a cut (`RangeTestServer.endHangs(cutting:)`).
    func cutting(atFileByte fileByte: Int) -> NetworkProfile {
        NetworkProfile(name: name, steps: steps, interruptions: interruptions + [(fileByte, .cut)])
    }

    /// Nothing more after `fileByte` in every body that reaches it, until the client closes or
    /// the test ends the hang.
    func hanging(atFileByte fileByte: Int) -> NetworkProfile {
        NetworkProfile(name: name, steps: steps, interruptions: interruptions + [(fileByte, .hang)])
    }

    static func scaled(_ real: Duration) -> Duration { real * timeScale }

    /// Bytes per wall-clock second for the test song: the real rate relative to a real song's,
    /// applied to the test song's own rate, over the time scale.
    static func scaledRate(_ real: Double, songBytesPerSecond: Double) -> Double {
        real / realSongBytesPerSecond * songBytesPerSecond / timeScale
    }

    /// A chunk every 10 ms (a timer that fires late makes it slower, never faster).
    static func pace(bytesPerSecond: Double) -> RangeTestServer.Pace {
        RangeTestServer.Pace(chunk: max(1, Int((bytesPerSecond / 100).rounded())), interval: .milliseconds(10))
    }

    /// Sets the scaled profile on `server`, for a song of `songBytesPerSecond`.
    func apply(to server: RangeTestServer, songBytesPerSecond: Double) {
        for step in steps {
            let pace = step.bytesPerSecond.map { Self.pace(bytesPerSecond: Self.scaledRate($0, songBytesPerSecond: songBytesPerSecond)) }
            server.shape(fromRequest: step.fromRequest, RangeTestServer.Shape(firstByteDelay: Self.scaled(step.firstByte), pace: pace))
        }
        for (fileByte, interruption) in interruptions {
            if case .pause(let real) = interruption {
                server.interrupt(atFileByte: fileByte, .pause(Self.scaled(real)))
            } else {
                server.interrupt(atFileByte: fileByte, interruption)
            }
        }
    }

    /// The app's fetcher options (`RangeFetcher.Options()`) at the scale: idle timeout 15 s → 3 s,
    /// retries after 1, 2, 4, 8, 16 s → 0.2 to 3.2 s, then every 30 s → 6 s. Two differences, on
    /// purpose: the reach-ahead is 64 KiB, not 2 MiB (2 MiB is about 15 s of a real song, more than
    /// a whole test song, so a scrub past it would never need a request of its own), and the
    /// fetcher gives up after 20 retries in a row without progress instead of never (a test that
    /// goes wrong ends).
    static func fetcherOptions() -> RangeFetcher.Options {
        RangeFetcher.Options(
            idleTimeout: scaled(.seconds(15)), reachAhead: 64 * 1024, fillsInBackground: false,
            retryDelays: [1, 2, 4, 8, 16].map { scaled(.seconds($0)) }, maximumRetryDelay: scaled(.seconds(30)),
            maximumConsecutiveRetries: 20
        )
    }

    /// The coordinator's retries at the scale; its stall timeout (20 s in the app) scaled to 4 s
    /// when `scalesStallTimeout`, otherwise kept at 20 s: a loaded Mac can stretch a wait the test
    /// expects to be short past 4 s, and a reload there would be the load's, not the network's.
    static func recoveryPolicy(scalesStallTimeout: Bool = false) -> RecoveryPolicy {
        let app = RecoveryPolicy()
        return RecoveryPolicy(delays: app.delays.map { scaled($0) }, stallTimeout: scalesStallTimeout ? scaled(app.stallTimeout) : app.stallTimeout)
    }
}
