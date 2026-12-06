import AVFoundation
import Foundation
@testable import JellyfinMusicCore
import Testing

/// MP4-family and CAF songs through the output with the fake renderer (Phase 35, increment 5b):
/// gapless joins on the next sample (M4A to M4A, a CAF to a MOV, Apple Lossless to a streamed FLAC
/// of another rate), a streamed file with `moov` first on one request, one with `moov` at the end
/// opened without its audio (the requests counted) and scrubbed into a part not yet arrived with
/// one request at the packet's byte, and a streamed AAC scrub whose request starts at the
/// pre-roll's packet.
@Suite("Engine output with MP4 and CAF")
struct EngineAudioFileOutputTests {
    static let cdTick = EngineOutputTests.cdTick

    /// A generated file as a download: its song (`reader` by its container), its file, Apple's read.
    static func download(_ name: String, in folder: URL, tag: Int) throws -> (song: EngineSong, url: URL, apple: [Int32]?) {
        let fixture = try AudioFileFixture.load(name)
        let url = try fixture.write(in: folder)
        let apple = name == AudioFileFixture.mov ? nil : try AudioFileTestFiles.appleRead(url, bits: fixture.outputBits).values
        return (EngineSong(tag: tag, source: try LocalFileSource(url: url), reader: fixture.kind), url, apple)
    }

    /// A fetcher that never gives up on a body the test holds (60 s without a byte), without retries.
    static func patientOptions(reachAhead: Int64 = RangeFetcher.Options().reachAhead) -> RangeFetcher.Options {
        RangeFetcher.Options(
            idleTimeout: .seconds(60), reachAhead: reachAhead, fillsInBackground: false, retryDelays: [.milliseconds(100)],
            maximumRetryDelay: .milliseconds(100), maximumConsecutiveRetries: 0
        )
    }

    static func seekStart(_ events: EngineEventLog) async -> EngineOutput.Start? {
        let event = await events.first(timeout: .seconds(20)) {
            if case .started(let start) = $0, start.reason == .seek { return true }
            return false
        }
        if case .started(let start)? = event { return start }
        return nil
    }

    static func loadStart(_ events: EngineEventLog) async -> EngineOutput.Start? {
        let event = await events.first(timeout: .seconds(20)) {
            if case .started(let start) = $0, start.reason == .load { return true }
            return false
        }
        if case .started(let start)? = event { return start }
        return nil
    }

    // MARK: - Joins

