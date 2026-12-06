import Foundation

/// The subset of Jellyfin's `BaseItemDto` the library uses, with the server's PascalCase
/// field names (verified against Jellyfin 12.1.0, see docs/ARCHITECTURE.md).
/// Mapping into sync records happens below; nothing outside `Jellyfin/` sees these types.
struct BaseItemDTO: Decodable, Sendable {
    let id: String
    let name: String?
    let sortName: String?
    let type: String?
    let album: String?
    let albumID: String?
    let albumArtist: String?
    let albumArtists: [NameIDPairDTO]?
    let artists: [String]?
    let genreItems: [NameIDPairDTO]?
    let indexNumber: Int?
    let parentIndexNumber: Int?
    let productionYear: Int?
    let childCount: Int?
    /// 1 tick = 100 ns.
    let runTimeTicks: Int64?
    let dateCreated: Date?
    let imageTags: [String: String]?
    let albumPrimaryImageTag: String?
    let playlistItemID: String?
    /// File container of the song, e.g. `flac` (lowercased by the mapping).
    let container: String?
    /// dB from the server's loudness analysis (Jellyfin 10.9+), for volume normalization.
    let normalizationGain: Double?
    let albumNormalizationGain: Double?
    /// Only with `Fields=People` (songs): composers for search.
    let people: [PersonDTO]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case sortName = "SortName"
        case type = "Type"
        case album = "Album"
        case albumID = "AlbumId"
        case albumArtist = "AlbumArtist"
        case albumArtists = "AlbumArtists"
        case artists = "Artists"
        case genreItems = "GenreItems"
        case indexNumber = "IndexNumber"
        case parentIndexNumber = "ParentIndexNumber"
        case productionYear = "ProductionYear"
        case childCount = "ChildCount"
        case runTimeTicks = "RunTimeTicks"
        case dateCreated = "DateCreated"
        case imageTags = "ImageTags"
        case albumPrimaryImageTag = "AlbumPrimaryImageTag"
        case playlistItemID = "PlaylistItemId"
        case container = "Container"
        case normalizationGain = "NormalizationGain"
        case albumNormalizationGain = "AlbumNormalizationGain"
        case people = "People"
    }
}

/// `BaseItemPerson` (SDK 3.3.0): `Type` is a `PersonKind` such as `Composer`, `Artist` or
/// `AlbumArtist` (live 2026-10-29).
struct PersonDTO: Decodable, Sendable {
    let name: String?
    let type: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case type = "Type"
    }
}

struct NameIDPairDTO: Decodable, Sendable {
    let name: String?
    let id: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case id = "Id"
    }
}

/// Envelope returned by Jellyfin's `/Items`-style list endpoints. Items that fail to decode
/// (e.g. no `Id`) are skipped and counted instead of failing the whole page.
struct ItemsResponseDTO: Decodable, Sendable {
    let items: [BaseItemDTO]
    let skippedCount: Int
    let totalRecordCount: Int?

    enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lossy = try container.decodeIfPresent([Lossy<BaseItemDTO>].self, forKey: .items) ?? []
        items = lossy.compactMap(\.value)
        skippedCount = lossy.count - items.count
        totalRecordCount = try container.decodeIfPresent(Int.self, forKey: .totalRecordCount)
    }
}

/// Decodes a value or records that it couldn't be decoded, without throwing.
struct Lossy<Value: Decodable & Sendable>: Decodable, Sendable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

