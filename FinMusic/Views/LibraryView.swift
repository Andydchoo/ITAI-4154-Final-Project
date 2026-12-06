import JellyfinMusicCore
import SwiftUI

enum LibraryCategory: String, CaseIterable, Identifiable, Hashable {
    case artists = "Artists"
    case albums = "Albums"
    case songs = "Songs"
    case playlists = "Playlists"
    case genres = "Genres"
    case recentlyAdded = "Recently Added"

    var id: Self { self }

    var systemImage: String {
        switch self {
        case .artists: "music.microphone"
        case .albums: "square.stack"
        case .songs: "music.note"
        case .playlists: "music.note.list"
        case .genres: "guitars"
        case .recentlyAdded: "clock"
        }
    }

    func count(in counts: LibraryCounts) -> Int? {
        switch self {
        case .artists: counts.artists
        case .albums: counts.albums
        case .songs: counts.songs
        case .playlists: counts.playlists
        case .genres: counts.genres
        case .recentlyAdded: nil
        }
    }
}

/// Opens an album known only by ID (e.g. from a song).
struct AlbumRoute: Hashable {
    let albumID: String
}

extension View {
    /// Every library screen can be pushed from every tab; each leaves room for the mini-player.
    func libraryDestinations() -> some View {
        navigationDestination(for: LibraryCategory.self) { category in
            Group {
                switch category {
                case .artists: ArtistListView()
                case .albums: AlbumListView()
                case .songs: SongListView()
                case .playlists: PlaylistListView()
                case .genres: GenreListView()
                case .recentlyAdded: RecentlyAddedView()
                }
            }
            .clearsMiniPlayer()
        }
        .navigationDestination(for: Album.self) { AlbumDetailView(albumID: $0.id, initial: $0).clearsMiniPlayer() }
        .navigationDestination(for: AlbumRoute.self) { AlbumDetailView(albumID: $0.albumID, initial: nil).clearsMiniPlayer() }
        .navigationDestination(for: Artist.self) { ArtistDetailView(artist: $0).clearsMiniPlayer() }
        .navigationDestination(for: Playlist.self) { PlaylistDetailView(playlist: $0).clearsMiniPlayer() }
        .navigationDestination(for: PlaylistRoute.self) { PlaylistRouteView(route: $0).clearsMiniPlayer() }
        .navigationDestination(for: SmartPlaylistKind.self) { SmartPlaylistView(kind: $0).clearsMiniPlayer() }
        .navigationDestination(for: Genre.self) { GenreDetailView(genre: $0).clearsMiniPlayer() }
    }
}

struct LibraryView: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        LibraryStateView {
            List {
                Section {
                    ForEach(LibraryCategory.allCases) { category in
                        NavigationLink(value: category) {
                            LabeledContent {
                                if let count = category.count(in: library.counts) {
                                    Text(count, format: .number)
                                }
                            } label: {
                                Label(category.rawValue, systemImage: category.systemImage)
                            }
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.small) {
                        LibrarySyncStatus()
                        SampleLibraryNotice()
                    }
                }
                .themedRows()
            }
            .refreshable { await library.refresh() }
        }
        .navigationTitle("Library")
    }
}

// MARK: - Artists

struct ArtistListView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(ListDirections.self) private var directions
    /// The artists in the chosen direction; `PagedList.show` decides between a reload in place
    /// (the library changed) and starting over (the other direction).
    @State private var list = PagedList<Artist>()

    private struct Load: Equatable {
        var revision: Int
        var direction: ListDirection
    }

    var body: some View {
        let direction = directions.artists
        List {
            ForEach(list.items) { artist in
                NavigationLink(value: artist) {
                    ItemRow(artist.name) { artist.artworkView }
                }
                .task { await list.loadMore(ifNeededAfter: artist) }
            }
            .themedRows()
        }
        // The other direction starts at the top.
        .id(list.key)
        .themedBackground()
        .overlay { if list.key != nil, list.items.isEmpty { EmptyListView(title: "No Artists", systemImage: "music.microphone") } }
        .refreshable { await library.refresh() }
        .navigationTitle("Artists")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NameSortMenu(direction: Binding(
                    get: { directions.artists },
                    set: { directions.artists = $0 }
                ), accessibilityLabel: "Sort Artists", identifier: "artistSortMenu")
            }
        }
        .task(id: Load(revision: library.revision, direction: direction)) {
            await list.show(direction) { [library] in await library.artists(offset: $0, limit: $1, direction: direction) }
        }
    }
}

