import Foundation

/// What is sent to a lyrics provider: the song's title, artist, album and length. Nothing
/// else (no server, account or file information).
public struct LyricsQuery: Hashable, Sendable {
    public let title: String
    public let artist: String
    public let album: String?
    /// Seconds, rounded.
    public let duration: Int?

    /// Nil when the song lacks a title or artist (the provider requires both).
    public init?(track: Track) {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = track.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        self.title = title
        self.artist = artist
        album = track.albumTitle.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        // LRCLIB accepts 1…3600 s and matches within ±2 s.
        duration = track.duration.map { Int($0.timeInterval.rounded()) }.flatMap { (1...3600).contains($0) ? $0 : nil }
    }
}

public enum LyricsProviderResult: Equatable, Sendable {
    case found(Lyrics)
    case notFound
}

enum LyricsProviderError: Error, Equatable, Sendable {
    /// Too many requests: nothing is sent before `until`.
    case throttled(until: Date)
    case unavailable
}

/// A lyrics source this iPhone asks itself (opt-in, off by default).
public protocol LyricsProvider: Sendable {
    func lyrics(for query: LyricsQuery) async throws -> LyricsProviderResult
}

/// LRCLIB (`https://lrclib.net`), checked 2026-10-23 against its API documentation and terms:
/// - `GET /api/get?track_name&artist_name&album_name&duration` → the best match, or 404.
///   No API key. Matches only within ±2 s of `duration`.
/// - Clients must identify themselves: `User-Agent: <app> <version> (<homepage or email>)`.
/// - About 90 requests/min per IP for an identified client; on 429 (and 503) the client
///   **must** wait `Retry-After` seconds plus jitter. Requests should be sequential, with
///   200–500 ms between them. `ProviderThrottle` enforces all of this.
/// - Terms: free API; lyrics may be protected by third-party copyright, and their use is the
///   app's responsibility (licensing note before any public release).
public struct LRCLIBClient: LyricsProvider {
    public static let baseURL = URL(string: "https://lrclib.net")!
    private let transport: any HTTPTransport
    private let userAgent: String
    private let throttle: ProviderThrottle

    /// `contact` is a homepage URL or an email address (required by LRCLIB).
    public init(transport: any HTTPTransport, appVersion: String, contact: String, throttle: ProviderThrottle = ProviderThrottle()) {
        self.transport = transport
        userAgent = "FinMusic/\(appVersion) ( \(contact) )"
        self.throttle = throttle
    }

    public func request(for query: LyricsQuery) -> URLRequest {
        var items = [URLQueryItem(name: "track_name", value: query.title), URLQueryItem(name: "artist_name", value: query.artist)]
        if let album = query.album { items.append(URLQueryItem(name: "album_name", value: album)) }
        if let duration = query.duration { items.append(URLQueryItem(name: "duration", value: String(duration))) }
        var request = URLRequest(url: Self.baseURL.appending(path: "api/get").appending(queryItems: items))
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 10
        return request
    }

    public func lyrics(for query: LyricsQuery) async throws -> LyricsProviderResult {
        let request = request(for: query)
        return try await throttle.run {
            let (data, response) = try await transport.send(request)
            switch response.statusCode {
            case 200:
                guard response.value(forHTTPHeaderField: "Content-Type")?.lowercased().contains("json") == true,
                      let record = try? JSONDecoder().decode(Record.self, from: data)
                else { throw LyricsProviderError.unavailable }
                return .done(record.lyrics.map(LyricsProviderResult.found) ?? .notFound)
            case 404:
                return .done(.notFound)
            case 429, 503:
                let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? (response.statusCode == 429 ? 60 : 1)
                return .retryAfter(seconds)
            default:
                throw LyricsProviderError.unavailable
            }
        }
    }

    struct Record: Decodable {
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?

        /// Synced lyrics first, then plain; nil when the record has neither.
        var lyrics: Lyrics? {
            if instrumental == true { return Lyrics(lines: [], source: .lrclib, isInstrumental: true) }
            if let synced = syncedLyrics, case let parsed = LRCParser.parse(synced, source: .lrclib), parsed.isSynced {
                return parsed
            }
            if let plain = plainLyrics, case let parsed = LRCParser.parse(plain, source: .lrclib), !parsed.lines.isEmpty {
                return parsed
            }
            return nil
        }
    }
}

/// One request at a time, at least `interval` apart, and nothing at all while a provider
/// asked to wait (`Retry-After`, plus up to 30 % jitter). Waiting callers don't queue up
/// behind a long `Retry-After`: they fail at once with `.throttled`.
public actor ProviderThrottle {
    public enum Outcome<T: Sendable>: Sendable {
        case done(T)
        case retryAfter(Double)
    }

    private let interval: Duration
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private let jitter: @Sendable () -> Double
    private var lastStart: Date?
    private var blockedUntil: Date?
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(
        interval: Duration = .seconds(1),
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        jitter: @escaping @Sendable () -> Double = { Double.random(in: 0...0.3) }
    ) {
        self.interval = interval
        self.now = now
        self.sleep = sleep
        self.jitter = jitter
    }

    public func run<T: Sendable>(_ operation: @Sendable () async throws -> Outcome<T>) async throws -> T {
        await acquire()
        defer { release() }
        if let blockedUntil, now() < blockedUntil { throw LyricsProviderError.throttled(until: blockedUntil) }
        if let lastStart {
            let wait = interval.seconds - now().timeIntervalSince(lastStart)
            if wait > 0 { try await sleep(.milliseconds(Int(wait * 1_000))) }
        }
        lastStart = now()
        switch try await operation() {
        case .done(let value):
            return value
        case .retryAfter(let seconds):
            let until = now().addingTimeInterval(max(seconds, 1) * (1 + jitter()))
            blockedUntil = until
            throw LyricsProviderError.throttled(until: until)
        }
    }

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
    }

    /// Hands the turn to the next waiter (still busy), or frees it.
    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

extension Duration {
    var seconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
