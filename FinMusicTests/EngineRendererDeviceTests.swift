import AVFoundation
import Foundation
import Network
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Phase 35, increment 1c: FinMusic's own engine (`OwnPlayerEngine` on `EngineOutput`) on Apple's
/// real `AVSampleBufferAudioRenderer` and `AVSampleBufferRenderSynchronizer`, inside the app on
/// the simulator (`scripts/engine-renderer.sh`). The package's tests use a fake renderer whose
/// clock moves only when a test moves it; this suite is where the real clock is seen.
///
/// Opt-in: `FINMUSIC_ENGINE_RENDERER=1` (as `TEST_RUNNER_FINMUSIC_ENGINE_RENDERER` for
/// `xcodebuild test`). It installs and launches the app on the simulator, so it is asked for run
/// by run, and `scripts/test-fast.sh` never switches it on.
///
/// - **Muted:** `EngineOptions(muted: true)` sets the renderer's `isMuted` (the header: it mutes
///   the renderer instance, not the device). The session is activated the app's way, through the
///   engine's `activateSession` (the clock runs only once it has answered); nothing in the suite
///   activates it before the engine does.
/// - **Songs:** generated FLAC fixtures only (`engine-16-44`: 2 s at 44.1 kHz, 16 bit;
///   `engine-24-96`: 1 s at 96 kHz, 24 bit; `engine-16-44-long`: 8 s at 44.1 kHz, 16 bit, made
///   with `scripts/make_flac_fixtures.py`'s own functions and formulas, seed 9000011, for the
///   cases that act in the middle of a song), and one 5.1 WAV the test makes itself (Phase 36),
///   from a loopback range server inside the test process (127.0.0.1 only, a fake token in the
///   `Authorization` header, no redirects).
/// - **What is asserted** holds on a loaded Mac: the engine's events and states, the real clock
///   moving (two snapshots with a growing sample), standing while paused and not skipping at
///   Play, exact samples where the engine knows them (a seek's landing, the join tick, a stall's
///   resume), requests. Wall-clock waits give up only after `wide` (10 s) or more, several times
///   what an idle Mac takes; each test has two minutes at most.
/// - **What is recorded** (the seconds, `clock believed after N ms`, flushes, output
///   configuration changes, the clock against the wall across a join) goes to result lines
///   `ENGINE-RENDERER: <case> …` (numbers and fixed words), printed and attached
///   (`engine-renderer.txt`, one per test).
/// - **Cleanup:** every test body runs through `EngineRendererRig.run`, which stops the engine,
///   waits for its commands (the fetchers' closes among them), then stops the server and deletes
///   the temporary folder, also when the body throws.
@Suite("Engine on the real renderer", .serialized, .timeLimit(.minutes(2)))
@MainActor
struct EngineRendererDeviceTests {
    nonisolated static let enabled = ProcessInfo.processInfo.environment["FINMUSIC_ENGINE_RENDERER"] == "1"
    /// A fake token: the server checks that the header arrives as given, and nothing real is sent.
    nonisolated static let authorization = #"MediaBrowser Client="FinMusic", Token="engine-renderer-fake""#
    /// The longest wait for something that takes well under a second on an idle Mac (a start, a
    /// seek, a song's end). Generous on purpose: other projects load this Mac and its simulator,
    /// timers fire late and the renderer may start late; slower is recorded, not red.
    static let wide: Duration = .seconds(10)
    /// What a precondition about the song's time says when the Mac was too slow to act in time:
    /// not a fault of the engine.
    static let tooLate = "too late: the Mac is loaded (the song had too little left to act in)"

    // MARK: - Start

    @Test(.enabled(if: enabled, "FINMUSIC_ENGINE_RENDERER not set"))
    func startPlaysAndTheRealClockMoves() async throws {
        let results = EngineRendererResults("start")
        defer { results.attach() }
        let fixture = try EngineRendererFixture.load("engine-16-44")
        let rig = try await EngineRendererRig.make(files: ["/a.flac": fixture.data])
        try await rig.run(results) {
            let item = rig.item("/a.flac")
            let began = ContinuousClock.now
            rig.engine.setItems([item])
            let tag = try #require(rig.engine.song(for: item.id)?.tag)
            let events = rig.events.entries.count
            rig.engine.play()
            let playing = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .state(.playing) }
            // After the engine has activated the session: its rate as the engine plays into it.
            results.add(EngineRendererRig.systemLine())
            let move = await rig.waitForMove(song: tag, timeout: Self.wide)
            let ended = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .advanced(to: nil) }

            #expect(playing != nil, "the engine never said .playing")
            #expect(move != nil, "the real clock never moved")
            #expect(ended != nil, "the song never reached its end")
            #expect(rig.events.contains(.ready(item.id, duration: fixture.seconds)))
            #expect(rig.events.failures.isEmpty, "failures: \(rig.events.failures)")

