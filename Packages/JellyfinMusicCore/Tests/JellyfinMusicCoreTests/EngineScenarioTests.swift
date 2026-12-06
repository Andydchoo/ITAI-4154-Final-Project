import Foundation
@testable import JellyfinMusicCore
import Synchronization
import Testing

/// Phase 34's pass lines under the iPhone's networks (`NetworkProfile`, scaled to 0.2 of their
/// times), through a real `PlaybackCoordinator` and `OwnPlayerEngine` on the fake renderer, with
/// generated songs (`FLACTestFiles`: a 256 KiB picture, then 5.6 s of verbatim samples).
///
/// What is asserted holds at any slowness: the order of the events, the requests and their
/// ranges, the exact samples enqueued and played, no skip, no end before the end, no failure
/// without a reason. What the profile makes slow is measured and printed, one line each:
/// `SCENARIO: <scenario> <profile> <seconds> s, <n> requests` (wall seconds at the scale; divide
/// by 0.2 for the iPhone's). No wall-clock bound: the waits give up only after several times the
/// expected time, so that a loaded Mac makes a test slower, not red.
///
/// The fake renderer's clock moves only when a test moves it: the start and scrub tests leave it
/// standing, the others play the song with `ScenarioClock` (5 song seconds per second, the scale).
@MainActor
@Suite("Engine scenarios")
struct EngineScenarioTests {
    static let cdTick = EngineOutputTests.cdTick