struct ArtistDetailView: View {
    @Environment(LibraryModel.self) private var library
    let artist: Artist
    @State private var albums: [Album]?

    var body: some View {
        AlbumGrid(albums: albums ?? [])
            .overlay { if albums?.isEmpty == true { EmptyListView(title: "No Albums", systemImage: "square.stack") } }
            .navigationTitle(artist.name)
            .task(id: library.revision) { albums = await library.albums(byArtist: artist.id) }
    }
}

// MARK: - Albums

struct AlbumListView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(ListDirections.self) private var directions
    /// The albums in the chosen direction, as `ArtistListView` keeps its artists.
    @State private var list = PagedList<Album>()

    private struct Load: Equatable {
        var revision: Int
        var direction: ListDirection
    }

    var body: some View {
        let direction = directions.albums
        AlbumGrid(albums: list.items) { album in
            await list.loadMore(ifNeededAfter: album)
        }
        // The other direction starts at the top.
        .id(list.key)
        .overlay { if list.key != nil, list.items.isEmpty { EmptyListView(title: "No Albums", systemImage: "square.stack") } }
        .refreshable { await library.refresh() }
        .navigationTitle("Albums")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NameSortMenu(direction: Binding(
                    get: { directions.albums },
                    set: { directions.albums = $0 }
                ), accessibilityLabel: "Sort Albums", identifier: "albumSortMenu")
            }
        }
        .task(id: Load(revision: library.revision, direction: direction)) {
            await list.show(direction) { [library] in await library.albums(offset: $0, limit: $1, direction: direction) }
        }
    }
}

/// Library › Artists, Albums and Playlists: A to Z or Z to A. The choice is kept for each
/// list while the app runs (`ListDirections`), not saved: every launch starts A to Z. Built like `SongSortMenu`;
/// VoiceOver reads the direction after the control's name ("Sort Artists, A to Z").
struct NameSortMenu: View {
    @Binding var direction: ListDirection
    /// The control's name for VoiceOver, e.g. "Sort Artists"; the direction follows it.
    let accessibilityLabel: String
    let identifier: String

    var body: some View {
        Menu {
            Picker("Direction", selection: $direction) {
                Label("A to Z", systemImage: "arrow.up").tag(ListDirection.ascending)
                Label("Z to A", systemImage: "arrow.down").tag(ListDirection.descending)
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        // The menu marks the current direction with a checkmark. VoiceOver hears it in the
        // label ("Sort Artists, A to Z"): a toolbar menu's accessibility value isn't passed on
        // (the UI tests of 2026-11-28 read it as empty).
        .accessibilityLabel("\(accessibilityLabel), \(direction == .ascending ? "A to Z" : "Z to A")")
        .accessibilityIdentifier(identifier)
    }
}

struct RecentlyAddedView: View {
    @Environment(LibraryModel.self) private var library
    @State private var albums: [Album]?

    var body: some View {
        AlbumGrid(albums: albums ?? [])
            .overlay { if albums?.isEmpty == true { EmptyListView(title: "Nothing Added Yet", systemImage: "clock") } }
            .refreshable { await library.refresh() }
            .navigationTitle("Recently Added")
            .task(id: library.revision) { albums = await library.recentlyAdded(limit: 100) }
    }
}

struct AlbumGrid: View {
    @Environment(PreferencesModel.self) private var preferences
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let albums: [Album]

    /// The chosen size; at accessibility text sizes tiles are wide enough for their names
    /// (one column on most iPhones).
    private var minimumTileWidth: CGFloat {
        let chosen = preferences.preferences.artworkSize.minimumTileWidth
        return dynamicTypeSize.isAccessibilitySize ? max(chosen, 300) : chosen
    }
    var onAppear: (Album) async -> Void = { _ in }

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: minimumTileWidth), spacing: Spacing.medium)],
                spacing: Spacing.large
            ) {
                ForEach(albums) { album in
                    NavigationLink(value: album) {
                        AlbumTile(album: album)
                    }
                    .buttonStyle(.plain)
                    .task { await onAppear(album) }
                }
            }
            .padding()
        }
        .themedBackground()
    }
}

