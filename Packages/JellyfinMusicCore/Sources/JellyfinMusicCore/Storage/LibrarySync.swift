import Foundation
import os

public enum LibrarySyncMode: Sendable, Equatable {
    /// App launch: songs and albums changed since the last sync, plus a count check that
    /// falls back to a full listing when the server's totals don't match the local ones.
    case incremental
    /// Pull-to-refresh and first sync: list everything and remove what the server dropped.
    case full
}

public enum LibrarySyncError: Error, Equatable, Sendable {
    case connection(ConnectionError)
    case library(LibraryClientError)
    case storage(String)

    init(_ error: any Error) {
        switch error {
        case let error as ConnectionError: self = .connection(error)
        case let error as LibraryClientError: self = .library(error)
        case let error as LibrarySyncError: self = error
        default: self = .storage(Redactor.describe(error))
        }
    }

    /// No point in trying the other item kinds: they would fail the same way.
    var stopsSync: Bool {
        switch self {
        case .connection(let error): error.isConnectivityFailure || error == .sessionExpired || error.isSuperseded
        case .library(.unavailable): true
        case .library, .storage: false
        }
    }
}

public struct LibrarySyncReport: Equatable, Sendable {
    public var mode: LibrarySyncMode
    /// Rows inserted or changed.
    public var changed = 0
    public var removed = 0
    /// Items the server sent that couldn't be read.
    public var skippedItems = 0
    /// Full listings that weren't complete and consistent, so nothing was removed for them.
    public var incompleteListings: [LibraryItemKind] = []
    /// Kinds that couldn't be synced, in order. The local data of those kinds is unchanged.
    public var failures: [Failure] = []
    public var wasCancelled = false

    public struct Failure: Equatable, Sendable {
        public var kind: LibraryItemKind
        public var error: LibrarySyncError
    }

    public init(mode: LibrarySyncMode) {
        self.mode = mode
    }

    public var firstError: LibrarySyncError? { failures.first?.error }
    public var succeeded: Bool { failures.isEmpty && !wasCancelled }
}