            if let playing, let move {
                results.add("playing after \(Self.text(playing.at - began)) s, clock moved after \(Self.text(move.0.at - began)) s from sample \(move.0.snapshot.sample ?? -1) to \(move.1.snapshot.sample ?? -1)")
                if let ended {
                    results.add("ended after \(Self.text(ended.at - began)) s: \(Self.text(fixture.seconds)) s of song in \(Self.text(ended.at - move.0.at)) s of wall time from the first move")
                }
            }
            rig.report(to: results)
        }
    }

    // MARK: - Pause, then Play

    @Test(.enabled(if: enabled, "FINMUSIC_ENGINE_RENDERER not set"))
    func pauseStandsTheClockAndPlayMovesItAgain() async throws {
        let results = EngineRendererResults("pause")
        defer { results.attach() }
        let fixture = try EngineRendererFixture.load("engine-16-44-long")
        let rig = try await EngineRendererRig.make(files: ["/a.flac": fixture.data])
        try await rig.run(results) {
            let rate = Double(fixture.listing.sampleRate)
            let item = rig.item("/a.flac")
            rig.engine.setItems([item])
            let tag = try #require(rig.engine.song(for: item.id)?.tag)
            rig.engine.play()
            let moved = await rig.waitForMove(song: tag, timeout: Self.wide)
            let move = try #require(moved, "the real clock never moved")
            let reached = try #require(move.1.snapshot.sample)
            try #require(reached < fixture.listing.totalSamples - Int64(3 * rate), "\(Self.tooLate)")

            rig.engine.pause()
            await rig.engine.commandsDone()
            // While the output stands, its snapshot gives the tick it counted the clock at (where
            // it stopped it), not a read of the synchronizer, and `clockRate` is the rate it has
            // just set: these two only show the pause was taken. What the case can fail on is the
            // Play below: the clock has to go on from this sample, not from a later one.
            let firstStood = await rig.point()
            let stood = try #require(firstStood)
            // Long enough for a running clock to move by thousands of samples.
            try? await Task.sleep(for: .milliseconds(400))
            let secondStood = await rig.point()
            let still = try #require(secondStood)
            let stoodSample = try #require(stood.snapshot.sample)
            let stillSample = try #require(still.snapshot.sample)
            #expect(stood.snapshot.state == .paused)
            #expect(still.snapshot.state == .paused)
            #expect(stillSample == stoodSample, "the clock moved while paused")
            #expect(still.snapshot.clockRate == 0)

            let events = rig.events.entries.count
            let trace = rig.trace.count
            let asked = ContinuousClock.now
            rig.engine.play()
            let playing = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .state(.playing) }
            let again = await rig.waitForMove(song: tag, atLeast: stoodSample, from: trace, timeout: Self.wide)
            #expect(playing != nil, "no .playing after Play")
            #expect(again != nil, "the clock didn't move again after Play")
            if let again, let movedTo = again.1.snapshot.sample {
                // No skip at Play: the first move is no further from the paused sample than the
                // time since Play allows, plus 50 ms for the reads (the output's own slack).
                let allowed = Int64(((Self.seconds(again.1.at - asked) + 0.05) * rate).rounded(.up))
                let ahead = movedTo - stoodSample
                #expect(ahead <= allowed, "the clock skipped ahead at Play")
                // Nor back: every read after Play up to that move is at the paused sample or later.
                let lowest = rig.trace[trace...].filter { $0.snapshot.song == tag && $0.at <= again.1.at }.compactMap(\.snapshot.sample).min()
                let wentBack = (lowest ?? stoodSample) < stoodSample
                #expect(!wentBack, "the clock went back at Play")
                results.add("first move \(ahead) samples past the paused sample, \(allowed) allowed by the time since Play")
            }
            let ended = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .advanced(to: nil) }
            #expect(ended != nil, "the song never reached its end")
            #expect(rig.events.failures.isEmpty, "failures: \(rig.events.failures)")

            results.add("paused at sample \(stoodSample) after sample \(reached), still at \(stillSample) \(Self.text(still.at - stood.at)) s later, clock rate \(still.snapshot.clockRate)")
            if let playing, let again {
                results.add("playing \(Self.text(playing.at - asked)) s after Play, clock moved \(Self.text(again.0.at - asked)) s after Play from sample \(again.0.snapshot.sample ?? -1) to \(again.1.snapshot.sample ?? -1)")
            }
            rig.report(to: results)
        }
    }

    // MARK: - Seeks

    /// Smaller than the gap from the held bytes to the target's frame, so the seek's read starts a
    /// new request (the app's 2 MiB reach-ahead would keep reading the held one, which never comes:
    /// on the iPhone the same happens for a scrub more than 2 MiB ahead in a real song).
    static let shortReach: Int64 = 8 * 1_024

    @Test(.enabled(if: enabled, "FINMUSIC_ENGINE_RENDERER not set"))
    func seekIntoAPartNotArrivedStartsAtTheTarget() async throws {
        let results = EngineRendererResults("seek-not-arrived")
        defer { results.attach() }
        let fixture = try EngineRendererFixture.load("engine-16-44-long")
        // The first request sends everything the open and the start need, plus one whole frame,
        // then nothing until the fetcher lets it go: the start can happen, and the seek's target
        // hasn't arrived by construction, whatever the load. Up to Phase 35's increment 3 the
        // open's first read asked for the file's first 64 KiB and waited for all of them; run 1
        // held the 2 s file after 23,598 bytes, below that read's end, so the song never opened
        // and the clock never moved. Since increment 3 the open reads only what it needs, so
        // the hold past 64 KiB is more than enough; it is kept, and the 8 s file leaves room past
        // it for a target that hasn't arrived.
        let threshold = EngineOutput.sample(at: EngineOptions().startThreshold, rate: fixture.listing.sampleRate)
        let thresholdFrame = try #require(fixture.frameIndex(holding: threshold))
        let walkFrame = try #require(fixture.frameIndex(containingByte: FLACHeaderWalk.defaultReadAhead - 1))
        let neededFrame = max(thresholdFrame, walkFrame)
        try #require(neededFrame + 1 < fixture.listing.frames.count)
        let marginFrame = fixture.listing.frames[neededFrame + 1]
        let heldBytes = marginFrame[0] + marginFrame[1]
        let target = 5.0
        let targetSample = EngineOutput.sample(at: target, rate: fixture.listing.sampleRate)
        let targetByte = try #require(fixture.frameOffset(holding: targetSample))
        // The target's frame lies beyond the held bytes by more than the reach-ahead.
        try #require(Int64(targetByte - heldBytes) > Self.shortReach)

        let rig = try await EngineRendererRig.make(files: ["/a.flac": fixture.data], reachAhead: Self.shortReach)
        try await rig.run(results) {
            // Every request's first byte waits 0.3 s (a server at home); the first one is held.
            rig.server.shapeAll(.init(firstByteDelay: .milliseconds(300)))
            rig.server.shape(request: 1, .init(firstByteDelay: .milliseconds(300), holdAfterBodyBytes: heldBytes))
            results.add("held after \(heldBytes) bytes (one frame past the open's first \(FLACHeaderWalk.defaultReadAhead) bytes and sample \(threshold)); target \(Self.text(target)) s, sample \(targetSample), frame at byte \(targetByte)")

            let item = rig.item("/a.flac")
            rig.engine.setItems([item])
            let song = try #require(rig.engine.song(for: item.id))
            rig.engine.play()
            let moved = await rig.waitForMove(song: song.tag, timeout: Self.wide)
            _ = try #require(moved, "the real clock never moved")

            let before = await song.source.snapshot
            let arrived = before.cachedRanges.contains { $0.contains(Int64(targetByte)) }
            #expect(!arrived, "the target's frame had arrived before the seek")
            let requestsBefore = rig.server.requests.count
            let events = rig.events.entries.count
            let trace = rig.trace.count
            let asked = ContinuousClock.now
            let done = await rig.engine.seek(to: target)
            let playing = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .state(.playing) }
            let move = await rig.waitForMove(song: song.tag, atLeast: targetSample, from: trace, timeout: Self.wide)
            let ended = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .advanced(to: nil) }

            #expect(done, "the seek was refused")
            #expect(playing != nil, "no .playing after the seek")
            #expect(move != nil, "the clock didn't move from the target")
            #expect(ended != nil, "the song never reached its end")
            #expect(rig.events.failures.isEmpty, "failures: \(rig.events.failures)")
            let newRequests = Array(rig.server.requests.dropFirst(requestsBefore))
            let beyondHeld = newRequests.contains { $0.bodyStart > heldBytes }
            #expect(beyondHeld, "the seek didn't start a request past the held bytes")
            Self.expectLanding(rig, song: song.tag, sample: targetSample, results: results)

            results.add("\(before.bytesReceived) bytes had arrived at the seek, in \(before.requestCount) requests")
            if let playing, let move {
                results.add("playing \(Self.text(playing.at - asked)) s after the seek, clock moved \(Self.text(move.0.at - asked)) s after it from sample \(move.0.snapshot.sample ?? -1) to \(move.1.snapshot.sample ?? -1)")
            }
            results.add("requests after the seek: " + newRequests.map { "#\($0.number) from \($0.bodyStart) (\($0.status))" }.joined(separator: ", "))
            for line in rig.notes(from: "fetch #") where line.contains("first byte after") { results.add(line) }
            rig.report(to: results)
        }
    }

    /// Backwards, so that a seek that didn't happen can't pass: the clock is past 1.0 s, the seek
    /// goes to 0.5 s, and the first read after it has to be there.
    @Test(.enabled(if: enabled, "FINMUSIC_ENGINE_RENDERER not set"))
    func seekIntoAnArrivedPartMakesNoRequest() async throws {
        let results = EngineRendererResults("seek-arrived")
        defer { results.attach() }
        let fixture = try EngineRendererFixture.load("engine-16-44-long")
        let rig = try await EngineRendererRig.make(files: ["/a.flac": fixture.data])
        try await rig.run(results) {
            let rate = Double(fixture.listing.sampleRate)
            let item = rig.item("/a.flac")
            rig.engine.setItems([item])
            let song = try #require(rig.engine.song(for: item.id))
            rig.engine.play()
            let pastSample = EngineOutput.sample(at: 1.0, rate: fixture.listing.sampleRate)
            let moved = await rig.waitForMove(song: song.tag, atLeast: pastSample, timeout: Self.wide)
            _ = try #require(moved, "the real clock never passed 1.0 s")
            // At loopback speed the whole file is there at once; waited for, so the seek can't race it.
            let deadline = ContinuousClock.now + Self.wide
            var whole = await song.source.snapshot
            while !whole.isComplete, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(15))
                whole = await song.source.snapshot
            }
            try #require(whole.isComplete, "the file never arrived whole")
            let latest = await rig.point()
            let beforeSample = try #require(latest?.snapshot.sample)
            try #require(beforeSample < fixture.listing.totalSamples - Int64(2 * rate), "\(Self.tooLate)")

            let target = 0.5
            let targetSample = EngineOutput.sample(at: target, rate: fixture.listing.sampleRate)
            let requestsBefore = rig.server.requests.count
            let events = rig.events.entries.count
            let trace = rig.trace.count
            let asked = ContinuousClock.now
            let done = await rig.engine.seek(to: target)
            let playing = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .state(.playing) }
            let move = await rig.waitForMove(song: song.tag, atLeast: targetSample, from: trace, timeout: Self.wide)
            let after = await song.source.snapshot

            #expect(done, "the seek was refused")
            #expect(playing != nil, "no .playing after the seek")
            #expect(move != nil, "the clock didn't move from the target")
            #expect(rig.server.requests.count == requestsBefore, "the seek made a request")
            #expect(after.requestCount == whole.requestCount, "the fetcher started a request")
            // The first read after the seek's start lies in [target, target + 0.3 s], the 0.3 s
            // counted from when the engine said `.playing` (so a main actor that is late to read
            // doesn't fail it); and it is behind where the clock was before the seek.
            let first = rig.trace[trace...].first { $0.snapshot.state == .playing && $0.snapshot.song == song.tag && $0.snapshot.sample != nil }
            if let playing, let first, let landed = first.snapshot.sample {
                let upper = targetSample + Int64(((0.3 + max(0, Self.seconds(first.at - playing.at))) * rate).rounded(.up))
                let inside = landed >= targetSample && landed <= upper
                #expect(inside, "the first read after the seek isn't at the target")
                #expect(landed < beforeSample, "the clock didn't go back")
                results.add("first read after the seek at sample \(landed), allowed \(targetSample) to \(upper), the clock was at sample \(beforeSample) before")
            } else {
                Issue.record("no read while playing after the seek")
            }
            let ended = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .advanced(to: nil) }
            #expect(ended != nil, "the song never reached its end")
            #expect(rig.events.failures.isEmpty, "failures: \(rig.events.failures)")
            Self.expectLanding(rig, song: song.tag, sample: targetSample, results: results)

            if let playing, let move {
                results.add("target \(Self.text(target)) s, sample \(targetSample): playing \(Self.text(playing.at - asked)) s after the seek, clock moved \(Self.text(move.0.at - asked)) s after it from sample \(move.0.snapshot.sample ?? -1) to \(move.1.snapshot.sample ?? -1), requests \(requestsBefore) before and \(rig.server.requests.count) after")
            }
            rig.report(to: results)
        }
    }

    /// The seek's start as the output logged it: asked at `sample`, the first audio enqueued at
    /// it, and the landing frame's own first sample plus the samples dropped from it equal to it.
    static func expectLanding(_ rig: EngineRendererRig, song tag: Int, sample: Int64, results: EngineRendererResults) {
        let note = rig.notes(from: "started song \(tag): asked sample \(sample),").last
        #expect(note != nil, "no start logged at sample \(sample)")
        guard let note else { return }
        let resumed = Self.number(after: "resumed at ", in: note)
        let landing = Self.number(after: "landing frame from sample ", in: note)
        let dropped = Self.number(after: "dropped ", in: note)
        #expect(resumed == sample, "the first audio enqueued isn't the asked sample")
        let landed = landing.flatMap { first in dropped.map { first + $0 } }
        #expect(landed == sample, "the landing frame's first sample and the samples dropped don't make the asked sample")
        results.add("landing: first audio at sample \(resumed ?? -1), frame from sample \(landing ?? -1), \(dropped ?? -1) samples dropped")
    }

    // MARK: - Two songs in a row

    @Test(.enabled(if: enabled, "FINMUSIC_ENGINE_RENDERER not set"))
    func twoSongsOfOneRateJoinOnTheNextSample() async throws {
        let results = EngineRendererResults("join-same-rate")
        defer { results.attach() }
        let fixture = try EngineRendererFixture.load("engine-16-44")
        let rig = try await EngineRendererRig.make(files: ["/a.flac": fixture.data])
        try await rig.run(results) {
            try await Self.playTwo(rig, first: ("/a.flac", fixture), second: ("/a.flac", fixture), results: results)
        }
    }

    /// Never measured in phases 33 and 34: 44.1 kHz then 96 kHz. A gap or a flush at the join is
    /// allowed and recorded; it has to play on into the second song, with no failure.
    @Test(.enabled(if: enabled, "FINMUSIC_ENGINE_RENDERER not set"))
    func twoSongsOfDifferentRatesPlayOn() async throws {
        let results = EngineRendererResults("join-rates")
        defer { results.attach() }
        let first = try EngineRendererFixture.load("engine-16-44")
        let second = try EngineRendererFixture.load("engine-24-96")
        let rig = try await EngineRendererRig.make(files: ["/a.flac": first.data, "/b.flac": second.data])
        try await rig.run(results) {
            try await Self.playTwo(rig, first: ("/a.flac", first), second: ("/b.flac", second), results: results)
        }
    }

    /// Plays two songs as the coordinator gives them (the second as the next item), asserts the
    /// join (`.advanced`, the clock moving in the second song, its end) and records it.
    static func playTwo(
        _ rig: EngineRendererRig, first: (path: String, fixture: EngineRendererFixture),
        second: (path: String, fixture: EngineRendererFixture), results: EngineRendererResults
    ) async throws {
        let one = rig.item(first.path)
        let two = rig.item(second.path)
        rig.engine.setItems([one, two])
        let tagOne = try #require(rig.engine.song(for: one.id)?.tag)
        let tagTwo = try #require(rig.engine.song(for: two.id)?.tag)
        let events = rig.events.entries.count
        let began = ContinuousClock.now
        rig.engine.play()
        let playing = await rig.waitForEvent(after: events, timeout: wide) { $0 == .state(.playing) }
        // After the engine has activated the session: its rate as the first song plays into it.
        results.add(EngineRendererRig.systemLine())
        let advanced = await rig.waitForEvent(after: events, timeout: wide) { $0 == .advanced(to: two.id) }
        // As the coordinator does after a move: the window starts at the new current item.
        if advanced != nil { rig.engine.setItems([two]) }
        let move = await rig.waitForMove(song: tagTwo, timeout: wide)
        let rateAfter = AVAudioSession.sharedInstance().sampleRate
        let ended = await rig.waitForEvent(after: advanced?.index ?? events, timeout: wide) { $0 == .advanced(to: nil) }

        #expect(playing != nil, "the engine never said .playing")
        #expect(advanced != nil, "no .advanced to the second song")
        #expect(move != nil, "the clock didn't move in the second song")
        #expect(ended != nil, "the second song never reached its end")
        #expect(rig.events.contains(.ready(two.id, duration: second.fixture.seconds)))
        #expect(rig.events.failures.isEmpty, "failures: \(rig.events.failures)")
        if let move {
            #expect(move.1.snapshot.sampleRate == second.fixture.listing.sampleRate)
        }

        // The join tick, exact: the first song's origin (its start at sample 0) plus its samples.
        // Also at a rate change: the timeline is in ticks of 1/56,448,000 s, every rate a whole
        // number of ticks per sample, and the second song is placed at the tick after the first
        // one's last sample whatever its rate (the timeline doesn't change with the hardware).
        let origin = rig.notes(from: "started song \(tagOne): asked sample 0,").first.flatMap { number(after: "asked tick ", in: $0) }
        let join = rig.notes(from: "song \(tagTwo) follows song \(tagOne) at tick ").first.flatMap { number(after: "at tick ", in: $0) }
        let perSample = EngineTime.ticksPerSample(first.fixture.listing.sampleRate)
        let expected = origin.flatMap { origin in perSample.map { origin + first.fixture.listing.totalSamples * $0 } }
        let flushes = rig.notes(from: "renderer flushed automatically").count
        #expect(join != nil, "no join logged")
        if flushes == 0 {
            // Without an automatic flush the feed enqueued every sample of the first song in a row.
            #expect(join == expected, "the second song isn't on the tick after the first song's last sample")
        } else {
            results.add("join tick not checked exactly: \(flushes) automatic flushes (a refill places the songs again)")
        }
        let engineJoin = rig.eventLines(from: "joined at tick ").first.flatMap { number(after: "joined at tick ", in: $0) }
        #expect(engineJoin == join, "the engine's join line differs from the output's")

        if let advanced {
            results.add("advanced after \(text(advanced.at - began)) s; join tick \(join ?? -1), expected \(expected ?? -1) (origin \(origin ?? -1) + \(first.fixture.listing.totalSamples) samples x \(perSample ?? -1) ticks): \(join != nil && join == expected ? "equal" : "differs")")
        }
        if let move {
            results.add("second song at \(move.1.snapshot.sampleRate ?? -1) Hz, clock moved from sample \(move.0.snapshot.sample ?? -1) to \(move.1.snapshot.sample ?? -1); session \(Int(rateAfter)) Hz after the join")
        }
        // The clock against the wall from the first song's last point to the second song's first:
        // the synchronizer's timebase runs on through the join, so this shows a stall of the
        // clock, not an audible gap of the hardware (which the clock doesn't see).
        if let firstTwo = rig.trace.firstIndex(where: { $0.snapshot.song == tagTwo && $0.snapshot.state == .playing }),
           let lastOne = rig.trace[..<firstTwo].last(where: { $0.snapshot.song == tagOne && $0.snapshot.state == .playing && $0.snapshot.sample != nil }),
           let sampleOne = lastOne.snapshot.sample, let sampleTwo = rig.trace[firstTwo].snapshot.sample {
            let clock = Double(first.fixture.listing.totalSamples - sampleOne) / Double(first.fixture.listing.sampleRate)
                + Double(sampleTwo) / Double(second.fixture.listing.sampleRate)
            let wall = seconds(rig.trace[firstTwo].at - lastOne.at)
            results.add("across the join: \(text(clock)) s of clock in \(text(wall)) s of wall, the wall \(Int(((wall - clock) * 1_000).rounded())) ms more (from sample \(sampleOne) to sample \(sampleTwo))")
        }
        let waits = rig.events.states(after: playing?.index ?? events).filter { $0 == .waiting }.count
        results.add("waiting said \(waits) times after the first start")
        for line in rig.eventLines(from: "flushed automatically") { results.add(line) }
        for line in rig.eventLines(from: "output configuration changed") { results.add(line) }
        rig.report(to: results)
    }

    // MARK: - Slow link

    @Test(.enabled(if: enabled, "FINMUSIC_ENGINE_RENDERER not set"))
    func aSlowLinkStallsAndResumesWithoutASkip() async throws {
        let results = EngineRendererResults("slow-link")
        defer { results.attach() }
        // The 8 s file: in run 1 the open waited for the first 64 KiB, which in the 2 s file was
        // 92 % of it, so the rest arrived before the clock caught up and nothing stalled. Since
        // Phase 35's increment 3 the open reads only what it needs, so the song starts sooner and
        // the clock catches up sooner still, well before the file is whole (about 11.8 s at the
        // pace).
        let fixture = try EngineRendererFixture.load("engine-16-44-long")
        // Two thirds of the song's own byte rate (about 35.4 KB/s): the clock catches up with the
        // arrivals and the stall rule stops it, whatever the load (a paced answer is never faster).
        let pace = 24_000
        try #require(Double(pace) < fixture.bytesPerSecond)
        let rig = try await EngineRendererRig.make(files: ["/a.flac": fixture.data])
        try await rig.run(results) {
            rig.server.shapeAll(.init(bytesPerSecond: pace))

            let item = rig.item("/a.flac")
            rig.engine.setItems([item])
            let tag = try #require(rig.engine.song(for: item.id)?.tag)
            let events = rig.events.entries.count
            let began = ContinuousClock.now
            rig.engine.play()
            // About 12 s to arrive at the pace, then the rest of the song (about 15 s in all): 45 s
            // is room for a loaded Mac, inside the suite's two minutes.
            let ended = await rig.waitForEvent(after: events, timeout: .seconds(45)) { $0 == .advanced(to: nil) }

            #expect(ended != nil, "the song never reached its end")
            #expect(rig.events.failures.isEmpty, "failures: \(rig.events.failures)")
            let firstPlaying = rig.events.firstIndex(after: events) { $0 == .state(.playing) }
            let waiting = firstPlaying.flatMap { start in rig.events.firstIndex(after: start) { $0 == .state(.waiting) } }
            let playingAgain = waiting.flatMap { stall in rig.events.firstIndex(after: stall) { $0 == .state(.playing) } }
            #expect(firstPlaying != nil, "never .playing")
            #expect(waiting != nil, "no .waiting after the start: the clock didn't stall")
            #expect(playingAgain != nil, "no .playing after the stall")

            // Each stall resumes where it stood: the output runs the clock again from the tick it
            // stood at (`runClock(from: clockNow())`), but logs the position read just after,
            // which it believes up to the time since plus `clockSlack` (50 ms) past that tick
            // (run 2 on the simulator: stalled at 194029, logged resumed at 194062, 33 samples).
            // So a resume's logged sample is at or after its stall's and at most 50 ms past it;
            // that no audio was skipped is the clock check below.
            let stalls = rig.notes(from: "stalled song \(tag) at sample ").compactMap { Self.number(after: "at sample ", in: $0) }
            let resumes = rig.notes(from: "resumed song \(tag) at sample ").compactMap { Self.number(after: "at sample ", in: $0) }
            #expect(!stalls.isEmpty, "no stall logged")
            #expect(stalls.count == resumes.count, "a stall without its resume: \(stalls) \(resumes)")
            let slack = Int64((Double(fixture.listing.sampleRate) * 0.05).rounded(.up))
            let resumedOff = zip(stalls, resumes).filter { $0.1 < $0.0 || $0.1 - $0.0 > slack }
            #expect(resumedOff.isEmpty, "a resume not at its stall's sample (within 50 ms after it): \(stalls) \(resumes)")
            // And the clock as polled never runs ahead of the wall (0.5 s of room for the reads) nor back.
            let rate = Double(fixture.listing.sampleRate)
            let points = rig.trace.filter { $0.snapshot.song == tag && $0.snapshot.sample != nil }
            try #require(points.count > 20, "too few clock reads to tell a skip")
            var lead = 0.0
            var back: Int64 = 0
            for (a, b) in zip(points, points.dropFirst()) {
                guard let sa = a.snapshot.sample, let sb = b.snapshot.sample else { continue }
                lead = max(lead, Double(sb - sa) / rate - Self.seconds(b.at - a.at))
                back = max(back, sa - sb)
            }
            #expect(lead < 0.5, "the clock ran ahead of the wall")
            // At most the output's own 1 ms tolerance of samples backwards (a set time's rounding),
            // never a jump back.
            let backAllowed = Int64((rate / 1_000).rounded(.up)) + 1
            #expect(back <= backAllowed, "the clock went back")

            results.add("pace \(pace) bytes/s for a song of \(Int(fixture.bytesPerSecond)) bytes/s; ended after \(ended.map { Self.text($0.at - began) } ?? "never") s")
            for (stall, resume) in zip(stalls, resumes) { results.add("stalled at sample \(stall), resumed at sample \(resume)") }
            for line in rig.eventLines(from: "resumed at sample ") { results.add(line) }
            results.add("clock lead over the wall at most \(Int((lead * 1_000).rounded())) ms, back at most \(back) samples (\(backAllowed) allowed), \(points.count) points")
            rig.report(to: results)
        }
    }

    // MARK: - More than two channels

    /// Phase 36, increment 2 (decision 1, "Carry the layout"): a 5.1 WAV (`WAVE_FORMAT_EXTENSIBLE`,
    /// mask 0x60F, L R C LFE Ls Rs; 2 s at 48 kHz, 16 bit, a tone per channel, made here) starts on
    /// Apple's real renderer with its layout in the format description: no failure, the clock
    /// moving, to the end. On the Mac a format with Core Audio's "unknown" tag rendered without
    /// its clock moving, so the moving clock is the case's point. The channels, the layout word
    /// the engine logged and the session's output channels are recorded; how it sounds is the
    /// user's check on the iPhone.
    @Test(.enabled(if: enabled, "FINMUSIC_ENGINE_RENDERER not set"))
    func aSurroundWAVPlaysWithItsLayout() async throws {
        let results = EngineRendererResults("surround")
        defer { results.attach() }
        let rate = 48_000
        let frames = 2 * rate
        let rig = try await EngineRendererRig.make(files: ["/six.wav": Self.surroundWAV(frames: frames, rate: rate)])
        try await rig.run(results) {
            let item = rig.item("/six.wav", container: "wav")
            rig.engine.setItems([item])
            let tag = try #require(rig.engine.song(for: item.id)?.tag)
            let events = rig.events.entries.count
            rig.engine.play()
            let playing = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .state(.playing) }
            results.add(EngineRendererRig.systemLine())
            let move = await rig.waitForMove(song: tag, timeout: Self.wide)
            let ended = await rig.waitForEvent(after: events, timeout: Self.wide) { $0 == .advanced(to: nil) }

            let opened = rig.eventLines(from: "opened: ").first ?? "none"
            results.add("surround \(opened)")
            #expect(playing != nil, "the engine never said .playing")
            #expect(move != nil, "the real clock never moved")
            #expect(ended != nil, "the song never reached its end")
            #expect(rig.events.failures.isEmpty, "failures: \(rig.events.failures)")
            #expect(opened.contains("6 channels, layout 5.1"), "\(opened)")
            if let move {
                results.add("clock moved from sample \(move.0.snapshot.sample ?? -1) to \(move.1.snapshot.sample ?? -1)")
            }
            rig.report(to: results)
        }
    }

    /// A 16-bit WAV of six channels with `WAVE_FORMAT_EXTENSIBLE` and mask 0x60F (L R C LFE Ls Rs):
    /// channel k a tone of 200 (k + 1) Hz at a quarter of full scale (the LFE's too: muted anyway).
    nonisolated static func surroundWAV(frames: Int, rate: Int) -> Data {
        func little(_ value: UInt64, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        let channels = 6
        let blockAlign = channels * 2
        var audio = Data(capacity: frames * blockAlign)
        for n in 0..<frames {
            for channel in 0..<channels {
                let value = Int16(8_000 * sin(2 * Double.pi * Double(200 * (channel + 1)) * Double(n) / Double(rate)))
                audio += little(UInt64(UInt16(bitPattern: value)), 2)
            }
        }
        // `fmt `: tag, channels, rate, bytes per second, block align, bits; then the extension's
        // size, valid bits, channel mask and the PCM subformat GUID.
        var format = little(0xFFFE, 2)
        format += little(UInt64(channels), 2)
        format += little(UInt64(rate), 4)
        format += little(UInt64(rate * blockAlign), 4)
        format += little(UInt64(blockAlign), 2)
        format += little(16, 2)
        format += little(22, 2)
        format += little(16, 2)
        format += little(0x60F, 4)
        format += little(1, 2)
        format += Data([0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
        var body = Data("WAVE".utf8)
        body += Data("fmt ".utf8) + little(UInt64(format.count), 4) + format
        body += Data("data".utf8) + little(UInt64(audio.count), 4) + audio
        return Data("RIFF".utf8) + little(UInt64(body.count), 4) + body
    }

    // MARK: - Helpers

    nonisolated static func seconds(_ duration: Duration) -> Double {
        let (whole, fraction) = duration.components
        return Double(whole) + Double(fraction) / 1e18
    }

    nonisolated static func text(_ duration: Duration) -> String { text(seconds(duration)) }
    nonisolated static func text(_ value: Double) -> String { String(format: "%.3f", value) }

    /// The whole number right after `key` in `line` (a leading minus sign allowed).
    nonisolated static func number(after key: String, in line: String) -> Int64? {
        guard let range = line.range(of: key) else { return nil }
        var digits = ""
        for character in line[range.upperBound...] {
            if "0123456789".contains(character) || (digits.isEmpty && character == "-") {
                digits.append(character)
            } else {
                break
            }
        }
        return Int64(digits)
    }
}

// MARK: - The rig

/// One clock read: the output's snapshot and when it was taken (the middle of the call).
struct EngineRendererPoint: Sendable {
    let at: ContinuousClock.Instant
    let snapshot: EngineOutput.Snapshot
}

/// The engine, its loopback server, its event and log lines, and every clock read the waits make.
@MainActor
final class EngineRendererRig {
    let engine: OwnPlayerEngine
    let events = EngineRendererEvents()
    let lines: EngineRendererLines
    let eventLog: PlaybackEventLog
    let server: EngineRendererRangeServer
    let base: URL
    let folder: URL
    /// Every snapshot taken, in order (each wait polls the output every 15 ms).
    private(set) var trace: [EngineRendererPoint] = []
    /// `clock believed after N ms, M reads set aside`, from the snapshots, as the app logs it.
    private(set) var checks: [String] = []
    private var checksSeen = 0
    private var watched: ObjectIdentifier?

    private init(engine: OwnPlayerEngine, lines: EngineRendererLines, eventLog: PlaybackEventLog, server: EngineRendererRangeServer, base: URL, folder: URL) {
        self.engine = engine
        self.lines = lines
        self.eventLog = eventLog
        self.server = server
        self.base = base
        self.folder = folder
        events.attach(to: engine)
    }

    /// The app's engine (public init, muted, the app's fetcher options), or with `reachAhead` the
    /// same engine and a real output with a shorter fetcher reach (the internal init).
    static func make(files: [String: Data], reachAhead: Int64? = nil) async throws -> EngineRendererRig {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FinMusicEngineRenderer-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A failure part-way leaves no listener and no folder behind.
        let server: EngineRendererRangeServer
        do {
            server = try EngineRendererRangeServer(authorization: EngineRendererDeviceTests.authorization)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        for (path, data) in files { server.serve(path, data) }
        let base: URL
        do {
            base = try await server.start()
        } catch {
            server.stop()
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        let lines = EngineRendererLines()
        let sink = lines.sink
        let cache = folder.appending(path: "OwnEngine", directoryHint: .isDirectory)
        let activate: @MainActor () async -> Bool = { await EngineRendererRig.activateSession() }
        let engine: OwnPlayerEngine
        if let reachAhead {
            engine = OwnPlayerEngine(
                cacheFolder: cache, fetcherOptions: RangeFetcher.Options(reachAhead: reachAhead, fillsInBackground: false),
                activateSession: activate, log: sink
            ) {
                EngineOutput(options: EngineOptions(muted: true, nextOpen: .safe), log: sink)
            }
        } else {
            engine = OwnPlayerEngine(cacheFolder: cache, options: EngineOptions(muted: true), activateSession: activate, log: sink)
        }
        let eventLog = PlaybackEventLog(directory: folder.appending(path: "Log", directoryHint: .isDirectory))
        // Before the first item: its fetcher's lines go to the log it is made with.
        engine.eventLog = eventLog
        return EngineRendererRig(engine: engine, lines: lines, eventLog: eventLog, server: server, base: base, folder: folder)
    }

    /// The app's session: playback, long-form audio, active. Off the main actor, as the app's
    /// `PlaybackSystem.activateSession()` (`AVAudioSession` warns that a call on the main thread
    /// can make the UI unresponsive).
    @concurrent
    nonisolated static func activateSession() async -> Bool {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            return true
        } catch {
            return false
        }
    }

    /// The system and the session's hardware format (numbers only).
    /// Read after the engine has activated the session (it isn't activated here).
    static func systemLine() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let session = AVAudioSession.sharedInstance()
        #if targetEnvironment(simulator)
        let kind = "simulator"
        #else
        let kind = "device"
        #endif
        return "system \(kind) iOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion), session \(Int(session.sampleRate)) Hz, \(session.outputNumberOfChannels) output channels, io buffer \(String(format: "%.1f", session.ioBufferDuration * 1_000)) ms"
    }

    /// A direct original at `path` of the loopback server (a FLAC unless `container` says
    /// otherwise), as the app's sources give it.
    func item(_ path: String, container: String = "flac") -> PlayerItemSpec {
        let source = StreamSource(
            trackID: "fixture\(path)", url: base.appending(path: String(path.dropFirst())),
            headers: ["Authorization": EngineRendererDeviceTests.authorization], delivery: .direct, container: container
        )
        return PlayerItemSpec(entryID: UUID(), source: source, volume: 1)
    }

    /// Runs a test's body, then `finish()`, also when the body throws (a failed `#require`). Either
    /// way the results get what stopped the body, the engine's events (as words), the last clock
    /// reads, and every log line of the engine, the output and the fetchers (numbers and words
    /// only), so a failed case's attachment shows its cause.
    func run(_ results: EngineRendererResults, _ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch {
            results.add("stopped by: \(error)")
            await finish(recordingTo: results)
            throw error
        }
        await finish(recordingTo: results)
    }

    /// Stops the engine and lets every song go, waits for that, then stops the server and deletes
    /// the folder. In this order so that no fetcher retries against a stopped server, and no
    /// fetcher's close logs into the event log (which would make its folder again) after the
    /// folder is gone.
    func finish(recordingTo results: EngineRendererResults) async {
        engine.pause()
        engine.setItems([])
        // The output's stop and the engine's close of every fetcher it made run in its command
        // chain: done when this returns.
        await engine.commandsDone()
        // The output also posts its own closes as tasks (`EngineOutput.release`), and a kept
        // fetcher is closed by a task: a moment for those (each close is idempotent).
        try? await Task.sleep(for: .milliseconds(200))
        server.stop()
        record(to: results)
        try? FileManager.default.removeItem(at: folder)
    }

    /// The evidence of a case, in its attachment. The `ENGINE-LOG:` lines aren't printed by
    /// `scripts/engine-renderer.sh` (it prints `ENGINE-RENDERER:` lines only); they are in the
    /// attachment, `engine-renderer.txt`.
    private func record(to results: EngineRendererResults) {
        results.add("events: " + events.summary)
        for point in trace.suffix(5) {
            let snapshot = point.snapshot
            results.add("last reads: \(snapshot.state) song \(snapshot.song.map(String.init) ?? "none") sample \(snapshot.sample.map(String.init) ?? "none") rate \(snapshot.clockRate) ahead \(String(format: "%.3f", snapshot.secondsAhead)) s")
        }
        results.add("requests: " + server.requests.map { "#\($0.number) \($0.path) from \($0.bodyStart) (\($0.status)) sent \($0.bodyBytesSent)" }.joined(separator: ", "))
        for line in lines.all { results.log(line) }
        eventLog.flush()
        let text = (try? String(contentsOf: eventLog.fileURL, encoding: .utf8)) ?? ""
        for line in text.split(separator: "\n") { results.log(String(line)) }
    }

    // MARK: Clock reads and waits

    @discardableResult
    func point() async -> EngineRendererPoint? {
        guard let output = engine.output else { return nil }
        let before = ContinuousClock.now
        let snapshot = await output.snapshot()
        let after = ContinuousClock.now
        let point = EngineRendererPoint(at: before + (after - before) / 2, snapshot: snapshot)
        trace.append(point)
        let id = ObjectIdentifier(output)
        if watched != id {
            watched = id
            checksSeen = 0
        }
        if snapshot.clockChecksEnded > checksSeen {
            checksSeen = snapshot.clockChecksEnded
            checks.append("clock believed after \(snapshot.lastCheckMilliseconds.map(String.init) ?? "?") ms, \(snapshot.lastCheckSetAside.map(String.init) ?? "?") reads set aside")
        }
        return point
    }

    /// Polls the clock every 15 ms until `condition` holds (true) or `timeout` has passed (false).
    func wait(timeout: Duration, until condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while true {
            await point()
            if condition() { return true }
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    /// The first event after `index` (of all the engine said) that `match` takes.
    func waitForEvent(after index: Int = 0, timeout: Duration, _ match: (PlayerEngineEvent) -> Bool) async -> EngineRendererEvents.Entry? {
        var found: EngineRendererEvents.Entry?
        _ = await wait(timeout: timeout) {
            found = events.first(after: index, match)
            return found != nil
        }
        return found
    }

    /// Two reads in a row (from the trace's `start`), both playing in song `tag`, the second
    /// further than the first, which is at `atLeast` or after: the real clock moving.
    func waitForMove(song tag: Int, atLeast: Int64 = 0, from start: Int = 0, timeout: Duration) async -> (EngineRendererPoint, EngineRendererPoint)? {
        var found: (EngineRendererPoint, EngineRendererPoint)?
        _ = await wait(timeout: timeout) {
            found = move(song: tag, atLeast: atLeast, from: start)
            return found != nil
        }
        return found
    }

    private func move(song tag: Int, atLeast: Int64, from start: Int) -> (EngineRendererPoint, EngineRendererPoint)? {
        var index = max(0, start)
        while index + 1 < trace.count {
            let a = trace[index].snapshot
            let b = trace[index + 1].snapshot
            if a.state == .playing, b.state == .playing, a.song == tag, b.song == tag,
               let first = a.sample, let second = b.sample, first >= atLeast, second > first {
                return (trace[index], trace[index + 1])
            }
            index += 1
        }
        return nil
    }

    // MARK: Lines

    /// The output's and the fetchers' lines (`engine …`, `fetch …`) that hold `key`, from `key` on.
    func notes(from key: String) -> [String] {
        lines.all.compactMap { line in line.range(of: key).map { String(line[$0.lowerBound...]) } }
    }

    /// The engine's playback-log lines that hold `key`, from `key` on (without the time and item tag).
    func eventLines(from key: String) -> [String] {
        eventLog.flush()
        guard let text = try? String(contentsOf: eventLog.fileURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in line.range(of: key).map { String(line[$0.lowerBound...]) } }
    }

    /// What every case records: the clock checks, the starts, flushes, configuration changes,
    /// recoveries and requests.
    func report(to results: EngineRendererResults) {
        for line in checks { results.add(line) }
        for line in eventLines(from: "started (") { results.add(line) }
        for line in eventLines(from: "audio session ") { results.add(line) }
        let flushes = notes(from: "renderer flushed automatically").count
        let changes = notes(from: "output configuration changed").count
        let renderers = trace.map(\.snapshot.renderersMade).max() ?? 1
        let setAside = trace.map(\.snapshot.clockReadsSetAside).max() ?? 0
        results.add("automatic flushes \(flushes), output configuration changes \(changes), renderers made \(renderers), clock reads set aside \(setAside), \(server.requests.count) requests")
        // Each line once, also when it holds several of the words.
        eventLog.flush()
        let text = (try? String(contentsOf: eventLog.fileURL, encoding: .utf8)) ?? ""
        for line in text.split(separator: "\n") {
            guard let key = ["recover", "stuck", "renderer lost", "failed"].compactMap({ line.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound })
            else { continue }
            results.add(String(line[key.lowerBound...]))
        }
    }
}

/// Everything the engine said, with when.
@MainActor
final class EngineRendererEvents {
    struct Entry {
        let index: Int
        let event: PlayerEngineEvent
        let at: ContinuousClock.Instant
    }

    private(set) var entries: [Entry] = []

    func attach(to engine: OwnPlayerEngine) {
        engine.onEvent = { [weak self] event in
            guard let self else { return }
            entries.append(Entry(index: entries.count, event: event, at: .now))
        }
    }

    func first(after index: Int, _ match: (PlayerEngineEvent) -> Bool) -> Entry? {
        entries.first { $0.index >= index && match($0.event) }
    }

    func firstIndex(after index: Int = 0, _ match: (PlayerEngineEvent) -> Bool) -> Int? {
        first(after: index, match)?.index
    }

    func contains(_ event: PlayerEngineEvent) -> Bool {
        entries.contains { $0.event == event }
    }

    func states(after index: Int) -> [PlayerEngineState] {
        entries.compactMap { entry in
            guard entry.index > index, case .state(let state) = entry.event else { return nil }
            return state
        }
    }

    /// Every event as a word (`.time` counted, ids left out).
    var summary: String {
        var words: [String] = []
        var times = 0
        for entry in entries {
            switch entry.event {
            case .time: times += 1; continue
            case .state(let state): words.append("\(state)")
            case .advanced(let id): words.append(id == nil ? "advanced to none" : "advanced")
            case .ready(_, let duration): words.append("ready \(duration.map { String(format: "%.3f", $0) } ?? "?") s")
            case .failed(_, let failure): words.append("failed \(failure)")
            case .transferLost: words.append("transfer lost")
            }
        }
        return words.joined(separator: ", ") + "; \(times) times"
    }

    var failures: [PlayerEngineEvent] {
        entries.compactMap { entry in
            if case .failed = entry.event { return entry.event }
            return nil
        }
    }
}

/// The lines the engine's `log` gets (the output's `engine …` and the fetchers' `fetch …`), from
/// any thread.
final class EngineRendererLines: Sendable {
    private let store = Mutex<[String]>([])

    var sink: @Sendable (String) -> Void {
        { [self] line in store.withLock { $0.append(line) } }
    }

    var all: [String] { store.withLock { $0 } }
}

/// One case's result lines: `ENGINE-RENDERER: <case> …`, printed and attached.
@MainActor
final class EngineRendererResults {
    let name: String
    private(set) var lines: [String] = []

    init(_ name: String) {
        self.name = name
    }

    func add(_ text: String) {
        let line = "ENGINE-RENDERER: \(name) \(text)"
        lines.append(line)
        print(line)
    }

    /// A log line in the attachment only (the script prints `ENGINE-RENDERER:` lines).
    func log(_ text: String) {
        lines.append("ENGINE-LOG: \(name) \(text)")
    }

    func attach() {
        Attachment.record(lines.joined(separator: "\n"), named: "engine-renderer.txt")
    }
}

// MARK: - The fixtures

private final class EngineRendererBundleToken {}

/// A generated FLAC file of `FinMusicTests/Fixtures` (`scripts/make_flac_fixtures.py`) with the
/// encoder's listing of it (`<name>.json`).
struct EngineRendererFixture: Sendable {
    struct Listing: Decodable, Sendable {
        let sampleRate: Int
        let totalSamples: Int64
        let fileLength: Int
        let audioStart: Int
        /// Each: the frame's offset in the file, its length, its first sample, its block size.
        let frames: [[Int]]
    }

    struct Missing: Error, CustomStringConvertible {
        let description: String
    }

    let data: Data
    let listing: Listing

    var seconds: Double { Double(listing.totalSamples) / Double(listing.sampleRate) }

    /// The audio's bytes per second of song.
    var bytesPerSecond: Double {
        Double(listing.fileLength - listing.audioStart) * Double(listing.sampleRate) / Double(listing.totalSamples)
    }

    /// The index in `listing.frames` of the frame that holds `sample`.
    func frameIndex(holding sample: Int64) -> Int? {
        listing.frames.firstIndex { frame in
            frame.count == 4 && Int64(frame[2]) <= sample && sample < Int64(frame[2] + frame[3])
        }
    }

    /// The index in `listing.frames` of the frame whose bytes hold file byte `byte`.
    func frameIndex(containingByte byte: Int) -> Int? {
        listing.frames.firstIndex { frame in frame.count == 4 && frame[0] <= byte && byte < frame[0] + frame[1] }
    }

    /// The file offset of the frame that holds `sample`.
    func frameOffset(holding sample: Int64) -> Int? {
        frameIndex(holding: sample).map { listing.frames[$0][0] }
    }

    static func load(_ name: String) throws -> EngineRendererFixture {
        let bundle = Bundle(for: EngineRendererBundleToken.self)
        func url(_ type: String) -> URL? {
            bundle.url(forResource: name, withExtension: type)
                ?? bundle.url(forResource: name, withExtension: type, subdirectory: "Fixtures")
        }
        guard let file = url("flac"), let listingFile = url("json") else {
            throw Missing(description: "\(name): the file or its listing is missing from the test bundle")
        }
        let data = try Data(contentsOf: file)
        let listing = try JSONDecoder().decode(Listing.self, from: Data(contentsOf: listingFile))
        guard listing.fileLength == data.count, listing.sampleRate > 0, listing.totalSamples > 0 else {
            throw Missing(description: "\(name): the listing doesn't match the file")
        }
        return EngineRendererFixture(data: data, listing: listing)
    }
}

// MARK: - The server

/// A loopback HTTP/1.1 server on 127.0.0.1 for this suite: in-memory files by path, `206` for a
/// byte range (`416` past the end, `200` without a range), the `Authorization` header checked
/// against a fake token, and per request number (1-based, every path counted) a first-byte delay,
/// a pace, and a hold after so many body bytes (nothing more until the client closes). Delays use
/// `DispatchQueue.asyncAfter`, which fires late on a loaded Mac: an answer is at most as fast as
/// asked. Borrowed in small from the package's `RangeTestServer`, which this target can't see.
final class EngineRendererRangeServer: Sendable {
    struct Shape: Sendable {
        var firstByteDelay: Duration
        /// The body's pace; nil: as fast as the connection takes it.
        var bytesPerSecond: Int?
        /// After this many body bytes nothing more is sent until the client closes.
        var holdAfterBodyBytes: Int?

        init(firstByteDelay: Duration = .zero, bytesPerSecond: Int? = nil, holdAfterBodyBytes: Int? = nil) {
            self.firstByteDelay = firstByteDelay
            self.bytesPerSecond = bytesPerSecond
            self.holdAfterBodyBytes = holdAfterBodyBytes
        }
    }

    struct Request: Sendable {
        let number: Int
        let path: String
        let status: Int
        /// The file byte the body starts at (0 for a 200).
        let bodyStart: Int
        var bodyBytesSent = 0
        var closed = false
    }

    private struct State {
        var files: [String: Data] = [:]
        var shapes: [Int: Shape] = [:]
        var standing = Shape()
        var log: [Request] = []
        var connections: [NWConnection] = []
        /// Set by `stop()`: a connection accepted afterwards is cancelled at once, and every
        /// request counts as closed (its delayed or paced sends don't go out).
        var stopped = false
    }

    private let state = Mutex(State())
    private let listener: NWListener
    private let queue = DispatchQueue(label: "EngineRendererRangeServer")
    private let authorization: String

    init(authorization: String) throws {
        self.authorization = authorization
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening; the base URL (`http://127.0.0.1:<port>`).
    func start() async throws -> URL {
        let ready = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { ready.continuation.yield($0) }
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        listener.start(queue: queue)
        listening: for await update in ready.stream {
            switch update {
            case .ready: break listening
            case .failed(let error), .waiting(let error): throw error
            case .cancelled: throw URLError(.cancelled)
            case .setup: continue
            @unknown default: continue
            }
        }
        listener.stateUpdateHandler = nil
        guard let port = listener.port else { throw URLError(.cannotConnectToHost) }
        return URL(string: "http://127.0.0.1:\(port.rawValue)")!
    }

    func stop() {
        listener.cancel()
        let connections = state.withLock { state -> [NWConnection] in
            state.stopped = true
            for index in state.log.indices { state.log[index].closed = true }
            defer { state.connections = [] }
            return state.connections
        }
        for connection in connections { connection.cancel() }
    }

    func serve(_ path: String, _ data: Data) { state.withLock { $0.files[path] = data } }

    /// The shape of request `number` (1-based).
    func shape(request number: Int, _ shape: Shape) { state.withLock { $0.shapes[number] = shape } }

    /// The shape of every request without one of its own.
    func shapeAll(_ shape: Shape) { state.withLock { $0.standing = shape } }

    var requests: [Request] { state.withLock { $0.log } }

    private func handle(_ connection: NWConnection) {
        let stopped = state.withLock { state -> Bool in
            if !state.stopped { state.connections.append(connection) }
            return state.stopped
        }
        guard !stopped else { return connection.cancel() }
        connection.start(queue: queue)
        receiveHeader(connection, buffer: Data())
    }

    private func receiveHeader(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(connection, header: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receiveHeader(connection, buffer: buffer)
            }
        }
    }

    private func respond(_ connection: NWConnection, header: String) {
        let lines = header.components(separatedBy: "\r\n")
        let requestLine = (lines.first ?? "").split(separator: " ")
        let method = requestLine.first.map { String($0) } ?? ""
        let target = requestLine.count > 1 ? String(requestLine[1]) : "/"
        let path = String(target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Connections are answered one at a time on `queue`, so the number can't change meanwhile.
        let (file, number, shape) = state.withLock { state in
            (state.files[path], state.log.count + 1, state.shapes[state.log.count + 1] ?? state.standing)
        }
        let status: Int
        var body = Data()
        var extra: [String] = []
        var bodyStart = 0
        if method != "GET" {
            status = 405
        } else if headers["authorization"] != authorization {
            status = 401
        } else if let file {
            if let spec = headers["range"] {
                if let range = Self.parseRange(spec, total: file.count) {
                    status = 206
                    body = file.subdata(in: range)
                    bodyStart = range.lowerBound
                    extra.append("Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(file.count)")
                } else {
                    status = 416
                    extra.append("Content-Range: bytes */\(file.count)")
                }
            } else {
                status = 200
                body = file
            }
            extra.append("Accept-Ranges: bytes")
            if status != 416 { extra.append("Content-Type: audio/flac") }
        } else {
            status = 404
        }
        let request = Request(number: number, path: path, status: status, bodyStart: bodyStart)
        let index = state.withLock { state -> Int in
            var request = request
            request.closed = state.stopped
            state.log.append(request)
            return state.log.count - 1
        }
        watchForClose(connection, index: index)

        let reason = [200: "OK", 206: "Partial Content", 401: "Unauthorized", 404: "Not Found", 405: "Method Not Allowed",
                      416: "Range Not Satisfiable"][status] ?? "Error"
        let head = Data(("HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
            + extra.map { $0 + "\r\n" }.joined() + "\r\n").utf8)
        let payload = body
        let answer: @Sendable () -> Void = { [self] in
            guard !state.withLock({ $0.log[index].closed }) else { return connection.cancel() }
            connection.send(content: head, completion: .contentProcessed { [self] error in
                guard error == nil else { return closed(index, connection) }
                sendBody(connection, index: index, body: payload, offset: 0, shape: shape)
            })
        }
        if shape.firstByteDelay > .zero {
            queue.asyncAfter(deadline: .now() + EngineRendererDeviceTests.seconds(shape.firstByteDelay)) { answer() }
        } else {
            answer()
        }
    }

    /// Sends the body chunk by chunk, each after the last was taken by the connection (and, with a
    /// pace, after its share of a second). At the end the server half-closes; at a hold it sends
    /// nothing more and leaves the connection to the client.
    private func sendBody(_ connection: NWConnection, index: Int, body: Data, offset: Int, shape: Shape) {
        guard !state.withLock({ $0.log[index].closed }) else { return connection.cancel() }
        let stop = min(body.count, shape.holdAfterBodyBytes ?? body.count)
        guard offset < stop else {
            if stop == body.count {
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            }
            return
        }
        let chunk = shape.bytesPerSecond.map { max(512, $0 / 10) } ?? 65_536
        let end = min(offset + chunk, stop)
        connection.send(content: body.subdata(in: offset..<end), completion: .contentProcessed { [self] error in
            guard error == nil else { return closed(index, connection) }
            state.withLock { $0.log[index].bodyBytesSent += end - offset }
            if let rate = shape.bytesPerSecond {
                queue.asyncAfter(deadline: .now() + Double(end - offset) / Double(rate)) { [self] in
                    sendBody(connection, index: index, body: body, offset: end, shape: shape)
                }
            } else {
                sendBody(connection, index: index, body: body, offset: end, shape: shape)
            }
        })
    }

    /// Notices the client closing the connection (a request it cancelled, or its end).
    private func watchForClose(_ connection: NWConnection, index: Int) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] _, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                self.closed(index, connection)
            } else {
                self.watchForClose(connection, index: index)
            }
        }
    }

    private func closed(_ index: Int, _ connection: NWConnection) {
        state.withLock { $0.log[index].closed = true }
        connection.cancel()
    }

    /// `bytes=a-b` or `bytes=a-`; nil when it starts at or past the end (or can't be read).
    static func parseRange(_ spec: String, total: Int) -> Range<Int>? {
        guard spec.hasPrefix("bytes=") else { return nil }
        let parts = spec.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int(parts[0]), start >= 0, start < total else { return nil }
        let last = parts[1].isEmpty ? total - 1 : min(Int(parts[1]) ?? total - 1, total - 1)
        guard last >= start else { return nil }
        return start..<(last + 1)
    }
}
