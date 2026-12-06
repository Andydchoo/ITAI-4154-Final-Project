import Foundation
import Observation

/// Look-and-feel and lyrics preferences of this iPhone (one set per device, like the download
/// settings). Saved as JSON in `UserDefaults`; values from a newer or older version that
/// don't decode fall back to their defaults one by one.
public struct AppPreferences: Codable, Equatable, Sendable {
    public enum Appearance: String, Codable, CaseIterable, Identifiable, Sendable {
        case system, light, dark
        public var id: Self { self }
    }

    /// Accent colors offered in Settings. `standard` is the app's own accent color.
    public enum Accent: String, Codable, CaseIterable, Identifiable, Sendable {
        case standard, red, orange, yellow, green, mint, teal, blue, indigo, purple, pink
        public var id: Self { self }
    }

    /// Album tiles in grids.
    public enum ArtworkSize: String, Codable, CaseIterable, Identifiable, Sendable {
        case small, medium, large
        public var id: Self { self }

        /// The tile's minimum width in points (the grid fits as many as it can).
        public var minimumTileWidth: Double {
            switch self {
            case .small: 100
            case .medium: 150
            case .large: 220
            }
        }
    }

    public var appearance: Appearance = .system
    public var accent: Accent = .standard
    public var artworkSize: ArtworkSize = .medium
    /// Reduce motion in the app even when the system setting is off (the system setting
    /// always applies).
    public var reduceMotion = false
    /// Now Playing's background in colors taken from the artwork.
    public var artworkBackground = true
    /// Look up missing lyrics on LRCLIB (sends title, artist, album and length). Off by default.
    public var lyricsProviderEnabled = false
    /// Light up synced lyrics word by word, by their word timings (lines timed only as a whole
    /// light up whole).
    public var lyricsWordHighlight = true
    /// Library › Songs order, remembered on this iPhone.
    public var songOrder = SongOrder()

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppPreferences()
        appearance = (try? container.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? defaults.appearance
        accent = (try? container.decodeIfPresent(Accent.self, forKey: .accent)) ?? defaults.accent
        artworkSize = (try? container.decodeIfPresent(ArtworkSize.self, forKey: .artworkSize)) ?? defaults.artworkSize
        reduceMotion = (try? container.decodeIfPresent(Bool.self, forKey: .reduceMotion)) ?? defaults.reduceMotion
        artworkBackground = (try? container.decodeIfPresent(Bool.self, forKey: .artworkBackground)) ?? defaults.artworkBackground
        lyricsProviderEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .lyricsProviderEnabled)) ?? defaults.lyricsProviderEnabled
        lyricsWordHighlight = (try? container.decodeIfPresent(Bool.self, forKey: .lyricsWordHighlight)) ?? defaults.lyricsWordHighlight
        songOrder = (try? container.decodeIfPresent(SongOrder.self, forKey: .songOrder)) ?? defaults.songOrder
    }
}

/// The direction of a list that is sorted by name: A to Z or Z to A. Z to A is the exact
/// reverse of A to Z, ties included.
public enum ListDirection: String, Codable, CaseIterable, Sendable {
    case ascending, descending
}

/// The directions of Library › Artists, Albums and Playlists (On Your Server) while the app
/// runs. They are not saved: every launch starts with A to Z, and a chosen direction stays
/// until the app is closed, whatever the user navigates to meanwhile. (Earlier builds saved
/// them in `AppPreferences`; a saved value is ignored.)
@MainActor
@Observable
public final class ListDirections {
    public var artists = ListDirection.ascending
    public var albums = ListDirection.ascending
    public var playlists = ListDirection.ascending

    public init() {}
}

/// How Library › Songs is sorted: a field and a direction. Ties keep a stable, sensible order
/// (an artist's songs by album and track order, an album's by track order, the rest by title).
public struct SongOrder: Codable, Hashable, Sendable {
    public enum Field: String, Codable, CaseIterable, Identifiable, Sendable {
        case title, artist, album, length, dateAdded
        public var id: Self { self }

        /// The direction a field starts in when chosen: newest first for Date Added, A–Z or
        /// shortest first for the others.
        public var defaultAscending: Bool { self != .dateAdded }
    }

    public var field: Field
    public var ascending: Bool

    public init(field: Field = .title, ascending: Bool = true) {
        self.field = field
        self.ascending = ascending
    }

    /// `field` in its usual direction.
    public static func by(_ field: Field) -> SongOrder {
        SongOrder(field: field, ascending: field.defaultAscending)
    }
}

/// The preferences for the UI; every change is saved at once.
@MainActor
@Observable
public final class PreferencesModel {
    public static let defaultsKey = "appPreferences"
    /// Volume normalization is saved as its own Bool under this key, as it was before this
    /// model owned it; it is not part of `preferences`' JSON.
    public static let normalizationKey = "normalizationEnabled"
    /// Autoplay of similar songs (Phase 38) is saved the same way, as its own Bool.
    public static let autoplayKey = "autoplayEnabled"

    public var preferences: AppPreferences {
        didSet {
            guard preferences != oldValue else { return }
            if let data = try? JSONEncoder().encode(preferences) {
                defaults.set(data, forKey: Self.defaultsKey)
            }
            onChange?(preferences)
        }
    }

    /// Volume normalization (like Sound Check): off until switched on. Saved at once.
    public var normalizationEnabled: Bool {
        didSet {
            guard normalizationEnabled != oldValue else { return }
            defaults.set(normalizationEnabled, forKey: Self.normalizationKey)
        }
    }

    /// The saved normalization setting, for code that runs before a model exists.
    public static func normalizationEnabled(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: normalizationKey)
    }

    /// Autoplay of similar songs when the queue ends: on until switched off, for installs that
    /// never saved a value too. Saved at once; `onAutoplayChange` is told of each change (the
    /// app passes it to the playback coordinator, whether Settings or Up Next changed it).
    public var autoplayEnabled: Bool {
        didSet {
            guard autoplayEnabled != oldValue else { return }
            defaults.set(autoplayEnabled, forKey: Self.autoplayKey)
            onAutoplayChange?(autoplayEnabled)
        }
    }

    /// The saved autoplay setting (on when none was saved), for code that runs before a model exists.
    public static func autoplayEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: autoplayKey) as? Bool ?? true
    }

    /// The key of Phase 34's switch "Fast Start for Originals (Beta)", removed at Phase 35's
    /// router increment (every song the own engine reads goes to it): a saved value is deleted
    /// when the model is made, and nothing reads it.
    static let retiredFastStartKey = "fastStartForOriginals"

    @ObservationIgnored public var onChange: ((AppPreferences) -> Void)?
    @ObservationIgnored public var onAutoplayChange: ((Bool) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferences = defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode(AppPreferences.self, from: $0) }
            ?? AppPreferences()
        normalizationEnabled = Self.normalizationEnabled(in: defaults)
        autoplayEnabled = Self.autoplayEnabled(in: defaults)
        defaults.removeObject(forKey: Self.retiredFastStartKey)
    }
}
