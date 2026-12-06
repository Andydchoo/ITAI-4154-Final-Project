import Foundation

/// Turns the coordinator's `AutoplayRequest` into an `AutoplayBatch` (Phase 38): the app's own rule
/// (`AutoplayRule`) over the candidates of the saved library (`LibraryReader.autoplayCandidates`) and,
/// when the iPhone has a network path, the songs the server's Instant Mix suggests for the seed.
///
/// - **Never throws and never blocks playback.** Whatever goes wrong with the server (no client, no
///   connection, a `404`, bad JSON, no answer in `deadline`) is `Server.failed` or `.timedOut` and the
///   batch is made from the library alone. A library read that fails gives an empty batch.
/// - **The server's part runs beside the library's.** The request and its deadline start at once, so
///   the batch takes the longer of the two, not their sum, and never longer than `deadline` plus the
///   rule's time. A late answer is ignored; the request is cancelled and not waited for (a request
///   that doesn't listen to its cancellation can't hold the batch).
/// - **Offline (`downloadedOnly`)**: no client is asked for and no request is made; only songs with a
///   local file (`Sources.downloadedTrackIDs`) are picked.
/// - **One account.** Every read uses `request.scope`; a source that has no reader for it (the account
///   changed, the library closed) gives an empty batch. Another account's reader or client is never used.
/// - **Off the main actor.** `batch(for:)` is not isolated; the library reads run on the reader's actor,
///   the ranking on the caller's task, and the main actor is touched only to fetch the three sources.
/// - **Cancellation** (the coordinator cancels a dropped refill): checked after each await; the batch is
///   empty and the request cancelled.
///
/// Nothing is logged here: the coordinator logs the batch in fixed words and counts.
public struct AutoplayPicker: Sendable {
    /// What the picker reads, each for one account; the app wires them to its models.
    public struct Sources: Sendable {
        /// The saved library of `scope`, nil when it isn't the open one.
        public let reader: @MainActor @Sendable (LibraryScope) -> LibraryReader?
        /// A client for the Instant Mix of `scope`; throws without a verified connection to that account.
        public let mixClient: @MainActor @Sendable (LibraryScope) async throws -> any InstantMixClient
        /// The song IDs with a complete local file in `scope`.
        public let downloadedTrackIDs: @MainActor @Sendable (LibraryScope) -> Set<String>

        public init(
            reader: @escaping @MainActor @Sendable (LibraryScope) -> LibraryReader?,
            mixClient: @escaping @MainActor @Sendable (LibraryScope) async throws -> any InstantMixClient,
            downloadedTrackIDs: @escaping @MainActor @Sendable (LibraryScope) -> Set<String>
        ) {
            self.reader = reader
            self.mixClient = mixClient
            self.downloadedTrackIDs = downloadedTrackIDs
        }
    }

    /// How long the server gets before the library alone decides.
    public static let serverDeadline: Duration = .seconds(3)
    /// How many songs the Instant Mix is asked for.
    public static let serverLimit = 50
    /// How many songs the library's candidate queries return at most.
    public static let libraryLimit = 600

    private let sources: Sources
    private let deadline: Duration
    private let sleep: @Sendable (Duration) async -> Void
    private let now: @Sendable () -> Date
    private let salt: @Sendable (AutoplayRequest) -> UInt64

