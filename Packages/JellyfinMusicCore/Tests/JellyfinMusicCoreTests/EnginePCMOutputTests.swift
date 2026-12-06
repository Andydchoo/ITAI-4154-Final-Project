import Foundation
@testable import JellyfinMusicCore
import Testing

/// PCM songs through the output with the fake renderer (Phase 35, increment 4): a download (a
/// local file, no fetcher) played to its exact last sample, gapless joins between a streamed
/// FLAC and a local WAV of other sample rates, both ways, and a streamed WAV that starts on one
/// request and scrubs with one request at the computed byte.
@Suite("Engine output with PCM")
struct EnginePCMOutputTests {
    static let cdTick = EngineOutputTests.cdTick

    static func output(_ probe: EngineRendererProbe, log: EngineLogLines? = nil) -> EngineOutput {
        // Room for the whole of each song, so all of it is enqueued with the clock standing at 0.
        EngineOutputTests.output(probe, options: EngineOptions(muted: true, maximumAhead: 10), log: log)
    }

    /// A local file written by `AVAudioFile` and its song (`.pcm`, a `LocalFileSource`).
    static func localSong(
        _ folder: URL, name: String, tag: Int, settings: [String: Any], frames: Int, channels: Int, rate: Double
    ) throws -> (song: EngineSong, source: LocalFileSource, url: URL) {
        let url = folder.appending(path: name)
        try PCMTestFiles.write(url, settings: settings, frames: frames, channels: channels, rate: rate)
        let source = try LocalFileSource(url: url)
        return (EngineSong(tag: tag, source: source, reader: .pcm), source, url)
    }

    /// The sample library's format (`SampleLibrarySource.writeTone`): mono 16-bit little endian
    /// at 22,050 Hz in a CAF.
    @Test func aLocalCAFPlaysToItsExactLastSampleAndEnds() async throws {
        try await TemporaryFolder.with { folder in
            let frames = 30_001
            let local = try Self.localSong(
                folder, name: "tone.caf", tag: 1, settings: PCMTestFiles.settings(bits: 16, rate: 22_050, channels: 1),
                frames: frames, channels: 1, rate: 22_050
            )
            let apple = try PCMTestFiles.appleRead(local.url, bits: 16)
            let probe = EngineRendererProbe()
            let log = EngineLogLines()
            let output = Self.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(local.song)
            let start = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            #expect(start.resumedAtSample == 0)
            #expect(start.requests == 0, "no request: a local file")
            let tick = try #require(EngineTime.ticksPerSample(22_050))
            let end = Int64(frames) * tick
            #expect(await EngineOutputTests.waitUntil(events, log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
            let buffers = probe.buffers
            #expect(EngineOutputTests.areContiguous(buffers))
            #expect(buffers.first?.ticks == 0)
            #expect(buffers.allSatisfy { $0.bitsPerChannel == 16 && $0.channels == 1 && $0.sampleRate == 22_050 })
            #expect(EngineOutputTests.samples(buffers) == Int64(frames))
            #expect(EngineValues.difference(EngineOutputTests.values(buffers), apple.values) == nil)

            probe.setClock(end)
            await output.lookAgain()
            #expect(await EngineOutputTests.happened(events) { $0 == .ended(song: 1) }, "\(log.text)")
            await output.stop()
            #expect(FileManager.default.fileExists(atPath: local.url.path(percentEncoded: false)), "a download is never deleted")
            await #expect(throws: CancellationError.self) { _ = try await local.source.read(0..<1, reachAhead: nil) }
        }
    }

