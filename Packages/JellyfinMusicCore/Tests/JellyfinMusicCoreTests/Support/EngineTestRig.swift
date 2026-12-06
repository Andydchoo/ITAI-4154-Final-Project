import Foundation
@testable import JellyfinMusicCore
import Synchronization
import Testing

/// Loopback servers with generated FLAC files, a temporary cache folder and the fetchers made
/// for one test of the engine. `withRig` cleans up whether the test passes or throws.
///
/// **A test that throws shows what its fetchers did**: every fetcher the rig makes writes its
/// lines to a log (the test's own when it passes one, else one the rig makes), and when the
/// test's body throws, `withRig` records an issue with those lines (numbers and words only) and
/// what each server saw, before it throws on. A transport failure in a loaded parallel run is
/// then told apart by its line (`transport error -1001` after the idle timeout, `-1004`, `-1005`,
/// `ended without an answer`) instead of showing as a bare `.network`.
final class EngineTestRig: Sendable {
    static let token = "MediaBrowser Client=\"FinMusic\", Token=\"fake-token-0123456789\""

    let folder: URL
    private let servers = Mutex<[RangeTestServer]>([])
    private let fetchers = Mutex<[RangeFetcher]>([])
    private let progressive = Mutex<[ProgressiveFetcher]>([])
    /// Each fetcher's log with the song's tag, in the order they were made.
    private let logs = Mutex<[(name: String, log: EngineLogLines)]>([])
    /// A log for what an engine built on the rig makes itself (`OwnPlayerEngine`'s fetchers).
    let engineLog = EngineLogLines()
    private let created = ContinuousClock.now
    /// When the first rig of the process was made: about the start of the test run.
    private static let runStart = ContinuousClock.now

