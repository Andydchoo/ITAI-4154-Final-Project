import JellyfinMusicCore
import SwiftUI

struct HomeView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PersonalModel.self) private var personal
    @State private var recentlyAdded: [Album] = []
    @State private var home = HomeContent()

    var body: some View {
        LibraryStateView {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.large) {
                    VStack(alignment: .leading, spacing: Spacing.xSmall) {
                        SampleLibraryNotice()
                        LibrarySyncStatus()
                    }
                    .padding(.horizontal)

                    HomeShuffleButtons()

                    if !home.hasHistory {
                        Text("Recently Played, Heavy Rotation and recommendations appear here once you've listened to some music.")
                            .font(.footnote)
                            .foregroundStyle(Palette.secondaryText)
                            .padding(.horizontal)
                    }
                    SongShelf(title: "Recently Played", tracks: home.recentlyPlayed, identifier: "homeRecentlyPlayed")
                    SmartPlaylistShelf(playlists: home.smartPlaylists)
                    AlbumShelf(title: "Heavy Rotation", albums: home.heavyRotation)
                    AlbumShelf(title: "Recently Added", albums: recentlyAdded, seeAll: LibraryCategory.recentlyAdded)
                    if !home.favorites.isEmpty {
                        FavoriteSongsSection(tracks: home.favorites, total: home.favoriteCount)
                    }
                    SongShelf(title: "Recommended for You", tracks: home.recommended, identifier: "homeRecommended")
                }
                .padding(.vertical)
            }
            .refreshable { await library.refresh() }
        }
        .navigationTitle("Home")
        .task(id: library.revision) {
            recentlyAdded = await library.recentlyAdded(limit: 20)
        }
        // Listening, favorites: personal changes, which library screens don't re-query for.
        .task(id: [library.revision, personal.revision]) {
            home = await personal.home()
        }
    }
}

/// A titled horizontal row of albums; hidden when empty.
private struct AlbumShelf: View {
    let title: String
    let albums: [Album]
    var seeAll: LibraryCategory?

    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.small) {
                ShelfHeader(title: title, destination: seeAll)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Spacing.medium) {
                        ForEach(albums) { album in
                            NavigationLink(value: album) {
                                AlbumTile(album: album)
                                    .homeShelfTileWidth()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, HomeLayout.margin)
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}

struct ShelfHeader<Destination: Hashable>: View {
    let title: String
    let destination: Destination?

    var body: some View {
        Group {
            if let destination {
                NavigationLink(value: destination) {
                    HStack(spacing: Spacing.xSmall) {
                        Text(title)
                            .font(.title2.bold())
                        Image(systemName: "chevron.right")
                            .font(.headline)
                            .foregroundStyle(Palette.secondaryText)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text(title)
                    .font(.title2.bold())
            }
        }
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal)
    }
}

/// The newest favorites as song rows, with a link to all of them.
private struct FavoriteSongsSection: View {
    let tracks: [Track]
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            ShelfHeader(title: "Favorite Songs", destination: total > tracks.count ? SmartPlaylistKind.favorites : nil)
            VStack(spacing: 0) {
                ForEach(tracks.prefix(5).indices, id: \.self) { index in
                    PlayableTrackRow(tracks: tracks, index: index, leading: .artwork,
                                     source: QueueSource(kind: .playlist, name: SmartPlaylistKind.favorites.title))
                        .padding(.vertical, Spacing.xSmall)
                    if index < min(tracks.count, 5) - 1 {
                        Divider()
                    }
                }
            }
            .padding(.horizontal)
        }
    }
}

/// Smart Playlists made on this iPhone, marked as such.
private struct SmartPlaylistShelf: View {
    let playlists: [HomeContent.SmartPlaylistSummary]

    var body: some View {
        let shown = playlists.filter { $0.count > 0 }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.small) {
                ShelfHeader<SmartPlaylistKind>(title: "Smart Playlists", destination: nil)
                Text("Made on this iPhone from your listening; not saved to your server.")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
                    .padding(.horizontal)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Spacing.medium) {
                        ForEach(shown) { summary in
                            NavigationLink(value: summary.kind) {
                                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                                    ArtworkPlaceholder(id: summary.kind.rawValue, systemImage: summary.kind.systemImage)
                                    Text(summary.kind.title)
                                        .font(.subheadline)
                                        .adaptiveLineLimit()
                                    Text("^[\(summary.count) song](inflect: true)")
                                        .font(.subheadline)
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                .homeShelfTileWidth()
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .combine)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, HomeLayout.margin)
                }
                .scrollIndicators(.hidden)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("homeSmartPlaylists")
            }
        }
    }
}

#Preview {
    NavigationStack { HomeView().libraryDestinations() }
        .environment(LibraryModel.preview())
        .environment(AccountsModel.preview())
        .environment(PersonalModel.preview())
        .environment(DownloadsModel.preview())
        .environment(PlaybackCoordinator.preview())
}
