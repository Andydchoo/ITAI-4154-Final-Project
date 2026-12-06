import Foundation

/// How a song reaches the player.
public enum StreamDelivery: Equatable, Sendable {
    /// The original file, byte-range seekable.
    case direct
    /// A server transcode starting at `startSeconds`. Not byte-seekable: seeking requests a
    /// new transcode from the new position.
    case transcode(startSeconds: Double)
    /// A file on this device (fixtures and downloads).
    case local

    public var isSeekableInPlace: Bool {
        if case .transcode = self { false } else { true }
    }

    /// Where the stream's time zero is within the song.
    public var startOffset: Double {
        if case .transcode(let start) = self { start } else { 0 }
    }
}

/// Everything the player needs to open one song. The URL carries no token: the token is
/// only in `headers`, which the engine's fetchers send with each of their requests. Neither is
/// ever persisted, and only `redactedURL` may be logged.
public struct StreamSource: Equatable, Sendable {
    public let trackID: String
    public let url: URL
    public let headers: [String: String]
    public let delivery: StreamDelivery
    /// The AAC bit rate of a transcode, nil otherwise.
    public let bitRate: Int?
    /// The library's container of the file this source delivers, lowercased (e.g. "flac"), so the
    /// engine can choose its reader by format. Set for a direct original only; nil for a
    /// transcode (the server's output is AAC whatever the original is), a local file and when
    /// the library doesn't say.
    public let container: String?

    public init(trackID: String, url: URL, headers: [String: String] = [:], delivery: StreamDelivery, bitRate: Int? = nil,
                container: String? = nil) {
        self.trackID = trackID
        self.url = url
        self.headers = headers
        self.delivery = delivery
        self.bitRate = bitRate
        self.container = container.flatMap { $0.isEmpty ? nil : $0.lowercased() }
    }

    public var redactedURL: String { Redactor.redact(url) }
}

/// Builds stream sources for one verified, authenticated connection (or for local files).
public protocol StreamClient: Sendable {
    /// The server this client streams from; nil for local sources.
    var serverID: String? { get }
    /// The kind of address it streams through (local network, Tailscale, internet), for the
    /// playback log; nil when it has none (fixtures).
    var route: NetworkRoute? { get }
    /// `forceTranscode` is set after the direct file failed to open as audio.
    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource
    /// The same in a quality: `aac256`/`aac128` always transcode at that bit rate (e.g. on
    /// cellular); `original` behaves like the method above.
    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool, quality: AudioQuality) throws -> StreamSource
    /// The song's (album's) primary image, nil if it has none.
    func artwork(for track: Track, size: ArtworkRequest.Size) async throws -> Data?
    /// Any item's primary image (album, artist, playlist), nil if it has none or the request
    /// is for another server.
    func artwork(_ request: ArtworkRequest) async throws -> Data?
    /// The song's lyrics from the server; nil when it has none (404). Throws when the
    /// server can't be asked.
    func lyrics(for track: Track) async throws -> Lyrics?
}

extension StreamClient {
    public var route: NetworkRoute? { nil }
    public func artwork(for track: Track, size: ArtworkRequest.Size) async throws -> Data? { nil }
    public func artwork(_ request: ArtworkRequest) async throws -> Data? { nil }
    public func lyrics(for track: Track) async throws -> Lyrics? { nil }

    /// Clients without quality choices (fixtures, tests) ignore it.
    public func source(for track: Track, startAt seconds: Double, forceTranscode: Bool, quality: AudioQuality) throws -> StreamSource {
        try source(for: track, startAt: seconds, forceTranscode: forceTranscode)
    }
}

/// Downloaded files the player can use instead of the server.
@MainActor
public protocol LocalFileResolver: AnyObject {
    /// A complete, verified download of the song in `scope` that exists on disk right now.
    func localFile(for trackID: String, in scope: LibraryScope) -> URL?
    /// Artwork stored with a pinned download of the song's album, if any.
    func localArtwork(for track: Track, in scope: LibraryScope) -> URL?
}

/// Which originals are asked for as they are (the rest as the server's conversion). Decided by
/// the container the library stores (the codec would need `Fields=MediaStreams`, which more
/// than doubles the sync payload). Whether such an original plays is the own engine's readers'
/// call (`EngineReaderKind.forContainer` reads exactly these containers): one they refuse
/// fails as `.unsupportedFormat` and is retried as a transcode.
///
/// The list was chosen in Phase 04 for Apple's player (verified on Jellyfin 12.1.0 with
/// AVFoundation on macOS 27, 2026-10-21: flac, mp3, m4a (AAC), mov (AAC), wav (PCM) loaded with
/// the right duration; Ogg (Vorbis, Opus) reported durations off by seconds to hours, so it is
/// transcoded; the other entries were containers AVFoundation documents, NOT VERIFIED then).
public enum DirectPlayPolicy {
    public static let containers: Set<String> = [
        "flac", "mp3", "m4a", "m4b", "mp4", "mov", "aac", "wav", "aif", "aiff", "caf",
    ]