enum JellyfinDecoding {
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = parseDate(string) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unrecognized Jellyfin date format"
                )
            }
            return date
        }
        return decoder
    }

    /// Jellyfin emits .NET-style timestamps with up to 7 fractional digits
    /// (e.g. `2024-03-01T12:00:00.1234567Z`), which `ISO8601DateFormatter` rejects.
    /// The fraction is trimmed to milliseconds before parsing.
    static func parseDate(_ string: String) -> Date? {
        var normalized = string
        if let dot = normalized.firstIndex(of: ".") {
            let fractionStart = normalized.index(after: dot)
            let fractionEnd = normalized[fractionStart...].firstIndex { !$0.isNumber } ?? normalized.endIndex
            let digits = normalized[fractionStart..<fractionEnd]
            let millis = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            normalized.replaceSubrange(fractionStart..<fractionEnd, with: millis)
        }
        return (try? Self.fractionalISO8601.parse(normalized)) ?? (try? Self.plainISO8601.parse(normalized))
    }

    // Value types shared by every decode: a sync decodes tens of thousands of dates.
    private static let fractionalISO8601 = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, includingFractionalSeconds: true)
    private static let plainISO8601 = Date.ISO8601FormatStyle(timeZoneSeparator: .colon)
}

// MARK: - Mapping into sync records

extension BaseItemDTO {
    static let unknownArtist = "Unknown Artist"
    static let untitled = "Untitled"

    /// Trims whitespace; empty strings count as missing.
    private static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    var displayName: String { Self.clean(name) ?? Self.untitled }
    private var cleanSortName: String? { Self.clean(sortName) }
    private var primaryImageTag: String? { imageTags?["Primary"] }

    private var albumArtistName: String? {
        Self.clean(albumArtist) ?? albumArtists?.compactMap { Self.clean($0.name) }.first
    }

    var artistRecord: ArtistRecord {
        ArtistRecord(id: id, name: Self.clean(name) ?? Self.unknownArtist, sortName: cleanSortName, imageTag: primaryImageTag)
    }

    var albumRecord: AlbumRecord {
        AlbumRecord(
            id: id,
            title: displayName,
            sortName: cleanSortName,
            artistName: albumArtistName ?? artists?.compactMap { Self.clean($0) }.first ?? Self.unknownArtist,
            artistIDs: albumArtists?.compactMap(\.id) ?? [],
            genreIDs: genreItems?.compactMap(\.id) ?? [],
            year: productionYear,
            trackCount: childCount,
            dateAdded: dateCreated,
            imageTag: primaryImageTag
        )
    }

    var trackRecord: TrackRecord {
        let joinedArtists = artists?.compactMap { Self.clean($0) }.joined(separator: ", ")
        return TrackRecord(
            id: id,
            title: displayName,
            sortName: cleanSortName,
            artistName: Self.clean(joinedArtists) ?? albumArtistName ?? Self.unknownArtist,
            albumID: Self.clean(albumID),
            albumTitle: Self.clean(album),
            trackNumber: indexNumber,
            discNumber: parentIndexNumber,
            duration: runTimeTicks.map { Double($0) / 10_000_000 },
            year: productionYear,
            dateAdded: dateCreated,
            imageTag: Self.clean(albumPrimaryImageTag) ?? primaryImageTag,
            container: Self.clean(container)?.lowercased(),
            normalizationGain: normalizationGain.flatMap(Self.finite),
            albumNormalizationGain: albumNormalizationGain.flatMap(Self.finite),
            albumArtist: albumArtistName,
            composer: Self.clean(composers.joined(separator: ", "))
        )
    }

    /// Distinct composer names in the server's order.
    private var composers: [String] {
        var seen = Set<String>()
        return (people ?? []).compactMap { person -> String? in
            guard person.type == "Composer", let name = Self.clean(person.name), seen.insert(name).inserted else { return nil }
            return name
        }
    }

    private static func finite(_ value: Double) -> Double? {
        value.isFinite ? value : nil
    }

    var playlistRecord: PlaylistRecord {
        PlaylistRecord(id: id, name: displayName, sortName: cleanSortName, trackCount: childCount,
                       dateAdded: dateCreated, imageTag: primaryImageTag)
    }

    var genreRecord: GenreRecord {
        GenreRecord(id: id, name: displayName, sortName: cleanSortName)
    }

    /// Nil when the server didn't say which occurrence this is.
    var playlistEntryRecord: PlaylistEntryRecord? {
        Self.clean(playlistItemID).map { PlaylistEntryRecord(entryID: $0, trackID: id) }
    }
}
