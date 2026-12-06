import JellyfinMusicCore
import SwiftUI

/// As-you-type search of the saved library: songs, albums, artists and playlists,
/// with typo tolerance, album artist, composer and genre matches, saved lyrics, a Top Hit and
/// suggestions from recent searches. No filters (not chosen).
struct SearchView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(LyricsModel.self) private var lyrics
    @State private var query = ""
    @State private var results = LibrarySearchResults()
    @State private var resultsQuery = ""

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Up to iOS 18 the field is always shown: with the default placement the navigation bar
    /// hid it once the content was scrolled, and after Cancel it stayed hidden (iOS 18.5, on
    /// the iPhone). From iOS 26 the system places the field of a search tab itself.
    private static var fieldPlacement: SearchFieldPlacement {
        if #available(iOS 26.0, *) { .automatic } else { .navigationBarDrawer(displayMode: .always) }
    }
    /// LRCLIB lyrics count only while that setting is on, as in Now Playing.
    private var includeProviderLyrics: Bool { lyrics.isProviderEnabled && lyrics.hasProvider }

    var body: some View {
        LibraryStateView {
            Group {
                let suggestions = library.suggestions(for: trimmed)
                if trimmed.isEmpty {
                    RecentSearchesList(query: $query)
                } else if results.isEmpty && suggestions.isEmpty && resultsQuery == trimmed {
                    ContentUnavailableView.search(text: trimmed)
                } else {
                    SearchResultsList(results: results, query: resultsQuery, suggestions: suggestions,
                                      onSuggestion: { query = $0.text }) {
                        Task { await library.addRecentSearch(trimmed) }
                    }
                }
            }
            .searchable(text: $query, placement: Self.fieldPlacement, prompt: "Songs, Albums, Artists, Lyrics")
            .onSubmit(of: .search) {
                Task { await library.addRecentSearch(trimmed) }
            }
        }
        .navigationTitle("Search")
        // Each keystroke cancels the previous query; measured per keystroke at 50,000 songs
        // in docs/ARCHITECTURE.md.
        .task(id: SearchKey(text: trimmed, revision: library.revision, includeProviderLyrics: includeProviderLyrics)) {
            let text = trimmed
            let found = text.isEmpty
                ? LibrarySearchResults() : await library.search(text, includeProviderLyrics: includeProviderLyrics)
            guard !Task.isCancelled else { return }
            results = found
            resultsQuery = text
        }
    }

    private struct SearchKey: Hashable {
        let text: String
        let revision: Int
        let includeProviderLyrics: Bool
    }
}

private struct RecentSearchesList: View {
    @Environment(LibraryModel.self) private var library
    @Binding var query: String

    var body: some View {
        if library.recentSearches.isEmpty {
            ContentUnavailableView(
                "Search Your Library",
                systemImage: "magnifyingglass",
                description: Text("Find songs, albums, artists and lyrics.")
            )
        } else {
            List {
                Section {
                    ForEach(library.recentSearches) { search in
                        Button {
                            query = search.text
                        } label: {
                            Label(search.text, systemImage: "clock.arrow.circlepath")
                                .foregroundStyle(.primary)
                        }
                        .accessibilityIdentifier("recentSearch")
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                Task { await library.deleteRecentSearch(search) }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Recent Searches")
                        Spacer()
                        Button("Clear") {
                            Task { await library.clearRecentSearches() }
                        }
                        .font(.subheadline)
                        .textCase(nil)
                        .accessibilityIdentifier("clearRecentSearches")
                    }
                }
                .themedRows()
            }
        }
    }
}

private struct SearchResultsList: View {
    let results: LibrarySearchResults
    /// The search text these results are for.
    let query: String
    /// Recent searches that start with what is typed.
    let suggestions: [RecentSearch]
    let onSuggestion: (RecentSearch) -> Void
    /// Called when a result is opened, to remember the search.
    let onOpen: () -> Void