    /// Unknown containers are transcoded; songs without one are tried directly. A word that is a
    /// comma list is read by its parts (`ContainerWord`): one that names the MP4 family plays
    /// directly.
    public static func canPlayDirectly(container: String?) -> Bool {
        guard let word = ContainerWord.canonical(container) else { return true }
        return containers.contains(word)
    }
}

/// Stream URLs on one verified alias. Created only by `ServerAccounts` for an alias that
/// passed the `ServerId` check; every URL comes from `JellyfinAPI.authorizedRequest`, so the
/// transport policy applies to streams too.
///
/// Endpoints (official SDK 3.3.0 `Paths`, behavior verified on Jellyfin 12.1.0, 2026-10-21):
/// - Direct: `GET /Audio/{id}/stream?static=true` (206 with byte ranges for every format).
/// - Transcode: `GET /Audio/{id}/stream.aac?audioCodec=aac&audioBitRate=256000&playSessionId=…[&startTimeTicks=…]`,
///   progressive ADTS AAC (the own engine's ADTS reader), which honors `startTimeTicks`. Every
///   transcode request gets a new `playSessionId`: the server keys transcode jobs by song,
///   device and play session, not start time, so without it a second request for the same
///   song (a seek, a retry, repeat one) was served the earlier job's output from 0:00
///   (measured on 12.1.0, 2026-10-21). The HLS
///   transcode (`/universal` with `transcodingProtocol=hls`) is not used: its child playlists
///   and segments need authentication that AVFoundation doesn't forward (fails with -1008).
struct JellyfinStreamClient: StreamClient {
    let api: JellyfinAPI
    let alias: ServerAlias
    let token: String
    let serverIdentifier: String

    static let transcodeBitRate = 256_000

    var serverID: String? { serverIdentifier }
    var route: NetworkRoute? { alias.route }

    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
        try source(for: track, startAt: seconds, forceTranscode: forceTranscode, quality: .original)
    }

    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool, quality: AudioQuality) throws -> StreamSource {
        guard JellyfinID.isValid(track.id) else { throw ConnectionError.invalidResponse }
        let direct = !forceTranscode && quality.transcodeBitRate == nil && DirectPlayPolicy.canPlayDirectly(container: track.container)
        var request: URLRequest
        let delivery: StreamDelivery
        if direct {
            request = try api.authorizedRequest(alias, path: "Audio/\(track.id)/stream", token: token)
            request.url?.append(queryItems: [URLQueryItem(name: "static", value: "true")])
            delivery = .direct
        } else {
            let start = max(seconds.isFinite ? seconds : 0, 0)
            request = try api.authorizedRequest(alias, path: "Audio/\(track.id)/stream.aac", token: token)
            var query = [
                URLQueryItem(name: "audioCodec", value: "aac"),
                URLQueryItem(name: "audioBitRate", value: String(quality.transcodeBitRate ?? Self.transcodeBitRate)),
                URLQueryItem(name: "playSessionId", value: UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")),
            ]
            if start > 0 {
                query.append(URLQueryItem(name: "startTimeTicks", value: String(Int64(start * 10_000_000))))
            }
            request.url?.append(queryItems: query)
            delivery = .transcode(startSeconds: start)
        }
        guard let url = request.url, let authorization = request.value(forHTTPHeaderField: "Authorization") else {
            throw ConnectionError.invalidResponse
        }
        return StreamSource(trackID: track.id, url: url, headers: ["Authorization": authorization], delivery: delivery,
                            bitRate: direct ? nil : (quality.transcodeBitRate ?? Self.transcodeBitRate),
                            container: direct ? track.container : nil)
    }

    /// `GET /Items/{album or song}/Images/Primary` (the artwork contract in `Storage/Artwork.swift`) on the
    /// verified alias, through the app's transport (no redirects, redacted logging).
    func artwork(for track: Track, size: ArtworkRequest.Size) async throws -> Data? {
        guard let artwork = ArtworkRequest(serverID: serverIdentifier, itemID: track.albumID ?? track.id, tag: track.imageTag, size: size)
        else { return nil }
        return try await self.artwork(artwork)
    }

    func artwork(_ artwork: ArtworkRequest) async throws -> Data? {
        guard artwork.serverID == JellyfinID.normalize(serverIdentifier) else { return nil }
        var request = try api.authorizedRequest(alias, path: "Items/\(artwork.itemID)/Images/Primary", token: token)
        request.url = artwork.url(on: alias.url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await api.transport.send(request)
        guard response.statusCode == 200, !data.isEmpty else { return nil }
        return data
    }

    /// `GET /Audio/{id}/Lyrics` (SDK 3.3.0 `GetLyrics`; v12.1: any signed-in user, 404 when
    /// the song has no lyrics, verified live 2026-10-23).
    func lyrics(for track: Track) async throws -> Lyrics? {
        guard JellyfinID.isValid(track.id) else { return nil }
        var request = try api.authorizedRequest(alias, path: "Audio/\(track.id)/Lyrics", token: token)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await api.transport.send(request)
        switch response.statusCode {
        case 200: return ServerLyrics.decode(data)
        case 404: return nil
        case 401: throw ConnectionError.sessionExpired
        default: throw ConnectionError.serverError(response.statusCode)
        }
    }
}
