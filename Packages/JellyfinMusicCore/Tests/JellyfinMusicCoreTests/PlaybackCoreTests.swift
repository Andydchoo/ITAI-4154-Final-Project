import Foundation
import Testing
@testable import JellyfinMusicCore

enum PlaybackFixtures {
    static func track(_ n: Int, container: String? = "flac", gain: Double? = -6, albumGain: Double? = nil) -> Track {
        Track(
            id: FakeLibraryServer.hex("tr", n), title: "Song \(n)", artistName: "Artist", albumID: FakeLibraryServer.hex("al", 1),
            albumTitle: "Album", trackNumber: n, discNumber: 1, duration: .seconds(180), imageTag: "tag",
            container: container, normalizationGain: gain, albumNormalizationGain: albumGain
        )
    }

    static func tracks(_ count: Int) -> [Track] { (1...count).map { track($0) } }

    static func titles(_ items: some Sequence<QueueItem>) -> [String] { items.map(\.track.title) }
}

@Suite("Playback queue")
struct PlaybackQueueTests {
    typealias F = PlaybackFixtures

    @Test func replaceClampsTheStartIndex() {
        var queue = PlaybackQueue(tracks: F.tracks(3), startAt: 1)
        #expect(queue.current?.track.title == "Song 2")
        #expect(F.titles(queue.upNext) == ["Song 3"])
        #expect(F.titles(queue.history) == ["Song 1"])
        queue.replace(with: F.tracks(2), startAt: 9)
        #expect(queue.currentIndex == 1)
        queue.replace(with: [], startAt: 0)
        #expect(queue.currentIndex == nil && queue.current == nil && queue.isEmpty)
    }

    @Test func playNextAndAppend() {
        var queue = PlaybackQueue()
        queue.append([F.track(1)])
        #expect(queue.current?.track.title == "Song 1")
        queue.append([F.track(2)])
        queue.playNext([F.track(3), F.track(4)])
        #expect(F.titles(queue.items) == ["Song 1", "Song 3", "Song 4", "Song 2"])
        #expect(queue.currentIndex == 0)

        var empty = PlaybackQueue()
        empty.playNext([F.track(5)])
        #expect(empty.current?.track.title == "Song 5")
    }

    @Test func theSameSongCanBeQueuedTwiceAsSeparateEntries() {
        var queue = PlaybackQueue(tracks: [F.track(1)])
        queue.append([F.track(1)])
        #expect(queue.items.count == 2)
        #expect(Set(queue.items.map(\.id)).count == 2)
        let moved1 = queue.remove([queue.items[1].id])
        #expect(moved1)
        #expect(queue.items.count == 1)
    }

    @Test func removeKeepsTheCurrentEntry() {
        var queue = PlaybackQueue(tracks: F.tracks(5), startAt: 2)
        let current = queue.items[2].id
        let removed = queue.remove([queue.items[0].id, current, queue.items[4].id])
        #expect(removed)
        #expect(F.titles(queue.items) == ["Song 2", "Song 3", "Song 4"])
        #expect(queue.current?.id == current)
        #expect(queue.currentIndex == 1)
        let moved2 = queue.remove([current])
        #expect(!moved2)
    }

    @Test func moveUpNextMatchesSwiftUIOnMoveSemantics() {
        var queue = PlaybackQueue(tracks: F.tracks(5), startAt: 0)
        // Up Next: 2 3 4 5. Move "Song 2" (offset 0) to the end (offset 4).
        queue.moveUpNext(fromOffsets: IndexSet(integer: 0), toOffset: 4)
        #expect(F.titles(queue.upNext) == ["Song 3", "Song 4", "Song 5", "Song 2"])
        // Move "Song 5" and "Song 2" (offsets 2, 3) to the front.
        queue.moveUpNext(fromOffsets: IndexSet([2, 3]), toOffset: 0)
        #expect(F.titles(queue.upNext) == ["Song 5", "Song 2", "Song 3", "Song 4"])
        #expect(queue.current?.track.title == "Song 1")
        // Out-of-range offsets change nothing.
        let before = queue
        queue.moveUpNext(fromOffsets: IndexSet(integer: 9), toOffset: 0)
        queue.moveUpNext(fromOffsets: IndexSet(integer: 0), toOffset: 9)
        #expect(queue == before)
    }

