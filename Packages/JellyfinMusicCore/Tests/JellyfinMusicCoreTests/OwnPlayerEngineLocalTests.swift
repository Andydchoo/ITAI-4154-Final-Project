import Foundation
@testable import JellyfinMusicCore
import Testing

/// `OwnPlayerEngine` with downloads and PCM (Phase 35, increment 4): a local file is read through a
/// `LocalFileSource` (no fetcher) by the reader its extension names, a streamed WAV by the PCM
/// reader, each item logging its source line (C8); what no reader takes, or a file that can't be
/// opened, fails at once. Since increments 5 and 5b also MP3, ADTS AAC, the MP4 family and CAF with
/// Apple Lossless or AAC, streamed and downloaded. On the main actor, one test at a time (as
/// `OwnPlayerEngineTests`).
@MainActor
@Suite("Own player engine with downloads and PCM", .serialized)
struct OwnPlayerEngineLocalTests {
    /// Up to 20 s (`OwnPlayerEngineTests.waitUntil` waits 5 s): in a full parallel run of the
    /// package on a loaded Mac, a local song's open (milliseconds alone) was seen reaching the
    /// engine after 5.1 and 6.8 s, the walk itself done in milliseconds once it ran and the time
    /// spent waiting for the run's tasks to be scheduled. A bound for a failure, not a measure.
    static func waitUntil(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// The sample library's format: mono 16-bit at 22,050 Hz in a CAF, 0.5 s.
    static func sampleCAF(_ rig: EngineTestRig, name: String = "a.caf") throws -> (spec: PlayerItemSpec, url: URL, frames: Int64) {
        let url = try rig.writeFile(Data(), name: name)
        try PCMTestFiles.write(url, settings: PCMTestFiles.settings(bits: 16, rate: 22_050, channels: 1), frames: 11_025, channels: 1, rate: 22_050)
        let spec = OwnPlayerEngineTests.spec(StreamSource(trackID: "track-1", url: url, delivery: .local))
        return (spec, url, 11_025)
    }

    @Test func aLocalCAFPlaysAndEndsAndLogsItsSourceLine() async throws {
        try await EngineTestRig.withMainRig { rig in
            let (a, url, frames) = try Self.sampleCAF(rig)
            let h = OwnPlayerEngineTests.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([a])
            let playing = await Self.waitUntil { h.recorder.states.contains(.playing) }
            #expect(playing, "\(h.recorder.events) \((try? OwnPlayerEngineTests.logLines(log)) ?? [])")
            #expect(h.recorder.events.contains(.ready(a.id, duration: 0.5)))
            let tick = try #require(EngineTime.ticksPerSample(22_050))
            let end = frames * tick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end }, "the whole file enqueued")
            #expect(h.engine.lastDataAt == nil, "nothing arrives from a network")
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [nil] })
            #expect(h.recorder.failures.isEmpty)
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), "a download is never deleted")

            let lines = try OwnPlayerEngineTests.logLines(log)
            let tag = PlaybackEventLog.tag(a.id)
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) source local caf") }, "\(lines)")
            #expect(lines.contains { $0.contains("item \(tag) started (load)") && $0.contains("0 requests") }, "\(lines)")
            #expect(lines.contains { $0.contains("item \(tag) ended") })
            for line in lines { #expect(!line.contains(".caf") && !line.contains("/"), "no path: \(line)") }
        }
    }

    /// A downloaded FLAC (by its extension) and a downloaded WAV after it: a gapless join and the
    /// move said, no request anywhere.
    @Test func aLocalFLACJoinsALocalWAV() async throws {
        let cd = try await OwnPlayerEngineTests.cd
        try await EngineTestRig.withMainRig { rig in
            let a = OwnPlayerEngineTests.spec(try rig.localFile(cd.data, name: "a.flac", tag: 1))
            let wavURL = try rig.writeFile(Data(), name: "b.wav")
            try PCMTestFiles.write(wavURL, settings: PCMTestFiles.settings(bits: 16, rate: 48_000), frames: 9_600, rate: 48_000)
            let b = OwnPlayerEngineTests.spec(StreamSource(trackID: "track-2", url: wavURL, delivery: .local))
            let h = OwnPlayerEngineTests.harness(rig)
            h.engine.play()
            h.engine.setItems([a, b])
            let join = cd.totalSamples * OwnPlayerEngineTests.cdTick
            let wavTick = try #require(EngineTime.ticksPerSample(48_000))
            let end = join + 9_600 * wavTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end }, "both songs enqueued")
            #expect(h.probe.buffers.first { $0.sampleRate == 48_000 }?.ticks == join)
            h.probe.setClock(join + 480 * wavTick)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [b.id] })
            #expect(h.recorder.events.contains(.ready(b.id, duration: 0.2)))
            #expect(h.recorder.failures.isEmpty)
            h.engine.setItems([])
        }
    }

    /// A streamed WAV original (container `wav`) through the PCM reader.
    @Test func aStreamedWAVOriginalPlays() async throws {
        let file = EnginePCMOutputTests.streamedWAV(seconds: 1)
        try await EngineTestRig.withMainRig { rig in
            let a = OwnPlayerEngineTests.spec(try await rig.source(file, tag: 1, container: "wav").source)
            let h = OwnPlayerEngineTests.harness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            #expect(h.recorder.events.contains(.ready(a.id, duration: 1)))
            #expect(h.recorder.failures.isEmpty)
            #expect(h.engine.song(for: a.id)?.reader == .pcm)
            h.engine.setItems([])
        }
    }

    /// A downloaded MP3 (by its extension) through Apple's parser: its tag's length, its end, its
    /// source line (C8), no request.
    @Test func aLocalMP3PlaysToItsEndAndLogsItsSourceLine() async throws {
        try await EngineTestRig.withMainRig { rig in
            let a = OwnPlayerEngineTests.spec(try rig.localFile(try AudioStreamFixture.tone("tone-vbr-0"), name: "a.mp3"))
            let h = OwnPlayerEngineTests.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) }, "\(h.recorder.events)")
            #expect(h.recorder.events.contains(.ready(a.id, duration: 2)))
            #expect(h.engine.song(for: a.id)?.reader == .mp3)
            let end = 88_200 * OwnPlayerEngineTests.cdTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end }, "the whole file enqueued")
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [nil] })
            #expect(h.recorder.failures.isEmpty)
            let lines = try OwnPlayerEngineTests.logLines(log)
            let tag = PlaybackEventLog.tag(a.id)
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) source local mp3") }, "\(lines)")
            #expect(lines.contains { $0.contains("item \(tag) started (load)") && $0.contains("0 requests") }, "\(lines)")
            for line in lines { #expect(!line.contains(".mp3") && !line.contains("/"), "no path: \(line)") }
        }
    }

    /// A streamed MP3 original (container `mp3`) through Apple's parser, its source line (C8).
    @Test func aStreamedMP3OriginalPlaysAndLogsItsSourceLine() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        try await EngineTestRig.withMainRig { rig in
            let a = OwnPlayerEngineTests.spec(try await rig.source(fixture.data, tag: 1, container: "mp3").source)
            let h = OwnPlayerEngineTests.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            #expect(h.recorder.events.contains(.ready(a.id, duration: 10)))
            #expect(h.recorder.failures.isEmpty)
            #expect(h.engine.song(for: a.id)?.reader == .mp3)
            let lines = try OwnPlayerEngineTests.logLines(log)
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(PlaybackEventLog.tag(a.id)) source direct mp3") }, "\(lines)")
            h.engine.setItems([])
        }
    }

    /// A streamed MP3 whose frames end before its tag's count: the duration is said again when the
    /// count gets there (a second `.ready`, which the coordinator takes as at a join).
    @Test func aStreamedMP3WhoseFramesEndShortSaysItsDurationAgain() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.vbr)
        let data = try AudioStreamTestFiles.xingFrames(fixture.data, 384 + 100) + AudioStreamTestFiles.id3([("APIC", AudioStreamTestFiles.picture(100_000))])
        try await EngineTestRig.withMainRig { rig in
            let a = OwnPlayerEngineTests.spec(try await rig.source(data, tag: 1, container: "mp3").source)
            let h = OwnPlayerEngineTests.harness(rig)
            h.engine.play()
            h.engine.setItems([a])
            let corrected = Double(384 * 1_152 - 576) / 44_100
            #expect(await Self.waitUntil { h.recorder.events.contains(.ready(a.id, duration: corrected)) }, "\(h.recorder.events)")
            #expect(h.recorder.failures.isEmpty)
            h.engine.setItems([])
        }
    }

    /// A streamed ADTS original (container `aac`): no gapless information, every frame plays.
    @Test func aStreamedADTSOriginalPlays() async throws {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.adtsLC)
        try await EngineTestRig.withMainRig { rig in
            let a = OwnPlayerEngineTests.spec(try await rig.source(fixture.data, tag: 1, container: "aac").source)
            let h = OwnPlayerEngineTests.harness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) })
            #expect(h.recorder.failures.isEmpty)
            #expect(h.engine.song(for: a.id)?.reader == .adts)
            h.engine.setItems([])
        }
    }

    @Test func aLocalFileThatCanNotBeOpenedFailsAtOnceWithFixedWords() async throws {
        try await EngineTestRig.withMainRig { rig in
            let missing = OwnPlayerEngineTests.spec(StreamSource(trackID: "t", url: rig.folder.appending(path: "missing.wav"), delivery: .local))
            let h = OwnPlayerEngineTests.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([missing])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            #expect(h.recorder.failures == [.failed(missing.id, .other)])
            let lines = try OwnPlayerEngineTests.logLines(log)
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(PlaybackEventLog.tag(missing.id)) local file can't be opened") }, "\(lines)")
        }
    }

    /// The downloads never keep a file whose extension has no reader (`AudioFileExtension.allowed`);
    /// given one, the engine says at once that it has no reader for it (`.unsupportedFormat`),
    /// never a trap.
    @Test func aLocalFileNoReaderTakesFailsAtOnceAsUnsupported() async throws {
        try await EngineTestRig.withMainRig { rig in
            let ogg = OwnPlayerEngineTests.spec(try rig.localFile(Data(count: 1_000), name: "a.ogg"))
            let h = OwnPlayerEngineTests.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([ogg])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            #expect(h.recorder.failures == [.failed(ogg.id, .unsupportedFormat)])
            let lines = try OwnPlayerEngineTests.logLines(log)
            let tag = PlaybackEventLog.tag(ogg.id)
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) source local other") }, "\(lines)")
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) has no reader for its format") }, "\(lines)")
        }
    }

    /// Every extension the downloads don't use, and none: the same at once, never a trap.
    @Test func aDownloadWhoseExtensionHasNoReaderFailsAtOnceAsUnsupported() async throws {
        try await EngineTestRig.withMainRig { rig in
            for (index, name) in ["a.ogg", "a.mov", "a.m4b", "a.aif", "a.opus", "a.wma", "noextension"].enumerated() {
                let spec = OwnPlayerEngineTests.spec(try rig.localFile(Data(count: 1_000), name: name))
                let h = OwnPlayerEngineTests.harness(rig)
                let log = PlaybackEventLog(directory: rig.folder.appending(path: "log-\(index)", directoryHint: .isDirectory))
                h.engine.eventLog = log
                h.engine.play()
                h.engine.setItems([spec])
                let failed = await Self.waitUntil { !h.recorder.failures.isEmpty }
                #expect(failed, "\(name)")
                #expect(h.recorder.failures == [.failed(spec.id, .unsupportedFormat)], "\(name)")
                #expect(!h.recorder.states.contains(.playing), "\(name)")
                #expect(h.recorder.advances.isEmpty, "\(name)")
                // No reader at all (not a reader that fails on the file's bytes).
                let lines = try OwnPlayerEngineTests.logLines(log)
                let tag = PlaybackEventLog.tag(spec.id)
                #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) has no reader for its format") }, "\(name): \(lines)")
                h.engine.setItems([])
            }
        }
    }

    /// A source that is neither HTTP(S) nor a download (no stream client of the app makes one:
    /// Phase 36, C5; until increment 6 such a source went to Apple's player). The own engine fails
    /// it as the fetcher or the file meets it: one failure of the item, nothing played or ready,
    /// no move, never a trap. A streamed file URL: its answer isn't HTTP (`.server`); a scheme
    /// the transport doesn't speak (`.network`); a download that isn't a file URL can't be opened
    /// (`.other`). The coordinator then retries it and gives up on it, never skipping
    /// (`EngineHomesTests`).
    @Test func aSourceThatIsNeitherHTTPNorADownloadFailsCleanly() async throws {
        let cd = try await OwnPlayerEngineTests.cd
        try await EngineTestRig.withMainRig { rig in
            let flac = try rig.localFile(cd.data, name: "a.flac").url
            let cases: [(String, StreamSource, PlaybackFailure)] = [
                ("a streamed file URL", StreamSource(trackID: "t", url: flac, delivery: .direct, container: "flac"), .server),
                ("a converted file URL", StreamSource(trackID: "t", url: rig.folder.appending(path: "missing.aac"),
                                                      delivery: .transcode(startSeconds: 0)), .network),
                ("an FTP original", StreamSource(trackID: "t", url: try #require(URL(string: "ftp://127.0.0.1/a.flac")),
                                                 delivery: .direct, container: "flac"), .network),
                ("a download over HTTPS", StreamSource(trackID: "t", url: try #require(URL(string: "https://127.0.0.1:1/a.flac")),
                                                       delivery: .local), .other),
            ]
            for (name, source, failure) in cases {
                let h = OwnPlayerEngineTests.harness(rig)
                let spec = OwnPlayerEngineTests.spec(source)
                h.engine.play()
                h.engine.setItems([spec])
                let failed = await Self.waitUntil { !h.recorder.failures.isEmpty }
                #expect(failed, "\(name)")
                #expect(h.recorder.failures == [.failed(spec.id, failure)], "\(name)")
                #expect(!h.recorder.states.contains(.playing), "\(name)")
                let ready = h.recorder.events.contains { if case .ready = $0 { true } else { false } }
                #expect(!ready, "\(name)")
                #expect(h.recorder.advances.isEmpty, "\(name)")
                h.engine.setItems([])
            }
        }
    }

    /// A local M4A that isn't an MP4 file: the open fails as `.unsupportedFormat` with enum words
    /// in the log.
    @Test func aLocalM4AThatIsNotOneFailsAsUnsupportedWithEnumWords() async throws {
        try await EngineTestRig.withMainRig { rig in
            let bad = OwnPlayerEngineTests.spec(try rig.localFile(Data(count: 1_000), name: "a.m4a"))
            let h = OwnPlayerEngineTests.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([bad])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            #expect(h.recorder.failures == [.failed(bad.id, .unsupportedFormat)])
            let lines = try OwnPlayerEngineTests.logLines(log)
            let tag = PlaybackEventLog.tag(bad.id)
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) source local m4a") }, "\(lines)")
            let failed = lines.first { $0.contains("item \(tag) failed: ") }
            #expect(failed?.contains("unreadable(") == true && failed?.contains("mp4") == true, "\(lines)")
            #expect(failed?.contains("notThisFormat") == true, "\(lines)")
        }
    }

    // MARK: - The MP4 family and CAF through Apple's parser (increment 5b)

    /// A downloaded M4A (by its extension) through Apple's parser: its length from its packet
    /// table, its end, its source line (C8), no request, no path in the log.
    @Test func aLocalM4APlaysToItsEndAndLogsItsSourceLine() async throws {
        try await EngineTestRig.withMainRig { rig in
            let a = OwnPlayerEngineTests.spec(try rig.localFile(try AudioFileFixture.load(AudioFileFixture.afAAC).data, name: "a.m4a"))
            let h = OwnPlayerEngineTests.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) }, "\(h.recorder.events)")
            #expect(h.recorder.events.contains(.ready(a.id, duration: 3)))
            #expect(h.engine.song(for: a.id)?.reader == .mp4)
            let end = 132_300 * OwnPlayerEngineTests.cdTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end }, "the whole file enqueued")
            h.probe.setClock(end)
            await h.engine.output?.lookAgain()
            #expect(await Self.waitUntil { h.recorder.advances == [nil] })
            #expect(h.recorder.failures.isEmpty)
            let lines = try OwnPlayerEngineTests.logLines(log)
            let tag = PlaybackEventLog.tag(a.id)
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) source local m4a") }, "\(lines)")
            #expect(lines.contains { $0.contains("item \(tag) started (load)") && $0.contains("0 requests") }, "\(lines)")
            for line in lines { #expect(!line.contains(".m4a") && !line.contains("/"), "no path: \(line)") }
        }
    }

    /// A downloaded MOV (stored as `.m4a`) and a downloaded CAF with Apple Lossless: each plays,
    /// with its source line.
    @Test func aLocalMOVAndALocalAppleLosslessCAFPlay() async throws {
        let files: [(name: String, fixture: String, reader: EngineReaderKind, word: String, seconds: Double)] = [
            ("mov.m4a", AudioFileFixture.mov, .mp4, "m4a", 3), ("lossless.caf", AudioFileFixture.cafALAC, .caf, "caf", 1),
        ]
        for file in files {
            try await EngineTestRig.withMainRig { rig in
                let a = OwnPlayerEngineTests.spec(try rig.localFile(try AudioFileFixture.load(file.fixture).data, name: file.name))
                let h = OwnPlayerEngineTests.harness(rig)
                let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
                h.engine.eventLog = log
                h.engine.play()
                h.engine.setItems([a])
                #expect(await Self.waitUntil { h.recorder.states.contains(.playing) }, "\(file.name) \(h.recorder.events)")
                #expect(h.recorder.events.contains(.ready(a.id, duration: file.seconds)), "\(file.name) \(h.recorder.events)")
                #expect(h.engine.song(for: a.id)?.reader == file.reader, "\(file.name)")
                #expect(h.recorder.failures.isEmpty, "\(file.name)")
                let lines = try OwnPlayerEngineTests.logLines(log)
                #expect(lines.contains { $0.hasSuffix(" own engine: item \(PlaybackEventLog.tag(a.id)) source local \(file.word)") }, "\(lines)")
                h.engine.setItems([])
            }
        }
    }

    /// Streamed originals of the MP4 family and a streamed CAF with Apple Lossless (the library's
    /// container words): each plays through Apple's parser with its length, and logs its source
    /// line (C8) with the container's word.
    @Test func streamedMP4FamilyAndCAFOriginalsPlayAndLogTheirSourceLines() async throws {
        let files: [(container: String, fixture: String, reader: EngineReaderKind, seconds: Double)] = [
            ("m4a", AudioFileFixture.ffAACEnd, .mp4, 3), ("m4b", AudioFileFixture.chapters, .mp4, 3), ("mp4", AudioFileFixture.mp4, .mp4, 3),
            ("mov", AudioFileFixture.mov, .mp4, 3), ("caf", AudioFileFixture.cafALAC, .caf, 1), ("caf", AudioFileFixture.ffCAF, .caf, 1),
        ]
        for file in files {
            let data = try AudioFileFixture.load(file.fixture).data
            try await EngineTestRig.withMainRig { rig in
                let a = OwnPlayerEngineTests.spec(try await rig.source(data, tag: 1, container: file.container).source)
                let h = OwnPlayerEngineTests.harness(rig)
                let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
                h.engine.eventLog = log
                h.engine.play()
                h.engine.setItems([a])
                #expect(await Self.waitUntil { h.recorder.states.contains(.playing) }, "\(file.container) \(h.recorder.events)")
                #expect(h.recorder.events.contains(.ready(a.id, duration: file.seconds)), "\(file.container) \(h.recorder.events)")
                #expect(h.recorder.failures.isEmpty, "\(file.container)")
                #expect(h.engine.song(for: a.id)?.reader == file.reader, "\(file.container)")
                let lines = try OwnPlayerEngineTests.logLines(log)
                #expect(lines.contains { $0.hasSuffix(" own engine: item \(PlaybackEventLog.tag(a.id)) source direct \(file.container)") }, "\(lines)")
                h.engine.setItems([])
            }
        }
    }

    /// A streamed original in a container the engine reads, with audio it doesn't play (the app
    /// knows the container, not the codec; the user's answer of 2026-11-24, "Accept for now"):
    /// another codec's sample entry in an MP4, a MOV whose sound description can't be rewritten,
    /// a format in a CAF that no reader takes (MACE 3:1, which Apple's converter doesn't decode;
    /// IMA4 and the other codecs of `PCMCodec` play since Phase 36's increment 3). (Six channels in an M4A play since Phase 36, decision 1.) Each fails its open at once as
    /// `.unsupportedFormat` (the coordinator then asks for the converted song), on a request or
    /// two, with enum words in the log and nothing of the address.
    @Test func aStreamedFileWhoseAudioTheReaderDoesNotPlayFailsItsOpenAtOnce() async throws {
        var otherCodec = try AudioFileFixture.load(AudioFileFixture.ffAACFast).data
        let entry = try #require(otherCodec.range(of: Data("mp4a".utf8)))
        otherCodec.replaceSubrange(entry, with: Data("ac-3".utf8))
        var mov = try AudioFileFixture.load(AudioFileFixture.mov).data
        let description = try #require(mov.range(of: Data("mp4a".utf8)))
        mov[description.lowerBound + 13] = 2
        var caf = try AudioFileFixture.load(AudioFileFixture.cafAAC).data
        caf.replaceSubrange(28..<32, with: Data("MAC3".utf8))
        let files: [(container: String, data: Data, reader: String)] = [
            ("mp4", otherCodec, "mp4"), ("mov", mov, "mp4"), ("caf", caf, "caf"),
        ]
        for file in files {
            try await EngineTestRig.withMainRig { rig in
                let (source, server) = try await rig.source(file.data, tag: 1, container: file.container)
                let a = OwnPlayerEngineTests.spec(source)
                let h = OwnPlayerEngineTests.harness(rig)
                let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
                h.engine.eventLog = log
                h.engine.play()
                h.engine.setItems([a])
                #expect(await Self.waitUntil { !h.recorder.failures.isEmpty }, "\(file.container)")
                #expect(h.recorder.failures == [.failed(a.id, .unsupportedFormat)], "\(file.container)")
                #expect(!h.recorder.states.contains(.playing), "\(file.container)")
                let requests = server.requests.count
                #expect((1...3).contains(requests), "\(file.container): \(requests) requests")
                let lines = try OwnPlayerEngineTests.logLines(log)
                let tag = PlaybackEventLog.tag(a.id)
                #expect(lines.contains { $0.hasSuffix(" own engine: item \(tag) source direct \(file.container)") }, "\(lines)")
                let failed = try #require(lines.first { $0.contains("item \(tag) failed: ") }, "\(lines)")
                #expect(failed.contains("unreadable(") && failed.contains(file.reader) && failed.contains("unsupportedEncoding"), "\(failed)")
                for line in lines {
                    #expect(!line.contains("/") && !line.contains("http") && !line.contains("127.0.0.1") && !line.contains("Token"), "no address: \(line)")
                }
                h.engine.setItems([])
            }
        }
    }

    /// A streamed PCM CAF (the container word `caf`): the CAF reader's open hands it to the PCM
    /// reader by its `desc` chunk.
    @Test func aStreamedPCMCAFPlaysThroughThePCMReader() async throws {
        try await EngineTestRig.withMainRig { rig in
            let url = try rig.writeFile(Data(), name: "pcm.caf")
            try PCMTestFiles.write(url, settings: PCMTestFiles.settings(bits: 16), frames: 22_050)
            let a = OwnPlayerEngineTests.spec(try await rig.source(try Data(contentsOf: url), tag: 1, container: "caf").source)
            let h = OwnPlayerEngineTests.harness(rig)
            h.engine.play()
            h.engine.setItems([a])
            #expect(await Self.waitUntil { h.recorder.states.contains(.playing) }, "\(h.recorder.events)")
            #expect(h.recorder.events.contains(.ready(a.id, duration: 0.5)))
            #expect(h.recorder.failures.isEmpty)
            #expect(h.engine.song(for: a.id)?.reader == .caf)
            let end = 22_050 * OwnPlayerEngineTests.cdTick
            #expect(await Self.waitUntil { h.probe.buffers.last?.endTicks == end }, "the whole file enqueued")
            #expect(h.probe.buffers.allSatisfy { $0.bitsPerChannel == 16 })
            h.engine.setItems([])
        }
    }

    /// A damaged local WAV (Microsoft ADPCM without its `fmt ` extension) opens and fails as
    /// `.unsupportedFormat` (the reader-neutral failure), with enum words in the log, and the
    /// refusal's line says its reason in two words.
    @Test func aDamagedLocalWAVFailsAsUnsupportedWithEnumWords() async throws {
        try await EngineTestRig.withMainRig { rig in
            let bad = OwnPlayerEngineTests.spec(try rig.localFile(PCMTestFiles.wav([
                PCMTestFiles.fmt(tag: 2, channels: 2, rate: 44_100, bits: 4, bytes: 1), .init("data", Data(count: 4_000)),
            ]), name: "bad.wav"))
            let h = OwnPlayerEngineTests.harness(rig)
            let log = PlaybackEventLog(directory: rig.folder.appending(path: "log", directoryHint: .isDirectory))
            h.engine.eventLog = log
            h.engine.play()
            h.engine.setItems([bad])
            #expect(await Self.waitUntil { !h.recorder.failures.isEmpty })
            #expect(h.recorder.failures == [.failed(bad.id, .unsupportedFormat)])
            let lines = try OwnPlayerEngineTests.logLines(log)
            let failed = lines.first { $0.contains("item \(PlaybackEventLog.tag(bad.id)) failed: ") }
            #expect(failed?.contains("unreadable(") == true, "\(lines)")
            #expect(failed?.contains("damagedHeader") == true, "\(lines)")
            #expect(lines.contains { $0.hasSuffix(" own engine: item \(PlaybackEventLog.tag(bad.id)) unsupported format: pcm damagedHeader") }, "\(lines)")
        }
    }
}
