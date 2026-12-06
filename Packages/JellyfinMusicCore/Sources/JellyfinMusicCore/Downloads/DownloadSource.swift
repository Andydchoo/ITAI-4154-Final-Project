import Foundation

/// One file to fetch for a song.
public struct DownloadRequest: Sendable {
    public let request: URLRequest
    /// The song's length the file must match (seconds), nil when unknown.
    public let expectedDuration: Double?
    /// Whether this is a server transcode (vs. the original file).
    public let isTranscode: Bool
    /// The quality actually requested (`original` falls back to AAC when not playable directly).
    public let quality: AudioQuality

    public init(request: URLRequest, expectedDuration: Double?, isTranscode: Bool, quality: AudioQuality) {
        self.request = request
        self.expectedDuration = expectedDuration
        self.isTranscode = isTranscode
        self.quality = quality
    }

    /// The size a transcode should have (it arrives without a `Content-Length`), from the
    /// song's length and the bit rate plus about 3 % container overhead; nil for originals.
    public var estimatedBytes: Int64? {
        guard isTranscode, let bitRate = quality.transcodeBitRate, let seconds = expectedDuration, seconds > 0 else { return nil }
        return Int64(seconds * Double(bitRate) / 8 * 1.03)
    }
}

/// Builds download requests for one verified, authenticated connection. Like
/// `StreamClient`, it holds the token in memory only; URLs never carry it.
public protocol DownloadSource: Sendable {
    var serverID: String { get }
    /// The audio file for `track` in `quality`. `forceTranscode` after an original failed
    /// verification.
    func audioRequest(for track: Track, quality: AudioQuality, forceTranscode: Bool) throws -> DownloadRequest
    /// The primary image of an album (or song), nil if it has none.
    func artworkRequest(itemID: String, tag: String?) throws -> URLRequest?
}

/// Where the download manager gets a source for the signed-in account.
@MainActor
public protocol DownloadSourceProvider: AnyObject {
    /// A source for `scope` on the current verified connection; throws when there is none.
    func downloadSource(for scope: LibraryScope) async throws -> any DownloadSource
}

/// Download requests on one verified alias (created only by `ServerAccounts`).
///
/// Endpoints (official SDK 3.3.0 `Paths`; outputs measured on Jellyfin 12.1.0, 2026-10-22):
/// - Original: `GET /Audio/{id}/stream?static=true` (the file as stored).
/// - Transcode: `GET /Audio/{id}/stream.m4a?audioCodec=aac&audioBitRate=…&playSessionId=…`,
///   one progressive MP4 file without `Content-Length`. Fetched completely, AVFoundation
///   opens it offline with the exact duration and seeks in it (probe: FLAC, MP3 and Ogg
///   sources). HLS (`/universal` with `transcodingProtocol=hls`, `.m3u8`) is never requested,
///   and a playlist response is rejected by the manager.
///
/// Favorites (a Smart Cache signal) come from the local store (`PersonalSync`).
struct JellyfinDownloadSource: DownloadSource {
    let api: JellyfinAPI
    let alias: ServerAlias
    let token: String
    let userID: String
    let serverID: String

    func audioRequest(for track: Track, quality: AudioQuality, forceTranscode: Bool) throws -> DownloadRequest {
        guard JellyfinID.isValid(track.id) else { throw ConnectionError.invalidResponse }
        let expected = track.duration?.timeInterval
        let bitRate: Int? = forceTranscode
            ? (quality.transcodeBitRate ?? AudioQuality.fallbackBitRate)
            : quality.transcodeBitRate ?? (DirectPlayPolicy.canPlayDirectly(container: track.container) ? nil : AudioQuality.fallbackBitRate)
        var request: URLRequest
        if let bitRate {
            request = try api.authorizedRequest(alias, path: "Audio/\(track.id)/stream.m4a", token: token)
            request.url?.append(queryItems: [
                URLQueryItem(name: "audioCodec", value: "aac"),
                URLQueryItem(name: "audioBitRate", value: String(bitRate)),
                URLQueryItem(name: "playSessionId", value: UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")),
            ])
        } else {
            request = try api.authorizedRequest(alias, path: "Audio/\(track.id)/stream", token: token)
            request.url?.append(queryItems: [URLQueryItem(name: "static", value: "true")])
        }
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let actual: AudioQuality = bitRate == nil ? .original : (bitRate == 128_000 ? .aac128 : .aac256)
        return DownloadRequest(request: request, expectedDuration: expected, isTranscode: bitRate != nil, quality: actual)
    }

    func artworkRequest(itemID: String, tag: String?) throws -> URLRequest? {
        guard let artwork = ArtworkRequest(serverID: serverID, itemID: itemID, tag: tag, size: .header) else { return nil }
        var request = try api.authorizedRequest(alias, path: "Items/\(artwork.itemID)/Images/Primary", token: token)
        request.url = artwork.url(on: alias.url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        return request
    }
}