    /// - Parameters:
    ///   - sleep: how the deadline waits (tests fire it by hand). A cancelled wait may return at once.
    ///   - now: the clock for "heard in the last 2 hours".
    ///   - salt: the draw's salt (tests fix it).
    public init(
        sources: Sources,
        deadline: Duration = AutoplayPicker.serverDeadline,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() },
        salt: @escaping @Sendable (AutoplayRequest) -> UInt64 = AutoplayPicker.randomSalt
    ) {
        self.sources = sources
        self.deadline = deadline
        self.sleep = sleep
        self.now = now
        self.salt = salt
    }

    /// A salt that differs from call to call (so replaying the same song doesn't always give the same
    /// batch) and mixes in the seed and the batch number.
    @Sendable public static func randomSalt(_ request: AutoplayRequest) -> UInt64 {
        mixedSalt(request, random: UInt64.random(in: .min ... .max))
    }

    /// The deterministic part of `randomSalt`: the random value, the batch number and the seed's ID
    /// mixed (each step keeps different inputs different).
    static func mixedSalt(_ request: AutoplayRequest, random: UInt64) -> UInt64 {
        var value = random &+ UInt64(truncatingIfNeeded: request.batchNumber) &* 0x9E37_79B9_7F4A_7C15
        for byte in request.seed.id.utf8 { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 }
        return value
    }

    public func batch(for request: AutoplayRequest) async -> AutoplayBatch {
        let scope = request.scope
        let asksServer = !request.downloadedOnly
        // What a batch is when it can't be made: nothing, and the server's part as it stands.
        let nothing = AutoplayBatch(tracks: [], server: asksServer ? .failed : .notAsked)
        guard !Task.isCancelled, let reader = await sources.reader(scope), !Task.isCancelled else { return nothing }

        // The server's request and its deadline start now; the library is read meanwhile.
        let started = ContinuousClock.now
        let server = asksServer ? Task { await askServer(request, since: started) } : nil
        let picked = await withTaskCancellationHandler {
            await pick(request, reader, server)
        } onCancel: {
            server?.cancel()
        }
        return picked ?? nothing
    }

    // MARK: - The parts

    private struct ServerResult: Sendable {
        enum Answer: Sendable {
            case ids([String])
            case timedOut
            case failed
            case cancelled
        }

        let answer: Answer
        let milliseconds: Int
    }

    private struct LibraryPart: Sendable {
        let candidates: [AutoplayCandidate]
        let seedYear: Int?
        let events: [ListenEvent]
        let favorites: Set<String>
        let downloaded: Set<String>?
    }

    /// The batch, or nil when the picker was cancelled or the library couldn't be read.
    private func pick(_ request: AutoplayRequest, _ reader: LibraryReader, _ server: Task<ServerResult, Never>?) async -> AutoplayBatch? {
        guard let library = await readLibrary(request, reader), !Task.isCancelled else {
            server?.cancel()
            return nil
        }
        var status: AutoplayBatch.Server = .notAsked
        var serverCandidates: [AutoplayCandidate] = []
        var milliseconds: Int?
        if let server {
            let result = await server.value
            guard !Task.isCancelled else { return nil }
            milliseconds = result.milliseconds
            switch result.answer {
            case .ids(let ids):
                // Songs the library doesn't hold fall out here; the count is of those it holds.
                if let found = try? await reader.autoplayCandidates(ids: ids, forSeed: request.seed.id) {
                    serverCandidates = found
                    status = .answered(count: found.count)
                } else {
                    status = .failed
                }
            case .timedOut: status = .timedOut
            case .failed, .cancelled: status = .failed
            }
            guard !Task.isCancelled else { return nil }
        }
        let tracks = AutoplayRule.pick(
            candidates: library.candidates + serverCandidates, serverIDs: Set(serverCandidates.map(\.track.id)),
            seedYear: library.seedYear, queued: request.queuedTrackIDs, events: library.events, favorites: library.favorites,
            downloadedOnly: library.downloaded, now: now(), salt: salt(request)
        )
        guard !Task.isCancelled else { return nil }
        return AutoplayBatch(tracks: tracks, server: status, serverMilliseconds: milliseconds)
    }

    private func readLibrary(_ request: AutoplayRequest, _ reader: LibraryReader) async -> LibraryPart? {
        do {
            let candidates = try await reader.autoplayCandidates(forSeed: request.seed.id, limit: Self.libraryLimit)
            guard !Task.isCancelled else { return nil }
            let seedYear = try await reader.autoplaySeedYear(request.seed.id)
            let events = try await reader.listenEvents(since: now().addingTimeInterval(-ListeningHistory.retention))
            let favorites = try await reader.favoriteTrackIDs()
            guard !Task.isCancelled else { return nil }
            var downloaded: Set<String>?
            if request.downloadedOnly {
                downloaded = await sources.downloadedTrackIDs(request.scope)
                guard !Task.isCancelled else { return nil }
            }
            return LibraryPart(candidates: candidates, seedYear: seedYear, events: events, favorites: favorites, downloaded: downloaded)
        } catch {
            return nil
        }
    }

    /// The Instant Mix request against its deadline. Both run as tasks of their own and the first
    /// outcome wins; the other is cancelled and not awaited, so a request that doesn't listen to its
    /// cancellation can't hold the batch. Answers `.cancelled` when this task is cancelled.
    private func askServer(_ request: AutoplayRequest, since started: ContinuousClock.Instant) async -> ServerResult {
        let (outcomes, continuation) = AsyncStream<ServerResult.Answer>.makeStream(bufferingPolicy: .unbounded)
        let scope = request.scope
        let seedID = request.seed.id
        let sources = sources
        let call = Task {
            do {
                let client = try await sources.mixClient(scope)
                try Task.checkCancellation()
                let ids = try await client.instantMix(seedID: seedID, limit: Self.serverLimit)
                continuation.yield(Task.isCancelled ? .cancelled : .ids(ids))
            } catch {
                continuation.yield(Task.isCancelled || error is CancellationError ? .cancelled : .failed)
            }
        }
        let sleep = sleep
        let wait = deadline
        let timer = Task {
            await sleep(wait)
            // A wait that was cancelled returns early: that is not the deadline.
            if !Task.isCancelled { continuation.yield(.timedOut) }
        }
        defer {
            call.cancel()
            timer.cancel()
            continuation.finish()
        }
        var answer = ServerResult.Answer.cancelled
        for await outcome in outcomes {
            answer = outcome
            break
        }
        let elapsed = ContinuousClock.now - started
        return ServerResult(answer: answer, milliseconds: Int((elapsed.timeInterval * 1_000).rounded()))
    }
}
