import Foundation
import JellyfinMusicCore
import os

/// The playback coordinator on FinMusic's own engine (`OwnPlayerEngine`), streaming from the
/// signed-in account (or the fixture tones with `-FinMusicMockLibrary`). Queue and position are
/// saved per account under Application Support (a temporary folder for fixtures, kept across
/// launches unless `-FinMusicResetPlayback` is given, so UI tests can check a relaunch).
enum PlaybackFactory {
    static let resetArgument = LaunchOptions.resetPlaybackArgument
    static let normalizationKey = PreferencesModel.normalizationKey

    /// For the app tests; the app parses its options once (`LaunchOptions.current`).
    static func make(arguments: [String], accounts: AccountsModel) -> PlaybackSystem {
        make(options: LaunchOptions(arguments: arguments), accounts: accounts)
    }

    static func make(options: LaunchOptions, accounts: AccountsModel) -> PlaybackSystem {
        let sources: any PlaybackSourceProvider
        let store: PlaybackStateStore?
        if let behavior = options.mockLibrary {
            sources = SampleLibrarySource(behavior: behavior)
            store = PlaybackStateStore(baseDirectory: options.sampleDirectory("Playback", keptAcrossLaunches: true))
        } else {
            sources = accounts
            do {
                store = try PlaybackStateStore.applicationSupport()
            } catch {
                Logger.finMusic("playback")
                    .error("No Application Support directory: \(Redactor.describe(error), privacy: .public)")
                store = nil
            }
        }
        // The system is made last (it needs the coordinator); the engine asks it for the audio
        // session through this link, set once it exists. Weak: the app holds the system, and the
        // engine never keeps it alive.
        let link = PlaybackSystemLink()
        let engine = OwnPlayerEngine(
            cacheFolder: ownEngineFolder(options: options),
            activateSession: { [link] in await link.system?.activateSessionForEngine() ?? false }
        )
        let coordinator = PlaybackCoordinator(
            engine: engine, sources: sources, store: store,
            normalizationEnabled: PreferencesModel.normalizationEnabled(in: .standard)
        )
        // Playback events of the real library, kept for problems that only show up now and
        // then (`PlaybackEventLog`: numbers and states only, two files of 100 KB at most).
        if !options.usesSampleLibrary, let base = try? ArtworkCache.base() {
            let log = PlaybackEventLog(directory: base)
            coordinator.eventLog = log
            engine.eventLog = log
            // Everything of the process before this line is gone: its connections and the
            // engine's transfers. (Phase 30: the iPhone's log didn't show restarts.)
            log.record("app launched")
        }
        let artwork = ArtworkStore(coordinator: coordinator, cacheBase: CachesFactory.base(options: options),
                                   limit: DownloadSettings().artworkCacheLimit)
        let system = PlaybackSystem(coordinator: coordinator, artwork: artwork, widgets: WidgetFactory.publisher(artwork: artwork))
        link.system = system
        return system
    }

    /// FinMusic's own engine's cache (C7): a fixed name under the app's Caches base, nothing from
    /// the server in it. The engine empties it when it is made. Readable with the screen locked
    /// (until the first unlock), as each cache file in it is, so a song goes on in the background.
    private static func ownEngineFolder(options: LaunchOptions) -> URL {
        let folder = CachesFactory.base(options: options).appending(path: "OwnEngine", directoryHint: .isDirectory)
        let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
        try? FileManager.default.setAttributes(attributes, ofItemAtPath: folder.path(percentEncoded: false))
        return folder
    }
}

/// The playback system for the engine, which is made before it (`PlaybackFactory.make`).
@MainActor
final class PlaybackSystemLink {
    weak var system: PlaybackSystem?
}