    /// 60 frames of 4096 samples after a 256 KiB picture: far more than the header walk's 64 KiB
    /// reach, so on a paced profile a start takes the iPhone's two requests (the header, then the
    /// audio after the picture; with 128 KiB the running request reached the audio in time). At
    /// home the loopback can deliver the first request past the picture before the walk asks, and
    /// a start was seen with 1, 2 or 3 requests (the third filling the picture's hole).
    nonisolated static let file: FLACTestFiles.File = {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4_096, count: 60))
        options.isVariableBlockSize = false
        options.pictureLength = 256 * 1024
        return FLACTestFiles.make(options)
    }()

    /// Made off the main actor, where the coordinator's tests time their waits.
    static func loadFile() async -> FLACTestFiles.File { await Task.detached { Self.file }.value }

    static func bytesPerSecond(_ file: FLACTestFiles.File) -> Double {
        Double(file.data.count - file.audioStart) * 44_100 / Double(file.totalSamples)
    }

    /// The file byte where the frame holding `seconds` starts.
    static func byte(at seconds: Double, in file: FLACTestFiles.File) -> Int {
        file.frames[Int(seconds * 44_100) / 4_096].offset
    }

    static func report(_ scenario: String, _ profile: NetworkProfile, seconds: Double, requests: Int) {
        print("SCENARIO: \(scenario) \(profile.name) \(String(format: "%.3f", seconds)) s, \(requests) requests")
    }

    static func waitUntil(timeout: Duration, _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    // MARK: - The harness

    struct Song {
        let url: URL
        let server: RangeTestServer
    }

    static func song(_ rig: EngineTestRig, tag: Int, _ profile: NetworkProfile, file: FLACTestFiles.File) async throws -> Song {
        let rate = bytesPerSecond(file)
        let (source, server) = try await rig.source(file.data, tag: tag)
        // Before anything asks it: the profile holds from the first request.
        profile.apply(to: server, songBytesPerSecond: rate)
        return Song(url: source.url, server: server)
    }

    /// The app's player at the scale: the engine with the scaled fetcher options and the app's
    /// output options (`.safe` next opens, the slow-link rule at the scale), muted on the fake
    /// renderer; the coordinator without normalization (so the samples are the file's). The
    /// stuck-clock watchdog waits a minute: the fake's clock stands still whenever the test
    /// doesn't move it.
    @MainActor
    struct Harness {
        let engine: OwnPlayerEngine
        let factory: EngineRendererFactory
        let coordinator: PlaybackCoordinator
        let events: ScenarioEvents
        let tracks: [Track]
        let log: EngineLogLines
        var probe: EngineRendererProbe { factory.probes.last ?? EngineRendererProbe() }

        func finish() {
            coordinator.pause()
            engine.setItems([])
        }
    }

    static func harness(_ rig: EngineTestRig, _ songs: [Song], policy: RecoveryPolicy = NetworkProfile.recoveryPolicy()) async -> Harness {
        let factory = EngineRendererFactory()
        let log = EngineLogLines()
        let engine = OwnPlayerEngine(
            cacheFolder: rig.folder.appending(path: "own", directoryHint: .isDirectory),
            fetcherOptions: NetworkProfile.fetcherOptions(), timePoll: .milliseconds(50), stuckClockLimit: .seconds(60),
            log: log.sink
        ) {
            EngineOutput(options: EngineOptions(muted: true, nextOpen: .safe, startMargin: NetworkProfile.startMargin), log: log.sink) { factory.make() }
        }
        let tracks = (1...songs.count).map { PlaybackFixtures.track($0, gain: nil) }
        var urls: [String: URL] = [:]
        for (track, song) in zip(tracks, songs) { urls[track.id] = song.url }
        let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
        let coordinator = PlaybackCoordinator(
            engine: engine, sources: OwnPlayerEngineTests.LoopbackSources(urls: urls), store: store, policy: policy,
            normalizationEnabled: false
        )
        await coordinator.activate(scope: CoordinatorHarness.scope)
        // After the coordinator's init, which sets the engine's handler.
        let events = ScenarioEvents(engine, servers: songs.map(\.server))
        return Harness(engine: engine, factory: factory, coordinator: coordinator, events: events, tracks: tracks, log: log)
    }

    // MARK: - What the renderer got

    /// The buffers of each stretch between whole flushes, without what a flush from a time took.
    static func segments(_ entries: [EngineRendererProbe.Entry]) -> [[EngineRendererProbe.Buffer]] {
        var segments: [[EngineRendererProbe.Buffer]] = [[]]
        for entry in entries {
            switch entry {
            case .buffer(let buffer): segments[segments.count - 1].append(buffer)
            case .flush: segments.append([])
            case .flushFrom(let ticks): segments[segments.count - 1].removeAll { $0.ticks >= ticks }
            }
        }
        return segments.filter { !$0.isEmpty }
    }

    /// Nil when `buffers` follow on from each other and hold the writer's samples of one song from
    /// `origin` (the tick of its sample 0) on; otherwise what is wrong.
    static func writtenProblem(_ buffers: [EngineRendererProbe.Buffer], origin: Int64 = 0) -> String? {
        guard let first = buffers.first else { return "no buffers" }
        guard EngineOutputTests.areContiguous(buffers) else { return "not contiguous" }
        let start = (first.ticks - origin) / cdTick
        let count = EngineOutputTests.samples(buffers)
        return EngineValues.difference(EngineOutputTests.values(buffers), EngineValues.written(start..<start + count))
            .map { "from sample \(start): \($0)" }
    }

    /// The entries from the first buffer to the last: the end's own flush (the engine empties
    /// itself after the last song) left out.
    static func played(_ probe: EngineRendererProbe) -> [EngineRendererProbe.Entry] {
        let entries = probe.entries
        let isBuffer: (EngineRendererProbe.Entry) -> Bool = { if case .buffer = $0 { true } else { false } }
        guard let first = entries.firstIndex(where: isBuffer), let last = entries.lastIndex(where: isBuffer) else { return [] }
        return Array(entries[first...last])
    }

    /// The landing of a seek: the first buffer after the first whole flush since `entryIndex`,
    /// and the buffers of that stretch.
    static func landing(_ probe: EngineRendererProbe, after entryIndex: Int) -> [EngineRendererProbe.Buffer] {
        let entries = Array(probe.entries.dropFirst(entryIndex))
        guard let flush = entries.firstIndex(of: .flush) else { return [] }
        return segments(Array(entries[flush...])).first ?? []
    }

    /// The `.playing` that follows the output's own start of a seek to `target` (its log line
    /// "asked sample <target>,"): not one that was already on its way when the seek was asked
    /// (a loaded run matched such a `.playing` at once).
    static func seekStart(_ h: Harness, target: Int64, after mark: Int, timeout: Duration) async -> ScenarioEvents.Entry? {
        let fragment = "asked sample \(target),"
        let deadline = ContinuousClock.now + timeout
        while true {
            if let started = h.log.time(of: fragment),
               let entry = h.events.entries.dropFirst(mark).first(where: { $0.event == .state(.playing) && $0.at >= started }) {
                return entry
            }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The current item's fetcher (the first item opened).
    static func fetcher(_ h: Harness) async -> RangeFetcher? {
        guard let id = await h.events.wait(timeout: .seconds(20), { if case .ready = $0 { true } else { false } }) else { return nil }
        guard case .ready(let item, _) = id.event else { return nil }
        return h.engine.song(for: item)?.fetcher
    }

    /// Whether `fetcher` holds every byte from `start` up to `end`.
    static func holds(_ fetcher: RangeFetcher, _ range: Range<Int64>) async -> Bool {
        await fetcher.snapshot.cachedRanges.contains { $0.lowerBound <= range.lowerBound && $0.upperBound >= range.upperBound }
    }

    /// The slow-link rule's word for the output's start of `fragment` (`asked sample <n>,`): on a
    /// link faster than the song nothing waits for a margin (Phase 36, increment 4).
    static func expectNoMargin(_ h: Harness, _ profile: NetworkProfile, start fragment: String) {
        guard profile.name == "home" || profile.name == "tailnet" else { return }
        let line = h.log.all.first { $0.contains("engine started song") && $0.contains(fragment) }
        let margin = line.flatMap(EngineSlowLinkScenarioTests.margin(in:))
        #expect(["arrived", "unknown", "fast"].contains(margin?.reason ?? "none"), "\(String(describing: line))")
        #expect(margin?.waited == 0, "\(String(describing: line))")
    }

    // MARK: - Start

    @Test(arguments: [NetworkProfile.home, .tailnet, .slowLink])
    func aStartReachesPlayingWithoutAFailure(_ profile: NetworkProfile) async throws {
        let file = await Self.loadFile()
        try await EngineTestRig.withMainRig { rig in
            let song = try await Self.song(rig, tag: 1, profile, file: file)
            let h = await Self.harness(rig, [song])
            let began = ContinuousClock.now
            h.coordinator.play(h.tracks, startAt: 0)
            let playing = try #require(await h.events.wait(timeout: .seconds(20)) { $0 == .state(.playing) }, "\(h.log.text)")
            #expect(await Self.waitUntil(timeout: .seconds(5)) { h.coordinator.status == .playing })
            #expect(h.events.failures.isEmpty, "\(h.events.failures) \(h.log.text)")
            #expect(h.events.advances.isEmpty)
            let buffers = h.probe.buffersSinceFlush
            #expect(buffers.first?.ticks == 0, "landed on sample 0")
            #expect(Self.writtenProblem(buffers) == nil, "\(Self.writtenProblem(buffers) ?? "")")
            #expect(song.server.requests.allSatisfy { $0.authorization == EngineTestRig.token })
            Self.expectNoMargin(h, profile, start: "asked sample 0,")
            Self.report("start", profile, seconds: (playing.at - began).timeInterval, requests: playing.requests[0])
            h.finish()
        }
    }

    // MARK: - Scrubs

    /// The fill stops at 1.5 s (every body hangs there, a retry after the idle timeout too): a
    /// scrub to 4 s needs its own request, from the frame that holds 4 s, and lands on its sample.
    @Test(arguments: [NetworkProfile.home, .tailnet, .slowLink])
    func aScrubIntoAPartNotArrivedLandsOnTheAskedSample(_ profile: NetworkProfile) async throws {
        let file = await Self.loadFile()
        let hang = Self.byte(at: 1.5, in: file)
        try await EngineTestRig.withMainRig { rig in
            let song = try await Self.song(rig, tag: 1, profile.hanging(atFileByte: hang), file: file)
            let h = await Self.harness(rig, [song])
            h.coordinator.play(h.tracks, startAt: 0)
            _ = try #require(await h.events.wait(timeout: .seconds(20)) { $0 == .state(.playing) }, "\(h.log.text)")
            #expect(await Self.waitUntil(timeout: .seconds(5)) { h.coordinator.status == .playing })

            let target: Int64 = 4 * 44_100
            let targetFrame = file.frames[Int(target) / 4_096].offset
            let mark = h.events.entries.count
            let entryMark = h.probe.entries.count
            let before = song.server.requests.count
            let began = ContinuousClock.now
            h.coordinator.seek(to: 4)
            let playing = try #require(await Self.seekStart(h, target: target, after: mark, timeout: .seconds(20)), "\(h.log.text)")
            let landed = Self.landing(h.probe, after: entryMark)
            #expect(landed.first?.ticks == target * Self.cdTick, "the first buffer after the seek: \(String(describing: landed.first?.ticks))")
            #expect(Self.writtenProblem(landed) == nil, "\(Self.writtenProblem(landed) ?? "")")
            let added = Array(song.server.requests.dropFirst(before))
            let ranges = added.map { $0.range ?? "none" }
            #expect(playing.requests[0] - before >= 1, "a part not arrived needs a request: \(ranges)")
            // Among them the seek's (a retry at the hang may come too, under load).
            #expect(added.contains { $0.bodyStart > hang && $0.bodyStart <= targetFrame },
                    "a request after the hang (\(hang)) and at or before the target's frame (\(targetFrame)): \(ranges)")
            #expect(h.events.failures.isEmpty, "\(h.events.failures) \(h.log.text)")
            #expect(h.events.advances.isEmpty)
            Self.expectNoMargin(h, profile, start: "asked sample \(target),")
            Self.report("scrub-not-arrived", profile, seconds: (playing.at - began).timeInterval, requests: playing.requests[0] - before)
            h.finish()
        }
    }

    /// The whole file has arrived: a scrub to 3 s asks the server nothing and lands on its sample.
    @Test(arguments: [NetworkProfile.home, .tailnet, .slowLink])
    func aScrubIntoAnArrivedPartMakesNoRequest(_ profile: NetworkProfile) async throws {
        let file = await Self.loadFile()
        try await EngineTestRig.withMainRig { rig in
            let song = try await Self.song(rig, tag: 1, profile, file: file)
            let h = await Self.harness(rig, [song])
            h.coordinator.play(h.tracks, startAt: 0)
            _ = try #require(await h.events.wait(timeout: .seconds(20)) { $0 == .state(.playing) }, "\(h.log.text)")
            let fetcher = try #require(await Self.fetcher(h))
            let complete = await Self.waitUntil(timeout: .seconds(20)) {
                let snapshot = await fetcher.snapshot
                return snapshot.isComplete && !snapshot.isFetching
            }
            #expect(complete, "\(h.log.text)")

            let target: Int64 = 3 * 44_100
            let mark = h.events.entries.count
            let entryMark = h.probe.entries.count
            let before = song.server.requests.count
            let began = ContinuousClock.now
            h.coordinator.seek(to: 3)
            let playing = try #require(await Self.seekStart(h, target: target, after: mark, timeout: .seconds(10)), "\(h.log.text)")
            let landed = Self.landing(h.probe, after: entryMark)
            #expect(landed.first?.ticks == target * Self.cdTick, "the first buffer after the seek: \(String(describing: landed.first?.ticks))")
            #expect(Self.writtenProblem(landed) == nil, "\(Self.writtenProblem(landed) ?? "")")
            #expect(playing.requests[0] == before, "no request for arrived bytes")
            let extra = song.server.requests.dropFirst(before).map { $0.range ?? "none" }
            #expect(song.server.requests.count == before, "\(extra)")
            #expect(h.events.failures.isEmpty, "\(h.events.failures) \(h.log.text)")
            Self.report("scrub-arrived", profile, seconds: (playing.at - began).timeInterval, requests: playing.requests[0] - before)
            h.finish()
        }
    }

    // MARK: - Songs played through (the clock moved by `ScenarioClock`)

    /// Plays every song through to the coordinator's end, or gives up after `timeout`.
    static func playThrough(_ h: Harness, timeout: Duration = .seconds(20)) async -> (ended: Bool, clock: ScenarioClock) {
        let clock = ScenarioClock()
        h.coordinator.play(h.tracks, startAt: 0)
        clock.start(h.engine, h.factory)
        let ended = await h.events.wait(timeout: timeout) { $0 == .advanced(to: nil) } != nil
        clock.stop()
        return (ended, clock)
    }

    /// One song played from its first sample to its last: one stretch of buffers holding every
    /// sample, a clock that ran through all of them without a hole, and the end only there.
    static func expectPlayedWhole(_ h: Harness, _ clock: ScenarioClock, file: FLACTestFiles.File) {
        let end = file.totalSamples * cdTick
        let played = played(h.probe)
        #expect(!played.contains(.flush), "no flush while the song played: \(h.log.text)")
        let buffers = segments(played).first ?? []
        #expect(buffers.first?.ticks == 0)
        #expect(buffers.last?.endTicks == end, "every sample enqueued")
        #expect(writtenProblem(buffers) == nil, "\(writtenProblem(buffers) ?? "")")
        #expect(clock.coverage == [0..<end], "the clock ran through every sample once in order: \(clock.coverage)")
        #expect(h.events.advances == [nil], "the end, only at the end")
    }

    /// Song 1 at home, song 2 on a slow profile: its open and its fill (requests of their own,
    /// each with the profile's first byte) come late, the clock waits at the join, and song 2's
    /// first buffer is on the tick after song 1's last sample.
    @Test(arguments: [NetworkProfile.tailnet, .slowLink])
    func twoSongsInARowJoinOnTheNextTickAlsoWhenTheNextSongIsSlow(_ profile: NetworkProfile) async throws {
        let file = await Self.loadFile()
        try await EngineTestRig.withMainRig { rig in
            let first = try await Self.song(rig, tag: 1, .home, file: file)
            let second = try await Self.song(rig, tag: 2, profile, file: file)
            let h = await Self.harness(rig, [first, second])
            let (ended, _) = await Self.playThrough(h)
            #expect(ended, "both songs played to their end: \(h.log.text)")
            #expect(h.events.failures.isEmpty, "\(h.events.failures) \(h.log.text)")
            let advances = h.events.advances
            #expect(advances.count == 2, "\(advances)")
            if advances.count == 2 {
                #expect(advances[0] != nil && advances[1] == nil, "a move to song 2, then the end: \(advances)")
            }

            let join = file.totalSamples * Self.cdTick
            let played = Self.played(h.probe)
            #expect(!played.contains(.flush), "no flush at the join: \(h.log.text)")
            let buffers = Self.segments(played).first ?? []
            #expect(EngineOutputTests.areContiguous(buffers), "\(h.log.text)")
            let songOne = buffers.filter { $0.ticks < join }
            let songTwo = buffers.filter { $0.ticks >= join }
            #expect(songOne.last?.endTicks == join)
            #expect(songTwo.first?.ticks == join, "song 2 starts on the tick after song 1's last sample")
            #expect(songTwo.last?.endTicks == 2 * join)
            #expect(Self.writtenProblem(songOne) == nil, "song 1: \(Self.writtenProblem(songOne) ?? "")")
            #expect(Self.writtenProblem(songTwo, origin: join) == nil, "song 2: \(Self.writtenProblem(songTwo, origin: join) ?? "")")
            #expect(second.server.requests.allSatisfy { $0.authorization == EngineTestRig.token })
            Self.report("join-wait", profile, seconds: h.events.waited().seconds, requests: second.server.requests.count)
            h.finish()
        }
    }

    /// The body stops at 1 s of audio (a hang, so no timer runs before the song has started)
    /// until the engine waits, then goes on by itself: the engine plays on from the next sample.
    /// A retry after the fetcher's idle timeout hangs there too, so a slow, loaded run still
    /// waits instead of skipping the stall.
    @Test(arguments: [NetworkProfile.home, .tailnet])
    func aStallThatResumesWaitsThenPlaysOnWithoutASkip(_ profile: NetworkProfile) async throws {
        let file = await Self.loadFile()
        try await EngineTestRig.withMainRig { rig in
            let song = try await Self.song(rig, tag: 1, profile.hanging(atFileByte: Self.byte(at: 1, in: file)), file: file)
            let h = await Self.harness(rig, [song])
            let clock = ScenarioClock()
            h.coordinator.play(h.tracks, startAt: 0)
            clock.start(h.engine, h.factory)
            defer { clock.stop() }
            _ = try #require(await h.events.wait(timeout: .seconds(20)) { $0 == .state(.playing) }, "\(h.log.text)")
            let afterStart = try #require(h.events.entries.firstIndex { $0.event == .state(.playing) })
            let waiting = await h.events.wait(timeout: .seconds(20), after: afterStart + 1) { $0 == .state(.waiting) }
            #expect(waiting != nil, "the stopped body is a wait: \(h.events.states) \(h.log.text)")
            let mark = h.events.entries.count
            let resumed = ContinuousClock.now
            song.server.endHangs(cutting: false)
            let again = await h.events.wait(timeout: .seconds(20), after: mark) { $0 == .state(.playing) }
            #expect(again != nil, "playing again: \(h.events.states) \(h.log.text)")
            let ended = await h.events.wait(timeout: .seconds(20)) { $0 == .advanced(to: nil) } != nil
            clock.stop()
            #expect(ended, "\(h.log.text)")
            #expect(h.events.failures.isEmpty, "\(h.events.failures) \(h.log.text)")
            Self.expectPlayedWhole(h, clock, file: file)
            // From the bytes going on to playing again (the engine's resume: 2 s of audio arrived).
            Self.report("stall-resume", profile, seconds: ((again?.at ?? resumed) - resumed).timeInterval, requests: song.server.requests.count)
            h.finish()
        }
    }

    /// The connection drops at 1.5 s of audio, once the song has started and the fetcher has
    /// every byte before the drop: the fetcher retries from there, never from 0, and the song
    /// plays on without a skip or a failure. The body hangs at the byte first and the hang ends
    /// with a cut only then: a plain cut there let `URLSession` lose bytes before it under load,
    /// which moved the drop back into the song's open (where a network error fails the song, by
    /// the engine's design) and made the retry start before the cut.
    @Test(arguments: [NetworkProfile.home, .tailnet])
    func aDroppedConnectionIsRetriedFromTheCutWithoutASkip(_ profile: NetworkProfile) async throws {
        let file = await Self.loadFile()
        let cut = Self.byte(at: 1.5, in: file)
        try await EngineTestRig.withMainRig { rig in
            let song = try await Self.song(rig, tag: 1, profile.hanging(atFileByte: cut), file: file)
            let h = await Self.harness(rig, [song])
            let clock = ScenarioClock()
            h.coordinator.play(h.tracks, startAt: 0)
            clock.start(h.engine, h.factory)
            defer { clock.stop() }
            let fetcher = try #require(await Self.fetcher(h), "\(h.log.text)")
            _ = try #require(await h.events.wait(timeout: .seconds(20)) { $0 == .state(.playing) }, "\(h.log.text)")
            let audio = Int64(file.audioStart)..<Int64(cut)
            #expect(await Self.waitUntil(timeout: .seconds(20)) { await Self.holds(fetcher, audio) }, "\(h.log.text)")
            let before = song.server.requests.count
            let dropped = ContinuousClock.now
            song.server.endHangs(cutting: true)
            let ended = await h.events.wait(timeout: .seconds(20)) { $0 == .advanced(to: nil) } != nil
            clock.stop()
            let seconds = (ContinuousClock.now - dropped).timeInterval
            #expect(ended, "\(h.log.text)")
            #expect(h.events.failures.isEmpty, "a retried drop isn't a failure: \(h.events.failures) \(h.log.text)")
            let requests = song.server.requests
            let ranges = requests.map { $0.range ?? "none" }
            #expect(requests.prefix(before).contains { $0.bodyStart < cut && $0.bodyStart + $0.bodyBytesSent == cut }, "a body reached the drop: \(ranges)")
            #expect(requests.dropFirst(before).first?.range?.hasPrefix("bytes=\(cut)-") == true, "retried from the cut: \(ranges)")
            #expect(!requests.dropFirst().contains { $0.range?.hasPrefix("bytes=0-") == true }, "never from 0 again: \(ranges)")
            Self.expectPlayedWhole(h, clock, file: file)
            // The drop to the end (the clock plays 5 song seconds a second), and the waits.
            Self.report("drop-to-end", profile, seconds: seconds, requests: requests.count - before)
            Self.report("drop-waited", profile, seconds: h.events.waited().seconds, requests: requests.count)
            h.finish()
        }
    }

    /// Found by the loaded runs of the drop test above (Phase 35, increment 1a; fixed in
    /// increment 2): a network error while the song opens (the header walk's read after the
    /// picture) fails the song with `.network`, which is the engine's design, and the engine keeps
    /// the song's fetcher for the reload; the output used to close that fetcher already (it let a
    /// song that failed to open go), so the coordinator's reload adopted a closed fetcher and
    /// failed at once with `.cancelled`, which the coordinator got as `.other`. Here the drop is
    /// made inside the walk's read on purpose: request 1 stops at 100,000 bytes, before the
    /// picture ends, so the walk's read after the picture is request 2, at the audio's first byte; that body hangs one
    /// byte in, then the connection drops. Once fixed, the reload goes on from the kept bytes.
    @Test func aNetworkErrorWhileTheSongOpensIsReloadedWithoutACancelledFailure() async throws {
        let file = await Self.loadFile()
        let drop = file.audioStart + 1
        try await EngineTestRig.withMainRig { rig in
            let song = try await Self.song(rig, tag: 1, NetworkProfile.home.hanging(atFileByte: drop), file: file)
            song.server.answerNext(.stallAfter(bodyBytes: 100_000))
            let h = await Self.harness(rig, [song])
            h.coordinator.play(h.tracks, startAt: 0)
            let waits = await Self.waitUntil(timeout: .seconds(10)) {
                song.server.requests.count >= 2 && song.server.hungBodies > 0
            }
            let walk = song.server.requests.dropFirst().first
            #expect(waits && walk?.bodyStart == file.audioStart, "the walk's own request hangs: \(song.server.requests.map { $0.range ?? "none" }) \(h.log.text)")
            song.server.endHangs(cutting: true)
            let playing = await h.events.wait(timeout: .seconds(10)) { $0 == .state(.playing) }
            #expect(playing != nil, "the reload plays: \(h.log.text)")
            let failed = h.events.entries.first { if case .failed = $0.event { true } else { false } }
            #expect(h.events.failures.first == .network, "the open's network error: \(h.events.failures)")
            let afterFailure = song.server.requests.dropFirst(failed?.requests[0] ?? 0).map { $0.range ?? "none" }
            let failures = h.events.failures
            let log = h.log
            #expect(failures.allSatisfy { $0 == .network },
                    "the reload after a network error in the open adopted the fetcher the output had closed and failed `.cancelled` (`.other`): \(failures)\n\(log.text)")
            #expect(log.index(of: "failed: cancelled") == nil)
            #expect(log.index(of: "fetch adopted the same source with") != nil, "the reload goes on from the kept bytes")
            #expect(!afterFailure.contains { $0.hasPrefix("bytes=0-") }, "no request from 0 after the failure: \(afterFailure)")
            h.finish()
        }
    }

    /// Phase 34's run 2 for 6 s (30 s on the iPhone), with the coordinator's stall timeout at the
    /// scale too: whatever happens is a wait or a failure with a reason (`.network`), never a
    /// skip, a move to another song or an end.
    @Test func aNearlyStalledLinkWaitsOrFailsWithAReasonButNeverSkipsOrEnds() async throws {
        let file = await Self.loadFile()
        let profile = NetworkProfile.nearlyStalled
        try await EngineTestRig.withMainRig { rig in
            let song = try await Self.song(rig, tag: 1, profile, file: file)
            let h = await Self.harness(rig, [song], policy: NetworkProfile.recoveryPolicy(scalesStallTimeout: true))
            let clock = ScenarioClock()
            let began = ContinuousClock.now
            h.coordinator.play(h.tracks, startAt: 0)
            clock.start(h.engine, h.factory)
            try await Task.sleep(for: .seconds(6))
            clock.stop()

            #expect(h.events.advances.isEmpty, "no end and no move: \(h.events.advances)")
            #expect(h.events.failures.allSatisfy { $0 == .network }, "\(h.events.failures) \(h.log.text)")
            #expect(h.coordinator.current?.track.id == h.tracks[0].id)
            // Not vacuous: the coordinator still means to play the song, or gave up with the
            // network's reason; a pause or an empty player without one would be a silent stop.
            let status = h.coordinator.status
            let stillPlaying: Bool = switch status {
            case .loading, .buffering, .playing, .recovering: true
            case .failed(let failure): failure == .network
            case .idle, .paused, .waitingForNetwork: false
            }
            #expect(stillPlaying, "the coordinator's state at the end: \(status) \(h.log.text)")
            #expect(h.coordinator.wantsToPlay || status == .failed(.network), "\(status)")
            for segment in Self.segments(h.probe.entries) {
                #expect(Self.writtenProblem(segment) == nil, "\(Self.writtenProblem(segment) ?? "")")
            }
            let coverage = clock.coverage
            #expect(coverage.count <= 1 && (coverage.first?.lowerBound ?? 0) == 0, "no sample skipped: \(coverage)")
            if let start = h.events.entries.first(where: { $0.event == .state(.playing) }) {
                Self.report("nearly-stalled-start", profile, seconds: (start.at - began).timeInterval, requests: start.requests[0])
            }
            let played = Double(coverage.first?.count ?? 0) / Double(EngineTime.ticksPerSecond)
            Self.report("nearly-stalled-waited", profile, seconds: h.events.waited().seconds, requests: song.server.requests.count)
            Self.report("nearly-stalled-played", profile, seconds: played, requests: song.server.requests.count)
            h.finish()
        }
    }
}