    /// Two downloaded M4A files (Apple's AAC with `iTunSMPB`, priming 2112; `ffmpeg`'s with an edit
    /// list, priming 1024): the second one's first buffer on the tick after the first's last
    /// sample, no flush, every sample of both as Apple's file reading gives them.
    @Test func twoM4AsJoinOnTheNextSample() async throws {
        try await TemporaryFolder.with { folder in
            let a = try Self.download(AudioFileFixture.afAAC, in: folder, tag: 1)
            let b = try Self.download(AudioFileFixture.ffAACFast, in: folder, tag: 2)
            let probe = EngineRendererProbe()
            let log = EngineLogLines()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(a.song, next: b.song)
            let start = try #require(await Self.loadStart(events), "\(log.text)")
            #expect(start.requests == 0, "no request: local files")
            let join: Int64 = 132_300 * Self.cdTick
            let end = 2 * join
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            let buffers = probe.buffers
            #expect(EngineOutputTests.areContiguous(buffers))
            #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
            #expect(buffers.first?.ticks == 0)
            #expect(buffers.first { $0.ticks >= join }?.ticks == join, "the second file's first buffer on the tick after the first's last sample")
            #expect(EngineOutputTests.samples(buffers) == 264_600)
            #expect(EngineValues.difference(EngineOutputTests.values(buffers), (a.apple ?? []) + (b.apple ?? [])) == nil)
            #expect(log.all.contains { $0.hasSuffix("song 1 open: 44100 Hz, 0 bit, 2 channels, 132300 samples, audio from byte 4096, codec aac") }, "\(log.text)")
            #expect(log.all.contains { $0.hasSuffix("song 1 mp4 moov 1366 bytes before mdat; total 132300 priming 2112 from the packet table") }, "\(log.text)")
            #expect(log.all.contains { $0.hasSuffix("song 2 mp4 moov 1286 bytes before mdat; total 132300 priming 1024 from the packet table") }, "\(log.text)")

            probe.setClock(join + 10 * Self.cdTick)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { if case .songChanged(song: 2, joinTick: .some(join)) = $0 { true } else { false } })
            probe.setClock(end)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { $0 == .ended(song: 2) }, "\(log.text)")
            await output.stop()
        }
    }

    /// A downloaded CAF with AAC, then a downloaded MOV (stored as `.m4a`, its `moov` at the end,
    /// rewritten for Apple's parser): the same join; the MOV's samples are its M4A twin's.
    @Test func aCAFWithAACJoinsAMOVOnTheNextSample() async throws {
        try await TemporaryFolder.with { folder in
            let a = try Self.download(AudioFileFixture.cafAAC, in: folder, tag: 1)
            let twin = try Self.download(AudioFileFixture.ffAACEnd, in: folder, tag: 3)
            await twin.song.source.close()
            let stored = folder.appending(path: "download.m4a")
            try AudioFileFixture.load(AudioFileFixture.mov).data.write(to: stored)
            #expect(EngineReaderKind.forLocalFile(stored) == .mp4)
            let b = EngineSong(tag: 2, source: try LocalFileSource(url: stored), reader: .mp4)
            let probe = EngineRendererProbe()
            let log = EngineLogLines()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(a.song, next: b)
            _ = try #require(await Self.loadStart(events), "\(log.text)")
            let join: Int64 = 132_300 * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == 2 * join }, "\(log.text)")
            let buffers = probe.buffers
            #expect(EngineOutputTests.areContiguous(buffers))
            #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
            #expect(buffers.first { $0.ticks >= join }?.ticks == join)
            #expect(EngineValues.difference(EngineOutputTests.values(buffers), (a.apple ?? []) + (twin.apple ?? [])) == nil)
            #expect(log.all.contains { $0.hasSuffix("song 1 caf header 4096 bytes; total 132300 priming 2112 from the packet table") }, "\(log.text)")
            #expect(log.all.contains { $0.contains("song 2 mp4 moov 1345 bytes after mdat, mov sound description rewritten;") }, "\(log.text)")
            await output.stop()
        }
    }

    /// A downloaded Apple Lossless M4A (44.1 kHz, 16 bit) followed by a streamed FLAC (96 kHz,
    /// 24 bit): the FLAC's first buffer on the tick after the M4A's last sample, each at its own
    /// rate and sample size, bit for bit.
    @Test func anAppleLosslessM4AJoinsAStreamedFLACOfAnotherRateOnTheNextSample() async throws {
        let flac = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            try await TemporaryFolder.with { folder in
                let a = try Self.download(AudioFileFixture.afALAC16, in: folder, tag: 1)
                let (songB, _) = try await rig.song(flac.data, tag: 2)
                let probe = EngineRendererProbe()
                let log = EngineLogLines()
                let output = EnginePCMOutputTests.output(probe, log: log)
                let events = EngineEventLog.collecting(output)
                await output.load(a.song, next: songB)
                _ = try #require(await Self.loadStart(events), "\(log.text)")
                let flacTick = try #require(EngineTime.ticksPerSample(flac.sampleRate))
                let join: Int64 = 44_100 * Self.cdTick
                let end = join + flac.totalSamples * flacTick
                #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
                #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
                let buffers = probe.buffers
                #expect(EngineOutputTests.areContiguous(buffers))
                let first = buffers.filter { $0.sampleRate == 44_100 }
                let second = buffers.filter { $0.sampleRate == Double(flac.sampleRate) }
                #expect(flac.sampleRate == 96_000)
                #expect(first.count + second.count == buffers.count)
                #expect(first.last?.endTicks == join)
                #expect(second.first?.ticks == join)
                #expect(first.allSatisfy { $0.bitsPerChannel == 16 })
                #expect(second.allSatisfy { $0.bitsPerChannel == 32 })
                #expect(EngineValues.difference(EngineOutputTests.values(first), a.apple ?? []) == nil)
                #expect(EngineValues.difference(EngineOutputTests.values(second), EngineValues.reference(flac, 0..<flac.totalSamples)) == nil)
                await output.stop()
            }
        }
    }

    /// 24-bit Apple Lossless comes out as 32-bit samples (the sample in the high bits, what the
    /// volume scaling expects), as Apple's file reading gives them at 32 bits.
    @Test func a24BitAppleLosslessM4APlaysAs32BitSamples() async throws {
        try await TemporaryFolder.with { folder in
            let a = try Self.download(AudioFileFixture.afALAC24, in: folder, tag: 1)
            let probe = EngineRendererProbe()
            let log = EngineLogLines()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(a.song)
            _ = try #require(await Self.loadStart(events), "\(log.text)")
            let end: Int64 = 44_100 * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            let buffers = probe.buffers
            #expect(buffers.allSatisfy { $0.bitsPerChannel == 32 && $0.channels == 2 })
            let values = EngineOutputTests.values(buffers)
            #expect(EngineValues.difference(values, a.apple ?? []) == nil)
            #expect(values.allSatisfy { $0 & 0xFF == 0 }, "24 bits in the high bits")
            #expect(values.contains { $0 & 0xFF00 != 0 }, "more than 16 bits")
            await output.stop()
        }
    }

    /// Apple Lossless whose open could only say every packet's samples (45,056: no packet table,
    /// and `stts` in another scale), followed by another song: the decoder cuts the last packet, the
    /// total is corrected to 44,100 and said (`totalChanged`, a log line), and the next song's
    /// first buffer is on the tick after the real last sample, with no flush.
    @Test func appleLosslessWithACorrectedTotalSaysItAndJoinsOnTheNextSample() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.ffALAC)
        try await TemporaryFolder.with { folder in
            let expected = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: .mp4).values
            let url = folder.appending(path: "scale.m4a")
            try AudioFileTestFiles.withoutATotal(fixture.data).write(to: url)
            let a = EngineSong(tag: 1, source: try LocalFileSource(url: url), reader: .mp4)
            let b = try Self.download(AudioFileFixture.afALAC16, in: folder, tag: 2)
            let probe = EngineRendererProbe()
            let log = EngineLogLines()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(a, next: b.song)
            _ = try #require(await Self.loadStart(events), "\(log.text)")
            let join: Int64 = 44_100 * Self.cdTick
            let end = 2 * join
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            let buffers = probe.buffers
            #expect(EngineOutputTests.areContiguous(buffers))
            #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
            #expect(buffers.first { $0.ticks >= join }?.ticks == join, "the next song on the tick after the real last sample")
            #expect(EngineOutputTests.samples(buffers) == 88_200)
            #expect(EngineValues.difference(EngineOutputTests.values(buffers), expected + (b.apple ?? [])) == nil)
            #expect(events.all.contains { if case .opened(song: 1, _, _, _, 45_056, _, _, _, _) = $0 { true } else { false } }, "the open said every packet's samples")
            // The event may trail the last buffer under load: waited for.
            func totals() -> [Int64] {
                events.all.compactMap { if case .totalChanged(song: 1, _, let samples) = $0 { samples } else { nil } }
            }
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { !totals().isEmpty }, "\(log.text)")
            #expect(totals() == [44_100], "\(totals())")
            #expect(log.all.filter { $0.hasSuffix("song 1 total 44100 samples, its open said 45056") }.count == 1, "\(log.text)")
            probe.setClock(join + 10 * Self.cdTick)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { if case .songChanged(song: 2, joinTick: .some(join)) = $0 { true } else { false } })
            await output.stop()
        }
    }

    // MARK: - Streams

    /// A streamed MP4 with a picture track before its sound track (two frames between the sound's
    /// packets): the sound plays, every sample as `AVAudioFile` reads it, on the one request that a
    /// file this small takes; the picture's bytes arrive with the rest (the reader gives Apple's
    /// parser every byte from the first packet on, and the parser passes over them).
    @Test func aStreamedMP4WithAPictureTrackPlaysItsSound() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.videoMP4)
        let apple = try await TemporaryFolder.with { folder in
            try AudioFileTestFiles.appleRead(try fixture.write(in: folder), bits: 16)
        }
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let (song, server) = try await rig.song(fixture.data, tag: 1, reader: .mp4, options: Self.patientOptions(), log: log)
            let probe = EngineRendererProbe()
            let output = EnginePCMOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            let start = try #require(await Self.loadStart(events), "\(log.text)")
            #expect(start.requests == 1, "\(log.text)")
            let end: Int64 = 44_100 * Self.cdTick
            #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            #expect(EngineValues.difference(EngineOutputTests.values(probe.buffers), apple.values) == nil)
            let ranges = server.requests.map { $0.range ?? "none" }
            #expect(ranges == ["bytes=0-"], "\(ranges)")
            #expect(events.failure == nil)
            await output.stop()
        }
    }

    /// A streamed M4A as `AVAudioFile` writes it (`moov`, a `free` box of some 18 KB, `mdat`) and
    /// a streamed CAF with Apple Lossless: each opens and starts on the one request that then
    /// reads on into the audio.
    @Test func aStreamedM4AWithItsMoovFirstAndAStreamedCAFStartOnOneRequest() async throws {
        try await TemporaryFolder.with { folder in
            for (name, reader) in [("a.m4a", EngineReaderKind.mp4), ("a.caf", .caf)] {
                let url = folder.appending(path: name)
                try AudioFileTestFiles.writeAppleLossless(url, seconds: 2)
                let file = try Data(contentsOf: url)
                let apple = try AudioFileTestFiles.appleRead(url, bits: 16)
                if reader == .mp4 { #expect(AudioFileTestFiles.boxTypes(file) == ["ftyp", "moov", "free", "mdat"]) }
                let log = EngineLogLines()
                try await EngineTestRig.withRig { rig in
                    let (song, server) = try await rig.song(file, tag: 1, reader: reader, options: Self.patientOptions(), log: log) {
                        $0.setPace(RangeTestServer.Pace(chunk: 8_192, interval: .milliseconds(5)))
                    }
                    let probe = EngineRendererProbe()
                    let output = EnginePCMOutputTests.output(probe, log: log)
                    let events = EngineEventLog.collecting(output)
                    await output.load(song)
                    let start = try #require(await Self.loadStart(events), "\(name) \(log.text)")
                    #expect(start.resumedAtSample == 0)
                    #expect(start.requests == 1, "\(name) \(log.text)")
                    let end: Int64 = 88_200 * Self.cdTick
                    #expect(await EngineOutputTests.waitUntil(events, timeout: .seconds(20), log: log) { probe.buffers.last?.endTicks == end }, "\(name) \(log.text)")
                    let ranges = server.requests.map { $0.range ?? "none" }
                    #expect(ranges == ["bytes=0-"], "\(name) \(ranges)")
                    #expect(EngineValues.difference(EngineOutputTests.values(probe.buffers), apple.values) == nil, "\(name)")
                    await output.stop()
                }
            }
        }
    }

    /// A 30 s Apple Lossless M4A (4.8 MB) with its `moov` at the end, at about 800 KB/s, everything
    /// past its first megabyte held back for the whole test. The open takes three requests: the one from
    /// the file's start (the box heads up to `mdat`'s), one at `mdat`'s end for the `moov`, and one
    /// back into the audio where the first stopped; the song starts while most of `mdat` can't have
    /// arrived (it isn't read through to reach the `moov`). A scrub to 25 s, more than the
    /// fetcher's 2 MiB reach past the held byte, is one more request, at the byte of the packet that
    /// holds the sample (Apple Lossless needs no packets before it), and lands on the sample.
    @Test func aStreamedM4AWithItsMoovAtTheEndOpensWithoutItsAudioAndAScrubAsksAtThePacketsByte() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "long.m4a")
            try AudioFileTestFiles.writeAppleLossless(url, seconds: 30)
            let apple = try AudioFileTestFiles.appleRead(url, bits: 16)
            #expect(apple.frames == 30 * 44_100)
            let file = try AudioFileTestFiles.movingMovieToTheEnd(try Data(contentsOf: url))
            let boxes = AudioFileTestFiles.boxes(file)
            #expect(AudioFileTestFiles.boxTypes(file) == ["ftyp", "free", "free", "mdat", "moov"])
            let mdat = try #require(boxes.first { $0.type == "mdat" })
            let moov = try #require(boxes.last)
            let hang = 1_000_000
            let target: Int64 = 25 * 44_100
            let packet = target / 4_096
            // Nothing moved in the file: the packet is where it was before the `moov` was.
            let byte = try #require(try AudioFileTestFiles.packetOffset(url, packet: packet))
            try #require(byte - Int64(hang) > RangeFetcher.Options().reachAhead)
            try #require(mdat.offset + mdat.size == moov.offset && byte < Int64(moov.offset))

            let log = EngineLogLines()
            try await EngineTestRig.withRig { rig in
                let (song, server) = try await rig.song(file, tag: 1, reader: .mp4, options: Self.patientOptions(), log: log) {
                    $0.setPace(RangeTestServer.Pace(chunk: 8_192, interval: .milliseconds(10)))
                    $0.interrupt(atFileByte: hang, .hang)
                }
                let probe = EngineRendererProbe()
                let output = EngineOutputTests.output(probe, log: log)
                let events = EngineEventLog.collecting(output)
                await output.load(song)
                let start = try #require(await Self.loadStart(events), "\(log.text)")
                #expect(start.resumedAtSample == 0)
                #expect(events.openedSongs == [1])
                // The song plays, and no byte of `mdat` past the held one has arrived.
                let arrived = await song.fetcher.snapshot.cachedRanges
                #expect(arrived.allSatisfy { $0.upperBound <= Int64(hang) || $0.lowerBound >= Int64(moov.offset) }, "\(arrived)")
                #expect(arrived.contains { $0.lowerBound == Int64(moov.offset) && $0.upperBound == Int64(file.count) }, "\(arrived)")
                #expect(log.all.contains { $0.hasSuffix("song 1 mp4 moov \(moov.size) bytes after mdat; total 1323000 priming 0 from the packet table") }, "\(log.text)")

                #expect(await server.waitUntil(timeout: .seconds(20)) { $0.count >= 3 }, "\(log.text)")
                let opening = server.requests.map { $0.range ?? "none" }
                #expect(opening.count == 3, "the third one is held: no fourth before the scrub: \(opening)")
                #expect(opening.first == "bytes=0-", "\(opening)")
                #expect(opening.dropFirst().first == "bytes=\(moov.offset)-", "the moov, from mdat's end: \(opening)")
                // Back into the audio, from where the first request stopped to where the `moov` begins.
                let back = try #require(opening.last)
                #expect(back.hasSuffix("-\(moov.offset - 1)"), "\(opening)")
                let from = try #require(Int(back.dropFirst("bytes=".count).prefix { $0 != "-" }))
                #expect(from > mdat.offset && from <= hang, "\(opening)")
                #expect(start.requests <= 3)

                let mark = probe.entries.count
                await output.seek(toSample: target)
                let seek = try #require(await Self.seekStart(events), "\(log.text)")
                #expect(seek.resumedAtSample == target)
                #expect(seek.landingFirstSample == packet * 4_096)
                #expect(seek.samplesDropped == target - packet * 4_096)
                #expect(seek.landingFrameBytes?.lowerBound == byte)
                // The fourth request is the scrub's, from the packet's byte to where the `moov`
                // begins; once it is done the fill may go back to the held part with another.
                let ranges = server.requests.map { $0.range ?? "none" }
                #expect(ranges.dropFirst(3).first == "bytes=\(byte)-\(moov.offset - 1)", "\(ranges)")
                #expect(ranges.filter { $0.hasPrefix("bytes=\(byte)-") }.count == 1, "\(ranges)")
                #expect(probe.entries.dropFirst(mark).contains(.flush), "the seek flushed")
                let landed = probe.buffersSinceFlush
                #expect(landed.first?.ticks == target * Self.cdTick)
                let values = EngineOutputTests.values(landed)
                #expect(!values.isEmpty)
                #expect(EngineValues.difference(values, AudioStreamTestFiles.slice(apple.values, target..<target + Int64(values.count / 2))) == nil)
                server.endHangs(cutting: true)
                await output.stop()
            }
        }
    }

    /// A 30 s Apple Lossless CAF with its packet table after its audio (as `ffmpeg` writes one),
    /// everything past its first megabyte held back: the open takes the request from the file's
    /// start (the chunk heads up to the audio's), one at the audio's end for the table, and one back
    /// into the audio; the song starts on its first sample with its exact length while most of its
    /// audio can't have arrived.
    @Test func aStreamedCAFWithItsPacketTableAtTheEndOpensWithoutItsAudio() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "long.caf")
            try PCMTestFiles.write(url, settings: PCMTestFiles.appleLosslessSettings(), frames: 30 * 44_100)
            let apple = try AudioFileTestFiles.appleRead(url, bits: 16)
            let file = try AudioFileTestFiles.movingPacketTableToTheEnd(try Data(contentsOf: url))
            let chunks = AudioFileTestFiles.chunks(file)
            let table = try #require(chunks.last)
            #expect(Array(AudioFileTestFiles.chunkTypes(file).suffix(2)) == ["data", "pakt"])
            let hang = 1_000_000
            try #require(table.offset > 4 * hang)

            let log = EngineLogLines()
            try await EngineTestRig.withRig { rig in
                let (song, server) = try await rig.song(file, tag: 1, reader: .caf, options: Self.patientOptions(), log: log) {
                    $0.setPace(RangeTestServer.Pace(chunk: 8_192, interval: .milliseconds(10)))
                    $0.interrupt(atFileByte: hang, .hang)
                }
                let probe = EngineRendererProbe()
                let output = EngineOutputTests.output(probe, log: log)
                let events = EngineEventLog.collecting(output)
                await output.load(song)
                let start = try #require(await Self.loadStart(events), "\(log.text)")
                #expect(start.resumedAtSample == 0)
                let arrived = await song.fetcher.snapshot.cachedRanges
                #expect(arrived.allSatisfy { $0.upperBound <= Int64(hang) || $0.lowerBound >= Int64(table.offset) }, "\(arrived)")
                #expect(log.all.contains { $0.contains("song 1 open: 44100 Hz, 16 bit, 2 channels, 1323000 samples") }, "\(log.text)")
                #expect(log.all.contains { $0.contains("packet table \(12 + table.size) bytes after the audio; total 1323000 priming 0 from the packet table") }, "\(log.text)")

                #expect(await server.waitUntil(timeout: .seconds(20)) { $0.count >= 3 }, "\(log.text)")
                let opening = server.requests.map { $0.range ?? "none" }
                #expect(opening.count == 3, "\(opening)")
                #expect(Array(opening.prefix(2)) == ["bytes=0-", "bytes=\(table.offset)-"], "\(opening)")
                #expect(opening.last?.hasSuffix("-\(table.offset - 1)") == true, "back into the audio: \(opening)")
                // What has been enqueued is the file's first samples.
                let values = EngineOutputTests.values(probe.buffers)
                #expect(!values.isEmpty)
                #expect(EngineValues.difference(values, Array(apple.values.prefix(values.count))) == nil)
                server.endHangs(cutting: true)
                await output.stop()
            }
        }
    }

    /// A streamed AAC M4A (30 s, `moov` first) held at 200 KB, with a fetcher whose reach is 16 KiB:
    /// a scrub to 25 s is one request, at the byte of the packet two before the one that holds the
    /// sample (AAC's pre-roll), and lands on the sample with the samples Apple's file reading gives.
    @Test func aStreamedAACScrubAsksAtThePreRollPacketsByteAndLandsExactly() async throws {
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "long.m4a")
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
            try PCMTestFiles.write(url, settings: settings, frames: 30 * 44_100)
            let file = try Data(contentsOf: url)
            let apple = try AudioFileTestFiles.appleRead(url, bits: 16)
            #expect(apple.frames == 30 * 44_100)
            let hang = 200_000
            let reach: Int64 = 16 * 1_024
            let target: Int64 = 25 * 44_100 + 300
            // Apple's encoder: 2112 samples of priming, 1024 a packet.
            let holding = (target + 2_112) / 1_024
            let first = try #require(try AudioFileTestFiles.packetOffset(url, packet: holding - 2))
            let landing = try #require(try AudioFileTestFiles.packetOffset(url, packet: holding))
            try #require(first - Int64(hang) > reach)

            let log = EngineLogLines()
            try await EngineTestRig.withRig { rig in
                let (song, server) = try await rig.song(file, tag: 1, reader: .mp4, options: Self.patientOptions(reachAhead: reach), log: log) {
                    $0.interrupt(atFileByte: hang, .hang)
                }
                let probe = EngineRendererProbe()
                let output = EngineOutputTests.output(probe, log: log)
                let events = EngineEventLog.collecting(output)
                await output.load(song)
                let start = try #require(await Self.loadStart(events), "\(log.text)")
                #expect(start.requests == 1, "\(log.text)")
                #expect(log.all.contains { $0.contains("song 1 open: 44100 Hz, 0 bit, 2 channels, 1323000 samples") }, "\(log.text)")

                let mark = probe.entries.count
                await output.seek(toSample: target)
                let seek = try #require(await Self.seekStart(events), "\(log.text)")
                #expect(seek.resumedAtSample == target)
                #expect(seek.landingFirstSample == holding * 1_024 - 2_112)
                #expect(seek.samplesDropped == target - (holding * 1_024 - 2_112))
                #expect(seek.landingFrameBytes?.lowerBound == landing)
                // The second request is the scrub's; once it has reached the file's end the fill
                // goes back to the held part with another.
                let ranges = server.requests.map { $0.range ?? "none" }
                #expect(Array(ranges.prefix(2)) == ["bytes=0-", "bytes=\(first)-"], "\(ranges)")
                #expect(ranges.filter { $0.hasPrefix("bytes=\(first)-") }.count == 1, "\(ranges)")
                #expect(probe.entries.dropFirst(mark).contains(.flush), "the seek flushed")
                let landed = probe.buffersSinceFlush
                #expect(landed.first?.ticks == target * Self.cdTick)
                let values = EngineOutputTests.values(landed)
                #expect(!values.isEmpty)
                #expect(EngineValues.difference(values, AudioStreamTestFiles.slice(apple.values, target..<target + Int64(values.count / 2))) == nil)
                server.endHangs(cutting: true)
                await output.stop()
            }
        }
    }
}