    @Test func clearUpNextAndJump() {
        var queue = PlaybackQueue(tracks: F.tracks(4), startAt: 1)
        let last = queue.items[3].id
        let moved3 = queue.jump(to: last)
        #expect(moved3)
        #expect(queue.current?.track.title == "Song 4")
        let moved4 = queue.jump(to: UUID())
        #expect(!moved4)
        queue.jump(to: queue.items[1].id)
        queue.clearUpNext()
        #expect(F.titles(queue.items) == ["Song 1", "Song 2"])
    }

    @Test func automaticAdvanceHonorsRepeat() {
        var queue = PlaybackQueue(tracks: F.tracks(3), startAt: 2)
        let moved5 = queue.advance(manual: false)
        #expect(!moved5, "repeat off stops at the end")
        #expect(queue.currentIndex == 2)

        queue.repeatMode = .all
        let moved6 = queue.advance(manual: false)
        #expect(moved6)
        #expect(queue.currentIndex == 0)

        queue.repeatMode = .one
        let moved7 = queue.advance(manual: false)
        #expect(moved7)
        #expect(queue.currentIndex == 0, "repeat one replays the same entry")
    }

    @Test func manualSkipAlwaysMovesOnAndWrapsUnlessRepeatIsOff() {
        var queue = PlaybackQueue(tracks: F.tracks(2), startAt: 0, repeatMode: .one)
        let moved8 = queue.advance(manual: true)
        #expect(moved8)
        #expect(queue.currentIndex == 1)
        let moved9 = queue.advance(manual: true)
        #expect(moved9)
        #expect(queue.currentIndex == 0, "repeat one wraps on a manual skip")
        queue.repeatMode = .off
        queue.jump(to: queue.items[1].id)
        let moved10 = queue.advance(manual: true)
        #expect(!moved10)
    }

    @Test func goBackWrapsOnlyWithRepeat() {
        var queue = PlaybackQueue(tracks: F.tracks(3), startAt: 1)
        let moved11 = queue.goBack()
        #expect(moved11)
        #expect(queue.currentIndex == 0)
        let moved12 = queue.goBack()
        #expect(!moved12)
        queue.repeatMode = .all
        let moved13 = queue.goBack()
        #expect(moved13)
        #expect(queue.currentIndex == 2)
        var single = PlaybackQueue(tracks: [F.track(1)], repeatMode: .all)
        let moved14 = single.goBack()
        #expect(!moved14)
    }

    @Test func lookAheadWindowFollowsRepeatMode() {
        var queue = PlaybackQueue(tracks: F.tracks(4), startAt: 2)
        #expect(F.titles(queue.window(lookAhead: 2)) == ["Song 3", "Song 4"])
        queue.repeatMode = .all
        #expect(F.titles(queue.window(lookAhead: 2)) == ["Song 3", "Song 4", "Song 1"])
        queue.repeatMode = .one
        let window = queue.window(lookAhead: 2)
        #expect(F.titles(window) == ["Song 3", "Song 3", "Song 3"])
        #expect(Set(window.map(\.id)).count == 1)
        #expect(PlaybackQueue().window(lookAhead: 2).isEmpty)

        let single = PlaybackQueue(tracks: [F.track(1)], repeatMode: .all)
        #expect(single.window(lookAhead: 2).count == 3)
    }

    @Test func repeatButtonCycles() {
        #expect(RepeatMode.off.next == .all && RepeatMode.all.next == .one && RepeatMode.one.next == .off)
    }

