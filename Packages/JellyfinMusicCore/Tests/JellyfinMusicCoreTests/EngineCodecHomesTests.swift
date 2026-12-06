import AudioToolbox
import Foundation
@testable import JellyfinMusicCore
import Testing

/// Phase 36, increment 3 (decision 2, "Apple's decoder first", with correction C2): every download
/// plays on the own engine (the reader by its extension, `OwnPlayerEngine.readerKind(for:)`),
/// through the real coordinator and the real `OwnPlayerEngine` on the fake renderer, from loopback
/// servers.
/// - **A download in a codec Apple's converter decodes** (DVI/IMA ADPCM here) plays from the file,
///   offline too, with no request to the server.
/// - **A download no reader can play** (MACE 3:1 in an AIFC, which Apple's converter refuses) fails
///   its open as `.unsupportedFormat`; online the coordinator brings the same song back from the
///   server as a converted song (one request), offline it waits for the network and plays the
///   converted song when the network returns. The queue never moves past it.
/// - **A streamed WAV original in such a codec** plays as the original now (before increment 3 it
///   failed its open and came back converted).
@MainActor
@Suite("Homes on the own engine: downloads in other codecs", .serialized)
struct EngineCodecHomesTests {
    typealias T = OwnPlayerEngineTests
    typealias Homes = EngineHomesTests

    /// Two seconds of DVI/IMA ADPCM, stereo, 44.1 kHz (44 blocks of 2041 samples, hand-built).
    static let imaBlocks = 44
    static var imaWAV: Data {
        PCMTestFiles.wav([
            CodecTestFiles.imaFormat(channels: 2, rate: 44_100, blockAlign: 2_048),
            .init("data", CodecTestFiles.imaBlocks(imaBlocks, channels: 2, blockAlign: 2_048)),
        ])
    }

    static let imaTotal = Int64(imaBlocks * 2_041)

    /// An AIFC of MACE 3:1 (Apple's converter doesn't decode it): stored as `.aiff`, as the app
    /// stores an AIFC download.
    static var maceAIFC: Data {
        PCMTestFiles.aiff([PCMTestFiles.comm(channels: 1, frames: 3_000, bits: 8, rate: 22_050, compression: "MAC3"),
                           PCMTestFiles.ssnd(Data(count: 6_000))], aifc: true)
    }

    /// The coordinator on the harness's engine with `files` as its downloads.
    static func coordinator(
        _ rig: EngineTestRig, _ h: T.Harness, _ client: Homes.NoContainerClient, files: [String: URL]
    ) -> (PlaybackCoordinator, PlaybackEventLog, Homes.Sources) {
        let sources = Homes.Sources(client)
        let (coordinator, log) = Homes.coordinator(rig, h, sources)
        let local = FakeLocalFiles()
        local.files = files
        coordinator.localFiles = local
        return (coordinator, log, sources)
    }

    @Test func aDownloadInACodecAppleDecodesPlaysOfflineWithNoRequest() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream()
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(1)
            let download = try rig.writeFile(Self.imaWAV, name: "song.wav")
            #expect(OwnPlayerEngine.readerKind(for: StreamSource(trackID: tracks[0].id, url: download, delivery: .local)) == .pcm)
            let (original, originalServer) = try await rig.source(Data(count: 100), tag: 1, container: "wav")
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            let client = Homes.NoContainerClient(original: Homes.Location(original.url), converted: converted.url, container: "wav")
            let h = T.harness(rig)
            let (coordinator, log, _) = Self.coordinator(rig, h, client, files: [tracks[0].id: download])
            coordinator.isNetworkAvailable = false
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let plays = await T.waitUntil { coordinator.status == .playing }
            #expect(plays)
            #expect(coordinator.delivery == .local)
            let end = Self.imaTotal * T.cdTick
            let enqueued = await T.waitUntil { h.probe.buffers.last?.endTicks == end }
            #expect(enqueued, "every sample of the download, to its exact end")
            let duration = await T.waitUntil { coordinator.duration == Double(Self.imaTotal) / 44_100 }
            #expect(duration)
            #expect(originalServer.requests.isEmpty && convertedServer.requests.isEmpty, "no request to the server")
            #expect(client.forced.value == 0)
            let lines = try T.logLines(log)
            #expect(lines.contains { $0.contains(" opened: 44100 Hz, 4 bit, 2 channels, layout stereo, ") && $0.hasSuffix(", codec imaADPCM") }, "\(lines)")
            #expect(!lines.contains { $0.contains("failed") || $0.contains("failure ") || $0.contains("unsupported format") }, "\(lines)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    @Test func aDownloadNoReaderPlaysComesBackOnceAsAConvertedSongOnline() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream()
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let bad = try rig.writeFile(Self.maceAIFC, name: "first.aiff")
            // The next song is a download too: a skip would play it.
            let next = try rig.writeFile(cd.data, name: "second.flac")
            #expect(OwnPlayerEngine.readerKind(for: StreamSource(trackID: tracks[0].id, url: bad, delivery: .local)) == .pcm)
            let (original, originalServer) = try await rig.source(Data(count: 100), tag: 1, container: "aiff")
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            let client = Homes.NoContainerClient(original: Homes.Location(original.url), converted: converted.url, container: "aiff")
            let h = T.harness(rig)
            let (coordinator, log, _) = Self.coordinator(rig, h, client, files: [tracks[0].id: bad, tracks[1].id: next])
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = Homes.Statuses()

