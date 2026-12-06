import Foundation
import Observation
import os

/// UI-facing state of downloads for the signed-in account, and the player's source of
/// local files. Main-actor isolated because SwiftUI and the playback coordinator read it;
/// `DownloadManager` does all the work.
///
/// Lifecycle: `attach(_:)` follows the library store (one per server + account), so
/// downloads open with the saved library, offline too. `setConnected(_:)` hands the manager
/// a download source while a verified connection exists; `setNetwork(_:)` gates transfers.
@MainActor
@Observable
public final class DownloadsModel {
    /// What a download button shows for an album, playlist or song.
    public enum CollectionState: Equatable, Sendable {
        case notDownloaded
        /// Some songs still to fetch. `fraction` counts finished songs.
        case downloading(done: Int, total: Int)
        /// Every song is on the device.
        case downloaded
        /// Some songs failed for good; the rest are done.
        case failed(done: Int, total: Int)
    }

    /// What a song row shows while a download of it isn't finished.
    public enum SongTransfer: Equatable, Sendable {
        case waiting
        /// `fraction` is nil when the size isn't known yet.
        case downloading(fraction: Double?)
        case failed
    }

    public private(set) var snapshot = DownloadsSnapshot() {
        didSet {
            var jobs: [String: DownloadItem.Status] = [:]
            for item in snapshot.jobs where item.partition == .pinned { jobs[item.track.id] = item.status }
            pinnedJobs = jobs
        }
    }
    /// Status of each pinned song's unfinished job, by song ID (for rows).
    @ObservationIgnored private var pinnedJobs: [String: DownloadItem.Status] = [:]
    /// Running transfers, keyed by `DownloadItem.id`.
    public private(set) var progress: [String: DownloadProgress] = [:]
    public private(set) var scope: LibraryScope?
    public private(set) var lastReconciliation: ReconciliationReport?
    public private(set) var network: NetworkAccess = .unmetered
    /// Free space for important data on the iPhone, read in the background (the query can
    /// take long) at most every `freeSpaceInterval`.
    public private(set) var availableCapacity: Int64?
    @ObservationIgnored private var freeSpaceReadAt: ContinuousClock.Instant?
    /// Which reload's result is shown; see `reload()`.
    @ObservationIgnored private var reloadsStarted = 0
    @ObservationIgnored private var reloadShown = 0
    private static let freeSpaceInterval: Duration = .seconds(15)
    public var settings: DownloadSettings {
        didSet {
            guard settings != oldValue else { return }
            persistSettings(settings)
            onSettingsChange?(settings)
            let settings = settings
            if let manager { Task { await manager.apply(settings) } }
        }
    }

    /// Called after the settings changed (the app updates the streaming quality).
    @ObservationIgnored public var onSettingsChange: (@MainActor (DownloadSettings) -> Void)?
    @ObservationIgnored private let location: DownloadLocation
    @ObservationIgnored private let transport: any DownloadTransport
    @ObservationIgnored private let verifier: any AudioFileVerifying
    @ObservationIgnored private let sources: any DownloadSourceProvider
    @ObservationIgnored private let configuration: DownloadManager.Configuration
    @ObservationIgnored private let persistSettings: @MainActor (DownloadSettings) -> Void
    @ObservationIgnored private let freeSpace: @Sendable (URL) async -> Int64?
    @ObservationIgnored private var manager: DownloadManager?
    /// The account's store, the connection state and the "newest check wins" rule.
    @ObservationIgnored private let account = AccountFollower()
    private var store: LibraryStore? { account.store }
    private var generation: Int { account.generation }
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    private static let logger = Logger.finMusic("downloads")

    public init(
        location: DownloadLocation, transport: any DownloadTransport, sources: any DownloadSourceProvider,
        verifier: any AudioFileVerifying = AVFoundationAudioVerifier(),
        configuration: DownloadManager.Configuration = DownloadManager.Configuration(),
        settings: DownloadSettings = DownloadSettings(),
        persistSettings: @escaping @MainActor (DownloadSettings) -> Void = { _ in },
        freeSpace: (@Sendable (URL) async -> Int64?)? = nil
    ) {
        self.location = location
        self.transport = transport
        self.sources = sources
        self.verifier = verifier
        self.configuration = configuration
        self.settings = settings
        self.persistSettings = persistSettings
        self.freeSpace = freeSpace ?? { DownloadLocation.availableCapacity(at: $0) }
    }

    // MARK: - Lifecycle

