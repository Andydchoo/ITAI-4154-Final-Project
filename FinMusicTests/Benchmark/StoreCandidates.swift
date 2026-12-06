import CoreData
import Foundation
import JellyfinMusicCore
import SwiftData
import SwiftUI
import UIKit

/// One storage technology under test. Called from the main actor, like the app's UI models;
/// writes run on the candidate's own background context or actor.
@MainActor
protocol StoreCandidate: Sendable {
    static var name: String { get }
    init(directory: URL) throws
    /// One batched, background upsert (a sync page).
    func write(_ batch: BenchmarkLibrary.Batch) async throws
    func counts() async throws -> [Int]
    /// Songs, albums and artists matching `text`; returns the number of results on the main actor.
    func search(_ text: String) async throws -> Int
    /// One page of songs sorted by title.
    func page(offset: Int, limit: Int) async throws -> Int
    /// Starts a UI-side observer of a probe track; returns how many probes it currently sees.
    func startObservingProbe() async throws
    var observedProbeCount: Int { get }
}

let probeTitle = "Refresh Probe"

// MARK: - SwiftData

@Model final class SDArtist {
    #Index<SDArtist>([\.name])
    @Attribute(.unique) var id: String
    var name: String
    var searchText: String
    init(_ a: BenchmarkLibrary.Artist) { id = a.id; name = a.name; searchText = Folding.fold(a.name) }
}

@Model final class SDAlbum {
    #Index<SDAlbum>([\.title], [\.artistID])
    @Attribute(.unique) var id: String
    var title: String
    var artistID: String
    var artistName: String
    var year: Int
    var dateAdded: Date
    var searchText: String
    init(_ a: BenchmarkLibrary.Album) {
        id = a.id; title = a.title; artistID = a.artistID; artistName = a.artistName; year = a.year
        dateAdded = a.dateAdded; searchText = Folding.fold("\(a.title) \(a.artistName)")
    }
}

@Model final class SDTrack {
    #Index<SDTrack>([\.title], [\.albumID])
    @Attribute(.unique) var id: String
    var title: String
    var artistName: String
    var albumID: String
    var albumTitle: String
    var trackNumber: Int
    var seconds: Double
    var searchText: String
    init(_ t: BenchmarkLibrary.Track) {
        id = t.id; title = t.title; artistName = t.artistName; albumID = t.albumID; albumTitle = t.albumTitle
        trackNumber = t.trackNumber; seconds = t.seconds; searchText = Folding.fold("\(t.title) \(t.artistName) \(t.albumTitle)")
    }
}

@ModelActor
actor SwiftDataWriter {
    /// A fresh context per batch, so inserted objects don't accumulate in memory.
    func write(_ batch: BenchmarkLibrary.Batch) throws {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        batch.artists.forEach { context.insert(SDArtist($0)) }
        batch.albums.forEach { context.insert(SDAlbum($0)) }
        batch.tracks.forEach { context.insert(SDTrack($0)) }
        try context.save()
    }
}

/// `@Query` in a real SwiftUI view: the iOS 18 question is whether it refreshes after a
/// `@ModelActor` save.
struct SwiftDataProbeView: View {
    @Query(filter: #Predicate<SDTrack> { $0.title == "Refresh Probe" }) private var probes: [SDTrack]
    let onCount: (Int) -> Void

    var body: some View {
        Text(verbatim: "\(probes.count)")
            .onChange(of: probes.count, initial: true) { _, count in onCount(count) }
    }
}

@MainActor
final class SwiftDataCandidate: StoreCandidate {
    static let name = "SwiftData"
    private let container: ModelContainer
    private let writer: SwiftDataWriter
    private var window: UIWindow?
    private(set) var observedProbeCount = -1

    init(directory: URL) throws {
        let configuration = ModelConfiguration(url: directory.appending(path: "bench.store"))
        container = try ModelContainer(for: SDArtist.self, SDAlbum.self, SDTrack.self, configurations: configuration)
        writer = SwiftDataWriter(modelContainer: container)
    }

    func write(_ batch: BenchmarkLibrary.Batch) async throws {
        try await writer.write(batch)
    }

