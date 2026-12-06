import JellyfinMusicCore
import os
import SwiftUI

enum AppTab: Hashable {
    case home, library, downloads, search
}

extension EnvironmentValues {
    /// Whether the Settings sheet is shown; set to true from "No Server" states.
    @Entry var isShowingSettings: Binding<Bool> = .constant(false)
    /// Opens library screens on the current tab (from Now Playing's `…` menu).
    @Entry var libraryNavigator = LibraryNavigator()
    /// Where the mini-players register as the source of Now Playing's zoom transition.
    @Entry var playerTransition: Namespace.ID?
    /// Room each screen leaves below its content for the mini-player (0 when none shows).
    @Entry var miniPlayerClearance: CGFloat = 0
}

extension View {
    /// Leaves room below the screen's content for the mini-player, as the screen's own
    /// bottom safe area: lists end, footers included, a little above it. Set per screen:
    /// an inset on the navigation stack didn't reach the lists, and content
    /// margins on the stack put the room between the last rows and their footer on iOS 18.5,
    /// leaving the footer under the mini-player.
    func clearsMiniPlayer() -> some View {
        modifier(MiniPlayerClearance())
    }
}

/// Whether the screen wants the tab's Settings button hidden.
private struct HidesSettingsButtonKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension View {
    /// Hides the tab's Settings button while `hidden` (a selection mode needs the bar for
    /// its own buttons).
    func hidesSettingsButton(_ hidden: Bool) -> some View {
        preference(key: HidesSettingsButtonKey.self, value: hidden)
    }
}

private struct MiniPlayerClearance: ViewModifier {
    @Environment(\.miniPlayerClearance) private var clearance

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: clearance)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Pushes library screens onto the selected tab's navigation stack, closing Now Playing.
struct LibraryNavigator {
    var openAlbum: @MainActor (String) -> Void = { _ in }
    var openArtist: @MainActor (Artist) -> Void = { _ in }
}

