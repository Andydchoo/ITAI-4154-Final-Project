import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

@Suite("Lyrics parsing and timeline")
struct LyricsParsingTests {
    func times(_ lyrics: Lyrics) -> [Double] { lyrics.lines.compactMap(\.time) }
    func texts(_ lyrics: Lyrics) -> [String] { lyrics.lines.map(\.text) }

    @Test func parsesLineTimestampsInEveryPrecision() {
        let lyrics = LRCParser.parse("""
            [00:01]One
            [00:02.5]Two
            [00:03.25]Three
            [00:04.125]Four
            [01:05:50]Five
            [12:34.56]Six
            """, source: .lrclib)
        #expect(lyrics.isSynced)
        #expect(times(lyrics) == [1, 2.5, 3.25, 4.125, 65.5, 754.56])
        #expect(texts(lyrics) == ["One", "Two", "Three", "Four", "Five", "Six"])
        #expect(lyrics.lines.map(\.id) == Array(0..<6))
    }

    @Test func repeatedTagsUnsortedLinesOffsetAndTagsAreHandled() {
        let lyrics = LRCParser.parse("""
            \u{FEFF}[ar:Some Artist]\r
            [ti:Some Title]\r
            [offset:+500]\r
            [00:20.00][00:40.00]Chorus\r
            [00:10.00]Verse <00:10.50>with <00:11.00>word timings\r
            [00:30.00]\r
            [Bridge] in brackets isn't a tag
            """, source: .lrclib)
        // The offset shows lines 0.5 s earlier; the chorus appears twice; the empty line is a break.
        #expect(times(lyrics) == [9.5, 19.5, 29.5, 39.5])
        #expect(texts(lyrics) == ["Verse with word timings", "Chorus", "", "Chorus"])
    }

    @Test func negativeOffsetsAndTimesBeforeZero() {
        let lyrics = LRCParser.parse("[offset:-1000]\n[00:00.20]Early\n[00:05]Later", source: .lrclib)
        #expect(times(lyrics) == [1.2, 6])
        let clamped = LRCParser.parse("[offset:2000]\n[00:01]Clamped", source: .lrclib)
        #expect(times(clamped) == [0])
    }

    @Test func textWithoutTimestampsIsPlainWithBlankRunsCollapsed() {
        let lyrics = LRCParser.parse("\n\nFirst line\n  Second line  \n\n\n\nNext stanza\n\n", source: .server)
        #expect(!lyrics.isSynced)
        #expect(lyrics.lines.allSatisfy { $0.time == nil })
        #expect(texts(lyrics) == ["First line", "Second line", "", "Next stanza"])
    }

    @Test func invalidTimestampsAreText() {
        #expect(LRCParser.timestamp("01:75.00") == nil)
        #expect(LRCParser.timestamp("aa:10") == nil)
        #expect(LRCParser.timestamp("00:10.1234") == nil)
        #expect(LRCParser.timestamp("3:07.5") == 187.5)
        let lyrics = LRCParser.parse("[01:75.00]not a time", source: .lrclib)
        #expect(!lyrics.isSynced && texts(lyrics) == ["[01:75.00]not a time"])
    }