    @Test func codableRoundTripKeepsEntriesAndPlaybackFields() throws {
        var queue = PlaybackQueue(tracks: [F.track(1, container: "ogg", gain: -9.5, albumGain: -8)] + F.tracks(2), startAt: 1)
        queue.repeatMode = .all
        let decoded = try JSONDecoder().decode(PlaybackQueue.self, from: JSONEncoder().encode(queue))
        #expect(decoded == queue)
        #expect(decoded.items[0].track.container == "ogg")
        #expect(decoded.items[0].track.normalizationGain == -9.5)
        #expect(decoded.items[0].track.duration == .seconds(180))
    }

    @Test func sourceIsSetByReplaceKeptByEditsAndDroppedWithTheQueue() {
        let album = QueueSource.album(id: FakeLibraryServer.hex("al", 1), title: "Album")
        var queue = PlaybackQueue(tracks: F.tracks(3), source: album)
        #expect(queue.source == album)
        queue.playNext([F.track(7)])
        queue.append([F.track(8)])
        queue.remove([queue.items[1].id])
        queue.moveUpNext(fromOffsets: [0], toOffset: 2)
        queue.clearUpNext()
        queue.advance(manual: true)
        #expect(queue.source == album, "edits keep what the queue was started from")
        queue.replace(with: F.tracks(2), source: .playlist(id: FakeLibraryServer.hex("pl", 1), name: "Mix"))
        #expect(queue.source?.kind == .playlist && queue.source?.name == "Mix")
        queue.replace(with: F.tracks(1))
        #expect(queue.source == nil)
        queue.replace(with: [], source: album)
        #expect(queue.source == nil, "an empty queue has no source")
        queue = PlaybackQueue(tracks: F.tracks(1), source: .songs)
        queue.clear()
        #expect(queue.source == nil)
        var empty = PlaybackQueue()
        empty.append([F.track(1)])
        #expect(empty.source == nil)
    }

    @Test func sourceRoundTripsAndQueuesSavedWithoutOneStillLoad() throws {
        let queue = PlaybackQueue(tracks: F.tracks(2), startAt: 1, source: .search("daft"))
        let decoded = try JSONDecoder().decode(PlaybackQueue.self, from: JSONEncoder().encode(queue))
        #expect(decoded.source == .search("daft") && decoded == queue)

        // A queue saved by the first Phase 04 build, before `source` existed.
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(queue)) as? [String: Any])
        object["source"] = nil
        let old = try JSONDecoder().decode(PlaybackQueue.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.source == nil && old.items == queue.items && old.currentIndex == 1)
    }
}

@Suite("Normalization and progress")
struct NormalizationProgressTests {
    @Test func decibelsToLinearAttenuateOnly() {
        #expect(VolumeNormalization.linearFactor(dB: nil) == 1)
        #expect(VolumeNormalization.linearFactor(dB: 0) == 1)
        #expect(abs(VolumeNormalization.linearFactor(dB: -6) - 0.501_187) < 0.000_01)
        #expect(abs(VolumeNormalization.linearFactor(dB: -20) - 0.1) < 0.000_01)
        #expect(VolumeNormalization.linearFactor(dB: 9.6) == 1, "positive gains are not boosted")
        #expect(VolumeNormalization.linearFactor(dB: -400) >= 0)
        #expect(VolumeNormalization.linearFactor(dB: .nan) == 1)
        #expect(VolumeNormalization.linearFactor(dB: -.infinity) == 1)
    }

    @Test func trackGainFallsBackToAlbumGainAndRespectsTheToggle() {
        let own = PlaybackFixtures.track(1, gain: -6, albumGain: -12)
        let albumOnly = PlaybackFixtures.track(2, gain: nil, albumGain: -20)
        let none = PlaybackFixtures.track(3, gain: nil, albumGain: nil)
        #expect(abs(VolumeNormalization.volume(for: own, enabled: true) - 0.501) < 0.001)
        #expect(abs(VolumeNormalization.volume(for: albumOnly, enabled: true) - 0.1) < 0.001)
        #expect(VolumeNormalization.volume(for: none, enabled: true) == 1)
        #expect(VolumeNormalization.volume(for: own, enabled: false) == 1)
    }

