import Foundation
@testable import JellyfinMusicCore
import Testing

/// What the engine says to the coordinator, in order.
@MainActor
final class PlayerEventRecorder {
    private(set) var events: [PlayerEngineEvent] = []

    func attach(_ engine: any PlayerEngine) {
        engine.onEvent = { [weak self] in self?.events.append($0) }
    }

    var states: [PlayerEngineState] {
        events.compactMap { if case .state(let state) = $0 { state } else { nil } }
    }

    func times(of id: UUID, after index: Int = 0) -> [Double] {
        events.dropFirst(index).compactMap { if case .time(id, let seconds) = $0 { seconds } else { nil } }
    }

    func index(of event: PlayerEngineEvent, after start: Int = 0) -> Int? {
        events.indices.dropFirst(start).first { events[$0] == event }
    }

    func count(of event: PlayerEngineEvent) -> Int { events.filter { $0 == event }.count }

    var advances: [UUID?] {
        events.compactMap { if case .advanced(let id) = $0 { .some(id) } else { nil } }
    }

    var failures: [PlayerEngineEvent] {
        events.filter { if case .failed = $0 { true } else { false } }
    }
}

/// `OwnPlayerEngine` against loopback servers with generated FLAC files and fake renderers
/// whose clock moves only when a test moves it. The list of `docs/research/ENGINE_PARITY.md` § 9
/// item by item, the identity rules of `setItems`, the failures, and the real coordinator
/// driving the engine. Every wait is on a condition and gives up after 5 s. One test at a time:
/// they all run on the main actor, where the coordinator's tests time their stall watch.
@MainActor
@Suite("Own player engine", .serialized)
struct OwnPlayerEngineTests {
    static let cdTick = EngineOutputTests.cdTick
    static let highTick = EngineOutputTests.highTick

    struct Harness {
        let engine: OwnPlayerEngine
        let factory: EngineRendererFactory
        let recorder = PlayerEventRecorder()
        var probe: EngineRendererProbe { factory.probes.last ?? EngineRendererProbe() }

        /// The output's snapshot once every command sent has reached it.
        func snapshot() async -> EngineOutput.Snapshot? {
            await engine.commandsDone()
            return await engine.output?.snapshot()
        }
    }

    /// The fake's clock moves only when a test moves it: the watchdog waits a minute unless a
    /// test of it says otherwise.
    static func harness(
        _ rig: EngineTestRig, options: EngineOptions = EngineOptions(muted: true, maximumAhead: 10),
        poll: Duration = .milliseconds(50), stuckClockLimit: Duration = .seconds(60),
        activateSession: (@MainActor () async -> Bool)? = nil
    ) -> Harness {
        let factory = EngineRendererFactory()
        let engine = OwnPlayerEngine(
            cacheFolder: rig.folder.appending(path: "own", directoryHint: .isDirectory),
            fetcherOptions: EngineTestRig.fetcherOptions(), timePoll: poll, stuckClockLimit: stuckClockLimit,
            activateSession: activateSession, log: rig.engineLog.sink
        ) {
            EngineOutput(options: options, log: nil) { factory.make() }
        }
        let harness = Harness(engine: engine, factory: factory)
        harness.recorder.attach(engine)
        return harness
    }

    static func spec(_ source: StreamSource, at start: Double = 0) -> PlayerItemSpec {
        PlayerItemSpec(entryID: UUID(), source: source, volume: 1, startPosition: start)
    }

    static func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// The event log's lines so far (numbers, enum words and item tags only: no address).
    static func logLines(_ log: PlaybackEventLog) throws -> [String] {
        log.flush()
        let lines = try String(contentsOf: log.fileURL, encoding: .utf8).split(separator: "\n").map(String.init)
        for line in lines {
            #expect(!line.contains("http") && !line.contains("127.0.0.1") && !line.contains("Token"), "\(line)")
        }
        return lines
    }