    private init() {
        _ = Self.runStart
        folder = FileManager.default.temporaryDirectory
            .appending(path: "EngineTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    static func withRig(_ body: (EngineTestRig) async throws -> Void) async throws {
        let rig = EngineTestRig()
        do {
            try await body(rig)
        } catch {
            rig.recordWhatHappened(error)
            await rig.cleanUp()
            throw error
        }
        await rig.cleanUp()
    }

    /// `withRig` for tests on the main actor (the player engine and the coordinator).
    @MainActor
    static func withMainRig(_ body: @MainActor (EngineTestRig) async throws -> Void) async throws {
        let rig = EngineTestRig()
        do {
            try await body(rig)
        } catch {
            rig.recordWhatHappened(error)
            await rig.cleanUp()
            throw error
        }
        await rig.cleanUp()
    }

    /// The body threw: an issue with every fetcher's lines and every server's requests, so the
    /// failure says which transport event it was and when in the run.
    private func recordWhatHappened(_ error: any Error) {
        let now = ContinuousClock.now
        func milliseconds(_ duration: Duration) -> Int { Int(duration.timeInterval * 1_000) }
        var text = "the rig's body threw \(error), \(milliseconds(now - created)) ms after the rig was made, \(milliseconds(now - Self.runStart)) ms into the run"
        var seen: [ObjectIdentifier] = []
        for (name, log) in logs.withLock({ $0 }) + [("the engine's fetchers", engineLog)] where !seen.contains(ObjectIdentifier(log)) {
            seen.append(ObjectIdentifier(log))
            if log.all.isEmpty { continue }
            text += "\n\(name): \(log.text)"
        }
        for (index, server) in servers.withLock({ $0 }).enumerated() {
            let requests = server.requests.map {
                "\($0.range ?? "no range") status \($0.status) sent \($0.bodyBytesSent) done \($0.serverDone) closed by the client \($0.clientClosedEarly)"
            }
            text += "\nserver \(index + 1): \(requests)"
        }
        Issue.record(Comment(rawValue: text))
    }

    private func keep(_ log: EngineLogLines?, for tag: Int) -> EngineLogLines {
        let log = log ?? EngineLogLines()
        logs.withLock { $0.append(("song \(tag)", log)) }
        return log
    }

    /// A server for `file` and a fetcher of it that fetches only what is read until the output
    /// switches the fill on, with short timeouts and no retries (a failure shows at once), or
    /// with `retries`: a retry 100 ms after each network failure, up to 20 in a row. `log`
    /// gets the fetcher's lines; `volume` is the song's own (`EngineSong.volume`); `reader` the
    /// song's reader (FLAC; `.pcm` for a streamed WAV, AIFF or CAF). `options`, when given, are the
    /// fetcher's instead (a test that holds a body for long, or wants a short reach).
    func song(
        _ file: Data, tag: Int = 1, volume: Float = 1, reader: EngineReaderKind = .flac, authorization: String = EngineTestRig.token,
        retries: Bool = false, options: RangeFetcher.Options? = nil, log: EngineLogLines? = nil, configure: (RangeTestServer) -> Void = { _ in }
    ) async throws -> (song: EngineSong, server: RangeTestServer) {
        let (source, server) = try await self.source(file, tag: tag, authorization: authorization, configure: configure)
        let fetcher = try RangeFetcher(source: source, cacheFolder: folder, options: options ?? Self.fetcherOptions(retries: retries),
                                       log: keep(log, for: tag).sink)
        fetchers.withLock { $0.append(fetcher) }
        return (EngineSong(tag: tag, source: fetcher, reader: reader, volume: volume), server)
    }

    /// A server for `file` and a direct source of it (for an engine that makes its own fetchers),
    /// with the library's container word.
    func source(
        _ file: Data, tag: Int = 1, container: String = "flac", authorization: String = EngineTestRig.token,
        configure: (RangeTestServer) -> Void = { _ in }
    ) async throws -> (source: StreamSource, server: RangeTestServer) {
        let server = try RangeTestServer(blob: file)
        servers.withLock { $0.append(server) }
        configure(server)
        let url = try await server.start()
        let source = StreamSource(trackID: "track-\(tag)", url: url, headers: ["Authorization": authorization], delivery: .direct,
                                  container: container)
        return (source, server)
    }

    /// A server that answers with `file` as the server's converted song (200 from byte 0 whatever
    /// is asked, no length; chunked as the user's server sends it, or ended by the close), and the
    /// source of it as the stream client makes one (`.transcode`, no container, the bit rate asked).
    func convertedSource(
        _ file: Data, tag: Int = 1, startSeconds: Double = 0, chunked: Bool = true, authorization: String = EngineTestRig.token,
        configure: @Sendable (RangeTestServer) -> Void = { _ in }
    ) async throws -> (source: StreamSource, server: RangeTestServer) {
        let server = try RangeTestServer(blob: file)
        servers.withLock { $0.append(server) }
        server.answerAll(chunked ? .progressiveChunked : .progressive)
        configure(server)
        let url = try await server.start()
        let source = StreamSource(trackID: "track-\(tag)", url: url, headers: ["Authorization": authorization],
                                  delivery: .transcode(startSeconds: startSeconds), bitRate: 256_000)
        return (source, server)
    }

    /// The same with a `ProgressiveFetcher` of it and the song the output plays (the ADTS reader).
    func convertedSong(
        _ file: Data, tag: Int = 1, volume: Float = 1, chunked: Bool = true, options: RangeFetcher.Options? = nil, log: EngineLogLines? = nil,
        configure: @Sendable (RangeTestServer) -> Void = { _ in }
    ) async throws -> (song: EngineSong, fetcher: ProgressiveFetcher, server: RangeTestServer) {
        let (source, server) = try await convertedSource(file, tag: tag, chunked: chunked, configure: configure)
        let fetcher = try ProgressiveFetcher(source: source, cacheFolder: folder, options: options ?? Self.fetcherOptions(), log: keep(log, for: tag).sink)
        progressive.withLock { $0.append(fetcher) }
        return (EngineSong(tag: tag, source: fetcher, reader: .adts, volume: volume), fetcher, server)
    }

    /// `file` written to the rig's folder as `<name>` (removed with the folder), and a local
    /// source of it as the coordinator makes one for a download (no container).
    func localFile(_ file: Data, name: String, tag: Int = 1) throws -> StreamSource {
        let url = try writeFile(file, name: name)
        return StreamSource(trackID: "track-\(tag)", url: url, delivery: .local)
    }

    /// `file` written to the rig's folder as `<name>`.
    func writeFile(_ file: Data, name: String) throws -> URL {
        let directory = folder.appending(path: "local", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try file.write(to: url)
        return url
    }

    /// No retries (a failure shows at once), or a retry 100 ms after each network failure, up to
    /// 20 in a row.
    ///
    /// **The idle timeout is 30 s, not the 5 s it was until Phase 35's increment 6.** In a busy
    /// parallel run a loopback request sometimes got nothing for longer than 5 s although its
    /// server had answered: measured in ten full runs with ten busy shells beside them, every
    /// `.network` thrown out of a rig's body (seven) was `transport error -1001` with 0 bytes, 5.0
    /// to 10.7 s after the request's start and about 10 s into the run, the answer's status handled
    /// in the same instant as the timeout (`status 206 after 8041 ms`, `failed … -1001, 8050 ms`)
    /// while the server had handed over up to 819,200 bytes. So the client's side had not run for
    /// that long (the session's delegate queue and the fetcher's actor wait for a thread while
    /// every core is busy with the run's first seconds of synchronous test work), and `URLSession`'s
    /// idle timer, which counts what it has delivered, ended the request. A test that is about
    /// the idle timeout sets its own (`options`).
    static func fetcherOptions(retries: Bool = false) -> RangeFetcher.Options {
        RangeFetcher.Options(
            idleTimeout: .seconds(30), fillsInBackground: false, retryDelays: [.milliseconds(100)],
            maximumRetryDelay: .milliseconds(100), maximumConsecutiveRetries: retries ? 20 : 0
        )
    }

    private func cleanUp() async {
        for fetcher in fetchers.withLock({ $0 }) { await fetcher.close() }
        for fetcher in progressive.withLock({ $0 }) { await fetcher.close() }
        for server in servers.withLock({ $0 }) { server.stop() }
        try? FileManager.default.removeItem(at: folder)
    }
}

/// The output's and the fetchers' log lines in the order they came, so that a failing test
/// shows what actually happened (the lines are numbers and words only).
final class EngineLogLines: Sendable {
    private let lines = Mutex<[(at: ContinuousClock.Instant, line: String)]>([])

    var sink: @Sendable (String) -> Void {
        { [self] line in
            let now = ContinuousClock.now
            lines.withLock { $0.append((now, line)) }
        }
    }

    var all: [String] { lines.withLock { $0.map { $0.line } } }

    /// The last 300 lines with their milliseconds since the first, for an issue's comment.
    var text: String {
        let entries = lines.withLock { $0 }
        guard let first = entries.first?.at else { return "log: empty" }
        let shown = entries.suffix(300).map { "\(Int(($0.at - first).timeInterval * 1_000)) ms \($0.line)" }
        return "log:\n" + shown.joined(separator: "\n")
    }

    /// The first line containing `fragment`.
    func index(of fragment: String) -> Int? { all.firstIndex { $0.contains(fragment) } }

    /// When the first line containing `fragment` came.
    func time(of fragment: String) -> ContinuousClock.Instant? {
        lines.withLock { $0.first { $0.line.contains(fragment) }?.at }
    }
}

/// Most engine tests' songs are streamed originals: their source is a `RangeFetcher`.
extension EngineSong {
    var fetcher: RangeFetcher {
        guard let fetcher = source as? RangeFetcher else { preconditionFailure("the test's song has another source") }
        return fetcher
    }
}

/// Drives an `EngineTrack` the way the output does, without a renderer: fetch what it needs,
/// hand it over, collect the PCM.
enum EngineTrackDriver {
    /// Whether `fetcher` was closed: a closed one throws `CancellationError` for any read.
    static func isClosed(_ fetcher: RangeFetcher) async -> Bool {
        do {
            _ = try await fetcher.read(0..<1)
            return false
        } catch {
            return error is CancellationError
        }
    }

    static func open(_ song: EngineSong) async throws -> EngineTrack {
        let layout = try await EngineTrack.readLayout(from: song.fetcher)
        return try EngineTrack(song: song, layout: layout)
    }

    /// Up to `count` samples per channel from `sample` on (fewer at the end of the song): the
    /// first sample's position and the decoded values, one per channel's sample, as the decoder
    /// gives them.
    static func decode(_ track: EngineTrack, from sample: Int64, count: Int64) async throws -> (first: Int64?, values: [Int32]) {
        track.start(at: sample)
        var first: Int64?
        var values: [Int32] = []
        var collected: Int64 = 0
        let bytesPerValue = track.bitsPerChannel / 8
        while collected < count {
            switch track.next() {
            case .pcm(let pcm):
                if first == nil { first = pcm.firstSample }
                let taken = min(Int64(pcm.frameCount), count - collected)
                values += EngineValues.values(pcm.bytes.prefix(Int(taken) * track.bytesPerFrame), bytesPerValue: bytesPerValue)
                collected += taken
            case .needs(let range):
                let fetched = try await EngineTrack.fetch(range, from: track.song.source)
                try track.supply(fetched)
            case .end:
                return (first, values)
            case .failed(let failure):
                throw failure
            }
        }
        return (first, values)
    }
}

/// PCM bytes as numbers, and where two lists of them first differ.
enum EngineValues {
    static func values(_ pcm: Data, bytesPerValue: Int) -> [Int32] {
        pcm.withUnsafeBytes { raw in
            (0..<raw.count / bytesPerValue).map { index -> Int32 in
                bytesPerValue == 2
                    ? Int32(raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
                    : raw.loadUnaligned(fromByteOffset: index * 4, as: Int32.self)
            }
        }
    }

    /// Nil when equal; otherwise a short description (no thousands of numbers in a failure).
    static func difference(_ decoded: [Int32], _ expected: [Int32]) -> String? {
        guard decoded.count == expected.count else { return "\(decoded.count) values, expected \(expected.count)" }
        guard let index = decoded.indices.first(where: { decoded[$0] != expected[$0] }) else { return nil }
        return "value \(index) is \(decoded[index]), expected \(expected[index])"
    }

    /// The writer's files (`FLACTestFiles`): left and right of each sample, as 16 bit PCM gives them.
    static func written(_ range: Range<Int64>) -> [Int32] {
        range.flatMap { n -> [Int32] in
            let sample = FLACTestFiles.sample(n)
            return [Int32(sample.left), Int32(sample.right)]
        }
    }

    /// A reference file's samples as the decoder gives them (24 bit in the high bits of 32).
    static func reference(_ fixture: FLACFixture, _ range: Range<Int64>) -> [Int32] {
        let shift = Int32(fixture.bitsPerSample > 16 ? 32 - fixture.bitsPerSample : 0)
        return fixture.interleaved(range).map { $0 << shift }
    }
}