    @Test func progressClampsAndHandlesUnknownDuration() {
        #expect(PlaybackProgress(elapsed: 30, duration: 120).fraction == 0.25)
        #expect(PlaybackProgress(elapsed: 30, duration: 120).remaining == 90)
        #expect(PlaybackProgress(elapsed: 500, duration: 120).fraction == 1)
        #expect(PlaybackProgress(elapsed: 500, duration: 120).remaining == 0)
        #expect(PlaybackProgress(elapsed: -3, duration: 120).elapsed == 0)
        #expect(PlaybackProgress(elapsed: .nan, duration: 120).elapsed == 0)
        let unknown = PlaybackProgress(elapsed: 10, duration: nil)
        #expect(unknown.fraction == 0 && unknown.remaining == nil)
        #expect(PlaybackProgress(elapsed: 10, duration: 0).duration == nil)
        #expect(PlaybackProgress(elapsed: 10, duration: .infinity).duration == nil)
    }

    @Test func seekTargetsStayInsideTheSong() {
        #expect(PlaybackProgress.seekTarget(fraction: 0.5, duration: 200) == 100)
        #expect(PlaybackProgress.seekTarget(fraction: 1, duration: 200) == 199.5)
        #expect(PlaybackProgress.seekTarget(fraction: -1, duration: 200) == 0)
        #expect(PlaybackProgress.seekTarget(fraction: 0.5, duration: nil) == nil)
        #expect(PlaybackProgress.seekTarget(fraction: .nan, duration: 200) == nil)
    }

    @Test func timeFormatting() {
        #expect(PlaybackProgress.format(0) == "0:00")
        #expect(PlaybackProgress.format(59.9) == "0:59")
        #expect(PlaybackProgress.format(61) == "1:01")
        #expect(PlaybackProgress.format(3_725) == "1:02:05")
        #expect(PlaybackProgress.format(-5) == "0:00")
        #expect(PlaybackProgress.format(.infinity) == "0:00")
    }
}

@Suite("Recovery policy")
struct RecoveryPolicyTests {
    let policy = RecoveryPolicy(delays: [.seconds(1), .seconds(2), .seconds(4)])

