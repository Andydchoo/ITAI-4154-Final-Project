import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Phase 38, increment 4: the picker that answers the coordinator's autoplay requests, from a real
/// temporary library database, a fake Instant Mix you can hold and release, and a deadline that a
/// test fires by hand.
///
/// The fixture (made-up names; "shares" is with the seed `tr1` on `al1`, album artist `ar1`, genre `ge1`):
///
///     al1  Seed Album    ar1  ge1   tr1 (seed), tr2         -> both
///     al2  Same Artist   ar1  ge2   tr3                     -> artist only
///     al3  Same Genre    ar2  ge1   tr4, tr5                -> genre only
///     al4  Unrelated     ar3  ge3   tr6, tr7                -> nothing: only the server can suggest them
@MainActor
@Suite("Autoplay picker")
struct AutoplayPickerTests {
    nonisolated static let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    nonisolated static let otherScope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 2), userID: FakeLibraryServer.hex("us", 1))
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let unknownID = FakeLibraryServer.hex("zz", 1)

    nonisolated static func song(_ n: Int) -> String { FakeLibraryServer.hex("tr", n) }
    private func song(_ n: Int) -> String { Self.song(n) }

    /// What the picker asked of its sources, so a test can see which scope and how often.
    final class Asked: Sendable {
        private let state = Mutex<(readers: [LibraryScope], clients: [LibraryScope], downloads: [LibraryScope])>(([], [], []))
        var readers: [LibraryScope] { state.withLock { $0.readers } }
        var clients: [LibraryScope] { state.withLock { $0.clients } }
        var downloads: [LibraryScope] { state.withLock { $0.downloads } }
        func reader(_ scope: LibraryScope) { state.withLock { $0.readers.append(scope) } }
        func client(_ scope: LibraryScope) { state.withLock { $0.clients.append(scope) } }
        func download(_ scope: LibraryScope) { state.withLock { $0.downloads.append(scope) } }
    }

    struct Rig {
        let store: LibraryStore
        let picker: AutoplayPicker
        let mix: FakeInstantMix
        let timers: HandTimers
        let asked: Asked
        let seed: Track

        /// Lets every parked timer and held request go, so no helper is left waiting after a test.
        @MainActor func cleanUp() {
            timers.fireAll()
            mix.release([])
        }

        func request(downloadedOnly: Bool = false, queued: Set<String>? = nil, scope: LibraryScope = AutoplayPickerTests.scope,
                     batchNumber: Int = 0) -> AutoplayRequest {
            AutoplayRequest(scope: scope, seed: seed, queuedTrackIDs: queued ?? [seed.id], downloadedOnly: downloadedOnly,
                            batchNumber: batchNumber)
        }
    }

    static func library(_ directory: borrowing TemporaryDirectory) async throws -> LibraryStore {
        func id(_ prefix: String, _ n: Int) -> String { FakeLibraryServer.hex(prefix, n) }
        let store = try LibraryStore.open(Self.scope, in: directory.location)
        try await store.writer.upsert([ArtistRecord(id: id("ar", 1), name: "Ada North"), ArtistRecord(id: id("ar", 2), name: "Bo West"),
                                       ArtistRecord(id: id("ar", 3), name: "Cy East")])
        try await store.writer.upsert([GenreRecord(id: id("ge", 1), name: "Rock"), GenreRecord(id: id("ge", 2), name: "Jazz"),
                                       GenreRecord(id: id("ge", 3), name: "Folk")])
        try await store.writer.upsert([
            AlbumRecord(id: id("al", 1), title: "Seed Album", artistName: "Ada North", artistIDs: [id("ar", 1)], genreIDs: [id("ge", 1)], year: 1994),
            AlbumRecord(id: id("al", 2), title: "Same Artist", artistName: "Ada North", artistIDs: [id("ar", 1)], genreIDs: [id("ge", 2)], year: 1999),
            AlbumRecord(id: id("al", 3), title: "Same Genre", artistName: "Bo West", artistIDs: [id("ar", 2)], genreIDs: [id("ge", 1)], year: 1995),
            AlbumRecord(id: id("al", 4), title: "Unrelated", artistName: "Cy East", artistIDs: [id("ar", 3)], genreIDs: [id("ge", 3)], year: 2010),
        ])
        func record(_ n: Int, album: Int, artist: String) -> TrackRecord {
            TrackRecord(id: song(n), title: "Song \(n)", artistName: artist, albumID: id("al", album), albumTitle: "Album \(album)",
                        trackNumber: n, duration: 180)
        }
        try await store.writer.upsert([
            record(1, album: 1, artist: "Ada North"), record(2, album: 1, artist: "Ada North"), record(3, album: 2, artist: "Ada North"),
            record(4, album: 3, artist: "Bo West"), record(5, album: 3, artist: "Bo West"),
            record(6, album: 4, artist: "Cy East"), record(7, album: 4, artist: "Cy East"),
        ])
        return store
    }

    private func rig(_ directory: borrowing TemporaryDirectory, mix behavior: FakeInstantMix.Behavior = .ids([]),
                     downloaded: Set<String> = [], mixAvailable: Bool = true,
                     salt: @escaping @Sendable (AutoplayRequest) -> UInt64 = { _ in 7 },
                     realClock deadline: Duration? = nil) async throws -> Rig {
        let store = try await Self.library(directory)
        let mix = FakeInstantMix(behavior)
        let timers = HandTimers()
        let asked = Asked()
        let sources = AutoplayPicker.Sources(
            reader: { scope in
                asked.reader(scope)
                return scope == store.scope ? store.reader : nil
            },
            mixClient: { scope in
                asked.client(scope)
                guard mixAvailable, scope == store.scope else { throw ConnectionError.notCurrentAccount }
                return mix
            },
            downloadedTrackIDs: { scope in
                asked.download(scope)
                return scope == store.scope ? downloaded : []
            }
        )
        // With `realClock` the picker's own default sleeper is used, with that deadline.
        let picker = if let deadline {
            AutoplayPicker(sources: sources, deadline: deadline, now: { Self.now }, salt: salt)
        } else {
            AutoplayPicker(sources: sources, sleep: { await timers.sleep($0) }, now: { Self.now }, salt: salt)
        }
        let found = try await store.reader.tracks(ids: [song(1)])
        let seed = try #require(found[song(1)])
        return Rig(store: store, picker: picker, mix: mix, timers: timers, asked: asked, seed: seed)
    }

    private func ids(_ batch: AutoplayBatch) -> [String] { batch.tracks.map(\.id) }
    private func songs(_ numbers: [Int]) -> Set<String> { Set(numbers.map(song)) }

    /// Polls for a condition that another task makes true (never a deadline of the picker's).
    /// Fails the test (it stops there) when the condition doesn't hold within 10 s of real time.
    private func eventually(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<2_000 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        try #require(condition(), "timed out: \(what)")
    }

    /// Starts a batch against a held request and waits (bounded) until the request was made and the
    /// deadline's timer is parked. On a failure the test stops, with nothing left waiting.
    private func startHeld(_ r: Rig, _ request: AutoplayRequest? = nil, parkedTimer: Bool = true) async throws -> Task<AutoplayBatch, Never> {
        let request = request ?? r.request()
        let task = Task { await r.picker.batch(for: request) }
        do {
            let called = await r.mix.waitForCalls()
            try #require(called, "the picker never made the request")
            if parkedTimer { try await eventually("the deadline's timer is parked") { r.timers.started == 1 } }
        } catch {
            task.cancel()
            r.cleanUp()
            throw error
        }
        return task
    }

    // MARK: - Online

    @Test func theServersSongsJoinTheLibrarysAndOnlyThoseTheLibraryHoldsAreCounted() async throws {
        let directory = try TemporaryDirectory()
        // The seed itself and an unknown ID come back too: both fall out.
        let r = try await rig(directory, mix: .ids([song(6), song(4), Self.unknownID, song(1)]))
        let batch = await r.picker.batch(for: r.request())
        #expect(Set(ids(batch)) == songs([2, 3, 4, 5, 6]), "the library's four, and tr6 that only the server suggested")
        #expect(ids(batch).count == Set(ids(batch)).count)
        #expect(batch.server == .answered(count: 2))
        #expect(r.mix.calls == [.init(seedID: song(1), limit: 50)])
        #expect(try #require(batch.serverMilliseconds) >= 0)
        r.timers.fireAll()
    }

    @Test func theServersAnswerDoesNotWaitForTheDeadlineWhenItArrives() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([song(6)]))
        _ = await r.picker.batch(for: r.request())
        #expect(r.timers.woke == 0, "the answer came first: the timer never fired")
        r.timers.fireAll()
    }

    @Test func aQueuedSongIsNeverInTheBatch() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([song(6), song(7), song(4)]))
        let batch = await r.picker.batch(for: r.request(queued: [song(1), song(3), song(6), song(4)]))
        #expect(Set(ids(batch)) == songs([2, 5, 7]))
        r.timers.fireAll()
    }

    @Test func aSongHeardJustNowIsNotAddedAgain() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([song(6)]))
        try await r.store.writer.recordListen(ListenEvent(trackID: song(2), kind: .meaningful, date: Self.now - 600), reportPlay: false)
        try await r.store.writer.recordListen(ListenEvent(trackID: song(6), kind: .meaningful, date: Self.now - 3 * 3_600), reportPlay: false)
        let batch = await r.picker.batch(for: r.request())
        #expect(!ids(batch).contains(song(2)), "heard ten minutes ago")
        #expect(ids(batch).contains(song(6)), "heard three hours ago: allowed again")
        r.timers.fireAll()
    }

    @Test func theSameSaltGivesTheSameBatchAndTheRequestsOwnFactsReachTheSalt() async throws {
        let directory = try TemporaryDirectory()
        let seen = Mutex<[Int]>([])
        let r = try await rig(directory, mix: .ids([song(6), song(7)]), salt: { request in
            seen.withLock { $0.append(request.batchNumber) }
            return 12_345
        })
        let first = await r.picker.batch(for: r.request(batchNumber: 3))
        let second = await r.picker.batch(for: r.request(batchNumber: 3))
        #expect(ids(first) == ids(second))
        #expect(seen.withLock { $0 } == [3, 3])
        r.timers.fireAll()
    }

    @Test func theSaltMixesTheRandomValueTheSeedAndTheBatchNumber() {
        func request(_ seed: Int, _ batch: Int) -> AutoplayRequest {
            let track = Track(id: song(seed), title: "A", artistName: "B", albumID: nil, albumTitle: nil, trackNumber: nil,
                              discNumber: nil, duration: nil)
            return AutoplayRequest(scope: Self.scope, seed: track, queuedTrackIDs: [], downloadedOnly: false, batchNumber: batch)
        }
        let base = AutoplayPicker.mixedSalt(request(1, 0), random: 42)
        #expect(AutoplayPicker.mixedSalt(request(1, 0), random: 42) == base, "the same inputs: the same salt")
        #expect(AutoplayPicker.mixedSalt(request(2, 0), random: 42) != base, "another seed")
        #expect(AutoplayPicker.mixedSalt(request(1, 1), random: 42) != base, "another batch")
        #expect(AutoplayPicker.mixedSalt(request(1, 0), random: 43) != base, "another random value")
        #expect(Set((0..<8).map { AutoplayPicker.mixedSalt(request(1, $0), random: 42) }).count == 8, "each batch its own")
    }

    @Test func theDefaultSaltIsDifferentEachTime() {
        let track = Track(id: song(1), title: "A", artistName: "B", albumID: nil, albumTitle: nil, trackNumber: nil, discNumber: nil, duration: nil)
        let request = AutoplayRequest(scope: Self.scope, seed: track, queuedTrackIDs: [], downloadedOnly: false, batchNumber: 0)
        #expect(Set((0..<20).map { _ in AutoplayPicker.randomSalt(request) }).count > 15)
    }

    @Test func aSongOnlyTheServerSuggestsEarnsItsPlaceInAFullBatch() async throws {
        let directory = try TemporaryDirectory()
        let chosen = Mutex<UInt64>(7)
        let r = try await rig(directory, mix: .ids([song(6)]), salt: { _ in chosen.withLock { $0 } })
        // Twelve more songs of the seed's genre: 16 library candidates for 10 places.
        try await r.store.writer.upsert((10...21).map { n in
            TrackRecord(id: song(n), title: "Song \(n)", artistName: "Bo West", albumID: FakeLibraryServer.hex("al", 3),
                        albumTitle: "Album 3", trackNumber: n, duration: 180)
        })
        let library = try await r.store.reader.autoplayCandidates(forSeed: song(1), limit: 600)
        let suggested = try await r.store.reader.autoplayCandidates(ids: [song(6)], forSeed: song(1))
        let seedYear = try await r.store.reader.autoplaySeedYear(song(1))
        #expect(library.count == 16 && suggested.count == 1)
        func rule(_ salt: UInt64, bonus: Bool) -> [String] {
            AutoplayRule.pick(candidates: library + suggested, serverIDs: bonus ? [song(6)] : [], seedYear: seedYear,
                              queued: [song(1)], events: [], favorites: [], downloadedOnly: nil, now: Self.now, salt: salt).map(\.id)
        }
        // A draw in which the suggestion (nothing else in common with the seed) gets in only because of its bonus.
        let salt = try #require((0..<5_000 as Range<UInt64>).first { rule($0, bonus: true).contains(song(6)) && !rule($0, bonus: false).contains(song(6)) })
        chosen.withLock { $0 = salt }
        let batch = await r.picker.batch(for: r.request())
        #expect(batch.server == .answered(count: 1))
        #expect(batch.tracks.count == 10)
        #expect(ids(batch).contains(song(6)), "the server's suggestion counted for the rule")
        #expect(ids(batch) == rule(salt, bonus: true))
        r.cleanUp()
    }

    @Test func aSongWithThreeSkipsThirtyDaysAgoAndNoListenStaysOut() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([]))
        for n in 0..<3 {
            try await r.store.writer.recordListen(ListenEvent(trackID: song(2), kind: .skip, date: Self.now - 30 * 86_400 - Double(n) * 60), reportPlay: false)
        }
        for n in 0..<2 {
            try await r.store.writer.recordListen(ListenEvent(trackID: song(3), kind: .skip, date: Self.now - 30 * 86_400 - Double(n) * 60), reportPlay: false)
        }
        let batch = await r.picker.batch(for: r.request())
        #expect(!ids(batch).contains(song(2)), "three skips a month ago, never listened to")
        #expect(ids(batch).contains(song(3)), "two skips are not enough")
        r.cleanUp()
    }

    // MARK: - Offline

    @Test func offlineNoRequestIsMadeAndEverySongHasALocalFile() async throws {
        let directory = try TemporaryDirectory()
        // tr6 is downloaded too but isn't a library candidate; tr2 and tr5 are candidates and downloaded.
        let r = try await rig(directory, mix: .ids([song(6)]), downloaded: [song(2), song(5), song(6), song(1)])
        let batch = await r.picker.batch(for: r.request(downloadedOnly: true))
        #expect(Set(ids(batch)) == songs([2, 5]))
        #expect(batch.server == .notAsked)
        #expect(batch.serverMilliseconds == nil)
        #expect(r.mix.calls.isEmpty, "no request to the server")
        #expect(r.asked.clients.isEmpty, "not even a client was asked for")
        #expect(r.timers.started == 0, "no deadline was started")
    }

    @Test func offlineWithNothingDownloadedAddsNothing() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([song(6)]), downloaded: [])
        let batch = await r.picker.batch(for: r.request(downloadedOnly: true))
        #expect(batch.tracks.isEmpty)
        #expect(batch.server == .notAsked)
        #expect(r.mix.calls.isEmpty)
    }

    @Test func onlineTheDownloadsAreNotAskedAbout() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([]), downloaded: [song(2)])
        let batch = await r.picker.batch(for: r.request())
        #expect(Set(ids(batch)) == songs([2, 3, 4, 5]), "every library candidate, downloaded or not")
        #expect(r.asked.downloads.isEmpty)
        r.timers.fireAll()
    }

    // MARK: - The server's part going wrong

    @Test func whenTheDeadlinePassesTheBatchIsTheLibrarysAndTheRequestIsCancelled() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .hold)
        defer { r.cleanUp() }
        let task = try await startHeld(r)
        #expect(r.timers.durations == [.seconds(3)], "the deadline asked for is 3 seconds")
        r.timers.fire(0)
        let finished = await finishes(task, "the batch after the deadline")
        let batch = try #require(finished)
        #expect(batch.server == .timedOut)
        #expect(Set(ids(batch)) == songs([2, 3, 4, 5]), "from the library alone")
        #expect(try #require(batch.serverMilliseconds) >= 0)
        try await eventually("the request was cancelled") { r.mix.cancelled == 1 }
    }

    @Test func aLateAnswerIsIgnoredAndTheBatchDoesNotWaitForARequestThatDoesNotListen() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .holdIgnoringCancellation)
        defer { r.cleanUp() }
        let task = try await startHeld(r)
        r.timers.fire(0)
        // It returns although the request is still waiting: it is not awaited.
        let finished = await finishes(task, "the batch after the deadline, the request still held")
        let batch = try #require(finished)
        #expect(batch.server == .timedOut)
        #expect(!ids(batch).contains(song(6)))
        try await eventually("the request was told to cancel") { r.mix.cancelled == 1 }
        r.mix.release([song(6)])
        // The answer that comes now goes nowhere: it starts no new request.
        #expect(r.mix.calls.count == 1, "the late answer started nothing")
    }

    @Test func anErrorFromTheServerIsOnlyAFailedPartAndTheBatchIsTheLibrarys() async throws {
        for error in [ConnectionError.serverError(404), .serverError(500), .invalidResponse, .unreachable, .offline, .sessionExpired, .timedOut] {
            let directory = try TemporaryDirectory()
            let r = try await rig(directory, mix: .fail(error))
            let batch = await r.picker.batch(for: r.request())
            #expect(batch.server == .failed, "\(error)")
            #expect(Set(ids(batch)) == songs([2, 3, 4, 5]), "\(error)")
            r.timers.fireAll()
        }
    }

    @Test func noClientForTheAccountIsAFailedPartToo() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([song(6)]), mixAvailable: false)
        let batch = await r.picker.batch(for: r.request())
        #expect(batch.server == .failed)
        #expect(Set(ids(batch)) == songs([2, 3, 4, 5]))
        #expect(r.mix.calls.isEmpty)
        r.timers.fireAll()
    }

    @Test func anEmptyAnswerIsAnsweredWithNothing() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([]))
        let batch = await r.picker.batch(for: r.request())
        #expect(batch.server == .answered(count: 0))
        #expect(Set(ids(batch)) == songs([2, 3, 4, 5]))
        r.timers.fireAll()
    }

    @Test func anAnswerOfSongsTheLibraryDoesNotHoldCountsZero() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([Self.unknownID, FakeLibraryServer.hex("zz", 2)]))
        let batch = await r.picker.batch(for: r.request())
        #expect(batch.server == .answered(count: 0))
        #expect(Set(ids(batch)) == songs([2, 3, 4, 5]))
        r.timers.fireAll()
    }

    // MARK: - Cancellation and scope

    @Test func aCancelledPickerReturnsAtOnceWithNothingAndCancelsTheRequest() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .hold)
        defer { r.cleanUp() }
        let task = try await startHeld(r)
        task.cancel()
        let finished = await finishes(task, "the cancelled picker")
        let batch = try #require(finished)
        #expect(batch.tracks.isEmpty)
        #expect(r.timers.woke == 0, "it didn't wait for the deadline")
        try await eventually("the request was cancelled") { r.mix.cancelled == 1 }
    }

    @Test func aPickerCancelledBeforeItStartsDoesNoWork() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .hold)
        defer { r.cleanUp() }
        let request = r.request()
        let task = Task {
            // Cancelled before the picker's first check.
            withUnsafeCurrentTask { $0?.cancel() }
            return await r.picker.batch(for: request)
        }
        let finished = await finishes(task, "the picker cancelled before it started")
        let batch = try #require(finished)
        #expect(batch.tracks.isEmpty)
        #expect(r.mix.calls.isEmpty)
    }

    // MARK: - The default sleeper, on the real clock

    @Test func theDefaultDeadlineSleeperEndsAHeldRequestOnTheRealClock() async throws {
        let directory = try TemporaryDirectory()
        // 2 s, so a loaded Mac reaches the request before the deadline; only "within 10 s" is asserted.
        let r = try await rig(directory, mix: .hold, realClock: .seconds(2))
        defer { r.cleanUp() }
        let task = try await startHeld(r, parkedTimer: false)
        let finished = await finishes(task, "the batch after the real 2 s deadline")
        let batch = try #require(finished)
        #expect(batch.server == .timedOut)
        #expect(Set(ids(batch)) == songs([2, 3, 4, 5]))
        try await eventually("the request was cancelled") { r.mix.cancelled == 1 }
    }

    @Test func aPickerCancelledWhileTheRequestIsHeldReturnsEmptyOnTheRealClock() async throws {
        let directory = try TemporaryDirectory()
        // A long deadline: only the cancellation can end it before the test's own bound.
        let r = try await rig(directory, mix: .hold, realClock: .seconds(600))
        defer { r.cleanUp() }
        let task = try await startHeld(r, parkedTimer: false)
        task.cancel()
        let finished = await finishes(task, "the cancelled picker on the real clock")
        let batch = try #require(finished)
        #expect(batch.tracks.isEmpty)
        try await eventually("the request was cancelled") { r.mix.cancelled == 1 }
    }

    @Test func anotherAccountsRequestNeverReadsThisAccountsData() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([song(6)]), downloaded: [song(2)])
        let online = await r.picker.batch(for: r.request(scope: Self.otherScope))
        #expect(online.tracks.isEmpty)
        #expect(online.server == .failed)
        let offline = await r.picker.batch(for: r.request(downloadedOnly: true, scope: Self.otherScope))
        #expect(offline.tracks.isEmpty)
        #expect(offline.server == .notAsked)
        #expect(r.mix.calls.isEmpty, "no request was made for it")
        #expect(Set(r.asked.readers) == [Self.otherScope], "every read asked for the request's own scope")
        #expect(Set(r.asked.clients).isSubset(of: [Self.otherScope]))
        #expect(Set(r.asked.downloads).isSubset(of: [Self.otherScope]))
        r.timers.fireAll()
    }

    @Test func everySourceIsAskedForTheRequestsScope() async throws {
        let directory = try TemporaryDirectory()
        let r = try await rig(directory, mix: .ids([song(6)]), downloaded: [song(2)])
        _ = await r.picker.batch(for: r.request())
        _ = await r.picker.batch(for: r.request(downloadedOnly: true))
        #expect(Set(r.asked.readers) == [Self.scope] && Set(r.asked.clients) == [Self.scope] && Set(r.asked.downloads) == [Self.scope])
        r.timers.fireAll()
    }
}