    var body: some View {
        List {
            if !suggestions.isEmpty {
                Section {
                    ForEach(suggestions) { suggestion in
                        Button {
                            onSuggestion(suggestion)
                        } label: {
                            Label(suggestion.text, systemImage: "clock.arrow.circlepath")
                                .foregroundStyle(.primary)
                        }
                        .accessibilityIdentifier("searchSuggestion")
                        .accessibilityHint("Searches for this again")
                    }
                }
                .themedRows()
            }
            if let corrected = results.correctedText {
                Section {
                    Text("Showing results for “\(corrected)”")
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                        .accessibilityIdentifier("correctedSearch")
                }
                .themedRows()
            }
            if let topHit = results.topHit {
                Section("Top Hit") {
                    TopHitRow(hit: topHit, query: query)
                        .simultaneousGesture(TapGesture().onEnded(onOpen))
                }
                .themedRows()
            }
            if !results.songs.isEmpty {
                Section("Songs") {
                    ForEach(results.songs) { track in
                        PlayableTrackRow(tracks: [track], index: 0, leading: .artwork, source: .search(query),
                                         detail: results.reasons[track.id]?.label)
                            .simultaneousGesture(TapGesture().onEnded(onOpen))
                    }
                }
                .themedRows()
            }
            if !results.albums.isEmpty {
                Section("Albums") {
                    ForEach(results.albums) { album in
                        NavigationLink(value: album) {
                            ItemRow(album.title, subtitle: album.artistName, detail: results.reasons[album.id]?.label) {
                                album.artworkView()
                            }
                        }
                        .simultaneousGesture(TapGesture().onEnded(onOpen))
                    }
                }
                .themedRows()
            }
            if !results.artists.isEmpty {
                Section("Artists") {
                    ForEach(results.artists) { artist in
                        NavigationLink(value: artist) {
                            ItemRow(artist.name) { artist.artworkView }
                        }
                        .simultaneousGesture(TapGesture().onEnded(onOpen))
                    }
                }
                .themedRows()
            }
            if !results.playlists.isEmpty {
                Section("Playlists") {
                    ForEach(results.playlists) { playlist in
                        NavigationLink(value: playlist) {
                            PlaylistRow(playlist: playlist)
                        }
                        .simultaneousGesture(TapGesture().onEnded(onOpen))
                    }
                }
                .themedRows()
            }
            if !results.lyrics.isEmpty {
                Section("Lyrics") {
                    ForEach(results.lyrics) { match in
                        PlayableTrackRow(tracks: [match.track], index: 0, leading: .artwork, source: .search(query),
                                         detail: "Lyrics: “\(match.line)”")
                            .simultaneousGesture(TapGesture().onEnded(onOpen))
                    }
                }
                .themedRows()
            }
        }
    }
}

/// The best result, larger than the rows below. A song plays; anything else opens.
private struct TopHitRow: View {
    @Environment(PlaybackCoordinator.self) private var player
    let hit: TopHit
    let query: String

    var body: some View {
        switch hit {
        case .song(let track):
            Button {
                player.play([track], startAt: 0, from: .search(query))
            } label: {
                content(TrackArtwork(track: track), title: track.title, subtitle: "Song · \(track.artistName)")
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("topHit")
        case .album(let album):
            NavigationLink(value: album) {
                content(album.artworkView(), title: album.title, subtitle: "Album · \(album.artistName)")
            }
            .accessibilityIdentifier("topHit")
        case .artist(let artist):
            NavigationLink(value: artist) {
                content(artist.artworkView, title: artist.name, subtitle: "Artist")
            }
            .accessibilityIdentifier("topHit")
        case .playlist(let playlist):
            NavigationLink(value: playlist) {
                content(playlist.artworkView, title: playlist.name, subtitle: "Playlist")
            }
            .accessibilityIdentifier("topHit")
        }
    }

    private func content(_ artwork: some View, title: String, subtitle: String) -> some View {
        ItemRow(title, subtitle: subtitle, artworkWidth: ArtworkSize.topHit, prominent: true) { artwork }
    }
}

#Preview {
    NavigationStack { SearchView().libraryDestinations() }
        .environment(LibraryModel.preview())
        .environment(AccountsModel.preview())
        .environment(LyricsModel.preview())
}
