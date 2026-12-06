import Foundation
@testable import JellyfinMusicCore
import Testing

/// Each song's own volume (Phase 34, decision 3): the scaling of the decoder's PCM, then the
/// output scaling a song's buffers from its first one, at a gapless join and after a change
/// mid-song. Generated audio only.
@Suite("Engine volume")
struct EngineVolumeTests {
    typealias Output = EngineOutputTests

    static func pcm16(_ values: [Int16]) -> Data { values.withUnsafeBytes { Data($0) } }
    static func pcm32(_ values: [Int32]) -> Data { values.withUnsafeBytes { Data($0) } }

    /// The expected values at half volume, worked out on their own: nearest, half away from zero.
    static func half(_ values: [Int32]) -> [Int32] {
        values.map { Int32((Double($0) * 0.5).rounded(.toNearestOrAwayFromZero)) }
    }

    // MARK: - The scaling

    @Test func sixteenBitHalvesWithRoundingAndOneLeavesTheBytesAlone() {
        let values: [Int16] = [0, 1, -1, 3, -3, 100, -101, .max, .min]
        let pcm = Self.pcm16(values)
        #expect(EngineVolume.scaled(pcm, bitsPerChannel: 16, by: 1) == pcm)
        let halved = EngineValues.values(EngineVolume.scaled(pcm, bitsPerChannel: 16, by: 0.5), bytesPerValue: 2)
        #expect(halved == [0, 1, -1, 2, -2, 50, -51, 16_384, -16_384])
        let silent = EngineVolume.scaled(pcm, bitsPerChannel: 16, by: 0)
        #expect(silent == Data(count: pcm.count))
    }

    @Test func thirtyTwoBitHalvesWithRoundingAndOneLeavesTheBytesAlone() {
        // 24 bit samples sit in the high bits; the extremes of the whole range too.
        let values: [Int32] = [0, 1 << 8, -(1 << 8), 3, -3, 8_388_607 << 8, -8_388_608 << 8, .max, .min]
        let pcm = Self.pcm32(values)
        #expect(EngineVolume.scaled(pcm, bitsPerChannel: 32, by: 1) == pcm)
        let halved = EngineValues.values(EngineVolume.scaled(pcm, bitsPerChannel: 32, by: 0.5), bytesPerValue: 4)
        #expect(halved == [0, 128, -128, 2, -2, 1_073_741_696, -1_073_741_824, 1_073_741_824, -1_073_741_824])
        #expect(halved == Self.half(values))
        let silent = EngineVolume.scaled(pcm, bitsPerChannel: 32, by: 0)
        #expect(silent == Data(count: pcm.count))
    }

    @Test func volumesOutsideZeroToOneAreClampedAndNaNOrInfinityIsOne() {
        let pcm = Self.pcm16([1_000, -1_000, .max, .min])
        for odd in [Float.nan, .infinity, -.infinity, 1.5] {
            #expect(EngineVolume.sanitized(odd) == 1)
            #expect(EngineVolume.scaled(pcm, bitsPerChannel: 16, by: odd) == pcm)
        }
        #expect(EngineVolume.sanitized(-0.5) == 0)
        #expect(EngineVolume.scaled(pcm, bitsPerChannel: 16, by: -0.5) == Data(count: pcm.count))
        #expect(EngineVolume.sanitized(0.25) == 0.25)
    }

    @Test func theExtremesNeverOverflow() {
        // Through the public path the factor is at most 1; the clamp holds even past it.
        #expect(EngineVolume.scale(Int16.max, by: 1) == .max)
        #expect(EngineVolume.scale(Int16.min, by: 1) == .min)
        #expect(EngineVolume.scale(Int32.max, by: 1) == .max)
        #expect(EngineVolume.scale(Int32.min, by: 1) == .min)
        #expect(EngineVolume.scale(Int16.max, by: 2) == .max)
        #expect(EngineVolume.scale(Int16.min, by: 2) == .min)
        #expect(EngineVolume.scale(Int32.max, by: 2) == .max)
        #expect(EngineVolume.scale(Int32.min, by: 2) == .min)
        let nearlyOne = Float(1).nextDown
        let values = EngineValues.values(
            EngineVolume.scaled(Self.pcm32([.max, .min]), bitsPerChannel: 32, by: nearlyOne), bytesPerValue: 4
        )
        #expect(values.count == 2)
        #expect(values.first.map { $0 > 2_147_483_000 } == true)
        #expect(values.last.map { $0 < -2_147_483_000 } == true)
    }

    @Test func aSliceAndATrailingPartialValueAreHandled() {
        let whole = Self.pcm16([7, 8, 9, 10])
        let slice = whole.dropFirst(2)
        let halved = EngineVolume.scaled(slice, bitsPerChannel: 16, by: 0.5)
        #expect(EngineValues.values(halved, bytesPerValue: 2) == [4, 5, 5])
        var odd = Self.pcm16([10, 20])
        odd.append(0x7F)
        let scaledOdd = EngineVolume.scaled(odd, bitsPerChannel: 16, by: 0.5)
        #expect(scaledOdd.count == 5)
        #expect(EngineValues.values(scaledOdd.prefix(4), bytesPerValue: 2) == [5, 10])
        #expect(scaledOdd.last == 0x7F)
    }