    /// Opens the downloads of `store`'s account (or closes them for nil). Runs launch
    /// reconciliation, then starts transfers.
    public func attach(_ store: LibraryStore?) {
        guard account.attach(store) else { return }
        let attempt = generation
        eventsTask?.cancel()
        eventsTask = nil
        if let manager { Task { await manager.close() } }
        manager = nil
        snapshot = DownloadsSnapshot()
        progress = [:]
        lastReconciliation = nil
        scope = store?.scope
        guard let store else { return }
        let manager: DownloadManager
        do {
            manager = try DownloadManager(store: store, location: location, transport: transport, verifier: verifier,
                                          configuration: configuration)
        } catch {
            Self.logger.error("Couldn't open downloads: \(Redactor.describe(error), privacy: .public)")
            return
        }
        self.manager = manager
        let events = manager.events
        eventsTask = Task { [weak self] in
            for await event in events {
                guard let self, attempt == self.generation else { return }
                switch event {
                case .changed: await self.reload()
                case .progress(let progress): self.progress = progress
                }
            }
        }
        let settings = settings
        let network = network
        Task {
            do {
                let report = try await manager.start(settings: settings, network: network)
                guard attempt == generation else { return }
                lastReconciliation = report
            } catch {
                Self.logger.error("Download reconciliation failed: \(Redactor.describe(error), privacy: .public)")
            }
            await reload()
            await refreshSource()
        }
    }

    /// Whether a verified connection to the account's server exists.
    public func setConnected(_ connected: Bool) {
        account.hasConnection = connected
        Task { await refreshSource() }
    }

    public func setNetwork(_ access: NetworkAccess) {
        guard access != network else { return }
        network = access
        if let manager { Task { await manager.setNetwork(access) } }
    }

    /// The library synced: downloaded albums and playlists follow their server changes.
    public func libraryDidSync() {
        guard let manager else { return }
        Task {
            do {
                try await manager.refreshCollections()
            } catch {
                Self.logger.error("Couldn't refresh downloaded collections: \(Redactor.describe(error), privacy: .public)")
            }
        }
    }

    /// Deletes every downloaded file of a removed server (all its accounts).
    public func deleteData(forServer serverID: String) async {
        if store?.scope.serverID == JellyfinID.normalize(serverID) {
            attach(nil)
        }
        let location = location
        do {
            try await Task.detached { try location.deleteData(serverID: serverID) }.value
        } catch {
            Self.logger.error("Couldn't delete downloads: \(Redactor.describe(error), privacy: .public)")
        }
    }

    private func refreshSource() async {
        guard let manager else { return }
        await account.refresh { scope in
            try await sources.downloadSource(for: scope)
        } failed: { error in
            Self.logger.notice("No download source: \(Redactor.describe(ConnectionError(error)), privacy: .public)")
        } apply: { source, _ in
            await manager.setSource(source)
        }
    }

    /// Reloads overlap (events, commands, opening), and their reads can finish in any order.
    /// Only a read newer than the one shown replaces it: before, the first reload after
    /// opening also waited for the free space (about 25 ms), a whole download finished
    /// meanwhile, and that reload then put back the empty state it had read.
    private func reload() async {
        guard let store else { return }
        let attempt = generation
        reloadsStarted += 1
        let ticket = reloadsStarted
        do {
            let snapshot = try await store.reader.downloadsSnapshot()
            guard attempt == generation else { return }
            if ticket > reloadShown {
                reloadShown = ticket
                self.snapshot = snapshot
            }
        } catch {
            Self.logger.error("Couldn't read downloads: \(Redactor.describe(error), privacy: .public)")
        }
        measureStorage()
    }

    /// The free space for important data, read in the background at most every
    /// `freeSpaceInterval`: a slow query neither delays the downloads shown nor holds up the
    /// next event.
    private func measureStorage() {
        guard freeSpaceReadAt.map({ ContinuousClock.now - $0 >= Self.freeSpaceInterval }) ?? true else { return }
        freeSpaceReadAt = .now
        let attempt = generation
        let base = location.baseDirectory
        let freeSpace = freeSpace
        Task {
            let free = await Task.detached(priority: .utility) { await freeSpace(base) }.value
            guard attempt == generation, let free else { return }
            availableCapacity = free
        }
    }

    // MARK: - Commands

    public func download(_ collection: DownloadCollection) async {
        await perform { try await $0.download(collection) }
    }

    public func remove(_ collection: DownloadCollection) async {
        await perform { try await $0.remove(collection) }
    }

