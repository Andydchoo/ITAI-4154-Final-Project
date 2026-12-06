import Foundation

/// What launch reconciliation found and did.
public struct ReconciliationReport: Equatable, Sendable {
    /// Pinned files the database knew but that were gone: queued again.
    public var missingPinned = 0
    /// Smart Cache files that were gone: forgotten.
    public var missingCached = 0
    /// Files in SmartCache no row knew: deleted.
    public var deletedCacheOrphans = 0
    /// Files in Pinned no row knew, for songs in the library: registered again.
    public var adoptedPinned = 0
    /// Files in Pinned no row knew, for songs not in the library: kept, untouched.
    public var keptUnknownPinned = 0
    /// Pinned files of songs nothing pins anymore (an interrupted removal): deleted.
    public var deletedUnpinned = 0
    /// Leftover staging files: deleted.
    public var deletedStaging = 0

    public init() {}
}

/// Brings one account's download rows and the files on disk into agreement (launch, account
/// switch):
/// - a row whose file is missing: pinned → queued again; cache → forgotten;
/// - a SmartCache file without a row: deleted;
/// - a Pinned file without a row: registered again if its song is in the library,
///   otherwise left alone (never deleted);
/// - pinned files of songs nothing pins (an interrupted removal): deleted;
/// - staging leftovers of this account: deleted.
///
/// Not `Sendable`: it works on the download manager's database connection, inside the
/// manager's actor. Both steps are synchronous; the manager asks the transport for its
/// running transfers between them.
struct DownloadReconciler {
    let db: DownloadDatabase
    let location: DownloadLocation
    let scope: LibraryScope
    let now: @Sendable () -> Date

    /// Rows, files and jobs. `downloadQuality` is for pinned songs that have neither a file
    /// nor a job.
    func reconcileFiles(downloadQuality: AudioQuality) throws -> ReconciliationReport {
        var report = ReconciliationReport()
        try location.prepareRoots()
        let pins = try db.pinnedTrackIDs()
        var known = Set<String>()
        var missingPinned: [String] = []

        for file in try db.files() {
            guard let url = location.resolve(file.relativePath), DownloadLocation.partition(of: file.relativePath) == file.partition,
                  FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
            else {
                try db.deleteFileRows([file.trackID], partition: file.partition)
                if file.partition == .pinned {
                    report.missingPinned += 1
                    missingPinned.append(file.trackID)
                } else {
                    report.missingCached += 1
                }
                continue
            }
            if file.partition == .pinned, !pins.contains(file.trackID) {
                try? FileManager.default.removeItem(at: url)
                try db.deleteFileRows([file.trackID], partition: .pinned)
                report.deletedUnpinned += 1
                continue
            }
            known.insert(file.relativePath)
        }
        for row in try db.artworkRows() {
            if let url = location.resolve(row.relativePath), FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                known.insert(row.relativePath)
            } else {
                try db.deleteArtworkRows([row.itemID])
            }
        }

        // Orphans on disk.
        for path in location.files(in: .cache, scope: scope) where !known.contains(path) {
            if let url = location.resolve(path) { try? FileManager.default.removeItem(at: url) }
            report.deletedCacheOrphans += 1
        }
        let pinnedPrefix = DownloadLocation.scopePrefix(.pinned, scope) + "/"
        for path in location.files(in: .pinned, scope: scope) where !known.contains(path) {
            let name = String(path.dropFirst(pinnedPrefix.count))
            guard !name.contains("/"), let dot = name.lastIndex(of: "."), let url = location.resolve(path) else {
                report.keptUnknownPinned += 1
                continue
            }
            let itemID = String(name[..<dot])
            guard try db.trackExists(itemID), (try? db.file(itemID, .pinned)) == nil else {
                report.keptUnknownPinned += 1
                continue
            }
            let quality = try db.job(itemID, .pinned)?.quality ?? .original
            if !pins.contains(itemID) {
                try db.addDownload(DownloadCollection(kind: .song, itemID: itemID), trackIDs: [itemID], quality: quality, now: now())
            }
            try db.commitFile(DownloadedFile(
                trackID: itemID, partition: .pinned, relativePath: path, byteCount: DownloadLocation.size(of: url),
                quality: quality, duration: nil, completedAt: now()
            ))
            report.adoptedPinned += 1
        }

        // Jobs: pinned jobs need a pin; pinned songs without a file need a job.
        let pinsNow = try db.pinnedTrackIDs()
        for job in try db.jobs() where job.partition == .pinned && !pinsNow.contains(job.trackID) {
            try db.deleteJob(job.trackID, .pinned)
        }
        let withFile = Set(try db.files().filter { $0.partition == .pinned }.map(\.trackID))
        let withJob = Set(try db.jobs().filter { $0.partition == .pinned }.map(\.trackID))
        for id in pinsNow.subtracting(withFile).subtracting(withJob).sorted() {
            try db.saveJob(DownloadJob(trackID: id, partition: .pinned, quality: downloadQuality, requestedAt: now()))
        }
        return report
    }

    /// Staging leftovers of this account (a transfer still running in a background session
    /// keeps its file; it is picked up when the job asks for it again). Returns the keys of
    /// running transfers no job wants anymore, for the caller to cancel.
    func removeStagingLeftovers(running: Set<String>, report: inout ReconciliationReport) throws -> [String] {
        let jobKeys = Set(try db.jobs().map { DownloadKey.make($0.partition, scope, trackID: $0.trackID) })
        let prefixes = DownloadPartition.allCases.map { DownloadKey.prefix($0, scope) } + [DownloadKey.artworkPrefix(scope)]
        if let names = try? FileManager.default.contentsOfDirectory(atPath: location.stagingDirectory.path(percentEncoded: false)) {
            for name in names where prefixes.contains(where: { name.hasPrefix($0) }) {
                let key = String(name.prefix { $0 != "." })
                if jobKeys.contains(key) && running.contains(key) { continue }
                try? FileManager.default.removeItem(at: location.stagingDirectory.appending(path: name))
                report.deletedStaging += 1
            }
        }
        return running.filter { key in prefixes.contains(where: { key.hasPrefix($0) }) && !jobKeys.contains(key) }
    }
}