    @Test func serverLyricDtoSyncedPlainAndTimestampsLeftInText() throws {
        // LRC parsed by the server: Start in ticks (10,000,000 per second).
        let synced = try #require(ServerLyrics.decode(Data("""
            {"Lyrics":[{"Text":"Hello","Start":12000000,"Cues":[]},{"Text":" World ","Start":35000000}],"Metadata":{}}
            """.utf8)))
        #expect(synced.isSynced && synced.source == .server)
        #expect(times(synced) == [1.2, 3.5])
        #expect(texts(synced) == ["Hello", "World"])

        // A text file: no Start.
        let plain = try #require(ServerLyrics.decode(Data(#"{"Lyrics":[{"Text":"Line one"},{"Text":""},{"Text":"Line two"}]}"#.utf8)))
        #expect(!plain.isSynced)
        #expect(texts(plain) == ["Line one", "", "Line two"])

        // An .lrc the server's LRC parser rejected comes back as text with its timestamps.
        let fallback = try #require(ServerLyrics.decode(Data(#"{"Lyrics":[{"Text":"[00:01.00]Uno"},{"Text":"[00:02.00]Dos"}]}"#.utf8)))
        #expect(fallback.isSynced)
        #expect(times(fallback) == [1, 2])

        #expect(ServerLyrics.decode(Data(#"{"Lyrics":[]}"#.utf8)) == nil)
        #expect(ServerLyrics.decode(Data("<html>".utf8)) == nil)
    }

    @Test func timelineFindsTheLineBeingSung() {
        let lyrics = LRCParser.parse("[00:05]A\n[00:10]B\n[00:10]B2\n[00:20]C", source: .lrclib)
        let lines = lyrics.lines
        #expect(LyricsTimeline.index(at: 0, in: lines) == nil, "before the first line")
        #expect(LyricsTimeline.index(at: 4.85, in: lines) == 0, "a line turns current just before its time")
        #expect(LyricsTimeline.index(at: 7, in: lines) == 0)
        #expect(LyricsTimeline.index(at: 10, in: lines) == 2, "the last of lines with the same time")
        #expect(LyricsTimeline.index(at: 19, in: lines) == 2)
        #expect(LyricsTimeline.index(at: 600, in: lines) == 3, "after the last line it stays current")
        #expect(LyricsTimeline.index(at: 5, in: []) == nil)
        #expect(LyricsTimeline.index(at: 5, in: LRCParser.parse("plain", source: .server).lines) == nil)
    }

    @Test func timelineAgreesWithALinearScan() {
        var generator = SeededGenerator(seed: 11)
        for _ in 0..<50 {
            let count = Int.random(in: 1...80, using: &generator)
            let timed = (0..<count).map { _ in (Double.random(in: 0...300, using: &generator), "x") }
            let lines = Lyrics.synced(timed, source: .lrclib).lines
            for _ in 0..<40 {
                let time = Double.random(in: -5...320, using: &generator)
                let linear = lines.lastIndex { $0.time! <= time + LyricsTimeline.lead }
                #expect(LyricsTimeline.index(at: time, in: lines) == linear)
            }
        }
    }
}

@Suite("Lyrics word timing")
struct LyricsWordTimingTests {
    func words(_ line: Lyrics.Line) -> [String] { line.words?.map(\.text) ?? [] }

    @Test func enhancedLRCWordsStartAndEndTags() throws {
        let lyrics = LRCParser.parse("""
            [offset:+500]
            [00:10.00]<00:10.00>Hello <00:10.50>bright<00:11.00> <00:11.20>world<00:12.00>
            [00:13.00]Lead-in <00:13.40>then words
            [00:20.00][00:30.00]Repeated <00:20.50>words
            [00:40.00]Bad <01:75.00>tag
            """, source: .lrclib)
        let first = lyrics.lines[0]
        #expect(first.text == "Hello bright world")
        #expect(words(first) == ["Hello ", "bright ", "world"])
        // Shifted by the offset like the lines; end tags end the word before them.
        #expect(first.words?.map(\.start) == [9.5, 10, 10.7])
        #expect(first.words?.map(\.end) == [nil, 10.5, 11.5])
        // Text before the first tag starts with the line.
        #expect(lyrics.lines[1].words?.map(\.start) == [12.5, 12.9])
        #expect(words(lyrics.lines[1]) == ["Lead-in ", "then words"])
        // A line shown at several times has no words; an invalid tag drops them (tags removed).
        #expect(lyrics.lines[2].words == nil && lyrics.lines[2].text == "Repeated words")
        #expect(lyrics.lines[4].words == nil && lyrics.lines[4].text == "Bad tag")
    }

    @Test func serverCuesBecomeWordsByUTF16Offsets() throws {
        // Positions count UTF-16 code units, as the server (C#) does: "☕️" is 2, "é" is 1.
        let lyrics = try #require(ServerLyrics.decode(Data("""
            {"Lyrics":[
              {"Text":"Hello wide world","Start":10000000,"Cues":[
                {"Position":0,"EndPosition":5,"Start":10000000,"End":15000000},
                {"Position":6,"EndPosition":10,"Start":15000000,"End":20000000},
                {"Position":11,"EndPosition":16,"Start":20000000}]},
              {"Text":"Café ☕️ time","Start":30000000,"Cues":[
                {"Position":5,"EndPosition":7,"Start":31000000},{"Position":8,"EndPosition":12,"Start":32000000}]},
              {"Text":"Broken cues","Start":40000000,"Cues":[
                {"Position":7,"EndPosition":11,"Start":41000000},{"Position":0,"EndPosition":6,"Start":40000000}]},
              {"Text":"Out of range","Start":50000000,"Cues":[{"Position":40,"EndPosition":44,"Start":50000000}]}
            ],"Metadata":{"Offset":10000000}}
            """.utf8)))
        let lines = lyrics.lines
        #expect(words(lines[0]) == ["Hello ", "wide ", "world"])
        #expect(lines[0].words?.map(\.start) == [0, 0.5, 1], "the metadata offset applies to words too")
        #expect(lines[0].words?.map(\.end) == [0.5, 1, nil])
        #expect(words(lines[1]) == ["Café ", "☕️ ", "time"])
        #expect(lines[1].words?.map(\.start) == [2, 2.1, 2.2], "text before the first cue starts with the line")
        #expect(lines[2].words == nil && lines[2].text == "Broken cues")
        #expect(lines[3].words == nil && lines[3].text == "Out of range")
    }

    @Test func timedWordsProgressWithALead() throws {
        let lyrics = LRCParser.parse("[00:10.00]<00:10.00>One <00:11.00>two<00:11.50>\n[00:20.00]Next", source: .lrclib)
        let timed = LyricsTimeline.words(of: 0, in: lyrics.lines)
        #expect(timed.map(\.text) == ["One ", "two"])
        #expect(timed.map(\.start) == [10, 11])
        #expect(timed.map(\.end) == [11, 11.5], "a word without an end tag ends at the next word")
        let lead = LyricsTimeline.wordLead
        #expect(timed[0].progress(at: 9 - lead) == 0)
        #expect(timed[0].progress(at: 10.5 - lead) == 0.5)
        #expect(timed[0].progress(at: 12) == 1)
        #expect(timed[1].progress(at: 11.25 - lead) == 0.5)
    }

    /// R2-1 (user decision 2026-10-25): no estimated word pace; such lines light up whole.
    @Test func linesTimedOnlyAsAWholeHaveNoWords() throws {
        let lines = LRCParser.parse("[00:10.00]aa bb\n[00:15.00]<00:15.00>Timed <00:16.00>words\n[00:20.00]\n[00:30.00]The last line", source: .lrclib).lines
        #expect(LyricsTimeline.words(of: 0, in: lines).isEmpty, "line-timed")
        #expect(LyricsTimeline.words(of: 1, in: lines).map(\.start) == [15, 16], "word-timed lines keep their words")
        #expect(abs((LyricsTimeline.words(of: 1, in: lines).last?.end ?? 0) - 16.8) < 1e-9, "the last word ends by its length, before the next line")
        #expect(LyricsTimeline.words(of: 2, in: lines).isEmpty, "a break has no words")
        #expect(LyricsTimeline.words(of: 3, in: lines).isEmpty, "the last line, line-timed")
        #expect(LyricsTimeline.words(of: 0, in: LRCParser.parse("plain", source: .server).lines).isEmpty)
        #expect(LyricsTimeline.words(of: 9, in: lines).isEmpty)
    }

    @Test func savedLyricsWithoutWordsStillLoadAndWordsRoundTrip() throws {
        let old = Data(#"{"lines":[{"id":0,"time":1.5,"text":"Hi"}],"source":"server","isInstrumental":false}"#.utf8)
        let decoded = try JSONDecoder().decode(Lyrics.self, from: old)
        #expect(decoded.lines[0].words == nil && decoded.lines[0].text == "Hi")
        let withWords = LRCParser.parse("[00:01.00]<00:01.00>Hi <00:01.50>there", source: .lrclib)
        #expect(try JSONDecoder().decode(Lyrics.self, from: JSONEncoder().encode(withWords)) == withWords)
    }
}

extension LyricsWordTimingTests {
    /// The UI tests find the fixture's lines by their text.
    @Test func fixtureLyricsMixTimedWordsAndWholeLines() async throws {
        let client = SampleStreamClient(directory: FileManager.default.temporaryDirectory)
        let lyrics = try #require(try await client.lyrics(for: PlaybackFixtures.track(1)))
        let title = PlaybackFixtures.track(1).title
        #expect(lyrics.lines.prefix(8).map(\.text) == (1...8).map { "Sample line \($0) of \(title)" })
        #expect(lyrics.lines[0].words?.first?.start == 1.5)
        #expect(lyrics.lines[0].words?.count == 4 + title.split(separator: " ").count)
        #expect(lyrics.lines[1].words == nil)
    }
}

@Suite("Lyrics sources")
struct LyricsSourceTests {
    typealias F = PlaybackFixtures

    @Test func serverLyricsUseTheVerifiedAliasAndA404MeansNone() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        let profile = try await h.signInToA(accounts)
        let client = try await accounts.streamClient(for: try await accounts.connect(serverID: profile.id))
        let track = F.track(1)
        h.fake.addLyrics(trackID: track.id, json: #"{"Lyrics":[{"Text":"Hi","Start":10000000}]}"#)

        let lyrics = try #require(try await client.lyrics(for: track))
        #expect(lyrics.isSynced && lyrics.lines.first?.time == 1)
        let request = try #require(h.fake.requests.last)
        #expect(request.url?.host() == "music.example.com")
        #expect(request.url?.path() == "/Audio/\(track.id)/Lyrics")
        let token = try #require(FakeJellyfin.token(in: request))
        #expect(request.url?.absoluteString.contains(token) == false, "the token is only in the header")

        #expect(try await client.lyrics(for: F.track(2)) == nil, "404: the song has none")
        let invalid = Track(id: "../x", title: "t", artistName: "a", albumID: nil, albumTitle: nil, trackNumber: nil, discNumber: nil, duration: nil)
        let count = h.fake.requests.count
        #expect(try await client.lyrics(for: invalid) == nil)
        #expect(h.fake.requests.count == count, "no request for an invalid ID")
    }

    // MARK: - LRCLIB

    func lrclib(_ transport: ScriptedTransport, throttle: ProviderThrottle = ProviderThrottle(sleep: { _ in })) -> LRCLIBClient {
        LRCLIBClient(transport: transport, appVersion: "0.7", contact: "me@example.com", throttle: throttle)
    }

    static let json = ["Content-Type": "application/json"]

    @Test func lrclibRequestCarriesOnlyTheSongAndAnIdentifyingUserAgent() async throws {
        let transport = ScriptedTransport()
        transport.on("GET /api/get", .init(status: 200, body: """
            {"id":1,"trackName":"Song 1","artistName":"Artist","albumName":"Album","duration":180,"instrumental":false,
             "plainLyrics":"One\\nTwo","syncedLyrics":"[00:01.00]One\\n[00:02.00]Two"}
            """, headers: Self.json))
        let track = F.track(1)
        let result = try await lrclib(transport).lyrics(for: try #require(LyricsQuery(track: track)))
        guard case .found(let lyrics) = result else { Issue.record("expected lyrics"); return }
        #expect(lyrics.isSynced && lyrics.source == .lrclib, "synced lyrics are preferred")
        let request = try #require(transport.requests.first)
        #expect(request.url?.scheme == "https" && request.url?.host() == "lrclib.net")
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(Set(items.map(\.name)) == ["track_name", "artist_name", "album_name", "duration"])
        #expect(items.first { $0.name == "duration" }?.value == "180")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "FinMusic/0.7 ( me@example.com )")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil, "no Jellyfin credentials ever go to a provider")
        #expect(!request.url!.absoluteString.contains(track.id), "no server item IDs")
    }

    @Test func lrclibPlainInstrumentalMissingAndBadAnswers() async throws {
        let query = try #require(LyricsQuery(track: F.track(1)))
        let plain = ScriptedTransport()
        plain.on("GET /api/get", .init(status: 200, body: #"{"plainLyrics":"Just words","syncedLyrics":null}"#, headers: Self.json))
        guard case .found(let words) = try await lrclib(plain).lyrics(for: query) else { Issue.record("plain"); return }
        #expect(!words.isSynced && words.lines.map(\.text) == ["Just words"])

        let instrumental = ScriptedTransport()
        instrumental.on("GET /api/get", .init(status: 200, body: #"{"instrumental":true,"plainLyrics":null,"syncedLyrics":null}"#, headers: Self.json))
        guard case .found(let none) = try await lrclib(instrumental).lyrics(for: query) else { Issue.record("instrumental"); return }
        #expect(none.isInstrumental && none.lines.isEmpty)

        let missing = ScriptedTransport()
        missing.on("GET /api/get", .init(status: 404, body: #"{"name":"TrackNotFound"}"#, headers: Self.json))
        #expect(try await lrclib(missing).lyrics(for: query) == .notFound)

        let html = ScriptedTransport()
        html.on("GET /api/get", .init(status: 200, body: "<html>", headers: ["Content-Type": "text/html"]))
        await #expect(throws: LyricsProviderError.unavailable) { try await lrclib(html).lyrics(for: query) }
    }

    @Test func noQueryWithoutTitleOrArtistAndDurationsOutsideTheRangeAreLeftOut() throws {
        let untitled = Track(id: F.track(1).id, title: "  ", artistName: "A", albumID: nil, albumTitle: nil, trackNumber: nil, discNumber: nil, duration: .seconds(100))
        #expect(LyricsQuery(track: untitled) == nil)
        let long = Track(id: F.track(1).id, title: "T", artistName: "A", albumID: nil, albumTitle: "", trackNumber: nil, discNumber: nil, duration: .seconds(4_000))
        let query = try #require(LyricsQuery(track: long))
        #expect(query.duration == nil && query.album == nil)
    }

    @Test func retryAfterIsHonoredWithJitterAndNothingIsSentMeanwhile() async throws {
        let transport = ScriptedTransport()
        transport.on("GET /api/get", .init(status: 429, body: "{}", headers: ["Retry-After": "120"]),
                     .init(status: 404, body: "{}", headers: Self.json))
        let clock = TestClock()
        let throttle = ProviderThrottle(now: { clock.now }, sleep: { _ in }, jitter: { 0.25 })
        let client = lrclib(transport, throttle: throttle)
        let query = try #require(LyricsQuery(track: F.track(1)))
        await #expect(throws: LyricsProviderError.throttled(until: clock.now.addingTimeInterval(150))) {
            try await client.lyrics(for: query)
        }
        clock.advance(by: 149)
        await #expect(throws: LyricsProviderError.self) { try await client.lyrics(for: query) }
        #expect(transport.requests.count == 1, "no request before Retry-After (+ jitter) has passed")
        clock.advance(by: 2)
        #expect(try await client.lyrics(for: query) == .notFound)
        #expect(transport.requests.count == 2)
    }

    @Test func requestsAreSequentialAndSpacedOut() async throws {
        let clock = TestClock()
        let sleeps = Mutex<[Duration]>([])
        let running = Mutex((now: 0, max: 0))
        let throttle = ProviderThrottle(interval: .seconds(1), now: { clock.now }, sleep: { duration in
            sleeps.withLock { $0.append(duration) }
            clock.advance(by: duration.seconds)
        })
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    _ = try? await throttle.run { () async -> ProviderThrottle.Outcome<Int> in
                        running.withLock { $0.now += 1; $0.max = max($0.max, $0.now) }
                        try? await Task.sleep(for: .milliseconds(5))
                        running.withLock { $0.now -= 1 }
                        return .done(1)
                    }
                }
            }
        }
        #expect(running.withLock { $0.max } == 1, "one request at a time")
        #expect(sleeps.withLock { $0 }.count == 3, "each later request waited for its slot")
        #expect(sleeps.withLock { $0 }.allSatisfy { $0 <= .seconds(1) && $0 > .zero })
    }
}

/// A provider that records what it was asked.
final class FakeLyricsProvider: LyricsProvider {
    private let state = Mutex<(queries: [LyricsQuery], result: Result<LyricsProviderResult, LyricsProviderError>)>(([], .success(.notFound)))
    var queries: [LyricsQuery] { state.withLock { $0.queries } }
    func set(_ result: Result<LyricsProviderResult, LyricsProviderError>) { state.withLock { $0.result = result } }

    func lyrics(for query: LyricsQuery) async throws -> LyricsProviderResult {
        try state.withLock { state in
            state.queries.append(query)
            return try state.result.get()
        }
    }
}

@MainActor
@Suite("Lyrics model", .serialized)
struct LyricsModelTests {
    typealias F = PlaybackFixtures
    static let server = FakeLibraryServer.hex("sv", 1)

    final class ServerStub {
        var lyrics: [String: Lyrics] = [:]
        var offline = false
        var calls = 0
        var delay: Duration = .zero
    }

    let stub = ServerStub()
    let provider = FakeLyricsProvider()

    func model(_ base: URL, providerEnabled: Bool = false, online: Bool = true) -> LyricsModel {
        let stub = stub
        return LyricsModel(
            serverLyrics: { track in
                stub.calls += 1
                if stub.delay > .zero { try await Task.sleep(for: stub.delay) }
                if stub.offline { throw ConnectionError.offline }
                return stub.lyrics[track.id]
            },
            serverID: { Self.server }, provider: provider, cache: LyricsCache(base: base),
            isProviderEnabled: providerEnabled, isOnline: { online }
        )
    }

    func settle(_ model: LyricsModel) async {
        for _ in 0..<400 where [.loading, .searching].contains(model.state) {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    static let synced = LRCParser.parse("[00:01]A\n[00:02]B", source: .server)
    static let fromLRCLIB = LRCParser.parse("[00:01]From LRCLIB", source: .lrclib)

    @Test func serverLyricsShowAndStayAvailableOffline() async throws {
        let directory = try TemporaryDirectory()
        stub.lyrics[F.track(1).id] = Self.synced
        let online = model(directory.url)
        online.load(F.track(1))
        await settle(online)
        #expect(online.state == .lyrics(Self.synced))

        stub.offline = true
        let offline = model(directory.url)
        offline.load(F.track(1))
        await settle(offline)
        #expect(offline.state == .lyrics(Self.synced), "cached for offline use")
        offline.load(F.track(2))
        await settle(offline)
        #expect(offline.state == .offline, "nothing saved for that song")
        #expect(provider.queries.isEmpty)
    }

    @Test func providerIsOffByDefaultAndNeverAsked() async throws {
        let directory = try TemporaryDirectory()
        let lyrics = model(directory.url)
        lyrics.isVisible = true
        lyrics.load(F.track(1))
        await settle(lyrics)
        #expect(lyrics.state == .none)
        #expect(provider.queries.isEmpty)
    }

    @Test func providerIsAskedOnlyWhileTheLyricsShowAndOnlyOncePerSong() async throws {
        let directory = try TemporaryDirectory()
        provider.set(.success(.found(Self.fromLRCLIB)))
        let lyrics = model(directory.url, providerEnabled: true)
        lyrics.load(F.track(1))
        await settle(lyrics)
        #expect(lyrics.state == .searchable, "not on screen: not asked")
        #expect(provider.queries.isEmpty)
        lyrics.isVisible = true
        await settle(lyrics)
        #expect(lyrics.state == .lyrics(Self.fromLRCLIB))
        #expect(provider.queries.map(\.title) == ["Song 1"])

        // Next launch: the saved result, no new request.
        let again = model(directory.url, providerEnabled: true)
        again.isVisible = true
        again.load(F.track(1))
        await settle(again)
        #expect(again.state == .lyrics(Self.fromLRCLIB))
        #expect(provider.queries.count == 1)
    }

    @Test func aProviderMissIsRememberedAndServerLyricsWin() async throws {
        let directory = try TemporaryDirectory()
        let lyrics = model(directory.url, providerEnabled: true)
        lyrics.isVisible = true
        lyrics.load(F.track(1))
        await settle(lyrics)
        #expect(lyrics.state == .none)
        lyrics.load(F.track(2))
        await settle(lyrics)
        lyrics.load(F.track(1))
        await settle(lyrics)
        #expect(provider.queries.count == 2, "song 1 isn't asked about again")

        // Lyrics added on the server later (e.g. its LrcLib plugin) take over.
        stub.lyrics[F.track(1).id] = Self.synced
        lyrics.load(F.track(2))
        await settle(lyrics)
        lyrics.load(F.track(1))
        await settle(lyrics)
        #expect(lyrics.state == .lyrics(Self.synced))
    }

    @Test func providerFailuresAndOfflineDontCacheAndCanBeRetried() async throws {
        let directory = try TemporaryDirectory()
        provider.set(.failure(.throttled(until: .distantFuture)))
        let lyrics = model(directory.url, providerEnabled: true)
        lyrics.isVisible = true
        lyrics.load(F.track(1))
        await settle(lyrics)
        #expect(lyrics.state == .providerUnavailable)
        provider.set(.success(.found(Self.fromLRCLIB)))
        lyrics.retry()
        await settle(lyrics)
        #expect(lyrics.state == .lyrics(Self.fromLRCLIB))

        let offline = model(directory.url, providerEnabled: true, online: false)
        offline.isVisible = true
        offline.load(F.track(3))
        await settle(offline)
        #expect(offline.state == .providerUnavailable)
        #expect(provider.queries.count == 2, "never asked while offline")
    }

    @Test func turningTheProviderOffHidesItsLyrics() async throws {
        let directory = try TemporaryDirectory()
        provider.set(.success(.found(Self.fromLRCLIB)))
        let lyrics = model(directory.url, providerEnabled: true)
        lyrics.isVisible = true
        lyrics.load(F.track(1))
        await settle(lyrics)
        #expect(lyrics.state == .lyrics(Self.fromLRCLIB))
        lyrics.isProviderEnabled = false
        await settle(lyrics)
        #expect(lyrics.state == .none)
    }

    @Test func aSongChangeDropsTheOldSongsAnswer() async throws {
        let directory = try TemporaryDirectory()
        stub.lyrics[F.track(1).id] = Self.synced
        stub.delay = .milliseconds(50)
        let lyrics = model(directory.url)
        lyrics.load(F.track(1))
        lyrics.load(F.track(2))
        await settle(lyrics)
        try await Task.sleep(for: .milliseconds(80))
        #expect(lyrics.trackID == F.track(2).id)
        #expect(lyrics.state == .none)
        lyrics.load(nil)
        #expect(lyrics.state == .idle)
    }

    @Test func tappingALineSeeksPlaybackToItsTime() async throws {
        let h = CoordinatorHarness()
        await h.activate()
        h.coordinator.play(F.tracks(2))
        await h.eventually("loaded") { !h.engine.items.isEmpty }
        let line = try #require(LRCParser.parse("[00:01]A\n[01:02.50]B", source: .server).lines.last)
        h.coordinator.seek(to: try #require(line.time))
        #expect(h.coordinator.elapsed == 62.5)
        await h.eventually("seek sent") { h.engine.seeks == [62.5] }
        #expect(LyricsTimeline.index(at: h.coordinator.elapsed, in: LRCParser.parse("[00:01]A\n[01:02.50]B", source: .server).lines) == 1)
    }
}