    /// Removes everything chosen in one step (downloads and Smart Cache songs). The snapshot
    /// is current when this returns.
    public func remove(_ removal: DownloadRemoval) async {
        await perform { try await $0.remove(removal) }
    }

    /// Empties Smart Cache. Songs are cached again only from what is played afterwards.
    public func clearSmartCache() async {
        await perform { try await $0.clearSmartCache() }
    }

    /// What `removal` would delete, for the confirmation; nil without an account or if it
    /// couldn't be read.
    public func estimate(_ removal: DownloadRemoval) async -> RemovalEstimate? {
        guard let manager else { return nil }
        do {
            return try await manager.estimate(removal)
        } catch {
            Self.logger.error("Couldn't estimate a removal: \(Redactor.describe(error), privacy: .public)")
            return nil
        }
    }

    public func retryFailed() async {
        await perform { try await $0.retryFailed() }
    }

    private func perform(_ body: (DownloadManager) async throws -> Void) async {
        guard let manager else { return }
        do {
            try await body(manager)
        } catch {
            Self.logger.error("Download command failed: \(Redactor.describe(error), privacy: .public)")
        }
        await reload()
    }

    /// A play was added to the listening history (Smart Cache re-plans after meaningful ones).
    public func listenRecorded(_ event: ListenEvent) {
        guard let manager else { return }
        Task { await manager.listened(event) }
    }

    /// Favorites changed (Smart Cache keeps favorites after one meaningful listen).
    public func favoritesChanged() {
        guard let manager else { return }
        Task { await manager.favoritesChanged() }
    }

    /// A downloaded song started playing (Smart Cache LRU).
    public func markPlayed(_ trackID: String) {
        guard let manager else { return }
        Task { await manager.markPlayed(trackID) }
    }

    // MARK: - Queries for views

    public func state(of collection: DownloadCollection) -> CollectionState {
        guard snapshot.collections.contains(collection) else { return .notDownloaded }
        guard let progress = snapshot.progress[collection], progress.total > 0 else {
            return .downloading(done: 0, total: 0)
        }
        if progress.isComplete { return .downloaded }
        if progress.downloaded + progress.failed == progress.total, progress.failed > 0 {
            return .failed(done: progress.downloaded, total: progress.total)
        }
        return .downloading(done: progress.downloaded, total: progress.total)
    }

    /// Whether the song has a playable file here (pinned or Smart Cache).
    public func isAvailableOffline(_ trackID: String) -> Bool {
        snapshot.files[trackID] != nil
    }

    /// The IDs of every song with a playable file in `scope` (pinned or Smart Cache), as the snapshot
    /// of the last reconciliation and download knows them: no disk is touched (Phase 38's offline
    /// autoplay asks this once per batch). Empty for any other account.
    public func downloadedTrackIDs(in scope: LibraryScope) -> Set<String> {
        guard scope == self.scope else { return [] }
        return Set(snapshot.files.keys)
    }

    public func isPinned(_ trackID: String) -> Bool {
        snapshot.pinnedTrackIDs.contains(trackID)
    }

    /// A pinned song still being downloaded (or failed), nil when it's done or not pinned.
    public func transfer(of trackID: String) -> SongTransfer? {
        if let path = snapshot.files[trackID], DownloadLocation.partition(of: path) == .pinned { return nil }
        guard let status = pinnedJobs[trackID] else { return nil }
        switch status {
        case .failed: return .failed
        case .queued, .downloaded:
            guard let progress = progress["\(DownloadPartition.pinned.rawValue)/\(trackID)"] else { return .waiting }
            return .downloading(fraction: progress.fraction)
        }
    }

    public var failedCount: Int {
        snapshot.jobs.filter { if case .failed = $0.status { true } else { false } }.count
    }
}

extension DownloadsModel: LocalFileResolver {
    public func localFile(for trackID: String, in scope: LibraryScope) -> URL? {
        guard scope == self.scope, let relative = snapshot.files[trackID], let url = location.resolve(relative),
              FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        else { return nil }
        return url
    }

    public func localArtwork(for track: Track, in scope: LibraryScope) -> URL? {
        localArtwork(itemID: track.albumID ?? track.id, in: scope)
    }

    /// Artwork stored with a pinned download of this album (or song), if any.
    public func localArtwork(itemID: String, in scope: LibraryScope) -> URL? {
        guard scope == self.scope, let relative = snapshot.artwork[itemID] ?? snapshot.artwork[itemID.lowercased()],
              let url = location.resolve(relative), FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        else { return nil }
        return url
    }
}