struct AlbumTile: View {
    let album: Album

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            album.artworkView()
            Text(album.title)
                .font(.subheadline)
                .adaptiveLineLimit()
            Text(album.artistName)
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
                .adaptiveLineLimit()
        }
        // Tappable over its whole frame (plain-style links hit-test only what is drawn).
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct AlbumDetailView: View {
    @Environment(LibraryModel.self) private var library
    let albumID: String
    let initial: Album?
    @State private var album: Album?
    @State private var songs: [Track]?

    private var shown: Album? { album ?? initial }

    var body: some View {
        List {
            Section {
                VStack(spacing: Spacing.small) {
                    ArtworkImage(item: ArtworkItem(itemID: albumID, tag: shown?.imageTag), cornerRadius: CornerRadius.artworkLarge,
                                 label: "Album artwork")
                        .frame(width: ArtworkSize.header)
                        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                    Text(shown?.title ?? "Unknown Album")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    if let shown {
                        Text(shown.artistName)
                            .foregroundStyle(.tint)
                    }
                    if let year = shown?.year {
                        Text(String(year))
                            .font(.footnote)
                            .foregroundStyle(Palette.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .accessibilityElement(children: .combine)
                PlayShuffleButtons(tracks: songs ?? [], source: .album(id: albumID, title: shown?.title))
                    .listRowBackground(Color.clear)
            }

            Section {
                let songs = songs ?? []
                ForEach(songs.indices, id: \.self) { index in
                    PlayableTrackRow(tracks: songs, index: index, leading: .number,
                                     source: .album(id: albumID, title: shown?.title))
                }
            } footer: {
                if songs?.isEmpty == true {
                    Text("No songs from this album are in your library.")
                }
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle(shown?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                DownloadButton(collection: DownloadCollection(kind: .album, itemID: albumID))
            }
        }
        .task(id: library.revision) {
            album = await library.album(id: albumID)
            songs = await library.songs(inAlbum: albumID)
        }
    }
}

// MARK: - Songs

/// "Shuffle All" of Library › Songs and of Home: the whole library (up to a limit that keeps
/// the saved queue small), in title order, played in a Smart Shuffle order.
@MainActor
enum ShuffleAll {
    static func play(library: LibraryModel, player: PlaybackCoordinator) async {
        let all = await library.songs(offset: 0, limit: PlaybackCoordinator.shuffleLimit)
        player.playShuffled(all, from: .songs)
    }
}

struct SongListView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(PreferencesModel.self) private var preferences
    /// The songs in the chosen order; `PagedList.show` decides between a reload in place (the
    /// library changed) and starting over (another order).
    @State private var list = PagedList<Track>()

    private struct Load: Equatable {
        var revision: Int
        var order: SongOrder
    }

    var body: some View {
        let order = preferences.preferences.songOrder
        List {
            let items = list.items
            ForEach(items.indices, id: \.self) { index in
                // Plays the songs loaded so far, from this one.
                PlayableTrackRow(tracks: items, index: index, leading: .artwork, source: .songs)
                    .task { await list.loadMore(ifNeededAfter: items[index]) }
            }
            .themedRows()
        }
        // A new order starts at the top.
        .id(list.key)
        .themedBackground()
        .overlay { if list.key != nil, list.items.isEmpty { EmptyListView(title: "No Songs", systemImage: "music.note") } }
        .refreshable { await library.refresh() }
        .navigationTitle("Songs")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                SongSortMenu(order: Binding(
                    get: { preferences.preferences.songOrder },
                    set: { preferences.preferences.songOrder = $0 }
                ))
                Button("Shuffle All", systemImage: "shuffle") {
                    Task { await ShuffleAll.play(library: library, player: player) }
                }
                .disabled(list.items.isEmpty)
                .accessibilityIdentifier("shuffleAll")
            }
        }
        .task(id: Load(revision: library.revision, order: order)) {
            await list.show(order) { [library] in await library.songs(offset: $0, limit: $1, order: order) }
        }
    }
}

/// Library › Songs: sort by a field, ascending or descending. The choice
/// is kept in the preferences, so Songs opens in it next time.
private struct SongSortMenu: View {
    @Binding var order: SongOrder

    var body: some View {
        Menu {
            Picker("Sort By", selection: Binding(
                get: { order.field },
                // Each field starts in its usual direction (Date Added: newest first).
                set: { order = .by($0) }
            )) {
                ForEach(SongOrder.Field.allCases) { field in
                    Text(field.label).tag(field)
                }
            }
            Picker("Direction", selection: $order.ascending) {
                Label("Ascending", systemImage: "arrow.up").tag(true)
                Label("Descending", systemImage: "arrow.down").tag(false)
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        // The menu marks the current field and direction with checkmarks.
        .accessibilityLabel("Sort Songs")
        .accessibilityIdentifier("songSortMenu")
    }
}

struct TrackRow: View {
    enum Leading { case number, artwork }

    @Environment(PersonalModel.self) private var personal: PersonalModel?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let track: Track
    let leading: Leading
    var isCurrent = false
    /// A third line, e.g. why a search result matched.
    var detail: String?

    var body: some View {
        // At accessibility text sizes the marks and the duration go under the title, which
        // then gets the row's whole width.
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xSmall))
            : AnyLayout(HStackLayout(spacing: Spacing.medium))
        layout {
            HStack(spacing: Spacing.medium) {
                leadingView
                titles
            }
            // No spacer here: the title takes the free width (with one, the two halves shared
            // it, and titles were cut short beside an empty gap).
            HStack(spacing: Spacing.medium) {
                trailing
            }
        }
        // With a number instead of a cover the row is as tall as one with a cover.
        .frame(minHeight: ArtworkSize.row)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("trackRow")
    }

    @ViewBuilder private var leadingView: some View {
            switch leading {
            case .number:
                Text(track.trackNumber.map(String.init) ?? "–")
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondaryText)
                    .frame(minWidth: 24, alignment: .trailing)
            case .artwork:
                TrackArtwork(track: track)
                    .frame(width: ArtworkSize.row)
            }
    }

    private var titles: some View {
            VStack(alignment: .leading) {
                Text(track.title)
                    .adaptiveLineLimit()
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Text(track.artistName)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondaryText)
                    .adaptiveLineLimit()
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Palette.secondaryText)
                        .adaptiveLineLimit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var trailing: some View {
            if personal?.isFavorite(track.id) == true {
                Image(systemName: "heart.fill")
                    .font(.caption)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Favorite")
            }
            if isCurrent {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Now Playing")
            }
            SongDownloadMark(trackID: track.id)
            if let duration = track.duration {
                DurationLabel(duration: duration)
            }
    }
}