    @Test func networkFailuresBackOffThenGiveUpWithoutSkipping() {
        #expect(policy.decide(.network, attempt: 0, wasDirect: true, transcodeTried: false)
            == .retry(attempt: 1, after: .seconds(1), reverify: false, forceTranscode: false))
        #expect(policy.decide(.network, attempt: 1, wasDirect: true, transcodeTried: false)
            == .retry(attempt: 2, after: .seconds(2), reverify: true, forceTranscode: false))
        #expect(policy.decide(.server, attempt: 2, wasDirect: true, transcodeTried: false)
            == .retry(attempt: 3, after: .seconds(4), reverify: true, forceTranscode: false))
        #expect(policy.decide(.network, attempt: 3, wasDirect: true, transcodeTried: false) == .giveUp(.network))
    }

    /// F09-7: the retry doesn't force a transcode; the coordinator keeps one that was forced
    /// by the format, and otherwise the current quality decides.
    @Test func qualitiesNameTheirTranscodeRateInKilobits() {
        #expect(AudioQuality.aac128.transcodeKilobitsPerSecond == 128)
        #expect(AudioQuality.aac256.transcodeKilobitsPerSecond == 256)
        #expect(AudioQuality.original.transcodeKilobitsPerSecond == 256, "an original that can't be played is converted at the fallback rate")
        #expect(AudioQuality.kilobitsPerSecond(128_000) == 128)
        #expect(AudioQuality.kilobitsPerSecond(nil) == AudioQuality.fallbackBitRate / 1_000)
        for quality in AudioQuality.allCases where quality.transcodeBitRate != nil {
            #expect(quality.title.contains("\(quality.transcodeKilobitsPerSecond) kbps"), "the title and the rate agree")
        }
    }

    @Test func aTranscodeIsRetriedAsTheQualityAsks() {
        #expect(policy.decide(.other, attempt: 0, wasDirect: false, transcodeTried: false)
            == .retry(attempt: 1, after: .seconds(1), reverify: false, forceTranscode: false))
        #expect(policy.decide(.network, attempt: 1, wasDirect: false, transcodeTried: false)
            == .retry(attempt: 2, after: .seconds(2), reverify: true, forceTranscode: false))
    }

    @Test func undecodableDirectFileFallsBackToTranscodeOnce() {
        #expect(policy.decide(.unsupportedFormat, attempt: 0, wasDirect: true, transcodeTried: false)
            == .retry(attempt: 1, after: .zero, reverify: false, forceTranscode: true))
        #expect(policy.decide(.unsupportedFormat, attempt: 1, wasDirect: false, transcodeTried: true) == .giveUp(.unsupportedFormat))
        #expect(policy.decide(.unsupportedFormat, attempt: 0, wasDirect: true, transcodeTried: true) == .giveUp(.unsupportedFormat))
    }

    @Test func expiredSessionAndMissingServerStopAtOnce() {
        #expect(policy.decide(.sessionExpired, attempt: 0, wasDirect: true, transcodeTried: false) == .giveUp(.sessionExpired))
        #expect(policy.decide(.noServer, attempt: 0, wasDirect: true, transcodeTried: false) == .giveUp(.noServer))
    }

    @Test func classifiesConnectionAndAVFoundationErrors() {
        #expect(PlaybackFailure.classify(ConnectionError.sessionExpired) == .sessionExpired)
        #expect(PlaybackFailure.classify(ConnectionError.offline) == .network)
        #expect(PlaybackFailure.classify(ConnectionError.unreachable) == .network)
        #expect(PlaybackFailure.classify(ConnectionError.serverMismatch) == .noServer)
        #expect(PlaybackFailure.classify(ConnectionError.serverError(500)) == .server)
        #expect(PlaybackFailure.classify(ConnectionError.invalidResponse) == .server)
        // Unavailable secure storage is retried like the unexpected response it used to be.
        #expect(PlaybackFailure.classify(ConnectionError.storageFailure) == .server)
        // "Not this account" and "no such server" are retried like the cancellation they used to be.
        #expect(PlaybackFailure.classify(ConnectionError.cancelled) == .other)
        #expect(PlaybackFailure.classify(ConnectionError.notCurrentAccount) == .other)
        #expect(PlaybackFailure.classify(ConnectionError.unknownServer) == .other)
        #expect(PlaybackFailure.classify(URLError(.networkConnectionLost)) == .network)
        let undecodable = NSError(domain: "AVFoundationErrorDomain", code: -11828)
        #expect(PlaybackFailure.classify(undecodable) == .unsupportedFormat)
        let wrapped = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet),
        ])
        #expect(PlaybackFailure.classify(wrapped) == .network)
        let http404 = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "CoreMediaErrorDomain", code: -12938),
        ])
        #expect(PlaybackFailure.classify(http404) == .server)
        // A non-audio file opened with precise timing (Phase 19).
        let unparsable = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: 1_685_348_671),
        ])
        #expect(PlaybackFailure.classify(unparsable) == .unsupportedFormat)
        #expect(PlaybackFailure.classify(NSError(domain: "x", code: 1)) == .other)
    }
}

@Suite("Stream sources")
struct StreamSourceTests {
    typealias F = PlaybackFixtures

    private func signedInClient(_ h: AccountsHarness) async throws -> (any StreamClient, ServerAccounts) {
        let accounts = try h.makeAccounts()
        let profile = try await h.signInToA(accounts)
        let connection = try await accounts.connect(serverID: profile.id)
        return (try await accounts.streamClient(for: connection), accounts)
    }