/// Brings one library store up to date from a `LibraryClient`. Owns the "sync in progress"
/// state, so it is an actor; concurrent requests join the running sync.
///
/// Safety rules:
/// - Pages are upserted as they arrive (deduplicated by item ID), so a failed sync keeps
///   everything fetched so far and never deletes anything.
/// - Items are removed only after a full listing that was complete and consistent: the same
///   total on every page, nothing undecodable, and as many distinct IDs as the total.
/// - Removal never touches files, and songs the user retained are only marked removed.
public actor LibrarySync {
    public let store: LibraryStore
    private let pageSize: Int
    private var running: Task<LibrarySyncReport, Never>?

    /// Incremental syncs ask for changes since the last sync minus this margin, to cover
    /// saves that were in flight during the last sync.
    static let overlap: TimeInterval = 3_600
    private static let logger = Logger.finMusic("library-sync")

    public init(store: LibraryStore, pageSize: Int = 500) {
        self.store = store
        self.pageSize = pageSize
    }

    /// Runs a sync, or joins the one already running. A full sync requested while an
    /// incremental one runs waits for it and then runs a full one.
    public func sync(_ mode: LibrarySyncMode, client: any LibraryClient) async -> LibrarySyncReport {
        while let current = running {
            let report = await current.value
            if running == current { running = nil }
            if mode == .incremental || report.mode == .full { return report }
        }
        // Sync is background work: below the UI's priority, so it never competes with it.
        let task = Task(priority: .utility) { await self.perform(mode, client: client) }
        running = task
        let report = await task.value
        if running == task { running = nil }
        return report
    }

    /// Stops a running sync after its current page. What was written stays.
    public func cancel() {
        running?.cancel()
    }

    // MARK: - Sync

    private func perform(_ requested: LibrarySyncMode, client: any LibraryClient) async -> LibrarySyncReport {
        let writer = store.writer
        let started = Date.now
        var state: LibrarySyncState
        do {
            state = try await writer.syncState()
        } catch {
            var report = LibrarySyncReport(mode: requested)
            report.failures.append(.init(kind: .track, error: LibrarySyncError(error)))
            return report
        }
        let mode: LibrarySyncMode = state.watermark == nil ? .full : requested
        var run = Run(report: LibrarySyncReport(mode: mode))
        let since = state.watermark.map { $0.addingTimeInterval(-Self.overlap) }

        await section(.artist, &run) { run in
            try await self.listAll(.artist, &run, fetch: { try await client.artists($0) },
                                   upsert: { try await writer.upsert($0, markSeen: true) })
        }
        await section(.genre, &run) { run in
            try await self.listAll(.genre, &run, fetch: { try await client.genres($0) },
                                   upsert: { try await writer.upsert($0, markSeen: true) })
        }
        await section(.album, &run) { run in
            try await self.listOrUpdate(.album, mode: mode, since: since, &run,
                                        fetch: { try await client.albums($0, changedSince: $1) },
                                        upsert: { try await writer.upsert($0, markSeen: $1) })
        }
        await section(.track, &run) { run in
            try await self.listOrUpdate(.track, mode: mode, since: since, &run,
                                        fetch: { try await client.tracks($0, changedSince: $1) },
                                        upsert: { try await writer.upsert($0, markSeen: $1) })
        }
        await section(.playlist, &run) { run in
            let playlists = try await self.listAll(.playlist, &run, fetch: { try await client.playlists($0) },
                                                   upsert: { try await writer.upsert($0, markSeen: true) })
            for playlist in playlists {
                try Task.checkCancellation()
                try await self.syncEntries(of: playlist.id, client: client, &run)
            }
        }

        var report = run.report
        if !report.wasCancelled {
            // Only a sync that really fetched songs and albums may move the watermark,
            // otherwise the next incremental sync would skip their changes.
            if run.completed.isSuperset(of: [.album, .track]) {
                state.watermark = run.serverClock ?? started
                if mode == .full && report.incompleteListings.isEmpty {
                    state.lastFullSync = .now
                }
            }
            if report.failures.isEmpty {
                state.lastSync = .now
            }
            do {
                try await writer.setSyncState(state)
            } catch {
                report.failures.append(.init(kind: .track, error: LibrarySyncError(error)))
            }
        }
        Self.logger.info("""
            library sync \(mode == .full ? "full" : "incremental", privacy: .public): changed \(report.changed, privacy: .public), \
            removed \(report.removed, privacy: .public), skipped \(report.skippedItems, privacy: .public), \
            incomplete \(report.incompleteListings.map(\.rawValue), privacy: .public), \
            failures \(report.failures.map { "\($0.kind.rawValue): \($0.error)" }, privacy: .private)
            """)
        return report
    }

    /// Mutable state of one sync run.
    private struct Run {
        var report: LibrarySyncReport
        /// The server's clock at its first answer; becomes the next watermark.
        var serverClock: Date?
        var stopped = false
        /// Kinds whose section finished without an error.
        var completed: Set<LibraryItemKind> = []

        mutating func note(_ date: Date?) {
            if serverClock == nil { serverClock = date }
        }
    }

    /// Runs one kind's sync; records its failure without stopping the others, unless the
    /// failure means the rest would fail too (offline, session expired, cancelled).
    private func section(_ kind: LibraryItemKind, _ run: inout Run, _ body: (inout Run) async throws -> Void) async {
        guard !run.stopped else { return }
        do {
            try Task.checkCancellation()
            try await body(&run)
            run.completed.insert(kind)
        } catch is CancellationError {
            run.report.wasCancelled = true
            run.stopped = true
        } catch {
            let error = LibrarySyncError(error)
            run.report.failures.append(.init(kind: kind, error: error))
            run.stopped = error.stopsSync
        }
    }

    /// Lists every item of `kind`, upserting page by page, then removes local items the server
    /// no longer has if (and only if) the listing was complete and consistent.
    @discardableResult
    private func listAll<Record: Sendable>(
        _ kind: LibraryItemKind, _ run: inout Run,
        fetch: (PageRequest) async throws -> LibraryPage<Record>,
        upsert: ([Record]) async throws -> Int
    ) async throws -> [Record] {
        let writer = store.writer
        try await writer.beginListing(kind)
        var all: [Record] = []
        var changed = 0
        var serverDate: Date?
        let (totals, skipped) = try await forEachPage(fetch) { page in
            if serverDate == nil { serverDate = page.serverDate }
            changed += try await upsert(page.items)
            all += page.items
        }
        run.note(serverDate)
        run.report.changed += changed
        run.report.skippedItems += skipped
        let seen = try await writer.seenCount(kind)
        if Self.isComplete(totals: totals, skipped: skipped, seen: seen) {
            run.report.removed += try await writer.removeUnseen(kind)
        } else {
            run.report.incompleteListings.append(kind)
            Self.logger.notice("""
                \(kind.rawValue, privacy: .public) listing incomplete (totals \(totals.sorted(), privacy: .public), \
                seen \(seen, privacy: .public), skipped \(skipped, privacy: .public)); nothing removed
                """)
        }
        return all
    }

    /// Full mode: `listAll`. Incremental: fetch items saved since `since`, then compare the
    /// server's total with the local count; any difference (additions the filter missed,
    /// removals) triggers a full listing of that kind.
    private func listOrUpdate<Record: Sendable>(
        _ kind: LibraryItemKind, mode: LibrarySyncMode, since: Date?, _ run: inout Run,
        fetch: (PageRequest, Date?) async throws -> LibraryPage<Record>,
        upsert: ([Record], Bool) async throws -> Int
    ) async throws {
        guard mode == .incremental, let since else {
            try await listAll(kind, &run, fetch: { try await fetch($0, nil) }, upsert: { try await upsert($0, true) })
            return
        }
        var changed = 0
        var serverDate: Date?
        let (_, skipped) = try await forEachPage({ try await fetch($0, since) }) { page in
            if serverDate == nil { serverDate = page.serverDate }
            changed += try await upsert(page.items, false)
        }
        run.note(serverDate)
        run.report.changed += changed
        run.report.skippedItems += skipped
        let serverTotal = try await fetch(PageRequest(startIndex: 0, limit: 0), nil).totalCount
        let localTotal = try await store.writer.count(kind)
        if serverTotal != localTotal {
            Self.logger.info("\(kind.rawValue, privacy: .public): server has \(serverTotal, privacy: .public), local \(localTotal, privacy: .public); listing all")
            try await listAll(kind, &run, fetch: { try await fetch($0, nil) }, upsert: { try await upsert($0, true) })
        }
    }

    /// Walks every page of a listing, handing each page to `handle`. Returns the distinct
    /// totals the server reported (one, for a consistent listing) and how many items were
    /// skipped as undecodable.
    private func forEachPage<Record: Sendable>(
        _ fetch: (PageRequest) async throws -> LibraryPage<Record>,
        handle: (LibraryPage<Record>) async throws -> Void
    ) async throws -> (totals: Set<Int>, skipped: Int) {
        var totals = Set<Int>()
        var skipped = 0
        var start = 0
        while true {
            try Task.checkCancellation()
            let page = try await fetch(PageRequest(startIndex: start, limit: pageSize))
            totals.insert(page.totalCount)
            skipped += page.skippedCount
            try await handle(page)
            let received = page.items.count + page.skippedCount
            start += received
            if received == 0 || start >= page.totalCount { break }
        }
        return (totals, skipped)
    }

    /// A listing is complete and consistent when the server reported one total, nothing was
    /// skipped, and as many distinct items were seen as that total. Only then may local items
    /// it didn't list be removed.
    private static func isComplete(totals: Set<Int>, skipped: Int, seen: Int) -> Bool {
        totals.count == 1 && skipped == 0 && seen == totals.first
    }

    /// Replaces a playlist's songs only with a complete, consistent listing.
    private func syncEntries(of playlistID: String, client: any LibraryClient, _ run: inout Run) async throws {
        var entries: [PlaylistEntryRecord] = []
        let (totals, skipped) = try await forEachPage({ try await client.playlistEntries(playlistID: playlistID, $0) }) { page in
            entries += page.items
        }
        run.report.skippedItems += skipped
        guard Self.isComplete(totals: totals, skipped: skipped, seen: entries.count) else {
            if !run.report.incompleteListings.contains(.playlist) {
                run.report.incompleteListings.append(.playlist)
            }
            return
        }
        if try await store.writer.replaceEntries(ofPlaylist: playlistID, with: entries) {
            run.report.changed += 1
        }
    }
}

extension LibrarySyncError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .connection(let error): error.errorDescription
        case .library(.unavailable): "The library isn't available."
        case .library(.invalidResponse): "The server sent a library response FinMusic couldn't read."
        case .storage: "The library saved on this iPhone couldn't be updated."
        }
    }
}