    /// A streamed FLAC (44.1 kHz) followed by a downloaded WAV (48 kHz): the WAV's first buffer
    /// on the tick after the FLAC's last sample, no flush, every sample of both.
    @Test func aStreamedFLACJoinsALocalWAVOfAnotherRateOnTheNextSample() async throws {
        let flac = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            try await TemporaryFolder.with { folder in
                let (songA, _) = try await rig.song(flac.data, tag: 1)
                let frames = 20_000
                let local = try Self.localSong(folder, name: "b.wav", tag: 2, settings: PCMTestFiles.settings(bits: 16, rate: 48_000),
                                               frames: frames, channels: 2, rate: 48_000)
                let apple = try PCMTestFiles.appleRead(local.url, bits: 16)
                let probe = EngineRendererProbe()
                let log = EngineLogLines()
                let output = Self.output(probe, log: log)
                let events = EngineEventLog.collecting(output)
                await output.load(songA, next: local.song)
                _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
                let wavTick = try #require(EngineTime.ticksPerSample(48_000))
                let join = flac.totalSamples * Self.cdTick
                let end = join + Int64(frames) * wavTick
                #expect(await EngineOutputTests.waitUntil(events, log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
                #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
                let buffers = probe.buffers
                #expect(EngineOutputTests.areContiguous(buffers))
                let first = buffers.filter { $0.sampleRate == 44_100 }
                let second = buffers.filter { $0.sampleRate == 48_000 }
                #expect(first.count + second.count == buffers.count)
                #expect(first.last?.endTicks == join)
                #expect(second.first?.ticks == join)
                #expect(EngineValues.difference(EngineOutputTests.values(first), EngineValues.reference(flac, 0..<flac.totalSamples)) == nil)
                #expect(EngineValues.difference(EngineOutputTests.values(second), apple.values) == nil)

                probe.setClock(join + 10 * wavTick)
                await output.lookAgain()
                #expect(await EngineOutputTests.happened(events) { if case .songChanged(song: 2, joinTick: .some(join)) = $0 { true } else { false } })
                #expect(await output.snapshot().sample == Int64(10))
                await output.stop()
            }
        }
    }

    /// A downloaded 24-bit WAV at 96 kHz followed by a streamed FLAC (44.1 kHz, 16 bit).
    @Test func aLocalWAVJoinsAStreamedFLACOfAnotherRateOnTheNextSample() async throws {
        let flac = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            try await TemporaryFolder.with { folder in
                let frames = 50_000
                let local = try Self.localSong(folder, name: "a.wav", tag: 1, settings: PCMTestFiles.settings(bits: 24, rate: 96_000),
                                               frames: frames, channels: 2, rate: 96_000)
                let apple = try PCMTestFiles.appleRead(local.url, bits: 32)
                let (songB, _) = try await rig.song(flac.data, tag: 2)
                let probe = EngineRendererProbe()
                let log = EngineLogLines()
                let output = Self.output(probe, log: log)
                let events = EngineEventLog.collecting(output)
                await output.load(local.song, next: songB)
                _ = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
                let wavTick = try #require(EngineTime.ticksPerSample(96_000))
                let join = Int64(frames) * wavTick
                let end = join + flac.totalSamples * Self.cdTick
                #expect(await EngineOutputTests.waitUntil(events, log: log) { probe.buffers.last?.endTicks == end }, "\(log.text)")
                #expect(EngineOutputTests.noFlushAfterTheFirstBuffer(probe))
                let buffers = probe.buffers
                #expect(EngineOutputTests.areContiguous(buffers))
                let first = buffers.filter { $0.sampleRate == 96_000 }
                let second = buffers.filter { $0.sampleRate == 44_100 }
                #expect(first.count + second.count == buffers.count)
                #expect(first.last?.endTicks == join)
                #expect(second.first?.ticks == join)
                #expect(first.allSatisfy { $0.bitsPerChannel == 32 })
                #expect(second.allSatisfy { $0.bitsPerChannel == 16 })
                #expect(EngineValues.difference(EngineOutputTests.values(first), apple.values) == nil)
                #expect(EngineValues.difference(EngineOutputTests.values(second), EngineValues.reference(flac, 0..<flac.totalSamples)) == nil)
                await output.stop()
            }
        }
    }

    // MARK: - A streamed WAV

    /// A canonical 44-byte-header WAV of `seconds` at 44.1 kHz, 16-bit stereo, of the FLAC test
    /// files' samples (`FLACTestFiles.sample`, so `EngineValues.written` is its PCM).
    static func streamedWAV(seconds: Int) -> Data {
        let frames = seconds * 44_100
        var audio = Data(count: frames * 4)
        audio.withUnsafeMutableBytes { raw in
            for n in 0..<frames {
                let sample = FLACTestFiles.sample(Int64(n))
                raw.storeBytes(of: sample.left.littleEndian, toByteOffset: n * 4, as: Int16.self)
                raw.storeBytes(of: sample.right.littleEndian, toByteOffset: n * 4 + 2, as: Int16.self)
            }
        }
        return PCMTestFiles.wav([PCMTestFiles.fmt(tag: 1, channels: 2, rate: 44_100, bits: 16, bytes: 2), .init("data", audio)])
    }

    /// A 30 s WAV (5.3 MB) at about 800 KB/s: the open and the start are one request; a scrub to
    /// 25 s, far past where the request has got to (more than the fetcher's 2 MiB reach), is one
    /// more request, from the byte of that sample (no search), and lands on the sample. The first
    /// body hangs at 1 MB whatever the load: it can never get within the reach of the target's
    /// byte (4.41 MB) before the scrub, which would serve the scrub without a request.
    @Test func aStreamedWAVStartsOnOneRequestAndAScrubAsksFromTheComputedByte() async throws {
        let file = Self.streamedWAV(seconds: 30)
        let log = EngineLogLines()
        try await EngineTestRig.withRig { rig in
            let hang = 1_000_000
            let (song, server) = try await rig.song(file, tag: 1, reader: .pcm, log: log) {
                $0.setPace(RangeTestServer.Pace(chunk: 8_192, interval: .milliseconds(10)))
                $0.interrupt(atFileByte: hang, .hang)
            }
            let probe = EngineRendererProbe()
            let output = EngineOutputTests.output(probe, log: log)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            let start = try #require(await EngineOutputTests.start(events, .load), "\(log.text)")
            #expect(start.resumedAtSample == 0)
            #expect(start.requests == 1, "\(log.text)")
            #expect(server.requests.count == 1, "\(log.text)")
            #expect(events.openedSongs == [1])

            let target: Int64 = 25 * 44_100
            let byte = 44 + target * 4
            try #require(byte - Int64(hang) > RangeFetcher.Options().reachAhead)
            let mark = probe.entries.count
            await output.seek(toSample: target)
            let seek = try #require(await EngineOutputTests.start(events, .seek), "\(log.text)")
            #expect(seek.resumedAtSample == target)
            #expect(seek.landingFirstSample == target, "the packet starts at the asked sample")
            #expect(seek.samplesDropped == Int64(0))
            #expect(seek.landingFrameBytes?.lowerBound == byte)
            let requests = server.requests
            let ranges = requests.map { $0.range ?? "none" }
            #expect(requests.count == 2, "\(ranges)")
            #expect(requests.last?.range?.hasPrefix("bytes=\(byte)-") == true, "\(ranges)")
            // The load's feed may still enqueue a buffer after `mark` and before the seek's flush
            // (seen in a loaded parallel run): what landed is what follows the flush.
            #expect(probe.entries.dropFirst(mark).contains(.flush), "the seek flushed")
            let landed = probe.buffersSinceFlush
            #expect(landed.first?.ticks == target * Self.cdTick)
            let values = EngineOutputTests.values(landed)
            #expect(EngineValues.difference(values, EngineValues.written(target..<target + Int64(values.count / 2))) == nil)
            server.endHangs(cutting: true)
            await output.stop()
        }
    }
}