    func counts() async throws -> [Int] {
        let context = container.mainContext
        return [
            try context.fetchCount(FetchDescriptor<SDArtist>()),
            try context.fetchCount(FetchDescriptor<SDAlbum>()),
            try context.fetchCount(FetchDescriptor<SDTrack>()),
        ]
    }

    func search(_ text: String) async throws -> Int {
        let query = Folding.fold(text)
        let context = container.mainContext
        var tracks = FetchDescriptor<SDTrack>(predicate: #Predicate { $0.searchText.contains(query) }, sortBy: [SortDescriptor(\.title)])
        tracks.fetchLimit = 50
        var albums = FetchDescriptor<SDAlbum>(predicate: #Predicate { $0.searchText.contains(query) }, sortBy: [SortDescriptor(\.title)])
        albums.fetchLimit = 20
        var artists = FetchDescriptor<SDArtist>(predicate: #Predicate { $0.searchText.contains(query) }, sortBy: [SortDescriptor(\.name)])
        artists.fetchLimit = 20
        return try context.fetch(tracks).count + context.fetch(albums).count + context.fetch(artists).count
    }

    func page(offset: Int, limit: Int) async throws -> Int {
        var descriptor = FetchDescriptor<SDTrack>(sortBy: [SortDescriptor(\.title)])
        descriptor.fetchOffset = offset
        descriptor.fetchLimit = limit
        return try container.mainContext.fetch(descriptor).map(\.title).count
    }

    func startObservingProbe() async throws {
        let view = SwiftDataProbeView { [weak self] count in self?.observedProbeCount = count }
            .modelContainer(container)
        window = BenchmarkWindow.host(view)
    }
}

// MARK: - Core Data

@MainActor
final class CoreDataCandidate: NSObject, StoreCandidate, NSFetchedResultsControllerDelegate {
    static let name = "Core Data"
    private let container: NSPersistentContainer
    private var probeController: NSFetchedResultsController<NSManagedObject>?
    private(set) var observedProbeCount = -1

    /// One model instance per process; several identical models confuse entity lookup.
    private static let model: NSManagedObjectModel = {
        func attribute(_ name: String, _ type: NSAttributeType) -> NSAttributeDescription {
            let attribute = NSAttributeDescription()
            attribute.name = name
            attribute.attributeType = type
            attribute.isOptional = false
            return attribute
        }
        func entity(_ name: String, _ attributes: [NSAttributeDescription], indexed: [String]) -> NSEntityDescription {
            let entity = NSEntityDescription()
            entity.name = name
            entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
            entity.properties = attributes
            entity.uniquenessConstraints = [["id"]]
            entity.indexes = (["id"] + indexed).map { key in
                let property = attributes.first { $0.name == key }!
                return NSFetchIndexDescription(name: "\(name)_\(key)", elements: [
                    NSFetchIndexElementDescription(property: property, collationType: .binary),
                ])
            }
            return entity
        }
        let model = NSManagedObjectModel()
        model.entities = [
            entity("CDArtist", [attribute("id", .stringAttributeType), attribute("name", .stringAttributeType),
                                attribute("searchText", .stringAttributeType)], indexed: ["name"]),
            entity("CDAlbum", [attribute("id", .stringAttributeType), attribute("title", .stringAttributeType),
                               attribute("artistID", .stringAttributeType), attribute("artistName", .stringAttributeType),
                               attribute("year", .integer64AttributeType), attribute("dateAdded", .dateAttributeType),
                               attribute("searchText", .stringAttributeType)], indexed: ["title", "artistID"]),
            entity("CDTrack", [attribute("id", .stringAttributeType), attribute("title", .stringAttributeType),
                               attribute("artistName", .stringAttributeType), attribute("albumID", .stringAttributeType),
                               attribute("albumTitle", .stringAttributeType), attribute("trackNumber", .integer64AttributeType),
                               attribute("seconds", .doubleAttributeType), attribute("searchText", .stringAttributeType)],
                   indexed: ["title", "albumID"]),
        ]
        return model
    }()

    init(directory: URL) throws {
        container = NSPersistentContainer(name: "Bench", managedObjectModel: Self.model)
        let description = NSPersistentStoreDescription(url: directory.appending(path: "bench.sqlite"))
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        var loadError: (any Error)?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        container.viewContext.automaticallyMergesChangesFromParent = true
        super.init()
    }

    /// `NSBatchInsertRequest` is Core Data's fastest bulk path; with a uniqueness constraint
    /// on `id` it upserts.
    func write(_ batch: BenchmarkLibrary.Batch) async throws {
        let context = container.newBackgroundContext()
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        if batch.tracks == [probeTrack] {
            // The probe goes through a normal save so that the view context merges it.
            try await context.perform {
                let object = NSEntityDescription.insertNewObject(forEntityName: "CDTrack", into: context)
                Self.fill(object, with: probeTrack)
                try context.save()
            }
            return
        }
        try await context.perform {
            for (entity, objects) in Self.dictionaries(batch) where !objects.isEmpty {
                let request = NSBatchInsertRequest(entityName: entity, objects: objects)
                try context.execute(request)
            }
        }
    }

    nonisolated private static func dictionaries(_ batch: BenchmarkLibrary.Batch) -> [(String, [[String: Any]])] {
        [
            ("CDArtist", batch.artists.map { ["id": $0.id, "name": $0.name, "searchText": Folding.fold($0.name)] }),
            ("CDAlbum", batch.albums.map {
                ["id": $0.id, "title": $0.title, "artistID": $0.artistID, "artistName": $0.artistName, "year": $0.year,
                 "dateAdded": $0.dateAdded, "searchText": Folding.fold("\($0.title) \($0.artistName)")]
            }),
            ("CDTrack", batch.tracks.map {
                ["id": $0.id, "title": $0.title, "artistName": $0.artistName, "albumID": $0.albumID,
                 "albumTitle": $0.albumTitle, "trackNumber": $0.trackNumber, "seconds": $0.seconds,
                 "searchText": Folding.fold("\($0.title) \($0.artistName) \($0.albumTitle)")]
            }),
        ]
    }

    nonisolated private static func fill(_ object: NSManagedObject, with track: BenchmarkLibrary.Track) {
        for (key, value) in dictionaries(BenchmarkLibrary.Batch(tracks: [track]))[2].1[0] {
            object.setValue(value, forKey: key)
        }
    }

    func counts() async throws -> [Int] {
        try ["CDArtist", "CDAlbum", "CDTrack"].map {
            try container.viewContext.count(for: NSFetchRequest<NSManagedObject>(entityName: $0))
        }
    }

    func search(_ text: String) async throws -> Int {
        let query = Folding.fold(text)
        var total = 0
        for (entity, sortKey, limit) in [("CDTrack", "title", 50), ("CDAlbum", "title", 20), ("CDArtist", "name", 20)] {
            let request = NSFetchRequest<NSManagedObject>(entityName: entity)
            request.predicate = NSPredicate(format: "searchText CONTAINS %@", query)
            request.sortDescriptors = [NSSortDescriptor(key: sortKey, ascending: true)]
            request.fetchLimit = limit
            total += try container.viewContext.fetch(request).count
        }
        return total
    }

    func page(offset: Int, limit: Int) async throws -> Int {
        let request = NSFetchRequest<NSManagedObject>(entityName: "CDTrack")
        request.sortDescriptors = [NSSortDescriptor(key: "title", ascending: true)]
        request.fetchOffset = offset
        request.fetchLimit = limit
        return try container.viewContext.fetch(request).compactMap { $0.value(forKey: "title") as? String }.count
    }

    func startObservingProbe() async throws {
        let request = NSFetchRequest<NSManagedObject>(entityName: "CDTrack")
        request.predicate = NSPredicate(format: "title == %@", probeTitle)
        request.sortDescriptors = [NSSortDescriptor(key: "id", ascending: true)]
        let controller = NSFetchedResultsController(
            fetchRequest: request, managedObjectContext: container.viewContext, sectionNameKeyPath: nil, cacheName: nil
        )
        controller.delegate = self
        try controller.performFetch()
        probeController = controller
        observedProbeCount = controller.fetchedObjects?.count ?? 0
    }

    nonisolated func controllerDidChangeContent(_ controller: NSFetchedResultsController<any NSFetchRequestResult>) {
        MainActor.assumeIsolated {
            observedProbeCount = probeController?.fetchedObjects?.count ?? 0
        }
    }
}

// MARK: - SQLite + FTS5 (system libsqlite3)

/// Owns the only write connection. After each commit it signals observers.
actor SQLiteBenchWriter {
    private let connection: SQLiteConnection
    nonisolated let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init(url: URL) throws {
        connection = try SQLiteConnection(url: url)
        try connection.execute(SQLiteBenchSchema.sql)
        (changes, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func write(_ batch: BenchmarkLibrary.Batch) throws {
        try connection.transaction {
            for artist in batch.artists {
                try connection.run("""
                    INSERT INTO artist(id, name) VALUES(?, ?)
                    ON CONFLICT(id) DO UPDATE SET name = excluded.name WHERE name IS NOT excluded.name
                    """, [.text(artist.id), .text(artist.name)])
            }
            for album in batch.albums {
                try connection.run("""
                    INSERT INTO album(id, title, artist_id, artist_name, year, date_added) VALUES(?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET title = excluded.title, artist_id = excluded.artist_id,
                        artist_name = excluded.artist_name, year = excluded.year, date_added = excluded.date_added
                    WHERE title IS NOT excluded.title OR artist_id IS NOT excluded.artist_id
                        OR artist_name IS NOT excluded.artist_name OR year IS NOT excluded.year
                        OR date_added IS NOT excluded.date_added
                    """, [.text(album.id), .text(album.title), .text(album.artistID), .text(album.artistName),
                          .int(album.year), .double(album.dateAdded.timeIntervalSince1970)])
            }
            for track in batch.tracks {
                try connection.run("""
                    INSERT INTO track(id, title, artist_name, album_id, album_title, track_number, seconds)
                    VALUES(?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET title = excluded.title, artist_name = excluded.artist_name,
                        album_id = excluded.album_id, album_title = excluded.album_title,
                        track_number = excluded.track_number, seconds = excluded.seconds
                    WHERE title IS NOT excluded.title OR artist_name IS NOT excluded.artist_name
                        OR album_id IS NOT excluded.album_id OR album_title IS NOT excluded.album_title
                        OR track_number IS NOT excluded.track_number OR seconds IS NOT excluded.seconds
                    """, [.text(track.id), .text(track.title), .text(track.artistName), .text(track.albumID),
                          .text(track.albumTitle), .int(track.trackNumber), .double(track.seconds)])
            }
        }
        continuation.yield()
    }
}

/// A separate read connection: WAL lets it read while the writer is in a transaction.
actor SQLiteBenchReader {
    private let connection: SQLiteConnection

    init(url: URL) throws {
        connection = try SQLiteConnection(url: url)
    }

    func counts() throws -> [Int] {
        try ["artist", "album", "track"].map { try connection.scalar("SELECT count(*) FROM \($0)") }
    }

    func search(_ text: String) throws -> Int {
        guard let match = SQLiteBenchSchema.matchExpression(text) else { return 0 }
        let tracks = try connection.query("""
            SELECT t.id, t.title, t.artist_name FROM track_fts JOIN track t ON t.rowid = track_fts.rowid
            WHERE track_fts MATCH ? ORDER BY rank LIMIT 50
            """, [.text(match)]) { $0.text(1) }
        let albums = try connection.query("""
            SELECT a.id, a.title FROM album_fts JOIN album a ON a.rowid = album_fts.rowid
            WHERE album_fts MATCH ? ORDER BY rank LIMIT 20
            """, [.text(match)]) { $0.text(1) }
        let artists = try connection.query("""
            SELECT a.id, a.name FROM artist_fts JOIN artist a ON a.rowid = artist_fts.rowid
            WHERE artist_fts MATCH ? ORDER BY rank LIMIT 20
            """, [.text(match)]) { $0.text(1) }
        return tracks.count + albums.count + artists.count
    }

    func page(offset: Int, limit: Int) throws -> Int {
        try connection.query(
            "SELECT id, title, artist_name FROM track ORDER BY title COLLATE NOCASE LIMIT ? OFFSET ?",
            [.int(limit), .int(offset)]
        ) { $0.text(1) }.count
    }

    func probeCount() throws -> Int {
        try connection.scalar("SELECT count(*) FROM track WHERE title = ?", [.text(probeTitle)])
    }
}

enum SQLiteBenchSchema {
    static let sql = """
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        CREATE TABLE IF NOT EXISTS artist(rowid INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, name TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS album(rowid INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
            artist_id TEXT, artist_name TEXT, year INTEGER, date_added REAL);
        CREATE TABLE IF NOT EXISTS track(rowid INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
            artist_name TEXT, album_id TEXT, album_title TEXT, track_number INTEGER, seconds REAL);
        CREATE INDEX IF NOT EXISTS track_title ON track(title COLLATE NOCASE);
        CREATE INDEX IF NOT EXISTS track_album ON track(album_id, track_number);
        CREATE INDEX IF NOT EXISTS album_artist ON album(artist_id);
        \(fts("artist", columns: ["name"]))
        \(fts("album", columns: ["title", "artist_name"]))
        \(fts("track", columns: ["title", "artist_name", "album_title"]))
        """

    /// External-content FTS5 table kept in sync by triggers. `remove_diacritics 2` folds
    /// accents; `prefix` indexes speed up the first keystrokes.
    static func fts(_ table: String, columns: [String]) -> String {
        let list = columns.joined(separator: ", ")
        let new = columns.map { "new.\($0)" }.joined(separator: ", ")
        let old = columns.map { "old.\($0)" }.joined(separator: ", ")
        return """
            CREATE VIRTUAL TABLE IF NOT EXISTS \(table)_fts USING fts5(\(list), content='\(table)', content_rowid='rowid',
                tokenize = 'unicode61 remove_diacritics 2', prefix = '1 2 3');
            CREATE TRIGGER IF NOT EXISTS \(table)_ai AFTER INSERT ON \(table) BEGIN
                INSERT INTO \(table)_fts(rowid, \(list)) VALUES (new.rowid, \(new)); END;
            CREATE TRIGGER IF NOT EXISTS \(table)_ad AFTER DELETE ON \(table) BEGIN
                INSERT INTO \(table)_fts(\(table)_fts, rowid, \(list)) VALUES ('delete', old.rowid, \(old)); END;
            CREATE TRIGGER IF NOT EXISTS \(table)_au AFTER UPDATE ON \(table) BEGIN
                INSERT INTO \(table)_fts(\(table)_fts, rowid, \(list)) VALUES ('delete', old.rowid, \(old));
                INSERT INTO \(table)_fts(rowid, \(list)) VALUES (new.rowid, \(new)); END;
            """
    }

    /// Every word of the input as a quoted prefix term, all required.
    static func matchExpression(_ text: String) -> String? {
        let words = text.split { !$0.isLetter && !$0.isNumber }
        guard !words.isEmpty else { return nil }
        return words.map { "\"\($0)\"*" }.joined(separator: " ")
    }
}

@MainActor
final class SQLiteCandidate: StoreCandidate {
    static let name = "SQLite + FTS5"
    private let writer: SQLiteBenchWriter
    private let reader: SQLiteBenchReader
    private var observer: Task<Void, Never>?
    private(set) var observedProbeCount = -1

    init(directory: URL) throws {
        let url = directory.appending(path: "bench.sqlite")
        writer = try SQLiteBenchWriter(url: url)
        reader = try SQLiteBenchReader(url: url)
    }

    func write(_ batch: BenchmarkLibrary.Batch) async throws { try await writer.write(batch) }
    func counts() async throws -> [Int] { try await reader.counts() }
    func search(_ text: String) async throws -> Int { try await reader.search(text) }
    func page(offset: Int, limit: Int) async throws -> Int { try await reader.page(offset: offset, limit: limit) }

    /// What the app's main-actor model would do: re-query after each commit signal.
    func startObservingProbe() async throws {
        observedProbeCount = try await reader.probeCount()
        let changes = writer.changes
        let reader = reader
        observer = Task { [weak self] in
            for await _ in changes {
                guard let count = try? await reader.probeCount() else { continue }
                self?.observedProbeCount = count
            }
        }
    }
}

// MARK: - Shared

let probeTrack = BenchmarkLibrary.Track(
    id: BenchmarkLibrary.id("pr", 1), title: probeTitle, artistName: "Probe", albumID: BenchmarkLibrary.id("al", 0),
    albumTitle: "Probe", trackNumber: 1, seconds: 1
)

extension BenchmarkLibrary.Track: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

@MainActor
enum BenchmarkWindow {
    /// Shows `view` in its own window of the host app, so SwiftUI really renders it.
    static func host(_ view: some View) -> UIWindow? {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return nil }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        return window
    }
}