/// The engine's events as the coordinator gets them (the coordinator's own handler still gets
/// each one), with when they came and every server's request count at that moment.
@MainActor
final class ScenarioEvents {
    struct Entry {
        let at: ContinuousClock.Instant
        let event: PlayerEngineEvent
        /// Each server's requests so far, in the order the servers were given.
        let requests: [Int]
    }

    private(set) var entries: [Entry] = []
    private let servers: [RangeTestServer]

    init(_ engine: OwnPlayerEngine, servers: [RangeTestServer]) {
        self.servers = servers
        let forward = engine.onEvent
        engine.onEvent = { [weak self] event in
            self?.record(event)
            forward?(event)
        }
    }

    private func record(_ event: PlayerEngineEvent) {
        entries.append(Entry(at: .now, event: event, requests: servers.map { $0.requests.count }))
    }

    var states: [PlayerEngineState] { entries.compactMap { if case .state(let state) = $0.event { state } else { nil } } }
    var advances: [UUID?] { entries.compactMap { if case .advanced(let id) = $0.event { .some(id) } else { nil } } }
    var failures: [PlaybackFailure] { entries.compactMap { if case .failed(_, let failure) = $0.event { failure } else { nil } } }
    var readyIDs: [UUID] { entries.compactMap { if case .ready(let id, _) = $0.event { id } else { nil } } }