    private func query(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
    }

    @Test func directPlayUsesTheStaticStreamWithTheTokenOnlyInTheHeader() async throws {
        let h = AccountsHarness()
        let (client, _) = try await signedInClient(h)
        let track = F.track(1, container: "flac")
        let source = try client.source(for: track, startAt: 42, forceTranscode: false)

        #expect(source.delivery == .direct)
        #expect(source.url.host() == "music.example.com")
        #expect(source.url.path() == "/Audio/\(track.id)/stream")
        #expect(query(source.url) == ["static": "true"])
        var asRequest = URLRequest(url: source.url)
        asRequest.allHTTPHeaderFields = source.headers
        let token = try #require(FakeJellyfin.token(in: asRequest))
        #expect(h.fake.validTokens.contains(token))
        #expect(!source.url.absoluteString.contains(token))
        #expect(!source.redactedURL.contains(token))
        #expect(client.serverID == AccountsHarness.serverA)
    }

    @Test func unsupportedContainersAndForcedFallbackTranscodeFromThePosition() async throws {
        let h = AccountsHarness()
        let (client, _) = try await signedInClient(h)
        let ogg = try client.source(for: F.track(1, container: "ogg"), startAt: 61.5, forceTranscode: false)
        #expect(ogg.delivery == .transcode(startSeconds: 61.5))
        #expect(ogg.url.path().hasSuffix("/stream.aac"))
        var oggQuery = query(ogg.url)
        let removed = oggQuery.removeValue(forKey: "playSessionId")
        let session = try #require(removed)
        #expect(session.count == 32 && session.allSatisfy(\.isHexDigit))
        #expect(oggQuery == ["audioCodec": "aac", "audioBitRate": "256000", "startTimeTicks": "615000000"])
        let again = try client.source(for: F.track(1, container: "ogg"), startAt: 61.5, forceTranscode: false)
        #expect(query(again.url)["playSessionId"] != session, "every transcode request is its own play session")
        #expect(!ogg.delivery.isSeekableInPlace && ogg.delivery.startOffset == 61.5)

        let forced = try client.source(for: F.track(2, container: "flac"), startAt: 0, forceTranscode: true)
        #expect(forced.delivery == .transcode(startSeconds: 0))
        #expect(query(forced.url)["startTimeTicks"] == nil)
    }

    @Test func aDirectSourceCarriesTheLowercasedContainerAndATranscodeNone() async throws {
        let h = AccountsHarness()
        let (client, _) = try await signedInClient(h)
        let direct = try client.source(for: F.track(1, container: "FLAC"), startAt: 0, forceTranscode: false)
        #expect(direct.delivery == .direct)
        #expect(direct.container == "flac")
        let unknown = try client.source(for: F.track(2, container: nil), startAt: 0, forceTranscode: false)
        #expect(unknown.delivery == .direct)
        #expect(unknown.container == nil)
        let forced = try client.source(for: F.track(1, container: "flac"), startAt: 0, forceTranscode: true)
        #expect(forced.container == nil, "a transcode's output is AAC, whatever the original")
        let ogg = try client.source(for: F.track(3, container: "ogg"), startAt: 0, forceTranscode: false)
        #expect(ogg.container == nil)
        let cellular = try client.source(for: F.track(1, container: "flac"), startAt: 0, forceTranscode: false, quality: .aac128)
        #expect(cellular.container == nil)
    }

