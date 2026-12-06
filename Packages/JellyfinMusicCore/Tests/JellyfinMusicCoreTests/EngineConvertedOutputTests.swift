import Foundation
@testable import JellyfinMusicCore
import Testing

extension ConvertedSongSuites {
/// Converted songs through the output with the fake renderer (Phase 35, increment 6): the song's
/// bytes from a `ProgressiveFetcher` against the loopback server (chunked, as the user's server
/// sends it), read by the ADTS reader. First sound while it arrives, a scrub in place, the real
/// end, cuts, joins, the next song fetched ahead, removal.
/// One test at a time (loopback servers and sessions in each; see `ProgressiveFetcherTests`).
@Suite("Engine output with converted songs", .serialized)
struct EngineConvertedOutputTests {
    static let cdTick = EngineOutputTests.cdTick
    static let pace = RangeTestServer.Pace(chunk: 4_096, interval: .milliseconds(1))
    /// `ffmpeg`'s AAC after a seek isn't bit-exact (other noise where its encoder left noise to
    /// the decoder): measured up to 1,000 of 32,768 on pink noise.
    static let seekTolerance: Int32 = 2_000

    /// The song is still arriving when it opens and starts (the server holds its body at the
    /// middle until the song has started, so the order is certain whatever the load): opened
    /// without a total or a length, both learnt when the transfer has ended.
    @Test func aConvertedSongStartsWhileItArrivesAndPlaysToItsRealEnd() async throws {
        let stream = try ConvertedTestStream.make()
        let reference = try await stream.decoded()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, fetcher, server) = try await rig.convertedSong(stream.data, log: log) {
                $0.interrupt(atFileByte: stream.edges[stream.frames / 2], .hang)
            }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            let start = try #require(await EngineOutputTests.start(events, .load, timeout: .seconds(20)), "\(log.text)")
            #expect(start.resumedAtSample == 0)
            #expect(!(await fetcher.snapshot.isComplete), "started while the song was still arriving")
            server.endHangs(cutting: false)
            let end = stream.samples * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            let buffers = probe.buffers
            #expect(EngineOutputTests.areContiguous(buffers))
            #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
            #expect(EngineOutputTests.samples(buffers) == stream.samples)
            #expect(EngineValues.difference(EngineOutputTests.values(buffers), reference) == nil)
            // Opened without a total or a length; both learnt when the transfer ended.
            let opened = events.all.first { if case .opened = $0 { true } else { false } }
            #expect(opened == .opened(song: 1, sampleRate: 44_100, bitsPerSample: 0, channels: 2, totalSamples: 0, audioStart: 0, fileLength: 0, layout: "stereo", codec: .aac))
            let total = await events.first(timeout: .seconds(20)) { $0 == .totalChanged(song: 1, sampleRate: 44_100, totalSamples: stream.samples) }
            #expect(total != nil, "\(log.text)")
            #expect(await fetcher.snapshot.isComplete)
            #expect(server.requests.count == 1)
            #expect(server.requests.first?.range == nil)
            #expect(events.failure == nil)
            await output.stop()
        }
    }

    /// The other order, as common on a fast server (a 30 s song arrived in 0.42 s on the user's):
    /// the whole transfer is done before the song opens. The open then knows the length and the
    /// total (it counts the frames as a download's does), no later total follows, and the song
    /// plays to its end.
    @Test func aConvertedSongThatArrivedBeforeItsOpenIsOpenedWithItsTotal() async throws {
        let stream = try ConvertedTestStream.make()
        let reference = try await stream.decoded()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, fetcher, server) = try await rig.convertedSong(stream.data, log: log)
            // Read to its end before the output gets it.
            #expect(try await ProgressiveFetcherTests.readAll(fetcher) == stream.data)
            #expect(await fetcher.snapshot.isComplete)
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: .seconds(20)), "\(log.text)")
            let end = stream.samples * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { log.all.contains { $0.contains("song 1 fully enqueued") } }, "\(log.text)")
            // Events trail the log: a seek's start is said after everything the feed said before
            // it, so once it is here a `.totalChanged` of the first pass would be here too.
            let firstPass = probe.buffers
            await output.seek(toSample: 2_048)
            let sought = await events.first(timeout: .seconds(20)) { if case .started(let start) = $0 { start.reason == .seek } else { false } }
            #expect(sought != nil, "\(log.text)")
            let opened = events.all.first { if case .opened = $0 { true } else { false } }
            #expect(opened == .opened(song: 1, sampleRate: 44_100, bitsPerSample: 0, channels: 2, totalSamples: stream.samples, audioStart: 0,
                                      fileLength: Int64(stream.data.count), layout: "stereo", codec: .aac))
            #expect(!events.all.contains { if case .totalChanged = $0 { true } else { false } }, "the open said the total: \(events.all)")
            #expect(EngineValues.difference(EngineOutputTests.values(firstPass), reference) == nil)
            #expect(server.requests.count == 1)
            #expect(events.failure == nil)
            await output.stop()
        }
    }

    /// Decision 3: a scrub into the part that has arrived plays in place, without a request.
    @Test func aScrubInsideWhatHasArrivedNeedsNoRequestAndLandsOnTheSample() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let reference = try await stream.decoded()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            // The body hangs at three quarters: the song is still arriving while it is scrubbed.
            let hang = stream.edges[stream.frames * 3 / 4]
            let (song, fetcher, server) = try await rig.convertedSong(stream.data, log: log) { $0.interrupt(atFileByte: hang, .hang) }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: .seconds(20)), "\(log.text)")
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) {
                (probe.buffers.last?.endTicks ?? 0) >= Int64(stream.frames / 2) * 1_024 * Self.cdTick
            }, "\(log.text)")
            for target in [Int64(stream.frames / 3) * 1_024 + 100, 5_000, 0] {
                let mark = events.all.count
                await output.seek(toSample: target)
                let seek = await events.first(timeout: .seconds(20)) {
                    if case .started(let start) = $0, start.reason == .seek, start.askedSample == target { return true }
                    return false
                }
                guard case .started(let landed)? = seek else {
                    Issue.record("no start after the seek to \(target): \(events.all.dropFirst(mark))\n\(log.text)")
                    return
                }
                #expect(landed.resumedAtSample == target)
                #expect(landed.requests == 1)
                let after = probe.buffersSinceFlush
                #expect(after.first?.ticks == target * Self.cdTick)
                let values = EngineOutputTests.values(after)
                let count = min(Int64(values.count / 2), 8_192)
                let found = AudioStreamTestFiles.slice(values, 0..<count)
                let difference = try #require(AudioStreamTestFiles.largestDifference(found, AudioStreamTestFiles.slice(reference, target..<target + count)))
                // A start at 0:00 is the first play's samples exactly (a new decoder); any other is a seek.
                #expect(difference <= (target == 0 ? 0 : Self.seekTolerance), "at \(target): \(difference)")
            }
            #expect(server.requests.count == 1, "no scrub asked the server")
            #expect(!(await fetcher.snapshot.isComplete))
            #expect(events.failure == nil)
            await output.stop()
        }
    }

    /// C2: a cut is a failure, never an end. What arrived is enqueued first; nothing is asked again.
    @Test(arguments: [RangeTestServer.Interruption.breakOff, .cut])
    func aTransferCutMidSongPlaysWhatArrivedThenFailsAsNetwork(_ interruption: RangeTestServer.Interruption) async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let half = stream.frames / 2
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            // Inside a frame: seen by the transport (the chunk broken off) or only by the frames
            // (the connection closed between two chunks). The clean close comes only once the
            // fetcher has every byte before it (the body is held there first): right after the
            // bytes, under load, `URLSession` may drop some of them.
            let cut = stream.edges[half] + 30
            let (song, fetcher, server) = try await rig.convertedSong(stream.data, log: log) {
                if interruption == .cut {
                    $0.interrupt(atFileByte: cut, .hang)
                } else {
                    $0.setPace(Self.pace)
                    $0.interrupt(atFileByte: cut, interruption)
                }
            }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            if interruption == .cut {
                #expect(await ProgressiveFetcherTests.has(fetcher, cut), "\(log.text)")
                server.endHangs(cutting: true)
            }
            // What arrived is enqueued and plays; the failure comes when the clock has played it
            // (at once only when too little arrived for a start, which a broken chunk can cause:
            // `URLSession` may drop bytes before it).
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20)) {
                events.failure != nil || log.all.contains { $0.contains("for good: what is enqueued plays first") }
            }, "\(log.text)")
            if events.failure == nil {
                _ = await EngineOutputTests.start(events, .load, timeout: .seconds(20))
                try await Task.sleep(for: .milliseconds(100))
                #expect(events.failure == nil, "no failure while what arrived plays: \(log.text)")
                if interruption == .cut {
                    // Every byte before a clean close arrives: every whole frame but the last (which
                    // Apple's parser gives only once it has seen the next one's header) is enqueued.
                    #expect(EngineOutputTests.samples(probe.buffers) >= Int64(half - 2) * 1_024, "\(log.text)")
                }
                probe.setClock(probe.buffers.last?.endTicks ?? 0)
                await output.lookAgain()
            }
            let failure = await EngineOutputTests.failure(events, timeout: .seconds(20))
            #expect(failure == .playback(.network), "\(log.text)")
            #expect(!events.all.contains { if case .ended = $0 { true } else { false } }, "a cut is never an end")
            #expect(EngineOutputTests.samples(probe.buffers) <= Int64(half) * 1_024)
            #expect(server.requests.count == 1)
            let snapshot = await fetcher.snapshot
            #expect(snapshot.lastFailure == .network && snapshot.pendingRetryDelay == nil && !snapshot.isFetching)
            await output.stop()
        }
    }

    /// The user's answer of 2026-11-24: a transfer that ends without an error on a whole frame is
    /// the song's end, also when the song would be longer.
    @Test func aTransferThatEndsOnAFramesEdgeIsTheSongsEnd() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let half = stream.frames / 2
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            // Held at the half until the song has started and the fetcher has every byte before it
            // (so it opens without a total, and no byte is lost at the close, whatever the load);
            // then the connection is closed there, between two chunks.
            let (song, fetcher, server) = try await rig.convertedSong(stream.data, log: log) {
                $0.interrupt(atFileByte: stream.edges[half], .hang)
            }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: .seconds(20)), "\(log.text)")
            #expect(await ProgressiveFetcherTests.has(fetcher, stream.edges[half]), "\(log.text)")
            server.endHangs(cutting: true)
            let end = Int64(half) * 1_024 * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            let total = await events.first(timeout: .seconds(20)) { $0 == .totalChanged(song: 1, sampleRate: 44_100, totalSamples: Int64(half) * 1_024) }
            #expect(total != nil, "\(log.text)")
            #expect(log.all.contains { $0.contains("song 1 fully enqueued") }, "\(log.text)")
            #expect(events.failure == nil)
            await output.stop()
        }
    }

    /// A pause of the server in the middle of the body: the song goes on when the bytes do.
    @Test func aPauseInTheTransferIsWaitedThrough() async throws {
        let stream = try ConvertedTestStream.make()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, _, server) = try await rig.convertedSong(stream.data, log: log) {
                $0.setPace(Self.pace)
                $0.interrupt(atFileByte: 30_000, .pause(.milliseconds(400)))
            }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            let end = stream.samples * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            #expect(EngineOutputTests.areContiguous(probe.buffers))
            #expect(server.requests.count == 1)
            await output.stop()
        }
    }

    /// Joins into and out of a converted song on the next sample of the timeline (C10: recorded,
    /// the stream itself carries the encoder's priming): converted to converted, a download to
    /// converted, converted to a download.
    @Test func joinsIntoAndOutOfAConvertedSongAreOnTheNextSample() async throws {
        let stream = try ConvertedTestStream.make()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let tone = try rig.writeFile(try AudioStreamFixture.tone("tone-vbr-0"), name: "tone.mp3")
            func local(_ tag: Int) throws -> EngineSong { EngineSong(tag: tag, source: try LocalFileSource(url: tone), reader: .mp3) }
            func converted(_ tag: Int) async throws -> EngineSong {
                try await rig.convertedSong(stream.data, tag: tag, log: log) { $0.setPace(Self.pace) }.song
            }
            // The tone is 2 s (88,200 samples) by its LAME tag.
            let pairs: [(String, EngineSong, EngineSong, Int64, Int64)] = [
                ("converted to converted", try await converted(1), try await converted(2), stream.samples, stream.samples),
                ("download to converted", try local(3), try await converted(4), 88_200, stream.samples),
                ("converted to download", try await converted(5), try local(6), stream.samples, 88_200),
            ]
            for (name, first, second, firstSamples, secondSamples) in pairs {
                let probe = EngineRendererProbe()
                let output = EnginePCMOutputTests.output(probe, log: log)
                let events = EngineEventLog.collecting(output)
                await output.load(first, next: second)
                let join = firstSamples * Self.cdTick
                let end = join + secondSamples * Self.cdTick
                #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(name): \(log.text)")
                let buffers = probe.buffers
                #expect(EngineOutputTests.areContiguous(buffers), "\(name)")
                #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe), "\(name)")
                #expect(buffers.first { $0.ticks >= join }?.ticks == join, "\(name): the second song's first buffer on the tick after the first's last sample")
                #expect(EngineOutputTests.samples(buffers) == firstSamples + secondSamples, "\(name)")
                #expect(log.all.contains { $0.contains("song \(second.tag) follows song \(first.tag) at tick \(join)") }, "\(name): \(log.text)")
                await output.stop()
            }
        }
    }

    /// "Only the next converted song is fetched ahead": opened ahead, its one request runs to its
    /// end though its fill is held (a held answer couldn't be asked again), and the join then needs
    /// nothing from the server.
    @Test func theNextConvertedSongIsFetchedWholeAheadWithOneRequest() async throws {
        let stream = try ConvertedTestStream.make()
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            // The current song hangs before its end, so the feed can't have reached the next one.
            let (current, _, currentServer) = try await rig.convertedSong(stream.data, tag: 1, log: log) {
                $0.interrupt(atFileByte: stream.edges[stream.frames / 2], .hang)
            }
            let (next, nextFetcher, nextServer) = try await rig.convertedSong(stream.data, tag: 2, log: log) { $0.setPace(Self.pace) }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(current, next: next)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: .seconds(20)), "\(log.text)")
            var complete = false
            for _ in 0..<2_000 where !complete {
                complete = await nextFetcher.snapshot.isComplete
                if !complete { try await Task.sleep(for: .milliseconds(10)) }
            }
            #expect(complete, "the next song arrived whole while the current one was still arriving: \(log.text)")
            #expect((probe.buffers.last?.endTicks ?? 0) <= stream.samples * Self.cdTick, "nothing of the next song is enqueued yet")
            currentServer.endHangs(cutting: false)
            let end = 2 * stream.samples * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            #expect(EngineOutputTests.areContiguous(probe.buffers))
            #expect(nextServer.requests.count == 1)
            #expect(currentServer.requests.count == 1)
            await output.stop()
        }
    }

    /// Every transfer of a removed song is cancelled at once: the current one at a stop, the next
    /// one when another song takes its place.
    @Test func removingAConvertedSongCancelsItsTransfer() async throws {
        let stream = try ConvertedTestStream.make(repeats: 2)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let hang = stream.edges[stream.frames / 2]
            let (current, _, currentServer) = try await rig.convertedSong(stream.data, tag: 1, log: log) { $0.interrupt(atFileByte: hang, .hang) }
            let (next, _, nextServer) = try await rig.convertedSong(stream.data, tag: 2, log: log) { $0.interrupt(atFileByte: hang, .hang) }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(current, next: next)
            _ = try #require(await EngineOutputTests.start(events, .load, timeout: .seconds(20)), "\(log.text)")
            #expect(await nextServer.waitUntil { $0.count == 1 }, "the next song was opened ahead")
            await output.setNext(nil)
            #expect(await nextServer.waitUntil { $0.first?.clientClosedEarly == true }, "\(log.text)")
            #expect(currentServer.requests.first?.clientClosedEarly == false)
            await output.stop()
            #expect(await currentServer.waitUntil { $0.first?.clientClosedEarly == true }, "\(log.text)")
        }
    }
}
}
