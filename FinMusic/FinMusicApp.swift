import JellyfinMusicCore
import os
import SwiftUI

@main
struct FinMusicApp: App {
    @State private var library: LibraryModel
    @State private var accounts: AccountsModel
    @State private var playback: PlaybackSystem
    @State private var downloads: DownloadsModel
    @State private var personal: PersonalModel
    @State private var preferences: PreferencesModel
    /// Library › Artists, Albums and Playlists: A to Z at every launch, kept while the app runs.
    @State private var listDirections = ListDirections()
    @State private var lyrics: LyricsModel
    @State private var diagnostics: DiagnosticsModel
    /// Start-up for every scene: the account, its library and queue, and the connection state.
    private let session: AppSession
    private let downloadTransport: URLSessionDownloadTransport?

    init() {
        let signposter = Signposts.poi
        let launch = signposter.beginInterval("App init")
        defer { signposter.endInterval("App init", launch) }
        let options = LaunchOptions.current
        let accounts = signposter.withIntervalSignpost("Accounts") { AccountsFactory.make(options: options) }
        let library = signposter.withIntervalSignpost("Library") { LibraryFactory.make(options: options, accounts: accounts) }
        let playback = signposter.withIntervalSignpost("Playback") { PlaybackFactory.make(options: options, accounts: accounts) }
        let (downloads, transport) = signposter.withIntervalSignpost("Downloads") {
            DownloadsFactory.make(options: options, accounts: accounts)
        }
        let personal = PersonalFactory.make(options: options, accounts: accounts)
        let preferences = PreferencesFactory.make(options: options)
        // Autoplay of similar songs: the coordinator starts with the saved switch (before a
        // restored queue can ask for a batch), and follows it from Settings and from Up Next.
        playback.coordinator.autoplayEnabled = preferences.autoplayEnabled
        preferences.onAutoplayChange = { [playback] enabled in playback.coordinator.autoplayEnabled = enabled }
        let lyricsCache = LyricsFactory.cache(options: options)
        let lyrics = LyricsFactory.make(playback: playback, cache: lyricsCache, preferences: preferences)
        let diagnostics = DiagnosticsFactory.make(options: options, playbackLog: playback.coordinator.eventLog)
        #if DEBUG
        DiagnosticsFactory.crashIfRequested(options: options)
        #endif
        accounts.onServerRemoved = { [library, playback, downloads] serverID in
            await library.deleteData(forServer: serverID)
            await playback.coordinator.deleteData(forServer: serverID)
            await downloads.deleteData(forServer: serverID)
            await playback.artwork.deleteData(forServer: serverID)
            await lyricsCache?.deleteData(forServer: serverID)
        }
        Self.connect(downloads, personal: personal, library: library, playback: playback, accounts: accounts,
                     sampleListens: options.seedsSampleListens ? SampleListens() : nil)
        WidgetFactory.connectPlaybackButtons(playback: playback, library: library)
        let session = AppSession(accounts: accounts, library: library, player: playback.coordinator,
                                 downloads: downloads, personal: personal)
        // Save the queue and position before iOS may suspend or end the app: whenever a scene
        // (the iPhone window, later CarPlay) goes inactive or to the background.
        session.saveQueue(on: [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification])
        // And when a scene comes forward again, perhaps after a suspension: a converted song's
        // transfer that died meanwhile is ended by the engine, and a chosen server address that
        // gave way is tried again.
        session.resumeConnections(on: [UIScene.didActivateNotification])
        // Search finds saved lyrics: those saved before, once per library, then each answer
        // as it is saved.
        library.savedLyrics = { [lyricsCache] serverID in await lyricsCache?.savedLyrics(serverID: serverID) ?? [] }
        lyrics.onSaved = { [library] serverID, entry in
            Task { await library.indexLyrics(entry, serverID: serverID) }
        }
        preferences.onChange = { [lyrics] preferences in
            lyrics.isProviderEnabled = preferences.lyricsProviderEnabled
            AppearanceApplier.apply(preferences)
        }
        _library = State(initialValue: library)
        _accounts = State(initialValue: accounts)
        _playback = State(initialValue: playback)
        _downloads = State(initialValue: downloads)
        _personal = State(initialValue: personal)
        _preferences = State(initialValue: preferences)
        _lyrics = State(initialValue: lyrics)
        _diagnostics = State(initialValue: diagnostics)
        self.session = session
        downloadTransport = transport
    }

