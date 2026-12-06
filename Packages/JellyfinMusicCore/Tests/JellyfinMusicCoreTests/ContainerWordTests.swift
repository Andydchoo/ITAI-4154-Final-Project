import Foundation
import Testing
@testable import JellyfinMusicCore

/// R36-1: a container word that is a comma list (ffmpeg's `mov,mp4,m4a,3gp,3g2,mj2` for the MP4
/// reader) is read by its parts; a list that names the MP4 family counts as MP4. The codec check
/// is not touched.
@Suite("Container words")
struct ContainerWordTests {
    /// The word the user's server gives two AAC songs.
    static let ffmpegMP4 = "mov,mp4,m4a,3gp,3g2,mj2"

    private let alias = ServerAlias(url: URL(string: "https://music.example.com")!, allowsInsecureHTTP: false)
    private var api: JellyfinAPI {
        JellyfinAPI(transport: URLSessionTransport(), identity: ClientIdentity(device: "Test", deviceID: "dev", version: "1"))
    }

    private func track(_ container: String?) -> Track {
        Track(id: FakeLibraryServer.hex("tr", 1), title: "T", artistName: "A", albumID: nil, albumTitle: nil, trackNumber: 1,
              discNumber: 1, duration: .seconds(200), container: container)
    }

    private func query(_ url: URL?) -> [String: String] {
        guard let url else { return [:] }
        return Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
    }

    // MARK: - The normalizer

    @Test func theServersFFmpegWordIsTheMP4Family() {
        #expect(ContainerWord.canonical(Self.ffmpegMP4) == "mp4")
    }

    @Test func aListNamesTheFamilyInAnyOrderCaseAndSpacing() {
        for word in ["3gp,3g2,mj2,m4a,mov,mp4", "mj2,mp4", "3gp,m4a", "x,m4b", "mov,mp4,m4a", "MOV,MP4,M4A,3GP,3G2,MJ2",
                     " mov , mp4 , m4a ", "mov, mp4,m4a,3gp", "mov,,mp4", ",m4a", "m4b,", ", ,mov"] {
            #expect(ContainerWord.canonical(word) == "mp4", "\(word)")
        }
    }

    @Test func aListWithoutTheFamilyIsLeftAsItIs() {
        #expect(ContainerWord.canonical("matroska,webm") == "matroska,webm")
        #expect(ContainerWord.canonical("Matroska,WebM") == "matroska,webm")
        #expect(ContainerWord.canonical("mp3,flac") == "mp3,flac", "a list names the family or it is no direct-play container")
        #expect(ContainerWord.canonical("3gp,3g2,mj2") == "3gp,3g2,mj2")
        #expect(ContainerWord.canonical("mp4a,webm") == "mp4a,webm", "a part must be a family word, not start with one")
        #expect(ContainerWord.canonical(",") == ",")
        #expect(ContainerWord.canonical(",,") == ",,")
    }

    @Test func aSingleWordIsExactlyWhatItWasLowercased() {
        for word in DirectPlayPolicy.containers {
            #expect(ContainerWord.canonical(word) == word, "\(word)")
            #expect(ContainerWord.canonical(word.uppercased()) == word, "\(word.uppercased())")
        }
        #expect(ContainerWord.canonical("ogg") == "ogg")
        #expect(ContainerWord.canonical(" mp4") == " mp4", "a single word is not trimmed, as before")
        #expect(ContainerWord.canonical(nil) == nil)
        #expect(ContainerWord.canonical("") == nil)
    }

    // MARK: - The direct-play policy