/// A song's length, right-aligned in a column as wide as "00:00", so the marks before it line
/// up whether a song is 4:12 or 13:13.
struct DurationLabel: View {
    let duration: Duration

    var body: some View {
        ZStack(alignment: .trailing) {
            Text(verbatim: "00:00")
                .hidden()
                .accessibilityHidden(true)
            // Minutes and seconds only, even past an hour, so the column stays as wide as "00:00".
            Text(duration.formatted(.time(pattern: .minuteSecond)))
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(Palette.secondaryText)
        .fixedSize()
    }
}

// MARK: - Genres

struct GenreListView: View {
    @Environment(LibraryModel.self) private var library
    @State private var genres: [Genre]?

    var body: some View {
        List(genres ?? []) { genre in
            NavigationLink(value: genre) {
                LabeledContent(genre.name) {
                    Text("^[\(genre.albumCount) album](inflect: true)")
                }
            }
            .themedRows()
        }
        .themedBackground()
        .overlay { if genres?.isEmpty == true { EmptyListView(title: "No Genres", systemImage: "guitars") } }
        .refreshable { await library.refresh() }
        .navigationTitle("Genres")
        .task(id: library.revision) { genres = await library.genres() }
    }
}

struct GenreDetailView: View {
    @Environment(LibraryModel.self) private var library
    let genre: Genre
    @State private var albums: [Album]?

    var body: some View {
        AlbumGrid(albums: albums ?? [])
            .overlay { if albums?.isEmpty == true { EmptyListView(title: "No Albums", systemImage: "square.stack") } }
            .navigationTitle(genre.name)
            .task(id: library.revision) { albums = await library.albums(inGenre: genre.id) }
    }
}

/// Empty state for one list, after it has loaded.
struct EmptyListView: View {
    let title: String
    let systemImage: String

    var body: some View {
        ContentUnavailableView(title, systemImage: systemImage)
    }
}

#Preview {
    NavigationStack { LibraryView().libraryDestinations() }
        .environment(LibraryModel.preview())
        .environment(AccountsModel.preview())
        .environment(DownloadsModel.preview())
}