    @Test func artworkIsTheAlbumsPrimaryImageOnTheVerifiedAlias() async throws {
        let h = AccountsHarness()
        let (client, _) = try await signedInClient(h)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
        let track = F.track(1)
        h.fake.addImage(itemID: try #require(track.albumID), jpeg)

        #expect(try await client.artwork(for: track, size: .header) == jpeg)
        let request = try #require(h.fake.requests.last)
        let url = try #require(request.url)
        #expect(url.host() == "music.example.com")
        #expect(url.path() == "/Items/\(try #require(track.albumID))/Images/Primary")
        #expect(query(url) == ["tag": "tag", "maxWidth": "720", "maxHeight": "720", "quality": "90"])
        #expect(request.value(forHTTPHeaderField: "Accept") == "image/*")
        let token = try #require(FakeJellyfin.token(in: request))
        #expect(!url.absoluteString.contains(token), "the token is only in the header")

        // No tag: no request. No image on the server (404): nil, not an error.
        let untagged = Track(id: track.id, title: "x", artistName: "x", albumID: track.albumID, albumTitle: nil,
                             trackNumber: nil, discNumber: nil, duration: nil, imageTag: nil)
        let count = h.fake.requests.count
        #expect(try await client.artwork(for: untagged, size: .row) == nil)
        #expect(h.fake.requests.count == count)
        let single = Track(id: FakeLibraryServer.hex("tr", 9), title: "x", artistName: "x", albumID: nil, albumTitle: nil,
                           trackNumber: nil, discNumber: nil, duration: nil, imageTag: "own")
        #expect(try await client.artwork(for: single, size: .row) == nil)
        #expect(h.fake.requests.last?.url?.path() == "/Items/\(single.id)/Images/Primary", "a song without an album uses its own image")
    }

    @Test func directPlayPolicy() {
        for container in ["flac", "FLAC", "mp3", "m4a", "mov", "wav", nil, ""] {
            #expect(DirectPlayPolicy.canPlayDirectly(container: container), "\(container ?? "nil")")
        }
        for container in ["ogg", "opus", "wma", "ape", "dsf", "webm"] {
            #expect(!DirectPlayPolicy.canPlayDirectly(container: container), "\(container)")
        }
    }

    @Test func refusesItemIDsThatCouldShapeAPath() async throws {
        let h = AccountsHarness()
        let (client, _) = try await signedInClient(h)
        let hostile = Track(id: "../Users/Me", title: "x", artistName: "x", albumID: nil, albumTitle: nil,
                            trackNumber: nil, discNumber: nil, duration: nil)
        #expect(throws: ConnectionError.invalidResponse) {
            try client.source(for: hostile, startAt: 0, forceTranscode: false)
        }
    }

    @Test func redactionScrubsATokenInAStreamURL() {
        let url = URL(string: "https://music.example.com/Audio/abc/stream?static=true&ApiKey=secret123&api_key=secret123")!
        let redacted = StreamSource(trackID: "abc", url: url, delivery: .direct).redactedURL
        #expect(!redacted.contains("secret123"))
        #expect(redacted.contains("static=true"))
        #expect(redacted.contains("ApiKey=REDACTED"))
    }

    @Test func failoverStreamsOnlyFromAnAliasThatProvedItsServerID() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        let profile = try await h.signInToA(accounts)
        try await accounts.addAlias(address: AccountsHarness.lanA, allowsInsecureHTTP: true, to: profile.id)

        // HTTPS alias down: the LAN alias, which proves the same ServerId, is used.
        h.fake.setBehavior("music.example.com:443", .fail(.timedOut))
        let lan = try await accounts.connect(serverID: profile.id)
        let source = try await accounts.streamClient(for: lan).source(for: F.track(1), startAt: 0, forceTranscode: false)
        #expect(source.url.host() == "192.168.1.20")