    // MARK: - The output

    @Test func aSongLoadedAtHalfVolumeIsScaledFromItsFirstBuffer() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data, volume: 0.5)
            #expect(song.volume == 0.5)
            let probe = EngineRendererProbe()
            let output = Output.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Output.start(events, .load))
            let end = fixture.totalSamples * Output.cdTick
            #expect(await Output.waitUntil(events) { probe.buffers.last?.endTicks == end })

            let buffers = probe.buffersSinceFlush
            #expect(buffers.first?.ticks == 0)
            #expect(Output.areContiguous(buffers))
            let expected = Self.half(EngineValues.reference(fixture, 0..<fixture.totalSamples))
            #expect(EngineValues.difference(Output.values(buffers), expected) == nil)
            await output.stop()
        }
    }

    @Test func atAJoinTheFirstSongStaysWholeAndTheNextIsScaledFromItsFirstSample() async throws {
        let first = try FLACFixture.shared(FLACFixture.cdName)
        let second = try FLACFixture.shared(FLACFixture.highResolutionName)
        try await EngineTestRig.withRig { rig in
            let (songA, _) = try await rig.song(first.data, tag: 1)
            let (songB, _) = try await rig.song(second.data, tag: 2, volume: 0.5)
            let probe = EngineRendererProbe()
            let output = Output.output(probe, options: EngineOptions(muted: true, maximumAhead: 10))
            let events = EngineEventLog.collecting(output)
            await output.load(songA, next: songB)
            _ = try #require(await Output.start(events, .load))

            let join = first.totalSamples * Output.cdTick
            let end = join + second.totalSamples * Output.highTick
            #expect(await Output.waitUntil(events) { probe.buffers.last?.endTicks == end })
            let buffers = probe.buffersSinceFlush
            #expect(Output.areContiguous(buffers))
            let cd = buffers.filter { $0.sampleRate == 44_100 }
            let high = buffers.filter { $0.sampleRate == 96_000 }
            #expect(cd.last?.endTicks == join)
            #expect(high.first?.ticks == join)
            // The first song's last buffer is the decoder's bytes; the next song's first is halved.
            let unscaled = EngineValues.reference(first, 0..<first.totalSamples)
            #expect(EngineValues.difference(Output.values(cd), unscaled) == nil)
            let lastCD = try #require(cd.last)
            let lastStart = first.totalSamples - Int64(lastCD.frameCount)
            #expect(Output.values([lastCD]) == EngineValues.reference(first, lastStart..<first.totalSamples))
            let scaled = Self.half(EngineValues.reference(second, 0..<second.totalSamples))
            #expect(EngineValues.difference(Output.values(high), scaled) == nil)
            let firstHigh = try #require(high.first)
            let firstHighValues = Output.values([firstHigh])
            #expect(firstHighValues == Self.half(EngineValues.reference(second, 0..<Int64(firstHigh.frameCount))))
            #expect(firstHighValues != EngineValues.reference(second, 0..<Int64(firstHigh.frameCount)))
            await output.stop()
        }
    }

    /// What a flush took is enqueued again at the level of now: after an automatic flush, a seek
    /// and a recovery the audio of a song turned down mid-song comes back halved.
    @Test func theRefillAfterAnAutomaticFlushIsAtTheCurrentVolume() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = Output.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Output.start(events, .load))
            #expect(await Output.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > Output.second })
            let before = probe.buffersSinceFlush
            #expect(EngineValues.difference(Output.values(before), EngineValues.reference(fixture, 0..<Output.samples(before))) == nil)

            await output.setVolume(0.5, forSong: 1)
            probe.setClock(Output.second / 2)
            let flushes = probe.flushCount
            probe.flushAutomatically(at: Output.second)
            #expect(await Output.happened(events) { $0 == .flushedAutomatically(song: 1, sample: 22_050) })
            // The fake's flush, then the output's own before it enqueues again.
            #expect(await Output.waitUntil(events) { probe.flushCount >= flushes + 2 && !probe.buffersSinceFlush.isEmpty })
            let refill = probe.buffersSinceFlush
            #expect(refill.first?.ticks == 22_050 * Output.cdTick)
            let expected = Self.half(EngineValues.reference(fixture, 22_050..<22_050 + Output.samples(refill)))
            #expect(EngineValues.difference(Output.values(refill), expected) == nil)
            await output.stop()
        }
    }

    @Test func aSeekAfterAVolumeChangeIsAtTheCurrentVolume() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let probe = EngineRendererProbe()
            let output = Output.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Output.start(events, .load))
            await output.setVolume(0.5, forSong: 1)
            let target: Int64 = 50_000
            await output.seek(toSample: target)
            _ = try #require(await Output.start(events, .seek))
            let buffers = probe.buffersSinceFlush
            #expect(buffers.first?.ticks == target * Output.cdTick)
            let expected = Self.half(EngineValues.reference(fixture, target..<target + Output.samples(buffers)))
            #expect(EngineValues.difference(Output.values(buffers), expected) == nil)
            await output.stop()
        }
    }

    @Test func aRecoveryAfterAVolumeChangeFeedsTheNewRendererAtTheCurrentVolume() async throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(fixture.data)
            let factory = EngineRendererFactory()
            let output = EngineOutputRecoveryTests.output(factory)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Output.start(events, .load))
            let old = try #require(factory.probes.first)
            #expect(await Output.waitUntil(events) { (old.buffers.last?.endTicks ?? 0) > Output.second })
            // Read once: the feed may still be enqueuing.
            let unscaled = old.buffers
            #expect(EngineValues.difference(Output.values(unscaled), EngineValues.reference(fixture, 0..<Output.samples(unscaled))) == nil)

            await output.setVolume(0.5, forSong: 1)
            old.setClock(Output.second / 2)
            await output.recover()
            #expect(factory.count == 2)
            let start = try #require(await Output.start(events, .recovery))
            #expect(start.resumedAtSample == 22_050)
            let fresh = factory.probes[1].buffersSinceFlush
            #expect(fresh.first?.ticks == 22_050 * Output.cdTick)
            let expected = Self.half(EngineValues.reference(fixture, 22_050..<22_050 + Output.samples(fresh)))
            #expect(EngineValues.difference(Output.values(fresh), expected) == nil)
            await output.stop()
        }
    }

    /// A volume set while paused: enqueued again from the clock at the new level, still paused
    /// (no start said); Play then starts there, reported as a refill's start.
    @Test func aVolumeSetWhilePausedIsEnqueuedAgainAndStartsAtPlay() async throws {
        let file = EngineOutputTests.longFile()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data, tag: 7)
            let probe = EngineRendererProbe()
            let output = Output.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Output.start(events, .load))
            #expect(await Output.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > 2 * Output.second - Output.block })
            probe.setClock(Output.second)
            await output.pause()
            #expect(await output.snapshot().state == .paused)
            let starts = events.starts.count

            let flushes = probe.flushCount
            await output.setVolume(0.5, forSong: 7)
            #expect(probe.flushCount == flushes + 1)
            #expect(await Output.waitUntil(events) { !probe.buffersSinceFlush.isEmpty })
            let first: Int64 = 44_100
            let refill = probe.buffersSinceFlush
            #expect(refill.first?.ticks == first * Output.cdTick)
            #expect(EngineValues.difference(Output.values(refill), Self.half(EngineValues.written(first..<first + Output.samples(refill)))) == nil)
            #expect(await output.snapshot().state == .paused, "still paused")
            #expect(events.starts.count == starts, "no start said while paused")

            await output.play()
            let start = try #require(await Output.start(events, .refill))
            #expect(start.resumedAtSample == first)
            await output.stop()
        }
    }

    /// A volume set mid-song is heard at once (Phase 35, iPhone run 2; the user's "Fix it now"):
    /// what was enqueued at the old level is flushed, and the song is enqueued again from the clock
    /// at the new one, contiguous from there. Another tag, or the same level again, flushes nothing.
    @Test func aVolumeSetMidSongIsEnqueuedAgainFromTheClockAtTheNewLevel() async throws {
        let file = EngineOutputTests.longFile()
        try await EngineTestRig.withRig { rig in
            let (song, _) = try await rig.song(file.data, tag: 7)
            let probe = EngineRendererProbe()
            let output = Output.output(probe)
            let events = EngineEventLog.collecting(output)
            await output.load(song)
            _ = try #require(await Output.start(events, .load))
            // The feed fills 2 s ahead of the standing clock, then waits for it.
            #expect(await Output.waitUntil(events) { (probe.buffers.last?.endTicks ?? 0) > 2 * Output.second - Output.block })
            let before = probe.buffersSinceFlush
            #expect(EngineValues.difference(Output.values(before), EngineValues.written(0..<Output.samples(before))) == nil)

            // Another tag changes nothing.
            var flushes = probe.flushCount
            await output.setVolume(0, forSong: 8)
            #expect(probe.flushCount == flushes)

            probe.setClock(Output.second)
            flushes = probe.flushCount
            await output.setVolume(0.5, forSong: 7)
            #expect(probe.flushCount == flushes + 1, "everything enqueued at the old level is flushed")
            #expect(await Output.waitUntil(events) { (probe.buffersSinceFlush.last?.endTicks ?? 0) > 2 * Output.second })
            let refill = probe.buffersSinceFlush
            let first: Int64 = 44_100
            #expect(refill.first?.ticks == first * Output.cdTick)
            #expect(Output.areContiguous(refill))
            #expect(EngineValues.difference(Output.values(refill), Self.half(EngineValues.written(first..<first + Output.samples(refill)))) == nil)
            #expect(await output.snapshot().state == .playing)

            // The same level again: nothing is flushed.
            flushes = probe.flushCount
            await output.setVolume(0.5, forSong: 7)
            #expect(probe.flushCount == flushes)
            await output.stop()
        }
    }
}
