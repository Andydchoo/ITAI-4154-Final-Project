import Foundation
import Observation

/// Lyrics already fetched, under `<Caches>/JellyfinMusic/Lyrics/<server>/<song>.<source>.json`
/// (names from validated IDs or hashes only; disposable, iOS may purge them).
/// - Server lyrics are kept so they show offline; they're replaced on every online fetch and
///   removed when the server says the song has none.
/// - Provider lyrics are kept, and so is "the provider has none" for `providerMissTTL`, so a
///   song is asked about once, not every time it plays (LRCLIB asks clients to cache).
public actor LyricsCache {
    public static let directoryName = "Lyrics"
    public static let providerMissTTL: TimeInterval = 30 * 86_400

    struct Entry: Codable {
        let lyrics: Lyrics?
        let storedAt: Date
    }

    private let base: URL
    private let now: @Sendable () -> Date

    public init(base: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.base = base
        self.now = now
    }

    public enum Cached: Equatable, Sendable {
        case lyrics(Lyrics)
        /// The source said it has none (recently enough to believe it).
        case none
    }

    public func cached(serverID: String, trackID: String, source: Lyrics.Source) -> Cached? {
        guard let url = url(serverID, trackID, source), let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry.self, from: data)
        else { return nil }
        if let lyrics = entry.lyrics { return .lyrics(lyrics) }
        return now().timeIntervalSince(entry.storedAt) < Self.providerMissTTL ? Cached.none : nil
    }

    /// `lyrics` nil records that the source has none (kept for provider sources only).
    public func store(_ lyrics: Lyrics?, serverID: String, trackID: String, source: Lyrics.Source) {
        guard let url = url(serverID, trackID, source) else { return }
        if lyrics == nil, source == .server {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let data = try? JSONEncoder().encode(Entry(lyrics: lyrics, storedAt: now())) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? AppDirectories.writeProtected(data, to: url)
    }

    /// Every saved lyrics text of one server, for the search index. Saved "has
    /// none" answers are left out.
    public func savedLyrics(serverID: String) -> [LyricsIndexEntry] {
        let directory = base.appending(path: "\(Self.directoryName)/\(JellyfinID.pathComponent(JellyfinID.normalize(serverID)))")
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file -> LyricsIndexEntry? in
            // <song>.<source>.json; the song part is the ID itself for Jellyfin's hex IDs.
            let parts = file.lastPathComponent.split(separator: ".")
            guard parts.count == 3, parts[2] == "json", let source = Lyrics.Source(rawValue: String(parts[1])),
                  JellyfinID.isValid(String(parts[0])), let data = try? Data(contentsOf: file),
                  let lyrics = (try? JSONDecoder().decode(Entry.self, from: data))?.lyrics
            else { return nil }
            return LyricsIndexEntry(trackID: String(parts[0]), source: source, lyrics: lyrics)
        }
    }

    public func deleteData(forServer serverID: String) {
        try? FileManager.default.removeItem(at: base.appending(path: "\(Self.directoryName)/\(JellyfinID.pathComponent(JellyfinID.normalize(serverID)))"))
    }

    private func url(_ serverID: String, _ trackID: String, _ source: Lyrics.Source) -> URL? {
        guard JellyfinID.isValid(trackID) else { return nil }
        let path = "\(Self.directoryName)/\(JellyfinID.pathComponent(JellyfinID.normalize(serverID)))/\(JellyfinID.pathComponent(trackID.lowercased())).\(source.rawValue).json"
        return ArtworkCache.resolve(path, in: base)
    }
}

/// The current song's lyrics for Now Playing. Order: the server (cached for offline use),
/// then, only if the user turned it on, the lyrics provider. The provider is asked only
/// while the lyrics are on screen, so songs the user doesn't look at are never sent to it,
/// and never while offline. A failure never touches playback.
@MainActor
@Observable
public final class LyricsModel {
    public enum State: Equatable, Sendable {
        /// Nothing playing.
        case idle
        case loading
        case lyrics(Lyrics)
        /// Neither the server nor the provider (if on) has lyrics for this song.
        case none
        /// The server has none; the provider is on and will be asked when the lyrics show.
        case searchable
        case searching
        /// The server can't be reached and nothing is saved for this song.
        case offline
        /// The provider couldn't be asked right now (rate limit, no network, error).
        case providerUnavailable
    }

    public private(set) var state: State = .idle
    public private(set) var trackID: String?
    /// Whether the lyrics are on screen; the provider is only asked then.
    public var isVisible = false {
        didSet { if isVisible, !oldValue { searchProviderIfNeeded() } }
    }

    /// The user's opt-in; changing it reloads the current song.
    public var isProviderEnabled: Bool {
        didSet {
            guard oldValue != isProviderEnabled, let track else { return }
            load(track, force: true)
        }
    }