    /// The first event after the first `index` that matches, waiting up to `timeout`.
    func wait(timeout: Duration, after index: Int = 0, _ match: (PlayerEngineEvent) -> Bool) async -> Entry? {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let entry = entries.dropFirst(index).first(where: { match($0.event) }) { return entry }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The waits after the first `.playing`: each `.waiting` to the next `.playing` (one still
    /// open counts up to now), and their seconds together.
    func waited() -> (count: Int, seconds: Double) {
        var count = 0
        var seconds = 0.0
        var since: ContinuousClock.Instant?
        var played = false
        for entry in entries {
            guard case .state(let state) = entry.event else { continue }
            if state == .playing {
                if let start = since { seconds += (entry.at - start).timeInterval }
                since = nil
                played = true
            } else if state == .waiting, played, since == nil {
                since = entry.at
                count += 1
            }
        }
        if let since { seconds += (ContinuousClock.now - since).timeInterval }
        return (count, seconds)
    }
}

/// Plays the fake renderer's clock like a renderer that plays `speed` song seconds per wall
/// second while its rate is above 0, never past the end of what it holds (a renderer plays only
/// what was enqueued), and looks again after each move. It moves by the time that really passed,
/// so a late timer on a loaded Mac makes bigger steps, not a slower song. Keeps the tick ranges
/// it ran through.
@MainActor
final class ScenarioClock {
    private var task: Task<Void, Never>?
    private(set) var played: [Range<Int64>] = []

    func start(_ engine: OwnPlayerEngine, _ factory: EngineRendererFactory, speed: Double = 1 / NetworkProfile.timeScale) {
        task = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
                let now = ContinuousClock.now
                let wall = (now - last).timeInterval
                last = now
                guard let self, let probe = factory.probes.last else { continue }
                guard probe.rate > 0 else { continue }
                let from = probe.clock
                let end = probe.enqueued.last?.endTicks ?? from
                let to = min(from + Int64(wall * speed * Double(EngineTime.ticksPerSecond)), end)
                if to > from {
                    probe.setClock(to)
                    self.played.append(from..<to)
                }
                await engine.output?.lookAgain()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// The ranges played, merged where they touch or overlap: one range from 0 when nothing was
    /// skipped (a part played twice after a reload is no skip).
    var coverage: [Range<Int64>] {
        var merged: [Range<Int64>] = []
        for range in played.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}