    /// Downloads and personal data (history, favorites, playlist edits) share the library's
    /// database; downloads feed the player local files. The player's listens go to the
    /// history, which also feeds Smart Cache and Smart Shuffle; the network type picks the
    /// streaming quality. A network change makes the account check the server's addresses again.
    private static func connect(_ downloads: DownloadsModel, personal: PersonalModel, library: LibraryModel,
                                playback: PlaybackSystem, accounts: AccountsModel, sampleListens: SampleListens?) {
        let coordinator = playback.coordinator
        library.onStoreChange = { [downloads, personal] store in
            downloads.attach(store)
            personal.attach(store)
        }
        library.onSyncCompleted = { [downloads, personal] in
            downloads.libraryDidSync()
            personal.libraryDidSync()
            sampleListens?.seed(into: personal)
        }
        library.onReload = { [personal] in
            Task { await personal.reload() }
        }
        coordinator.localFiles = downloads
        playback.artwork.pinnedArtwork = { [downloads] itemID, scope in downloads.localArtwork(itemID: itemID, in: scope) }
        playback.artwork.setLimit(downloads.settings.artworkCacheLimit)
        coordinator.onListen = { [personal] event in personal.record(event) }
        coordinator.recentTrackIDs = { [personal] in personal.recentTrackIDs }
        // Autoplay of similar songs (Phase 38): the library's rule plus the server's Instant Mix for the
        // account the request is for, and the downloads when there is no network. The switch
        // (Settings, Up Next) is `PreferencesModel.autoplayEnabled`, passed on in `init`.
        let autoplay = AutoplayPicker(sources: AutoplayPicker.Sources(
            reader: { [library] scope in library.reader(for: scope) },
            mixClient: { [accounts] scope in try await accounts.instantMixClient(for: scope) },
            downloadedTrackIDs: { [downloads] scope in downloads.downloadedTrackIDs(in: scope) }
        ))
        coordinator.autoplayProvider = { request in await autoplay.batch(for: request) }
        personal.onListenRecorded = { [downloads] event in downloads.listenRecorded(event) }
        personal.onFavoritesChanged = { [downloads] in downloads.favoritesChanged() }
        // A created or deleted playlist: downloaded playlists follow (like after a sync).
        personal.onPlaylistsChanged = { [downloads] in downloads.libraryDidSync() }
        coordinator.onLocalPlay = { [downloads] trackID in downloads.markPlayed(trackID) }
        func applyQuality() {
            coordinator.streamQuality = downloads.settings.streamingQuality(onExpensiveNetwork: playback.networkAccess == .metered)
        }
        playback.onNetworkChange = { [downloads, personal] access in
            downloads.setNetwork(access)
            personal.setNetworkAvailable(access != .offline)
            applyQuality()
        }
        downloads.onSettingsChange = { settings in
            applyQuality()
            playback.artwork.setLimit(settings.artworkCacheLimit)
        }
        playback.onPathChange = { [accounts] in
            Task { await accounts.networkChanged() }
        }
        applyQuality()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(accounts)
                .environment(playback.coordinator)
                .environment(downloads)
                .environment(personal)
                .environment(preferences)
                .environment(listDirections)
                .environment(lyrics)
                .environment(diagnostics)
                .environment(\.artworkStore, playback.artwork)
                // Each scene starts the session when it appears; the first call does the work.
                .task { await session.start() }
        }
        // iOS relaunches the app when background downloads finish; the session (created at
        // launch) moves the files to staging, and the account's manager commits them.
        .backgroundTask(.urlSession(DownloadsFactory.backgroundSessionIdentifier)) { [downloadTransport] in
            await downloadTransport?.backgroundEventsDelivered()
        }
    }
}