        // The LAN address now belongs to another server: it never gets a token.
        h.fake.addServer("192.168.1.20:8096", .init(id: AccountsHarness.serverB))
        let tokenRequestsBefore = h.fake.requests.filter { FakeJellyfin.hostPort($0) == "192.168.1.20:8096" && FakeJellyfin.token(in: $0) != nil }.count
        await #expect(throws: ConnectionError.serverMismatch) {
            try await accounts.connect(serverID: profile.id)
        }
        let tokenRequestsAfter = h.fake.requests.filter { FakeJellyfin.hostPort($0) == "192.168.1.20:8096" && FakeJellyfin.token(in: $0) != nil }.count
        #expect(tokenRequestsAfter == tokenRequestsBefore)
    }

    @Test func noStreamClientForAnAliasOutsideTheProfileOrAfterSignOut() async throws {
        let h = AccountsHarness()
        let accounts = try h.makeAccounts()
        let profile = try await h.signInToA(accounts)
        let connection = try await accounts.connect(serverID: profile.id)
        let foreign = ActiveConnection(
            serverID: connection.serverID, serverName: "x", serverVersion: "12.1.0", user: connection.user,
            alias: ServerAlias(url: URL(string: "https://evil.example.net")!, allowsInsecureHTTP: false)
        )
        await #expect(throws: ConnectionError.sessionExpired) {
            try await accounts.streamClient(for: foreign)
        }
        try await accounts.signOut(serverID: profile.id)
        await #expect(throws: ConnectionError.sessionExpired) {
            try await accounts.streamClient(for: connection)
        }
    }
}

@Suite("Playback state store")
struct PlaybackStateStoreTests {
    private let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))

    @Test func savesAndRestoresPerAccount() async throws {
        let directory = try TemporaryDirectory()
        let store = PlaybackStateStore(baseDirectory: directory.location.baseDirectory)
        var queue = PlaybackQueue(tracks: PlaybackFixtures.tracks(3), startAt: 1)
        queue.repeatMode = .one
        try await store.save(PlaybackSnapshot(queue: queue, position: 73.25), for: scope)

        let restored = try #require(await store.load(scope))
        #expect(restored.queue == queue)
        #expect(restored.position == 73.25)
        let other = LibraryScope(serverID: scope.serverID, userID: FakeLibraryServer.hex("us", 2))
        #expect(await store.load(other) == nil)

        let path = store.fileURL(for: scope).path()
        #expect(path.hasSuffix("/\(scope.serverID)/\(scope.userID).json"))
        let hostile = store.fileURL(for: LibraryScope(serverID: "../..", userID: "a/b"))
        #expect(!hostile.path().contains("..") && hostile.path().hasPrefix(directory.location.baseDirectory.path()))
        let json = try String(decoding: Data(contentsOf: store.fileURL(for: scope)), as: UTF8.self)
        #expect(!json.contains("http"), "no URLs are persisted")
    }

    @Test func corruptNewerOrEmptySnapshotsAreIgnored() async throws {
        let directory = try TemporaryDirectory()
        let store = PlaybackStateStore(baseDirectory: directory.location.baseDirectory)
        let url = store.fileURL(for: scope)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: url)
        #expect(await store.load(scope) == nil)

        var newer = PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(1)), position: 0)
        newer.version = PlaybackSnapshot.currentVersion + 1
        try JSONEncoder().encode(newer).write(to: url)
        #expect(await store.load(scope) == nil)

        try await store.save(PlaybackSnapshot(queue: PlaybackQueue(), position: 0), for: scope)
        #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), "an empty queue deletes the file")
    }

    @Test func deletingAServerRemovesOnlyItsSnapshots() async throws {
        let directory = try TemporaryDirectory()
        let store = PlaybackStateStore(baseDirectory: directory.location.baseDirectory)
        let keep = LibraryScope(serverID: FakeLibraryServer.hex("sv", 2), userID: scope.userID)
        let snapshot = PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(1)), position: 5)
        try await store.save(snapshot, for: scope)
        try await store.save(snapshot, for: keep)
        await store.deleteData(serverID: scope.serverID.uppercased())
        #expect(await store.load(scope) == nil)
        #expect(await store.load(keep) != nil)
    }

    @Test func snapshotClampsPosition() {
        #expect(PlaybackSnapshot(queue: PlaybackQueue(), position: -4).position == 0)
        #expect(PlaybackSnapshot(queue: PlaybackQueue(), position: .nan).position == 0)
    }
}