    @Test func theFFmpegWordPlaysDirectlyAndEveryWordOfToday() {
        #expect(DirectPlayPolicy.canPlayDirectly(container: Self.ffmpegMP4))
        #expect(DirectPlayPolicy.canPlayDirectly(container: "MOV,MP4,M4A,3GP,3G2,MJ2"))
        #expect(DirectPlayPolicy.canPlayDirectly(container: "3gp,mov"))
        for word in DirectPlayPolicy.containers { #expect(DirectPlayPolicy.canPlayDirectly(container: word), "\(word)") }
        #expect(DirectPlayPolicy.canPlayDirectly(container: nil))
        #expect(DirectPlayPolicy.canPlayDirectly(container: ""))
    }

    @Test func aListWithoutTheFamilyAndOtherWordsAreStillConverted() {
        for word in ["matroska,webm", "3gp,3g2,mj2", "flac,ogg", "mp3,flac", "ogg", "webm", ",", " mp4", "mp4a,webm"] {
            #expect(!DirectPlayPolicy.canPlayDirectly(container: word), "\(word)")
        }
    }

    // MARK: - The reader

    @Test func theFFmpegWordHasTheMP4Reader() {
        #expect(EngineReaderKind.forContainer(Self.ffmpegMP4) == .mp4)
        #expect(EngineReaderKind.forContainer("3GP,M4A") == .mp4)
        #expect(EngineReaderKind.forContainer("matroska,webm") == nil)
        #expect(EngineReaderKind.forContainer("flac,mp4") == .mp4, "a list that names the family is the family's")
        for (word, kind) in [("flac", EngineReaderKind.flac), ("wav", .pcm), ("aif", .pcm), ("aiff", .pcm), ("caf", .caf), ("mp3", .mp3),
                             ("aac", .adts), ("m4a", .mp4), ("m4b", .mp4), ("mp4", .mp4), ("mov", .mp4)] {
            #expect(EngineReaderKind.forContainer(word) == kind, "\(word)")
        }
        #expect(EngineReaderKind.forContainer("ogg") == nil)
    }

    @MainActor @Test func aStreamedSourceOfTheFFmpegWordIsReadByTheMP4Reader() {
        let source = StreamSource(trackID: "t", url: URL(string: "https://music.example.com/x")!, delivery: .direct, container: Self.ffmpegMP4)
        let kind = OwnPlayerEngine.readerKind(for: source)
        #expect(kind == .mp4)
    }

    // MARK: - The stream source

    @MainActor @Test func aStreamOfTheFFmpegSongIsTheOriginalWithNoTranscodeParameters() throws {
        let client = JellyfinStreamClient(api: api, alias: alias, token: "secret-token", serverIdentifier: "s")
        let source = try client.source(for: track(Self.ffmpegMP4), startAt: 12, forceTranscode: false)
        #expect(source.delivery == .direct)
        #expect(source.bitRate == nil)
        #expect(source.url.path() == "/Audio/\(track(nil).id)/stream")
        #expect(query(source.url) == ["static": "true"])
        let kind = OwnPlayerEngine.readerKind(for: source)
        #expect(kind == .mp4)
        // A forced conversion and a chosen AAC quality are still conversions.
        let forced = try client.source(for: track(Self.ffmpegMP4), startAt: 0, forceTranscode: true)
        #expect(forced.delivery == .transcode(startSeconds: 0))
        let cellular = try client.source(for: track(Self.ffmpegMP4), startAt: 0, forceTranscode: false, quality: .aac128)
        #expect(cellular.url.lastPathComponent == "stream.aac")
        #expect(cellular.container == nil)
        // A list without the family is converted as before.
        let webm = try client.source(for: track("matroska,webm"), startAt: 0, forceTranscode: false)
        #expect(webm.delivery == .transcode(startSeconds: 0))
    }

    // MARK: - The download source and the file

    @Test func aDownloadOfTheFFmpegSongIsTheOriginal() throws {
        let source = JellyfinDownloadSource(api: api, alias: alias, token: "secret-token", userID: "u", serverID: "s")
        let original = try source.audioRequest(for: track(Self.ffmpegMP4), quality: .original, forceTranscode: false)
        #expect(original.request.url?.path() == "/Audio/\(track(nil).id)/stream")
        #expect(query(original.request.url) == ["static": "true"])
        #expect(!original.isTranscode && original.quality == .original)
        let small = try source.audioRequest(for: track(Self.ffmpegMP4), quality: .aac128, forceTranscode: false)
        #expect(small.isTranscode && small.request.url?.lastPathComponent == "stream.m4a")
        let webm = try source.audioRequest(for: track("matroska,webm"), quality: .original, forceTranscode: false)
        #expect(webm.isTranscode && webm.quality == .aac256)
    }

    /// The file's extension comes from the bytes received (`AudioFileExtension.forSignature`), never
    /// from the server's word: the comma list gives the fixed `.m4a`, and the path is the one of
    /// every other song.
    @Test func theFFmpegSongsFileGetsTheFixedExtensionAndTheUsualPath() async throws {
        let h = try DownloadHarness()
        try await h.seed()
        let listed = DownloadHarness.track(7)
        let plain = DownloadHarness.track(8)
        try await h.store.writer.upsert([
            TrackRecord(id: listed, title: "Song 7", artistName: "Artist", duration: 200, container: Self.ffmpegMP4),
            TrackRecord(id: plain, title: "Song 8", artistName: "Artist", duration: 200, container: "m4a"),
        ])
        for id in [listed, plain] { h.transport.script(id, [.file(FakeDownloadTransport.m4a, contentType: "audio/mp4")]) }
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .song, itemID: listed))
        try await manager.download(DownloadCollection(kind: .song, itemID: plain))
        try await h.eventually("both songs are on the device", timeout: .seconds(20)) { try await h.snapshot().files.count == 2 }
        await manager.idle()