    @ObservationIgnored private let serverLyrics: @MainActor (Track) async throws -> Lyrics?
    @ObservationIgnored private let serverID: @MainActor () -> String?
    @ObservationIgnored private let provider: (any LyricsProvider)?
    @ObservationIgnored private let cache: LyricsCache?
    @ObservationIgnored private let isOnline: @MainActor () -> Bool
    @ObservationIgnored private var track: Track?
    @ObservationIgnored private var generation = 0
    /// Called with every answer that is saved (lyrics, or nil when the source has none), so
    /// Search can index saved lyrics.
    @ObservationIgnored public var onSaved: (@MainActor (_ serverID: String, LyricsIndexEntry) -> Void)?

    /// `provider` is nil when no provider can be used (e.g. no contact configured).
    public init(
        serverLyrics: @escaping @MainActor (Track) async throws -> Lyrics?,
        serverID: @escaping @MainActor () -> String?,
        provider: (any LyricsProvider)?,
        cache: LyricsCache?,
        isProviderEnabled: Bool,
        isOnline: @escaping @MainActor () -> Bool = { true }
    ) {
        self.serverLyrics = serverLyrics
        self.serverID = serverID
        self.provider = provider
        self.cache = cache
        self.isProviderEnabled = isProviderEnabled
        self.isOnline = isOnline
    }

    /// Whether a provider exists at all (Settings shows the switch only then).
    public var hasProvider: Bool { provider != nil }

    /// Called whenever the current song changes (or nil when nothing plays).
    public func load(_ track: Track?, force: Bool = false) {
        guard force || track?.id != self.track?.id || state == .offline || state == .providerUnavailable else { return }
        generation += 1
        self.track = track
        trackID = track?.id
        guard let track else {
            state = .idle
            return
        }
        state = .loading
        let generation = generation
        Task { await resolve(track, generation: generation) }
    }

    public func retry() {
        if let track { load(track, force: true) }
    }

    private func resolve(_ track: Track, generation: Int) async {
        let server = serverID()
        do {
            let lyrics = try await serverLyrics(track)
            guard generation == self.generation else { return }
            if let server {
                await cache?.store(lyrics, serverID: server, trackID: track.id, source: .server)
                onSaved?(server, LyricsIndexEntry(trackID: track.id, source: .server, lyrics: lyrics))
            }
            if let lyrics {
                state = .lyrics(lyrics)
                return
            }
        } catch {
            guard generation == self.generation else { return }
            if let server, case .lyrics(let lyrics) = await cache?.cached(serverID: server, trackID: track.id, source: .server) {
                guard generation == self.generation else { return }
                state = .lyrics(lyrics)
                return
            }
            if let fromProvider = await cachedProviderLyrics(track, server: server), generation == self.generation {
                state = fromProvider
                return
            }
            guard generation == self.generation else { return }
            state = .offline
            return
        }
        // The server has none.
        guard generation == self.generation else { return }
        if let fromProvider = await cachedProviderLyrics(track, server: server) {
            guard generation == self.generation else { return }
            state = fromProvider
            return
        }
        guard generation == self.generation else { return }
        state = canAskProvider(track) ? .searchable : .none
        searchProviderIfNeeded()
    }

    /// Saved provider lyrics (or a saved miss), only while the provider is on.
    private func cachedProviderLyrics(_ track: Track, server: String?) async -> State? {
        guard isProviderEnabled, provider != nil, let server,
              let cached = await cache?.cached(serverID: server, trackID: track.id, source: .lrclib)
        else { return nil }
        switch cached {
        case .lyrics(let lyrics): return .lyrics(lyrics)
        case .none: return State.none
        }
    }

    private func canAskProvider(_ track: Track) -> Bool {
        isProviderEnabled && provider != nil && LyricsQuery(track: track) != nil
    }

    private func searchProviderIfNeeded() {
        guard isVisible, state == .searchable, let track, let provider, let query = LyricsQuery(track: track) else { return }
        guard isOnline() else {
            state = .providerUnavailable
            return
        }
        state = .searching
        let generation = generation
        let server = serverID()
        Task {
            let result: State
            do {
                switch try await provider.lyrics(for: query) {
                case .found(let lyrics):
                    if let server {
                        await cache?.store(lyrics, serverID: server, trackID: track.id, source: .lrclib)
                        onSaved?(server, LyricsIndexEntry(trackID: track.id, source: .lrclib, lyrics: lyrics))
                    }
                    result = .lyrics(lyrics)
                case .notFound:
                    if let server {
                        await cache?.store(nil, serverID: server, trackID: track.id, source: .lrclib)
                        onSaved?(server, LyricsIndexEntry(trackID: track.id, source: .lrclib, lyrics: nil))
                    }
                    result = .none
                }
            } catch {
                result = .providerUnavailable
            }
            guard generation == self.generation else { return }
            state = result
        }
    }
}