            coordinator.play(tracks, startAt: 0)
            let plays = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .playing && coordinator.delivery == .transcode(startSeconds: 0)
            }
            #expect(plays, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[0].id, "the same song, never a skip")
            #expect(convertedServer.requests.count == 1, "one converted request")
            #expect(originalServer.requests.isEmpty, "the original isn't asked for")
            #expect(client.forced.value == 1)
            #expect(!statuses.seen.contains { if case .failed = $0 { true } else { false } }, "\(statuses.seen)")
            let lines = try T.logLines(log)
            #expect(lines.contains { $0.hasSuffix(" source local aiff") }, "\(lines)")
            #expect(lines.contains { $0.hasSuffix(" unsupported format: pcm unsupportedEncoding") }, "the refusal's reason: \(lines)")
            #expect(lines.filter { $0.contains("failure unsupportedFormat") }.count == 1, "\(lines)")
            #expect(lines.contains { $0.hasSuffix(" source transcode none") }, "then the converted song")
            #expect(Homes.moves(lines).isEmpty, "no move: \(lines)")
            #expect(coordinator.queue.currentIndex == 0)
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    @Test func aDownloadNoReaderPlaysWaitsForTheNetworkOfflineAndPlaysConvertedWhenItReturns() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream()
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let bad = try rig.writeFile(Self.maceAIFC, name: "first.aiff")
            let next = try rig.writeFile(cd.data, name: "second.flac")
            let (original, _) = try await rig.source(Data(count: 100), tag: 1, container: "aiff")
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            let client = Homes.NoContainerClient(original: Homes.Location(original.url), converted: converted.url, container: "aiff")
            let h = T.harness(rig)
            let (coordinator, log, _) = Self.coordinator(rig, h, client, files: [tracks[0].id: bad, tracks[1].id: next])
            coordinator.isNetworkAvailable = false
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = Homes.Statuses()

            coordinator.play(tracks, startAt: 0)
            let waits = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .waitingForNetwork
            }
            #expect(waits, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[0].id, "the same song, never a skip")
            #expect(coordinator.wantsToPlay)
            #expect(convertedServer.requests.isEmpty)
            #expect(client.forced.value == 0, "no source made while offline")
            let linesWaiting = try T.logLines(log)
            #expect(linesWaiting.contains { $0.contains(" unsupported format: pcm unsupportedEncoding") }, "\(linesWaiting)")

            // The network returns.
            coordinator.isNetworkAvailable = true
            coordinator.networkBecameAvailable()
            let plays = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .playing
            }
            #expect(plays, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[0].id)
            #expect(coordinator.delivery == .transcode(startSeconds: 0))
            #expect(convertedServer.requests.count == 1)
            #expect(!statuses.seen.contains { if case .failed = $0 { true } else { false } }, "\(statuses.seen)")
            let lines = try T.logLines(log)
            #expect(Homes.moves(lines).isEmpty, "no move: \(lines)")
            #expect(coordinator.queue.currentIndex == 0)
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// A download no reader plays after one that plays: the own engine opens it ahead and refuses
    /// it, the coordinator drops it from the look-ahead and the first song plays to its end; then
    /// the refused song is current (never skipped), fails its open again and comes back converted.
    @Test func aDownloadNoReaderPlaysAfterAnotherIsConvertedAtItsTurn() async throws {
        let stream = try await OwnPlayerEngineConvertedTests.stream()
        let cd = try await T.cd
        try await EngineTestRig.withMainRig { rig in
            let tracks = PlaybackFixtures.tracks(2)
            let first = try rig.writeFile(cd.data, name: "first.flac")
            let bad = try rig.writeFile(Self.maceAIFC, name: "second.aiff")
            let (original, originalServer) = try await rig.source(Data(count: 100), tag: 1, container: "aiff")
            let (converted, convertedServer) = try await rig.convertedSource(stream.data, tag: 2)
            let client = Homes.NoContainerClient(original: Homes.Location(original.url), converted: converted.url, container: "aiff")
            let h = T.harness(rig)
            let (coordinator, log, _) = Self.coordinator(rig, h, client, files: [tracks[0].id: first, tracks[1].id: bad])
            await coordinator.activate(scope: CoordinatorHarness.scope)
            let statuses = Homes.Statuses()

            coordinator.play(tracks, startAt: 0)
            let started = await T.waitUntil { coordinator.status == .playing }
            #expect(started)
            #expect(coordinator.delivery == .local)
            let refusedAhead = await T.waitUntil { (try? T.logLines(log))?.contains { $0.contains(" unsupported format ahead: pcm unsupportedEncoding") } == true }
            #expect(refusedAhead, "the next song refused when it was opened ahead")
            #expect(coordinator.current?.track.id == tracks[0].id, "the first song plays on")

            // The first song ends.
            let end = cd.totalSamples * T.cdTick
            let enqueued = await T.waitUntil { h.probe.buffers.last?.endTicks == end }
            #expect(enqueued)
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            let converts = await T.waitUntil {
                statuses.note(coordinator.status)
                return coordinator.status == .playing && coordinator.delivery == .transcode(startSeconds: 0)
            }
            #expect(converts, "\(statuses.seen)")
            #expect(coordinator.current?.track.id == tracks[1].id, "the refused song is current: not skipped")
            #expect(coordinator.queue.currentIndex == 1)
            let lines = try T.logLines(log)
            // (The move after the first song's end, with nothing given to follow it, is the
            // coordinator's own load, which says no `next` line: the queue index says it.)
            #expect(lines.filter { $0.contains(" unsupported format: pcm unsupportedEncoding") }.count == 1, "refused again as current: \(lines)")
            #expect(convertedServer.requests.count == 1)
            #expect(originalServer.requests.isEmpty)
            #expect(!statuses.seen.contains { if case .failed = $0 { true } else { false } }, "\(statuses.seen)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }

    /// A streamed WAV original in DVI/IMA ADPCM: the PCM walk tells the codec from PCM and Apple's
    /// converter decodes it, so it plays as the original (before increment 3 it failed its first
    /// open and came back as a converted song).
    @Test func aStreamedADPCMWAVOriginalPlaysAsTheOriginal() async throws {
        try await EngineTestRig.withMainRig { rig in
            let tracks = [PlaybackFixtures.track(1, container: "wav")]
            let (original, originalServer) = try await rig.source(Self.imaWAV, tag: 1, container: "wav")
            let (converted, convertedServer) = try await rig.convertedSource(Data(count: 100), tag: 2)
            let client = Homes.NoContainerClient(original: Homes.Location(original.url), converted: converted.url, container: "wav")
            let h = T.harness(rig)
            let (coordinator, log) = Homes.coordinator(rig, h, Homes.Sources(client))
            await coordinator.activate(scope: CoordinatorHarness.scope)

            coordinator.play(tracks, startAt: 0)
            let plays = await T.waitUntil { coordinator.status == .playing }
            #expect(plays)
            #expect(coordinator.delivery == .direct)
            let end = Self.imaTotal * T.cdTick
            let enqueued = await T.waitUntil { h.probe.buffers.last?.endTicks == end }
            #expect(enqueued)
            #expect(client.forced.value == 0)
            #expect(convertedServer.requests.isEmpty)
            #expect(originalServer.requests.count >= 1)
            let lines = try T.logLines(log)
            #expect(lines.contains { $0.hasSuffix(" source direct wav") })
            #expect(lines.contains { $0.hasSuffix(", codec imaADPCM") }, "\(lines)")
            #expect(!lines.contains { $0.contains("failed:") || $0.contains("failure ") }, "\(lines)")
            coordinator.pause()
            h.engine.setItems([])
        }
    }
}
