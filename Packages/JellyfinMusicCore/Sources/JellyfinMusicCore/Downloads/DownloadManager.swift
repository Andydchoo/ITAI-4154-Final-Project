import Foundation
import os

/// Progress of one running transfer.
public struct DownloadProgress: Equatable, Sendable {
    public let received: Int64
    /// The `Content-Length`, or for transcodes (which come without one) an estimate from the
    /// song's length and bit rate; nil if neither is known.
    public let expected: Int64?

    public init(received: Int64, expected: Int64?) {
        self.received = received
        self.expected = expected
    }

    public var fraction: Double? {
        guard let expected, expected > 0 else { return nil }
        return min(1, Double(received) / Double(expected))
    }
}

/// Owns the downloads of one server + account: the queue, transfers, verification,
/// atomic commits, reconciliation and Smart Cache. An actor because it owns shared mutable
/// state (running transfers). Its database work runs on its own connection (`DownloadDatabase`).
///
/// Invariants:
/// - A file is committed only after it was verified (single file, not HLS, opens as audio,
///   duration matches, decodes from the middle), by an atomic rename from `Staging/` into
///   its partition, and only then recorded.
/// - Pinned files are deleted only when the user removes their last collection (or the
///   server). Smart Cache eviction considers SmartCache files only.
/// - The database stores relative paths only.
/// - After every `await`, state is checked again (`closed`, the job still exists).
public actor DownloadManager {
    public struct Configuration: Sendable {
        public var maxConcurrentTransfers = 2
        /// Waits before automatic retries of transient failures; a job fails after
        /// `retryDelays.count + 1` attempts.
        public var retryDelays: [Duration] = [.seconds(2), .seconds(10), .seconds(30)]
        public var smartCache = SmartCachePolicy()
        /// Delay that groups Smart Cache re-evaluations (e.g. several listens in a row).
        public var smartCacheDebounce: Duration = .seconds(3)

        public init() {}
    }

    public enum Event: Sendable, Equatable {
        /// Downloads, files or jobs changed: re-read the snapshot.
        case changed
        /// Progress of running transfers, keyed by `DownloadItem.id`.
        case progress([String: DownloadProgress])
    }

    public nonisolated let scope: LibraryScope
    public nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let store: LibraryStore
    private let db: DownloadDatabase
    private let location: DownloadLocation
    private let transport: any DownloadTransport
    private let verifier: any AudioFileVerifying
    private let configuration: Configuration
    private let now: @Sendable () -> Date

    private var source: (any DownloadSource)?
    private var network: NetworkAccess = .unmetered
    private var settings = DownloadSettings()
    private var started = false
    private var closed = false
    private var running: [String: Task<Void, Never>] = [:]
    /// The run that owns each `running` entry. A cancelled run can end after its job was
    /// queued again; it must neither clear nor act for its successor.
    private var runIDs: [String: UUID] = [:]
    private var progress: [String: DownloadProgress] = [:]
    private var progressFlush: Task<Void, Never>?
    private var notBefore: [String: ContinuousClock.Instant] = [:]
    private var wake: Task<Void, Never>?
    /// Smart Cache re-plans, debounced; a request made while one runs causes one more.
    private let smartCachePlans = CoalescingTask()
    private var scores: [String: Double] = [:]
    /// Artwork passes; a request made while one runs causes one more (the pass has already
    /// read what is pinned).
    private let artworkPasses = CoalescingTask()

    private static let logger = Logger.finMusic("downloads")

    public init(
        store: LibraryStore, location: DownloadLocation, transport: any DownloadTransport,
        verifier: any AudioFileVerifying = AVFoundationAudioVerifier(), configuration: Configuration = Configuration(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        self.scope = store.scope
        self.store = store
        self.db = try DownloadDatabase(url: store.url)
        self.location = location
        self.transport = transport
        self.verifier = verifier
        self.configuration = configuration
        self.now = now
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
    }

    deinit {
        continuation.finish()
    }

    // MARK: - Lifecycle and inputs

    /// Reconciles the database with the files on disk, then starts transferring.
    @discardableResult
    public func start(settings: DownloadSettings, network: NetworkAccess) async throws -> ReconciliationReport {
        self.settings = settings
        self.network = network
        let report = try await reconcile()
        guard !closed else { return report }
        started = true
        if !settings.smartCacheEnabled {
            _ = try? db.deleteJobs(.cache)
        }
        emit()
        pump()
        return report
    }

    /// Stops all transfers (account switch, sign-out). Committed files stay.
    public func close() {
        closed = true
        for task in running.values { task.cancel() }
        running = [:]
        runIDs = [:]
        wake?.cancel()
        smartCachePlans.cancel()
        artworkPasses.cancel()
        progressFlush?.cancel()
        continuation.finish()
    }

    /// The current connection's source, or nil while offline or signed out.
    public func setSource(_ source: (any DownloadSource)?) {
        self.source = source
        guard source != nil else { return }
        pump()
        scheduleSmartCache()
        scheduleArtwork()
    }

    public func setNetwork(_ access: NetworkAccess) {
        let previous = network
        network = access
        guard access != previous, access != .offline else { return }
        notBefore = [:]
        pump()
        scheduleArtwork()
        if access == .unmetered { scheduleSmartCache() }
    }

    public func apply(_ newSettings: DownloadSettings) {
        let old = settings
        settings = newSettings
        if old.smartCacheEnabled, !newSettings.smartCacheEnabled {
            // Off: stop creating cache files, keep the ones there are.
            for (key, task) in running where key.hasPrefix(DownloadKey.prefix(.cache, scope)) {
                task.cancel()
                running[key] = nil
                runIDs[key] = nil
            }
            _ = try? db.deleteJobs(.cache)
            emit()
        }
        if newSettings.smartCacheEnabled, old != newSettings {
            scheduleSmartCache(immediately: newSettings.smartCacheLimit < old.smartCacheLimit)
        }
        pump()
    }

    // MARK: - Commands

    /// Pins a collection's songs and queues the ones not downloaded yet.
    public func download(_ collection: DownloadCollection) throws {
        guard !closed else { return }
        let ids: [String]
        switch collection.kind {
        case .album: ids = try db.trackIDs(inAlbum: collection.itemID)
        case .playlist: ids = try db.trackIDs(inPlaylist: collection.itemID)
        case .song: ids = try db.trackExists(collection.itemID) ? [collection.itemID] : []
        }
        let queued = try db.addDownload(collection, trackIDs: ids, quality: settings.downloadQuality, now: now())
        try promoteCachedCopies(queued)
        emit()
        pump()
        scheduleArtwork()
    }

    /// Removes a collection. Songs nothing else pins lose their pinned file.
    public func remove(_ collection: DownloadCollection) throws {
        try remove(DownloadRemoval(collections: [collection]))
    }

    /// Removes everything the user chose in one step: one database transaction (if it fails,
    /// nothing changed and no file is touched), then the files, one change event and one
    /// artwork pass.
    /// - A song that a collection not chosen still pins keeps its pin and its file.
    /// - Chosen Smart Cache songs go as in `removeFromSmartCache(_:)`: their history up to
    ///   now no longer counts.
    public func remove(_ removal: DownloadRemoval) throws {
        guard !closed, !removal.isEmpty else { return }
        let removed = try db.remove(removal, at: now())
        deleteCacheFiles(removed.cached)
        try deletePinned(removed.unpinned)
        emit()
        pump()
        scheduleArtwork()
        // Room freed in the cache may go to other songs.
        if !removed.cached.isEmpty { scheduleSmartCache() }
    }

    /// What `removal` would delete, for the confirmation. Changes nothing.
    public func estimate(_ removal: DownloadRemoval) throws -> RemovalEstimate {
        try db.estimate(removal)
    }

    /// Takes cached songs out of Smart Cache because the user asked. Their files are
    /// deleted, and their listening history up to now no longer counts for Smart Cache:
    /// they are cached again only from what is played afterwards. Songs that aren't cached
    /// (pinned ones included) are left alone.
    public func removeFromSmartCache(_ trackIDs: [String]) throws {
        guard !closed else { return }
        let removed = try db.removeFromSmartCache(trackIDs, at: now())
        guard !removed.isEmpty else { return }
        deleteCacheFiles(removed)
        Self.logger.notice("Smart Cache: the user removed \(removed.count, privacy: .public) songs")
        emit()
        // The room that is free now may go to other songs.
        scheduleSmartCache()
    }

    /// Empties Smart Cache because the user asked: every cached song, and every cache
    /// download waiting or running. Listening history up to now no longer counts for any
    /// unpinned song, so the cache fills again only from what is played afterwards.
    public func clearSmartCache() throws {
        guard !closed else { return }
        let date = now()
        let cleared = try db.clearSmartCache(at: date, historySince: date.addingTimeInterval(-configuration.smartCache.historyLimit))
        for (key, task) in running where key.hasPrefix(DownloadKey.prefix(.cache, scope)) {
            task.cancel()
            running[key] = nil
            runIDs[key] = nil
        }
        deleteCacheFiles(cleared.files)
        Self.logger.notice("Smart Cache cleared by the user: \(cleared.files.count, privacy: .public) songs, \(cleared.jobs.count, privacy: .public) on their way")
        emit()
        pump()
    }

    /// Re-reads downloaded albums and playlists after a library sync: songs added on the
    /// server are queued; songs taken out of them are unpinned. Songs the server removed
    /// entirely stay pinned (they're retained).
    public func refreshCollections() throws {
        guard !closed else { return }
        var changed = false
        for (collection, _) in try db.collections() where collection.kind != .song {
            let listed = collection.kind == .album
                ? try db.trackIDs(inAlbum: collection.itemID)
                : try db.trackIDs(inPlaylist: collection.itemID)
            let current = try db.pins(of: collection)
            let removedFromServer = try db.removedTrackIDs(current)
            let wanted = listed + current.filter { removedFromServer.contains($0) && !listed.contains($0) }
            guard Set(wanted) != Set(current) else { continue }
            let result = try db.updatePins(of: collection, trackIDs: wanted, quality: settings.downloadQuality, now: now())
            try promoteCachedCopies(result.queued)
            try deletePinned(result.unpinned)
            changed = true
        }
        if changed {
            emit()
            pump()
            scheduleArtwork()
        }
    }

    /// Queues every failed job again.
    public func retryFailed() throws {
        guard try db.retryFailedJobs() > 0 else { return }
        notBefore = [:]
        emit()
        pump()
    }

    /// A play was added to the listening history (`PersonalSync` writes it; Smart Cache
    /// reads the same `listen_event` table): a whole listen re-plans the cache (only those
    /// count for it).
    public func listened(_ event: ListenEvent) {
        guard !closed, event.heardAll else { return }
        scheduleSmartCache()
    }

    /// Favorites changed (a heart tapped here, or a fresh server list): re-plan the cache.
    public func favoritesChanged() {
        guard !closed else { return }
        scheduleSmartCache()
    }

    /// A downloaded song started playing (Smart Cache LRU).
    public func markPlayed(_ trackID: String) {
        try? db.touchFiles(trackID, at: now())
    }

    /// Re-plans Smart Cache now (tests, settings).
    public func evaluateSmartCacheNow() async {
        await evaluateSmartCache()
    }

    /// Waits until no transfer runs or is due (tests).
    public func idle() async {
        while !running.isEmpty || smartCachePlans.isActive || artworkPasses.isActive {
            for task in Array(running.values) { await task.value }
            await smartCachePlans.wait()
            await artworkPasses.wait()
        }
    }

    // MARK: - Reconciliation

    /// Brings the database and the disk into agreement (launch, account switch); what that
    /// means is `DownloadReconciler`'s. The manager asks the transport between its two steps
    /// and checks afterwards that it wasn't closed meanwhile.
    public func reconcile() async throws -> ReconciliationReport {
        let reconciler = DownloadReconciler(db: db, location: location, scope: scope, now: now)
        var report = try reconciler.reconcileFiles(downloadQuality: settings.downloadQuality)
        let running = await transport.runningKeys()
        guard !closed else { return report }
        for key in try reconciler.removeStagingLeftovers(running: running, report: &report) {
            await transport.cancel(key: key)
        }
        if report != ReconciliationReport() {
            Self.logger.notice("Reconciled downloads: \(String(describing: report), privacy: .public)")
        }
        return report
    }

    // MARK: - Queue

    private func pump() {
        guard started, !closed, let source, network != .offline else { return }
        let jobs: [DownloadJob]
        do {
            jobs = try db.jobs()
        } catch {
            Self.logger.error("Couldn't read the download queue: \(Redactor.describe(error), privacy: .public)")
            return
        }
        let clock = ContinuousClock.now
        var earliest: ContinuousClock.Instant?
        for job in jobs where job.state == .queued {
            guard running.count < configuration.maxConcurrentTransfers else { break }
            let key = DownloadKey.make(job.partition, scope, trackID: job.trackID)
            guard running[key] == nil, isAllowed(job.partition) else { continue }
            if let due = notBefore[key], due > clock {
                earliest = min(earliest ?? due, due)
                continue
            }
            notBefore[key] = nil
            let runID = UUID()
            runIDs[key] = runID
            running[key] = Task { [weak self] in
                await self?.run(job, key: key, runID: runID, source: source)
            }
        }
        if let earliest {
            wake?.cancel()
            wake = Task { [weak self] in
                try? await Task.sleep(until: earliest, clock: .continuous)
                guard !Task.isCancelled else { return }
                await self?.pump()
            }
        }
    }

    private func isAllowed(_ partition: DownloadPartition) -> Bool {
        switch partition {
        case .pinned:
            return network == .unmetered || settings.downloadsUseCellular
        case .cache:
            return settings.smartCacheEnabled && (network == .unmetered || !settings.smartCacheWiFiOnly)
        }
    }

    private func allowsMetered(_ partition: DownloadPartition) -> Bool {
        partition == .pinned ? settings.downloadsUseCellular : !settings.smartCacheWiFiOnly
    }

    private func run(_ job: DownloadJob, key: String, runID: UUID, source: any DownloadSource) async {
        defer { finish(key, runID: runID) }
        var isCurrent: Bool { !closed && !Task.isCancelled && runIDs[key] == runID }
        let itemID = "\(job.partition.rawValue)/\(job.trackID)"
        do {
            guard let track = try db.tracks([job.trackID])[job.trackID] else {
                try fail(job, .unavailable, key: key)
                return
            }
            let request = try source.audioRequest(for: track, quality: job.quality, forceTranscode: false)
            let transfer = DownloadTransfer(key: key, request: request.request, allowsMeteredNetwork: allowsMetered(job.partition))
            let estimate = request.estimatedBytes
            let response = try await transport.download(transfer) { [weak self] received, expected in
                let progress = DownloadProgress(received: received, expected: expected ?? estimate)
                Task { await self?.report(itemID, progress) }
            }
            guard isCurrent, try db.job(job.trackID, job.partition) != nil else {
                try? FileManager.default.removeItem(at: response.file)
                return
            }
            let staged = try check(response, request: request)
            let verified: VerifiedAudio
            do {
                verified = try await verifier.verify(staged.url, expectedDuration: request.expectedDuration)
            } catch let error as AudioVerificationError {
                try? FileManager.default.removeItem(at: staged.url)
                guard isCurrent else { return }
                if error == .hlsPlaylist {
                    try fail(job, .hlsResponse, key: key)
                } else if !request.isTranscode {
                    // The original doesn't play here (like an undecodable stream): fetch a transcode.
                    Self.logger.notice("Original failed verification (\(Redactor.describe(error), privacy: .public)); retrying as AAC")
                    var retry = job
                    retry.quality = .aac256
                    try db.saveJob(retry)
                } else {
                    Self.logger.error("Download failed verification: \(Redactor.describe(error), privacy: .public)")
                    try fail(job, .verification, key: key)
                }
                return
            }
            guard isCurrent, try db.job(job.trackID, job.partition) != nil else {
                try? FileManager.default.removeItem(at: staged.url)
                return
            }
            try commit(job, track: track, staged: staged.url, fileExtension: staged.fileExtension,
                       quality: request.quality, duration: verified.duration)
        } catch is CancellationError {
            return
        } catch let failure as DownloadFailure {
            guard isCurrent else { return }
            try? fail(job, failure, key: key)
        } catch {
            guard isCurrent else { return }
            if let urlError = error as? URLError {
                if urlError.code == .cancelled { return }
                if urlError.networkUnavailableReason != nil {
                    // Wi-Fi only (or Low Data Mode): wait for a suitable network, no attempt used.
                    notBefore[key] = ContinuousClock.now + .seconds(30)
                    return
                }
                if network == .offline || urlError.code == .notConnectedToInternet {
                    notBefore[key] = ContinuousClock.now + .seconds(10)
                    return
                }
            }
            let failure = Self.classify(error)
            Self.logger.error("Download failed: \(String(describing: failure), privacy: .public)")
            try? fail(job, failure, key: key)
        }
    }

    private func finish(_ key: String, runID: UUID) {
        guard runIDs[key] == runID else { return }  // A successor owns the key now.
        running[key] = nil
        runIDs[key] = nil
        if progress.removeValue(forKey: key) != nil || !progress.isEmpty {
            flushProgress()
        }
        pump()
    }

    /// Checks the HTTP answer and the first bytes, then gives the staged file the
    /// extension of what it really is (AVFoundation uses it as a hint).
    private func check(_ response: DownloadedResponse, request: DownloadRequest) throws -> (url: URL, fileExtension: String) {
        func reject(_ failure: DownloadFailure) -> DownloadFailure {
            try? FileManager.default.removeItem(at: response.file)
            return failure
        }
        switch response.status {
        case 200, 206: break
        case 300..<400: throw reject(.redirected)
        case 401: throw reject(.sessionExpired)
        case 404: throw reject(.notFound)
        default: throw reject(.server)
        }
        if let expectedHost = request.request.url?.host(), let host = response.responseURL?.host(), host != expectedHost {
            throw reject(.redirected)
        }
        let type = response.contentType?.lowercased() ?? ""
        if type.contains("mpegurl") { throw reject(.hlsResponse) }
        let head = (try? FileHandle(forReadingFrom: response.file)).flatMap { handle in
            defer { try? handle.close() }
            return try? handle.read(upToCount: 64)
        } ?? Data()
        let signature = AudioFileSignature.sniff(head)
        if signature == .hlsPlaylist { throw reject(.hlsResponse) }
        guard let ext = AudioFileExtension.forSignature(signature) else { throw reject(.verification) }
        let staged = response.file.deletingPathExtension().appendingPathExtension(ext)
        if staged != response.file {
            try? FileManager.default.removeItem(at: staged)
            try FileManager.default.moveItem(at: response.file, to: staged)
        }
        return (staged, ext)
    }

    private func commit(
        _ job: DownloadJob, track: Track, staged: URL, fileExtension: String, quality: AudioQuality, duration: Double
    ) throws {
        guard let relative = DownloadLocation.relativePath(partition: job.partition, scope: scope, itemID: track.id, fileExtension: fileExtension),
              let final = location.resolve(relative)
        else {
            try? FileManager.default.removeItem(at: staged)
            throw DownloadFailure.unavailable
        }
        let bytes = DownloadLocation.size(of: staged)
        if job.partition == .cache, try db.file(track.id, .pinned) != nil {
            // Pinned while it was being cached: the pinned file is enough.
            try? FileManager.default.removeItem(at: staged)
            try db.deleteJob(track.id, .cache)
            emit()
            return
        }
        if job.partition == .cache {
            let cached = try db.files().filter { $0.partition == .cache && $0.trackID != track.id }.map {
                CachedEntry(trackID: $0.trackID, bytes: $0.byteCount, lastUsed: $0.lastPlayedAt ?? $0.completedAt)
            }
            guard let evict = configuration.smartCache.makeRoom(
                needed: bytes, score: scores[track.id] ?? configuration.smartCache.minimumScore, cached: cached,
                scores: scores, pinned: try db.pinnedTrackIDs(), limit: settings.smartCacheLimit
            ) else {
                // No room for it without evicting more useful songs: drop it quietly.
                try? FileManager.default.removeItem(at: staged)
                try db.deleteJob(track.id, .cache)
                emit()
                return
            }
            try evictCached(evict)
        }
        try FileManager.default.createDirectory(at: final.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: final.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: final)
        }
        try FileManager.default.moveItem(at: staged, to: final)
        try DownloadLocation.protect(final)
        let superseded = try db.commitFile(DownloadedFile(
            trackID: track.id, partition: job.partition, relativePath: relative, byteCount: bytes, quality: quality,
            duration: duration, completedAt: now()
        ))
        if let superseded, superseded.relativePath != relative, let url = location.resolve(superseded.relativePath) {
            try? FileManager.default.removeItem(at: url)
        }
        notBefore[DownloadKey.make(job.partition, scope, trackID: track.id)] = nil
        emit()
    }

    private func fail(_ job: DownloadJob, _ failure: DownloadFailure, key: String) throws {
        guard !closed, var current = try db.job(job.trackID, job.partition) else { return }
        if failure == .sessionExpired {
            // Every transfer would fail the same way: stop until a new connection arrives.
            source = nil
            current.failure = failure
            try db.saveJob(current)
            emit()
            return
        }
        current.attempts += 1
        current.failure = failure
        if failure.isTransient, current.attempts <= configuration.retryDelays.count {
            current.state = .queued
            notBefore[key] = ContinuousClock.now + configuration.retryDelays[current.attempts - 1]
        } else {
            current.state = .failed
        }
        try db.saveJob(current)
        emit()
    }

    static func classify(_ error: any Error) -> DownloadFailure {
        if let failure = error as? DownloadFailure { return failure }
        if let connection = error as? ConnectionError {
            switch connection {
            case .sessionExpired, .invalidCredentials: return .sessionExpired
            case .redirected: return .redirected
            case .serverError, .accessDenied, .invalidResponse, .notJellyfin: return .server
            default: return connection.isConnectivityFailure ? .network : .other
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cannotWriteToFile, .cannotCreateFile, .cannotMoveFile: return .storage
            default: return .network
            }
        }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError { return .storage }
        return .other
    }

    // MARK: - Files

    /// Pinned songs whose quality matches a Smart Cache copy take that file over (moved,
    /// not downloaded again).
    private func promoteCachedCopies(_ trackIDs: [String]) throws {
        for id in trackIDs {
            guard let cached = try db.file(id, .cache), let job = try db.job(id, .pinned),
                  job.quality == cached.quality,
                  let source = location.resolve(cached.relativePath),
                  let ext = cached.relativePath.split(separator: ".").last.map(String.init),
                  let relative = DownloadLocation.relativePath(partition: .pinned, scope: scope, itemID: id, fileExtension: ext),
                  let destination = location.resolve(relative),
                  FileManager.default.fileExists(atPath: source.path(percentEncoded: false))
            else { continue }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: source, to: destination)
            try DownloadLocation.protect(destination)
            try db.commitFile(DownloadedFile(
                trackID: id, partition: .pinned, relativePath: relative, byteCount: cached.byteCount, quality: cached.quality,
                duration: cached.duration, completedAt: now(), lastPlayedAt: cached.lastPlayedAt
            ))
        }
    }

    /// Deletes the pinned files of songs that lost their last pin: files first, then rows
    /// (a crash in between leaves rows of missing files, which reconciliation forgets).
    private func deletePinned(_ trackIDs: [String]) throws {
        guard !trackIDs.isEmpty else { return }
        for id in trackIDs {
            let key = DownloadKey.make(.pinned, scope, trackID: id)
            running[key]?.cancel()
            running[key] = nil
            runIDs[key] = nil
            if let file = try db.file(id, .pinned), let url = location.resolve(file.relativePath),
               DownloadLocation.partition(of: file.relativePath) == .pinned {
                try? FileManager.default.removeItem(at: url)
            }
        }
        try db.deleteFileRows(trackIDs, partition: .pinned)
    }

    /// Evicts Smart Cache files: rows first, then files (an orphan in SmartCache is safe).
    /// Only ever touches the cache partition.
    private func evictCached(_ trackIDs: [String]) throws {
        guard !trackIDs.isEmpty else { return }
        var urls: [URL] = []
        for id in trackIDs {
            guard let file = try db.file(id, .cache), DownloadLocation.partition(of: file.relativePath) == .cache,
                  let url = location.resolve(file.relativePath) else { continue }
            urls.append(url)
        }
        try db.deleteFileRows(trackIDs, partition: .cache)
        for url in urls { try? FileManager.default.removeItem(at: url) }
        Self.logger.notice("Smart Cache evicted \(trackIDs.count, privacy: .public) songs")
    }

    /// Deletes Smart Cache files whose rows are already gone. Only ever touches the cache
    /// partition.
    private func deleteCacheFiles(_ files: [DownloadedFile]) {
        for file in files where DownloadLocation.partition(of: file.relativePath) == .cache {
            if let url = location.resolve(file.relativePath) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: - Smart Cache

    private func scheduleSmartCache(immediately: Bool = false) {
        guard started, !closed, settings.smartCacheEnabled else { return }
        smartCachePlans.schedule(after: immediately ? .zero : configuration.smartCacheDebounce) { [weak self] in
            await self?.evaluateSmartCache()
        }
    }

    private func evaluateSmartCache() async {
        guard !closed, settings.smartCacheEnabled else { return }
        let policy = configuration.smartCache
        let writer = db
        let date = now()
        do {
            // The same history and favorites the rest of the app shows (unsent hearts included).
            let favorites = try writer.favoriteTrackIDs()
            let historyStart = date.addingTimeInterval(-policy.historyLimit)
            // Songs the user took out of the cache count only from what was played since.
            try writer.forgetSmartCacheRemovals(before: historyStart)
            let stats = ListeningStats.from(
                try writer.listenEvents(since: historyStart), favorites: favorites, removedAt: try writer.smartCacheRemovals())
            let pinned = try writer.pinnedTrackIDs()
            let cached = try writer.files().filter { $0.partition == .cache }.map {
                CachedEntry(trackID: $0.trackID, bytes: $0.byteCount, lastUsed: $0.lastPlayedAt ?? $0.completedAt)
            }
            let inFlight = Set(try writer.jobs().map(\.trackID))
            let tracks = try writer.tracks(stats.map(\.trackID))
            let bitRate = settings.smartCacheQuality.transcodeBitRate ?? 1_000_000
            let plan = policy.plan(
                stats: stats, pinned: pinned, cached: cached, inFlight: inFlight, limit: settings.smartCacheLimit, now: date
            ) { id in
                tracks[id].flatMap { SmartCachePolicy.estimatedBytes(duration: $0.duration?.timeInterval, bitRate: bitRate) }
            }
            scores = plan.scores
            try evictCached(plan.evict)
            let queued = try writer.enqueueCache(plan.download, quality: settings.smartCacheQuality, now: date)
            if !plan.evict.isEmpty || !queued.isEmpty {
                Self.logger.notice("Smart Cache: \(queued.count, privacy: .public) queued, \(plan.evict.count, privacy: .public) evicted")
                emit()
            }
        } catch {
            Self.logger.error("Smart Cache evaluation failed: \(Redactor.describe(error), privacy: .public)")
        }
        pump()
    }

    // MARK: - Artwork of pinned downloads

    private func scheduleArtwork() {
        guard started, !closed else { return }
        artworkPasses.schedule { [weak self] in await self?.syncArtwork() }
    }

    /// One artwork pass: what it stores and removes is `PinnedArtworkSync`'s; whether a
    /// transfer may run now (closed, network, settings, a source) is decided here, again
    /// after every transfer. Failures are ignored: artwork is optional.
    private func syncArtwork() async {
        guard !closed else { return }
        let artwork = PinnedArtworkSync(db: db, location: location, scope: scope)
        do {
            let plan = try artwork.removeUnneeded()
            if plan.removed { emit() }
            for item in plan.missing {
                guard !closed, network != .offline, isAllowed(.pinned), let source,
                      let fetch = try artwork.fetch(item, from: source)
                else { continue }
                guard let response = try? await transport.download(
                    DownloadTransfer(key: fetch.key, request: fetch.request, allowsMeteredNetwork: allowsMetered(.pinned)),
                    progress: { _, _ in }
                ) else { continue }
                guard !closed else {
                    artwork.discard(response)
                    continue
                }
                if try artwork.store(response, for: fetch) { emit() }
            }
        } catch {
            Self.logger.error("Artwork for downloads failed: \(Redactor.describe(error), privacy: .public)")
        }
    }

    // MARK: - Events

    private func emit() {
        guard !closed else { return }
        continuation.yield(.changed)
    }

    private func report(_ itemID: String, _ value: DownloadProgress) {
        guard !closed else { return }
        progress[itemID] = value
        guard progressFlush == nil else { return }
        progressFlush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            await self?.flushProgress()
        }
    }

    private func flushProgress() {
        progressFlush?.cancel()
        progressFlush = nil
        guard !closed else { return }
        let active = Set(running.keys)
        progress = progress.filter { item, _ in
            let parts = item.split(separator: "/")
            guard parts.count == 2, let partition = DownloadPartition(rawValue: String(parts[0])) else { return false }
            return active.contains(DownloadKey.make(partition, scope, trackID: String(parts[1])))
        }
        continuation.yield(.progress(progress))
    }
}