    /// Loaded off the main actor: the first load computes every sample of every reference file,
    /// which would hold up the main actor (and the coordinator tests' timing) for a while.
    static var cd: FLACFixture { get async throws { try await Task.detached { try FLACFixture.shared(FLACFixture.cdName) }.value } }
    static var high: FLACFixture { get async throws { try await Task.detached { try FLACFixture.shared(FLACFixture.highResolutionName) }.value } }

    // MARK: - § 9: states, events, times

    @Test func aLoadSaysWaitingFirstThenReadyThenPlayingAndNothingInsideACommand() async throws {
        let fixture = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, _) = try await rig.source(fixture.data)
            let h = Self.harness(rig)
            let a = Self.spec(source)
            h.engine.play()
            #expect(h.recorder.events.isEmpty)
            h.engine.setItems([a])
            #expect(h.recorder.events.isEmpty, "nothing inside a command")
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })

            let events = h.recorder.events
            #expect(events.first == .state(.waiting), "from the first moment of the open")
            let ready = try #require(h.recorder.index(of: .ready(a.id, duration: 2)))
            let playing = try #require(h.recorder.index(of: .state(.playing)))
            #expect(ready < playing)
            #expect(!h.recorder.states.contains(.paused))
            #expect(h.recorder.failures.isEmpty)
            #expect(await Self.waitUntil { h.engine.lastDataAt != nil }, "the poll keeps the fetcher's last data")
            h.engine.setItems([])
        }
    }

    @Test func timesAreInSongTimeSeveralTimesASecondWhilePlaying() async throws {
        let fixture = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, _) = try await rig.source(fixture.data)
            let h = Self.harness(rig)
            let a = Self.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            h.probe.setClock(22_050 * Self.cdTick)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains(0.5) })
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).count >= 3 })
            #expect(OwnPlayerEngine.defaultTimePoll <= .milliseconds(500), "at least twice a second")
            h.engine.setItems([])
        }
    }

    @Test func pauseSaysNothingAndPlayAfterItSaysPlayingAgain() async throws {
        let fixture = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, _) = try await rig.source(fixture.data)
            let h = Self.harness(rig)
            let a = Self.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })

            let before = h.recorder.events.count
            h.engine.pause()
            #expect(h.recorder.events.count == before)
            #expect(await Self.waitUntil { h.probe.rate == 0 })
            let paused = h.recorder.events.count
            h.engine.play()
            #expect(h.recorder.events.count == paused, "nothing inside a command")
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: paused) != nil })
            #expect(h.probe.rate == 1)
            #expect(!h.recorder.states.contains(.paused), "only the system's pauses, which the app reports itself")
            h.engine.setItems([])
        }
    }

    @Test func aStartPositionPlaysNothingFromZeroAndNoTimeComesBeforeIt() async throws {
        let fixture = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, _) = try await rig.source(fixture.data)
            let h = Self.harness(rig)
            let a = Self.spec(source, at: 1)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { !h.recorder.times(of: a.id).isEmpty })
            #expect(h.probe.buffers.first?.ticks == 44_100 * Self.cdTick, "the first buffer ever enqueued")
            let times = h.recorder.times(of: a.id)
            #expect(times.first == 1)
            #expect(times.allSatisfy { $0 >= 1 })
            h.engine.setItems([])
        }
    }

    @Test func aSeekReturnsOnlyWhenTheTimesShowTheNewPosition() async throws {
        let fixture = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, _) = try await rig.source(fixture.data)
            let h = Self.harness(rig)
            #expect(await h.engine.seek(to: 1) == false, "nothing open")
            let a = Self.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            h.probe.setClock(11_025 * Self.cdTick)
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains(0.25) })

            #expect(await h.engine.seek(to: 1.2))
            let returned = h.recorder.events.count
            #expect(await Self.waitUntil { !h.recorder.times(of: a.id, after: returned).isEmpty })
            let after = h.recorder.times(of: a.id, after: returned)
            #expect(after.first == 1.2)
            #expect(after.allSatisfy { $0 >= 1.2 })
            #expect(h.recorder.index(of: .state(.playing), after: returned) != nil || h.probe.rate == 1)
            h.engine.setItems([])
        }
    }

    @Test func aStallSaysWaitingWhileItWantsToPlay() async throws {
        let file = await Task.detached { EngineOutputTests.longFile() }.value
        try await EngineTestRig.withMainRig { rig in
            // 100 kB/s, slower than the song (about 176 kB/s).
            let (source, server) = try await rig.source(file.data)
            server.setPace(RangeTestServer.Pace(chunk: 1_024, interval: .milliseconds(10)))
            let h = Self.harness(rig)
            let a = Self.spec(source)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            let playing = try #require(h.recorder.index(of: .state(.playing)))
            // The clock at the end of what is enqueued while the next bytes are slow to come.
            h.probe.setClock(h.probe.buffers.last?.endTicks ?? 0)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.waiting), after: playing) != nil })
            #expect(h.recorder.advances.isEmpty, "a stall isn't an end")
            server.setPace(nil)
            #expect(await Self.waitUntil { h.recorder.states.last == .playing }, "playing again once the bytes came")
            h.engine.setItems([])
        }
    }

    // MARK: - § 9: the identity rules of setItems

    @Test func setItemsKeepsAnItemMovesOnToTheNextWithoutAdvancedReplacesTheTailAndEmpties() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let c = Self.spec(try await rig.source(cd.data, tag: 3).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await Self.waitUntil { h.recorder.index(of: .ready(b.id, duration: 1)) != nil }, "the next opens once the current started")

            // The same items: kept, nothing reopened, nothing said.
            let flushes = h.probe.flushCount
            let said = h.recorder.events.count
            h.engine.setItems([a, b])
            #expect(h.recorder.events.count == said)
            let tagA = try #require(h.engine.song(for: a.id)?.tag)
            let songB = try #require(h.engine.song(for: b.id))
            #expect(await h.snapshot()?.song == tagA)
            #expect(h.probe.flushCount == flushes)

            // The tail replaced: B let go (its fetcher closed), C follows. B had been joined in the
            // feed already (all of it enqueued after A's end): C's audio replaces it there.
            let join = cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == join + high.totalSamples * Self.highTick })
            let before = h.recorder.events.count
            h.engine.setItems([a, c])
            #expect(h.recorder.events.count == before)
            let tagC = try #require(h.engine.song(for: c.id)?.tag)
            #expect(tagC != tagA && tagC != songB.tag)
            #expect(await h.snapshot()?.nextSong == tagC)
            #expect(await EngineOutputTests.closed(songB.fetcher))
            #expect(h.engine.song(for: b.id) == nil)
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == 2 * join })
            #expect(h.probe.enqueued.allSatisfy { $0.sampleRate == 44_100 }, "A then C, nothing of B")
            #expect(h.recorder.advances.isEmpty && h.recorder.failures.isEmpty)

            // The coordinator moves on to the next item: no `.advanced`, C plays from its start.
            let moved = h.recorder.events.count
            h.engine.setItems([c])
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: moved) != nil })
            #expect(h.recorder.advances.isEmpty)
            #expect(await h.snapshot()?.song == tagC)
            #expect(h.probe.buffersSinceFlush.first?.ticks == 0)

            // Empty: stops at once and lets everything go.
            let songC = try #require(h.engine.song(for: c.id))
            let emptied = h.recorder.events.count
            h.engine.setItems([])
            #expect(await h.snapshot()?.state == .idle)
            #expect(h.probe.rate == 0)
            #expect(await EngineOutputTests.closed(songC.fetcher))
            #expect(h.recorder.events.count == emptied)
            #expect(h.engine.lastDataAt == nil)
        }
    }

    @Test func repeatOneGivesEachItemATagOfItsOwn() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, _) = try await rig.source(cd.data)
            let h = Self.harness(rig)
            let first = Self.spec(source)
            let again = Self.spec(source)
            h.engine.setItems([first, again])
            let one = try #require(h.engine.song(for: first.id))
            let two = try #require(h.engine.song(for: again.id))
            #expect(one.tag != two.tag)
            #expect(one.fetcher !== two.fetcher)
            h.engine.setItems([])
        }
    }

    // MARK: - § 9: a gapless join and a real end

    @Test func aJoinIsAdvancedWithTheJoinedSongsTimesAndTheEndComesOnlyAtTheRealEnd() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let h = Self.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([a, b])
            let join = cd.totalSamples * Self.cdTick
            let end = join + high.totalSamples * Self.highTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end }, "both songs enqueued")
            h.probe.setClock(join - Self.cdTick)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.times(of: a.id).contains { $0 > 1.99 } })
            #expect(h.recorder.advances.isEmpty, "no end before the real end")

            h.probe.setClock(join + 9_600 * Self.highTick)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [b.id] })
            #expect(await Self.waitUntil { h.recorder.times(of: b.id).contains(0.1) }, "the joined song's own time")
            #expect(h.recorder.events.contains(.ready(b.id, duration: 1)))
            // The coordinator's window after the move: B kept, nothing said.
            let said = h.recorder.advances.count
            h.engine.setItems([b])
            await h.engine.commandsDone()
            #expect(h.recorder.advances.count == said)

            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [b.id, nil] })
            #expect(h.recorder.failures.isEmpty)
            #expect(await h.snapshot()?.state == .idle, "emptied after the end")

            let lines = try Self.logLines(log)
            let tagA = PlaybackEventLog.tag(a.id)
            let tagB = PlaybackEventLog.tag(b.id)
            #expect(lines.contains { $0.contains("item \(tagA) open at 0.0, next item \(tagB)") })
            #expect(lines.contains { $0.contains("item \(tagA) started (load)") && $0.contains("requests") })
            #expect(lines.contains { $0.contains("item \(tagB) joined at tick \(join)") })
            #expect(lines.contains { $0.contains("item \(tagB) ended") })
        }
    }

    // MARK: - The source line (C8)

    /// Each item the engine opens, current or next, logs its source's kind and container in the
    /// format `scripts/pass_lines.py` reads, before the open's own line.
    @Test func eachItemLogsItsSourceKindAndContainer() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(cd.data, tag: 2).source)
            let h = Self.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([a, b])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            h.engine.setItems([])
            await h.engine.commandsDone()

            let lines = try Self.logLines(log)
            let tagA = PlaybackEventLog.tag(a.id)
            let tagB = PlaybackEventLog.tag(b.id)
            let sourceA = lines.firstIndex { $0.hasSuffix(" own engine: item \(tagA) source direct flac") }
            let sourceB = lines.firstIndex { $0.hasSuffix(" own engine: item \(tagB) source direct flac") }
            let openA = lines.firstIndex { $0.contains("own engine: item \(tagA) open at 0.0") }
            #expect(sourceA != nil, "\(lines)")
            #expect(sourceB != nil, "\(lines)")
            #expect(openA != nil, "\(lines)")
            if let sourceA, let openA { #expect(sourceA < openA) }
            #expect(lines.filter { $0.contains(" source direct ") }.count == 2, "one line per item")
        }
    }

    @Test func theSourceWordsAreFixedWords() throws {
        let url = try #require(URL(string: "https://example.invalid/Audio/x/stream"))
        func words(_ delivery: StreamDelivery, _ container: String?) -> String {
            OwnPlayerEngine.sourceWords(StreamSource(trackID: "t", url: url, delivery: delivery, container: container))
        }
        #expect(words(.direct, "flac") == "direct flac")
        #expect(words(.direct, "MP3") == "direct mp3")
        for container in ["m4a", "m4b", "mp4", "mov", "aac", "wav", "aif", "aiff", "caf"] {
            #expect(words(.direct, container) == "direct \(container)")
        }
        #expect(words(.direct, "ogg") == "direct other")
        #expect(words(.direct, "a b") == "direct other", "never text from the server")
        #expect(words(.direct, nil) == "direct none")
        #expect(words(.transcode(startSeconds: 12), nil) == "transcode none")
        // A local file has no container (C4): its word is its extension, one the downloads use.
        #expect(words(.local, nil) == "local other", "no extension")
        func local(_ name: String) -> String {
            OwnPlayerEngine.sourceWords(StreamSource(trackID: "t", url: URL(filePath: "/tmp/\(name)"), delivery: .local))
        }
        for ext in ["flac", "mp3", "m4a", "wav", "aiff", "caf", "aac"] {
            #expect(local("0123456789abcdef.\(ext)") == "local \(ext)")
        }
        #expect(local("a.CAF") == "local caf")
        #expect(local("a.ogg") == "local other")
        #expect(local("a.aif") == "local other", "not an extension the downloads use")
        #expect(local("a") == "local other")
    }

    // MARK: - The moment between the output's join and the engine seeing it

    /// The output joined B (its clock is in B) before the engine has seen it; the coordinator then
    /// replaces B with C. The output refuses (`replaceNext(_:after:)`), and when the join reaches
    /// the engine it plays C, which the coordinator asked for, reporting the move to it.
    @Test func aQueueEditJustAfterAJoinPlaysTheNewNextAndSaysSo() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let c = Self.spec(try await rig.source(cd.data, tag: 3).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a, b])
            let join = cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == join + high.totalSamples * Self.highTick })

            // The clock goes into B; nobody has looked yet.
            h.probe.setClock(join + 9_600 * Self.highTick)
            h.engine.setItems([a, c])
            await h.engine.commandsDone()
            #expect(h.probe.partialFlushes.isEmpty, "refused: the clock isn't in A any more")
            #expect(h.recorder.advances.isEmpty)

            let moved = h.recorder.events.count
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [c.id] })
            let tagC = try #require(h.engine.song(for: c.id)?.tag)
            #expect(await Self.waitUntil { h.recorder.index(of: .state(.playing), after: moved) != nil })
            #expect(await h.snapshot()?.song == tagC)
            #expect(h.probe.enqueued.first?.ticks == 0 && h.probe.enqueued.allSatisfy { $0.sampleRate == 44_100 })
            #expect(await Self.waitUntil { !h.recorder.times(of: c.id).isEmpty })
            #expect(h.recorder.times(of: b.id).isEmpty, "no time of the replaced song")
            h.engine.setItems([])
        }
    }

    /// The same moment, with B still among the coordinator's items: that is the move.
    @Test func aJoinedSongStillAmongTheItemsIsTheMove() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let c = Self.spec(try await rig.source(cd.data, tag: 3).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a, b])
            let join = cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == join + high.totalSamples * Self.highTick })
            h.probe.setClock(join + 9_600 * Self.highTick)
            h.engine.setItems([a, c, b])
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [b.id] })
            #expect(await Self.waitUntil { h.recorder.times(of: b.id).contains(0.1) })
            #expect(h.recorder.states.last == .playing)
            // C, refused after A (the clock was in B), was given again after B: the window that
            // keeps it has it there.
            h.engine.setItems([b, c])
            #expect(await h.snapshot()?.nextSong == h.engine.song(for: c.id)?.tag)
            h.engine.setItems([])
        }
    }

    /// The same moment, the output having played B to its end: C plays, as the move from A.
    @Test func aQueueEditAfterTheReplacedSongEndedPlaysTheNewNext() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let c = Self.spec(try await rig.source(cd.data, tag: 3).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a, b])
            let end = cd.totalSamples * Self.cdTick + high.totalSamples * Self.highTick
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == end })
            h.probe.setClock(end)
            h.engine.setItems([a, c])
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [c.id] })
            #expect(await Self.waitUntil { !h.recorder.times(of: c.id).isEmpty })
            #expect(h.recorder.failures.isEmpty)
            h.engine.setItems([])
        }
    }

    /// A seek in that moment would move B to A's position: it is refused, and the join follows.
    @Test func aSeekJustAfterAJoinIsRefused() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let b = Self.spec(try await rig.source(high.data, tag: 2).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a, b])
            let join = cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == join + high.totalSamples * Self.highTick })
            h.probe.setClock(join + 9_600 * Self.highTick)
            let flushes = h.probe.flushCount
            #expect(await h.engine.seek(to: 0.5) == false)
            #expect(h.probe.flushCount == flushes)
            // No start follows the refused seek: the `.waiting` it said is answered at once.
            #expect(await Self.waitUntil { h.recorder.states.last == .playing })
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [b.id] })
            #expect(await Self.waitUntil { h.recorder.times(of: b.id).contains(0.1) })
            #expect(h.recorder.states.last == .playing)
            h.engine.setItems([])
        }
    }

    /// The same through the coordinator: it doesn't stay on "buffering" while B plays.
    @Test func theCoordinatorPlaysOnAfterASeekRefusedJustAfterAJoin() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let first = try await rig.source(cd.data, tag: 1).source
            let second = try await rig.source(high.data, tag: 2).source
            let sources = LoopbackSources(urls: [tracks[0].id: first.url, tracks[1].id: second.url])
            let h = Self.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store)
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            #expect(await Self.waitUntil { coordinator.status == .playing })
            let join = cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.enqueued.last?.endTicks == join + high.totalSamples * Self.highTick })

            h.probe.setClock(join + 9_600 * Self.highTick)
            let flushes = h.probe.flushCount
            coordinator.seek(to: 0.5)
            // The first wait lets the coordinator's seek task send its seek; the second waits for it.
            await h.engine.commandsDone()
            await h.engine.commandsDone()
            #expect(h.probe.flushCount == flushes, "refused: nothing flushed")
            #expect(await Self.waitUntil { coordinator.status == .playing }, "the refused seek's wait was answered")
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { coordinator.current?.track.id == tracks[1].id })
            #expect(await Self.waitUntil { coordinator.elapsed == 0.1 })
            #expect(coordinator.status == .playing)
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    // MARK: - § 9: failures

    @Test func engineFailuresMapToTheCoordinatorsOnPurpose() {
        let map = OwnPlayerEngine.playbackFailure
        #expect(map(.playback(.network)) == .network)
        #expect(map(.playback(.sessionExpired)) == .sessionExpired)
        #expect(map(.playback(.server)) == .server)
        #expect(map(.reader(.notFLAC)) == .unsupportedFormat)
        #expect(map(.decoder(.decodeFailed(-50))) == .unsupportedFormat)
        #expect(map(.unreadable(.pcm, .notThisFormat)) == .unsupportedFormat)
        #expect(map(.unreadable(.pcm, .damagedHeader)) == .unsupportedFormat)
        #expect(map(.unreadable(.pcm, .unsupportedEncoding)) == .unsupportedFormat)
        #expect(map(.unreadable(.pcm, .truncated)) == .unsupportedFormat)
        #expect(map(.unreadable(.pcm, .noAudio)) == .unsupportedFormat)
        #expect(map(.unsupportedSampleRate(7)) == .unsupportedFormat)
        #expect(map(.unknownLength) == .server)
        #expect(map(.frameOutOfOrder(expected: 1, found: 2)) == .other)
        #expect(map(.output(-1)) == .other)
        #expect(map(.renderer(code: -1)) == .other)
        #expect(map(.cancelled) == .other)
        #expect(map(.fetcherInUse) == .other)
        #expect(map(.inconsistent(.bufferOutOfPlace)) == .other)
    }

    @Test func aFileThatIsNotFLACFailsOnceAsUnsupportedAndTheEngineIsEmptyAfter() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let bad = Self.spec(try await rig.source(Data(repeating: 0x41, count: 20_000), tag: 1).source)
            let good = Self.spec(try await rig.source(cd.data, tag: 2).source)
            let h = Self.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([bad])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            #expect(h.recorder.failures == [.failed(bad.id, .unsupportedFormat)])
            #expect(try Self.logLines(log).contains { $0.contains("item \(PlaybackEventLog.tag(bad.id)) failed: reader(") })
            #expect(h.engine.song(for: bad.id) == nil, "emptied before it said so")
            #expect(!h.recorder.states.contains(.playing))

            // The coordinator opens the next thing and says Play (a failure ends the engine's
            // wish to play, as an end does): it plays.
            h.engine.setItems([good])
            h.engine.play()
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            #expect(h.recorder.failures.count == 1, "once per item")
            h.engine.setItems([])
        }
    }

    @Test func aMissingFileIsAServerFailure() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let (source, server) = try await rig.source(cd.data)
            server.answerAll(.notFound)
            let gone = Self.spec(source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([gone])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            #expect(h.recorder.failures == [.failed(gone.id, .server)])
        }
    }

    @Test func aNextSongThatFailsIsDroppedAndTheCurrentPlaysToItsEnd() async throws {
        let cd = try await Self.cd
        try await EngineTestRig.withMainRig { rig in
            let a = Self.spec(try await rig.source(cd.data, tag: 1).source)
            let bad = Self.spec(try await rig.source(Data(repeating: 0x41, count: 20_000), tag: 2).source)
            let h = Self.harness(rig)
            h.engine.play()
            h.engine.setItems([a, bad])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            #expect(h.recorder.failures == [.failed(bad.id, .unsupportedFormat)])
            #expect(h.engine.song(for: bad.id) == nil)
            #expect(h.engine.song(for: a.id) != nil)

            let end = cd.totalSamples * Self.cdTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end })
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [nil] })
            #expect(h.recorder.failures.count == 1)
        }
    }

    // MARK: - The coordinator driving the engine

    @MainActor
    final class LoopbackSources: PlaybackSourceProvider {
        let urls: [String: URL]
        init(urls: [String: URL]) { self.urls = urls }

        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient {
            LoopbackClient(urls: urls)
        }
    }

    struct LoopbackClient: StreamClient {
        let urls: [String: URL]
        var serverID: String? { "server" }

        func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
            guard let url = urls[track.id], !forceTranscode else { throw PlaybackFailure.server }
            return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token], delivery: .direct,
                                container: track.container)
        }
    }

    @Test func theCoordinatorPlaysTwoSongsGaplesslyThroughTheEngineAndPausesAndPlays() async throws {
        let cd = try await Self.cd
        let high = try await Self.high
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let first = try await rig.source(cd.data, tag: 1).source
            let second = try await rig.source(high.data, tag: 2).source
            let sources = LoopbackSources(urls: [tracks[0].id: first.url, tracks[1].id: second.url])
            let h = Self.harness(rig)
            let store = PlaybackStateStore(baseDirectory: rig.folder.appending(path: "state", directoryHint: .isDirectory))
            let coordinator = PlaybackCoordinator(engine: h.engine, sources: sources, store: store)
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            #expect(await Self.waitUntil { coordinator.status == .playing })
            #expect(coordinator.current?.track.id == tracks[0].id)
            #expect(coordinator.delivery == .direct)

            // Both songs enqueued back to back; the clock moves into the second.
            let join = cd.totalSamples * Self.cdTick
            let end = join + high.totalSamples * Self.highTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end }, "the second song was given at once")
            #expect(EngineOutputTests.areContiguous(h.probe.buffersSinceFlush))
            h.probe.setClock(join + 48_000 * Self.highTick)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { coordinator.current?.track.id == tracks[1].id })
            #expect(await Self.waitUntil { coordinator.elapsed == 0.5 })
            #expect(coordinator.status == .playing)
            #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(h.probe), "no flush at the join")

            coordinator.pause()
            #expect(await Self.waitUntil { h.probe.rate == 0 })
            #expect(coordinator.status == .paused)
            coordinator.play()
            #expect(await Self.waitUntil { h.probe.rate == 1 && coordinator.status == .playing })
            coordinator.pause()
            h.engine.setItems([])
        }
    }
}
