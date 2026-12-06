import Foundation
@testable import JellyfinMusicCore
import Testing

/// MP3 songs through the output with the fake renderer (Phase 35, increment 5): a gapless join of
/// two downloaded parts of one LAME tone on the next sample (the encoder's delay and padding cut
/// from the file's own tag), and a streamed VBR MP3 scrubbed into a part not yet arrived (decision
/// B: it waits for the bytes from the audio's start, then lands on the exact sample).
@Suite("Engine output with MP3")
struct EngineAudioStreamOutputTests {
    static let cdTick = EngineOutputTests.cdTick

    @Test func twoPartsOfALAMEToneJoinOnTheNextSample() async throws {
        try await TemporaryFolder.with { folder in
            var songs: [EngineSong] = []
            var apple: [Int32] = []
            for part in 0..<2 {
                let url = folder.appending(path: "part-\(part).mp3")
                try AudioStreamFixture.tone("tone-vbr-\(part)").write(to: url)
                apple += try AudioStreamTestFiles.appleRead(url).values
                songs.append(EngineSong(tag: part + 1, source: try LocalFileSource(url: url), reader: .mp3))
            }
            let probe = EngineRendererProbe()
            let log = EngineLogLines()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songs[0], next: songs[1])
            // Both parts are 2 s at 44.1 kHz by their LAME tags (frames × 1152 − delay − padding).
            let join: Int64 = 88_200 * Self.cdTick
            let end = 2 * join
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            let buffers = probe.buffers
            #expect(EngineOutputTests.areContiguous(buffers))
            #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
            #expect(buffers.first { $0.ticks >= join }?.ticks == join, "the second part's first buffer on the tick after the first's last sample")
            #expect(EngineOutputTests.samples(buffers) == 176_400)
            #expect(EngineValues.difference(EngineOutputTests.values(buffers), apple) == nil)
            #expect(log.all.contains { $0.contains("song 1 open: 44100 Hz, 0 bit, 2 channels, 88200 samples") }, "\(log.text)")
            await output.stop()
        }
    }

    /// The open's cross-check line: Apple's packet table of LAME 4.0's CBR file is a frame long.
    @Test func theOpenLogsApplesDifferentCount() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.cbr)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "cbr.mp3")
            try fixture.data.write(to: url)
            let probe = EngineRendererProbe()
            let log = EngineLogLines()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(EngineSong(tag: 1, source: try LocalFileSource(url: url), reader: .mp3))
            _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            #expect(log.all.contains { $0.hasSuffix("song 1 mp3 total 366000 priming 576 from the file's tag; Apple's packet table 367152 priming 576") }, "\(log.text)")
            await output.stop()
        }
    }

    /// A streamed VBR MP3 whose body hangs at 40 KB until the test lets it go on: a scrub to 9.5 s
    /// (past the hang) waits for the bytes from the audio's start (the frames are counted to the
    /// target's, decision B) whatever the load, then starts on the asked sample with the samples of
    /// a decode from the start. Retries on: a request that times out during the hang is asked again
    /// from where it stopped and hangs there too.
    @Test func aStreamedVBRMP3ScrubbedIntoAPartNotYetArrivedWaitsThenLandsExactly() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        let reference = try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "vbr.mp3")
            try fixture.data.write(to: url)
            return try await AudioStreamTestFiles.decode(url, kind: .mp3).values
        }
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let hang = 40_000
            let (song, server) = try await rig.song(fixture.data, tag: 1, reader: .mp3, retries: true, log: log) {
                $0.interrupt(atFileByte: hang, .hang)
            }
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            let start = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            #expect(start.resumedAtSample == 0)

            let target: Int64 = 418_950
            let mark = probe.entries.count
            await output.seek(toSample: target)
            // Held at the hang: no byte past it can arrive, so the seek can't have landed.
            try await Task.sleep(for: .milliseconds(300))
            #expect(!events.starts.contains { $0.reason == .seek }, "\(log.text)")
            let arrived = await song.fetcher.snapshot.cachedRanges
            #expect(arrived.allSatisfy { $0.upperBound <= Int64(hang) }, "\(arrived)")
            server.endHangs(cutting: false)
            let seek = try #require(await events.first(timeout: .seconds(20)) {
                if case .started(let start) = $0, start.reason == .seek { return true }
                return false
            }, "\(log.text)")
            guard case .started(let landed) = seek else { return }
            #expect(landed.resumedAtSample == target)
            let landing = try #require(landed.landingFrameBytes)
            #expect(landing.lowerBound > Int64(hang))
            #expect(probe.entries.dropFirst(mark).contains(.flush))
            let after = probe.buffersSinceFlush
            #expect(after.first?.ticks == target * Self.cdTick)
            let values = EngineOutputTests.values(after)
            let count = Int64(values.count / 2)
            #expect(count > 0)
            #expect(EngineValues.difference(values, AudioStreamTestFiles.slice(reference, target..<target + count)) == nil)
            await output.stop()
        }
    }

    /// The end of a stream whose frames end before its tag's count: the song ends there, said once.
    @Test func aStreamEndingBeforeItsTagsCountEndsThereAndSaysSo() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let data = try AudioStreamTestFiles.xingFrames(fixture.data, 389)
            // Held at 60 KB until the song has started: its open sees a stream, not a whole file.
            let (song, server) = try await rig.song(data, tag: 1, reader: .mp3, retries: true, log: log) {
                $0.interrupt(atFileByte: 60_000, .hang)
            }
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe, options: EngineOptions(muted: true, maximumAhead: 30), log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            #expect(!log.all.contains { $0.contains("frames end at frame") }, "not known at the open")
            server.endHangs(cutting: false)
            let corrected = Int64(384 * 1_152 - 576)
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == corrected * Self.cdTick }, "\(log.text)")
            #expect(EngineOutputTests.samples(probe.buffers) == corrected)
            probe.setClock(corrected * Self.cdTick)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { $0 == .ended(song: 1) }, "\(log.text)")
            #expect(events.failure == nil)
            let said = log.all.filter { $0.hasSuffix("song 1 total \(corrected) samples, its open said \(389 * 1_152 - 576 - 792)") }
            #expect(said.count == 1, "\(log.text)")
            await output.stop()
        }
    }

    /// A stream whose frames end far short of its tag's count (a Xing count of 52 s more, then an
    /// appended ID3v2 tag whose body hangs): the total is corrected as soon as the count reaches the
    /// tag (`totalChanged`), and the next song opens near the real end, not the tag's.
    @Test func aCorrectedTotalOpensTheNextSongNearTheRealEnd() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        let second = try FLACFixture.shared(FLACFixture.cdName)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let tag = AudioStreamTestFiles.id3([("APIC", AudioStreamTestFiles.picture(200_000))])
            let data = try AudioStreamTestFiles.xingFrames(fixture.data, 384 + 2_000) + tag
            // Past the tag's header and the count's first reads: the file never arrives whole.
            let (songA, _) = try await rig.song(data, tag: 1, reader: .mp3, retries: true, log: log) {
                $0.interrupt(atFileByte: fixture.data.count + 50_000, .hang)
            }
            let (songB, serverB) = try await rig.song(second.data, tag: 2, log: log)
            let probe = EngineRendererProbe()
            var options = EngineOutputTests.safeOptions(ahead: 30, nearEnd: 2)
            // Never the whole song ahead: the feed doesn't reach its end before the clock is near it.
            options.maximumAhead = 1.5
            let output = EngineOutputTests.output(probe, options: options, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            // Every byte up to the hang has arrived: the next fetch of the feed (as the clock goes
            // on) hands over the tag's header with the frames before it.
            #expect(await EngineOutputTests.becomes(timeout: .seconds(20)) {
                await songA.fetcher.snapshot.cachedRanges.first.map { $0.upperBound >= Int64(fixture.data.count + 1_000) } == true
            }, "\(log.text)")
            let corrected = Int64(384 * 1_152 - 576)
            let end = corrected * Self.cdTick
            let oneSecond = Int64(44_100) * Self.cdTick
            for seconds in 1...8 {
                #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) {
                    (probe.buffers.last?.endTicks ?? 0) > Int64(seconds) * oneSecond + oneSecond / 4
                }, "\(log.text)")
                probe.setClock(Int64(seconds) * oneSecond)
                await output.lookAgain()
            }
            // The feed has counted the frames to the tag by now (it fetches as the clock goes on).
            #expect(await EngineOutputTests.happened(events) {
                $0 == .totalChanged(song: 1, sampleRate: 44_100, totalSamples: corrected)
            }, "\(log.text)")
            #expect(log.all.contains { $0.hasSuffix("song 1 total \(corrected) samples, its open said \(2_384 * 1_152 - 576 - 792)") }, "\(log.text)")
            let early = await output.snapshot()
            #expect(early.nextOpens == 0, "\(String(describing: early.lastNextOpen)) \(log.text)")
            probe.setClock(end - 19 * oneSecond / 10)
            await output.lookAgain()
            #expect(await EngineOutputTests.becomes(timeout: .seconds(20)) { await output.snapshot().nextOpens == 1 }, "\(log.text)")
            #expect(await output.snapshot().lastNextOpen == .nearEnd)
            #expect(await serverB.waitUntil { !$0.isEmpty })
            await output.stop()
        }
    }

    /// A stream with an APE footer whose size points into its frames: no total smaller than its
    /// frames' is ever said, and the log says once that the tags were ignored.
    @Test func aStreamWithABogusAPEFooterNeverSaysAShorterTotal() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.noTag)
        let footer = Data("APETAGEX".utf8) + AudioStreamTestFiles.little32(2_000) + AudioStreamTestFiles.little32(40_032)
            + AudioStreamTestFiles.little32(1) + AudioStreamTestFiles.little32(0) + Data(count: 8)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            // Held at 20 KB until the song has started: under load the whole file could otherwise
            // arrive before the open, which then counts it as a download (its total in `.opened`,
            // no `.totalChanged`).
            let (song, server) = try await rig.song(fixture.data + footer, tag: 1, reader: .mp3, retries: true, log: log) {
                $0.setPace(RangeTestServer.Pace(chunk: 8_192, interval: .milliseconds(5)))
                $0.interrupt(atFileByte: 20_000, .hang)
            }
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            #expect(events.all.contains { if case .opened(_, _, _, _, 0, _, _, _, _) = $0 { true } else { false } }, "opened as a stream, total unknown")
            server.endHangs(cutting: false)
            let total = fixture.listing.totalSamples
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == total * Self.cdTick }, "\(log.text)")
            // The event comes through the output's event stream, which may trail the last buffer
            // under load (seen 2 of 3 full runs at load 7.8 with an empty list): wait for it.
            func totals() -> [Int64] {
                events.all.compactMap { if case .totalChanged(_, _, let samples) = $0 { samples } else { nil } }
            }
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { !totals().isEmpty }, "\(log.text)")
            #expect(totals() == [total], "\(totals())")
            #expect(log.all.filter { $0.hasSuffix("song 1 tags at the end disagree with the frames: ignored") }.count == 1, "\(log.text)")
            await output.stop()
        }
    }
}