struct RootView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(AccountsModel.self) private var accounts
    @Environment(PreferencesModel.self) private var preferences
    @Environment(LyricsModel.self) private var lyrics
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Namespace private var playerTransition
    @State private var selection: AppTab = .home
    @State private var paths: [AppTab: NavigationPath] = [:]
    @State private var isShowingSettings = false
    /// Tabs whose screen asked for the Settings button to go (`hidesSettingsButton`).
    @State private var tabsHidingSettings: Set<AppTab> = []
    @State private var isShowingNowPlaying = false
    /// The mini-player's height (0 when nothing is queued).
    @State private var miniPlayerHeight: CGFloat = 0
    /// A widget link that belongs to another (or no signed-in) account.
    @State private var refusedLink: DeepLink.Resolution?

    private var reduceMotion: Bool { systemReduceMotion || preferences.preferences.reduceMotion }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Home", systemImage: "house.fill", value: .home) {
                tabContent(.home) { HomeView() }
            }
            Tab("Library", systemImage: "square.stack.fill", value: .library) {
                tabContent(.library) { LibraryView() }
            }
            Tab("Downloads", systemImage: "arrow.down.circle.fill", value: .downloads) {
                tabContent(.downloads) { DownloadsView() }
            }
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) {
                tabContent(.search) { SearchView() }
            }
        }
        .onAppear { Signposts.poi.emitEvent("Root appeared") }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView()
        }
        .sheet(isPresented: $isShowingNowPlaying) {
            NowPlayingView()
                // Larger text than this can't fit the player's fixed layout on an iPhone
                // (checked at AX5 on the iPhone 17e simulator); it stays readable at AX1.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(CornerRadius.nowPlayingSheet)
                .modifier(PlayerZoomTransition(enabled: !reduceMotion, sourceID: selection, namespace: playerTransition))
                .environment(\.reducesMotion, reduceMotion)
        }
        .environment(\.reducesMotion, reduceMotion)
        .environment(\.playerTransition, playerTransition)
        // Sheets, menus and alerts are their own presentations: the windows carry the
        // appearance and accent so all of them follow.
        .tint(preferences.preferences.accent.color ?? .accentColor)
        .onChange(of: preferences.preferences, initial: true) { _, preferences in
            AppearanceApplier.apply(preferences)
        }
        // The current song's lyrics (from the server; LRCLIB only if turned on and shown).
        .onChange(of: player.current?.track, initial: true) { _, track in
            lyrics.load(track)
        }
        .environment(\.isShowingSettings, $isShowingSettings)
        .environment(\.isShowingNowPlaying, $isShowingNowPlaying)
        .environment(\.libraryNavigator, LibraryNavigator(
            openAlbum: { id in open(AlbumRoute(albumID: id)) },
            openArtist: { artist in open(artist) }
        ))
        // The account's library, queue and connection state follow it in `AppSession`;
        // this view only shows them.
        // Widget taps (and any finmusic:// link): they only navigate.
        .onOpenURL { url in
            openLink(url)
        }
        .alert(refusedLink == .signedOut ? "Not Signed In" : "From Another Server", isPresented: isShowing($refusedLink)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(refusedLink == .signedOut
                 ? "Sign in to the server this widget shows to open it."
                 : "This widget shows music from another server or account. It updates when you play music here.")
        }
        .connectionBanner(reducesMotion: reduceMotion)
        // Said once, here, whichever screen shows the banner (Settings has its own).
        .onChange(of: accounts.addressChange) { _, change in
            guard let change else { return }
            AccessibilityNotification.Announcement(change.announcement).post()
        }
    }

    private func open(_ destination: some Hashable) {
        isShowingNowPlaying = false
        paths[selection, default: NavigationPath()].append(destination)
    }

    /// Opens a `finmusic://` link if it belongs to the signed-in account (see `DeepLink`).
    /// Unknown links are ignored.
    private func openLink(_ url: URL) {
        guard let link = DeepLink(url: url) else { return }
        let scope = library.activationKey.scope
        let resolution = link.resolve(signedIn: scope?.widgetID)
        switch resolution {
        case .open(.nowPlaying):
            isShowingSettings = false
            // At a cold launch the saved queue may still be loading.
            Task {
                await player.activate(scope: scope)
                if player.current != nil { isShowingNowPlaying = true }
            }
        case .open(.playlists):
            show(.library, [LibraryCategory.playlists])
        case .open(.favorites):
            show(.library, [LibraryCategory.playlists, SmartPlaylistKind.favorites])
        case .open(.playlist(let id, _)):
            show(.library, [LibraryCategory.playlists, PlaylistRoute(playlistID: id)])
        case .open(.album(let id, _)):
            show(.library, [AlbumRoute(albumID: id)])
        case .otherAccount, .signedOut:
            refusedLink = resolution
        }
    }

    /// Replaces a tab's screens with `destinations` and selects it.
    private func show(_ tab: AppTab, _ destinations: [any Hashable]) {
        isShowingSettings = false
        isShowingNowPlaying = false
        var path = NavigationPath()
        for destination in destinations {
            path.append(destination)
        }
        paths[tab] = path
        selection = tab
    }

    private func path(_ tab: AppTab) -> Binding<NavigationPath> {
        Binding(get: { paths[tab] ?? NavigationPath() }, set: { paths[tab] = $0 })
    }

    private func tabContent(_ tab: AppTab, @ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack(path: path(tab)) {
            content()
                .clearsMiniPlayer()
                .libraryDestinations()
                .toolbar {
                    if !tabsHidingSettings.contains(tab) {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Settings", systemImage: "gearshape") {
                                isShowingSettings = true
                            }
                            .accessibilityIdentifier("settingsButton")
                        }
                    }
                }
                .onPreferenceChange(HidesSettingsButtonKey.self) { hides in
                    if hides { tabsHidingSettings.insert(tab) } else { tabsHidingSettings.remove(tab) }
                }
        }
        // Each screen leaves this much room below its content (`clearsMiniPlayer`), with a
        // gap so the last row doesn't sit flush against the mini-player.
        .environment(\.miniPlayerClearance, miniPlayerHeight > 0 ? miniPlayerHeight + Spacing.large : 0)
        // On the stack, so pushed screens (album, playlist) keep the mini-player too.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerView(transitionID: tab)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { miniPlayerHeight = $0 }
        }
    }
}

/// Now Playing grows out of the mini-player's artwork (iOS 18 zoom transition); with Reduce
/// Motion it is the standard sheet.
private struct PlayerZoomTransition: ViewModifier {
    let enabled: Bool
    let sourceID: AppTab
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if enabled {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

#Preview {
    RootView()
        .environment(LibraryModel.preview())
        .environment(AccountsModel.preview())
        .environment(PlaybackCoordinator.preview())
        .environment(DownloadsModel.preview())
        .environment(PersonalModel.preview())
        .environment(PreferencesModel())
        .environment(ListDirections())
        .environment(LyricsModel.preview())
}
