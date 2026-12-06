import Foundation
import JellyfinMusicCore

/// The current song's lyrics: the server first (through playback's connection), then, only
/// if the user turned it on, LRCLIB. LRCLIB needs a contact in its User-Agent: the build
/// setting `FINMUSIC_PROVIDER_CONTACT` (Info.plist `FinMusicProviderContact`, from the
/// gitignored Config/Local.xcconfig). Without one, no provider exists and Settings says so.
enum LyricsFactory {
    static func cache(options: LaunchOptions) -> LyricsCache? {
        LyricsCache(base: CachesFactory.base(options: options))
    }

    static var providerContact: String? {
        let value = (Bundle.main.object(forInfoDictionaryKey: "FinMusicProviderContact") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty || value.hasPrefix("$(") ? nil : value
    }

    static func make(playback: PlaybackSystem, cache: LyricsCache?, preferences: PreferencesModel) -> LyricsModel {
        let coordinator = playback.coordinator
        let provider = providerContact.map { contact in
            LRCLIBClient(transport: URLSessionTransport(), appVersion: AppInfo.version ?? "0", contact: contact)
        }
        return LyricsModel(
            serverLyrics: { [coordinator] track in try await coordinator.fetchLyrics(for: track) },
            serverID: { [coordinator] in coordinator.scope?.serverID },
            provider: provider,
            cache: cache,
            isProviderEnabled: preferences.preferences.lyricsProviderEnabled,
            isOnline: { [playback] in playback.networkAccess != .offline }
        )
    }
}