        let files = try await h.snapshot().files
        let listedPath = try #require(files[listed])
        let plainPath = try #require(files[plain])
        #expect(listedPath == "Pinned/\(h.scope.serverID)/\(h.scope.userID)/\(listed).m4a")
        #expect(plainPath == "Pinned/\(h.scope.serverID)/\(h.scope.userID)/\(plain).m4a")
        #expect(!listedPath.contains(","), "no part of the server's word is in the path")
        #expect(h.exists(h.location.resolve(listedPath)))
        // It asked for the original, as a download of a song with the plain word does.
        let request = try #require(h.transport.requests(for: listed).first)
        #expect(request.request.url?.lastPathComponent == "stream")
    }

    // MARK: - The verdicts

    private func verdict(_ container: String?, _ codec: String?, _ channels: Int?) -> LibraryFormatVerdict {
        LibraryFormatClassifier.verdict(container: container, codec: codec, channels: channels)
    }

    @Test func theFFmpegWordReadsAACAndAppleLosslessLikeMP4() {
        #expect(verdict(Self.ffmpegMP4, "aac", 2) == .reads)
        #expect(verdict(Self.ffmpegMP4, "alac", 6) == .reads)
        #expect(verdict("3gp,m4a", "aac", 8) == .reads)
    }

    @Test func aFFmpegSongWithACodecTheMP4ReaderRefusesIsAsRefusedAsAPlainMP4() {
        for (codec, channels) in [("mp3", 2), ("ac3", 6), ("pcm_s16le", 2), ("opus", 2), ("aac", 9), ("alac", 12)] {
            let listed = verdict(Self.ffmpegMP4, codec, channels)
            #expect(listed == .refused, "\(codec) \(channels)")
            #expect(listed == verdict("mp4", codec, channels), "\(codec) \(channels)")
        }
        // The same fields of a missing codec or channel count are unknown, as for a plain word.
        #expect(verdict(Self.ffmpegMP4, nil, 2) == .unknown)
        #expect(verdict(Self.ffmpegMP4, "aac", nil) == .unknown)
    }

    @Test func aListWithoutTheFamilyIsStillConverted() {
        #expect(verdict("matroska,webm", "opus", 2) == .converted)
        #expect(verdict("matroska,webm", "aac", 2) == .converted)
        #expect(verdict("3gp,3g2,mj2", "aac", 2) == .converted)
    }
}
