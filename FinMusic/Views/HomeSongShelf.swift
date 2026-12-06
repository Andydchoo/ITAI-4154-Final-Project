import JellyfinMusicCore
import SwiftUI

/// Home's layout numbers shared by the pill row and the shelves.
enum HomeLayout {
    /// The margin at the start of a row and of its header (the standard 16 pt of an iPhone).
    static let margin: CGFloat = 16
}

/// A row of small pills at the top of Home: "Shuffle All" and, once this iPhone holds songs,
/// "Shuffle Downloaded". The row scrolls sideways, edge to edge, so more pills can be added;
/// a pill is as wide as its text and never wraps (at accessibility text sizes the row simply
/// stays one row and scrolls).
struct HomeShuffleButtons: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(DownloadsModel.self) private var downloads: DownloadsModel?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.small) {
                HomePill("Shuffle All", systemImage: "shuffle", identifier: "homeShuffleAll",
                         hint: "Plays every song in your library in a shuffled order") {
                    Task { await ShuffleAll.play(library: library, player: player) }
                }
                if let downloads, downloads.snapshot.hasSongsToShuffle {
                    HomePill("Shuffle Downloaded", systemImage: "arrow.down.circle", identifier: "homeShuffleDownloaded",
                             hint: "Plays every song on this iPhone in a shuffled order, without a connection") {
                        // Own downloads and Smart Cache songs, read when the button is pressed.
                        player.playShuffled(downloads.snapshot.songsToShuffle(limit: PlaybackCoordinator.shuffleLimit),
                                            from: .downloads("Downloaded Songs"))
                    }
                }
            }
            .padding(.horizontal, HomeLayout.margin)
        }
        .scrollIndicators(.hidden)
        // One element for the row, which holds the pills (as the shelves do).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("homeShuffleRow")
    }
}

/// One pill of `HomeShuffleButtons`: the icon and the title on one line.
private struct HomePill: View {
    let title: LocalizedStringKey
    let systemImage: String
    let identifier: String
    let hint: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String, identifier: String, hint: LocalizedStringKey,
         action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.identifier = identifier
        self.hint = hint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(HomePillStyle())
        .accessibilityHint(hint)
        .accessibilityIdentifier(identifier)
    }
}

/// A capsule in the accent color's tint, about 35 pt high at the standard text size and
/// taller as the text grows. Its tap area is at least 44 pt high.
private struct HomePillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.tint)
            .padding(.horizontal, Spacing.medium)
            .padding(.vertical, 7)
            .frame(minHeight: 35)
            .background(.tint.opacity(0.15), in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
    }
}

extension View {
    /// The width of a tile on one of Home's shelves, from the width of the shelf's row: two
    /// whole tiles and half of the third show, counting the margin at the row's start and the
    /// gaps. (3.5 across was tried on the iPhone and was too small; a fixed 150 pt before
    /// that was a little too big.)
    func homeShelfTileWidth() -> some View {
        modifier(HomeShelfTileWidth())
    }
}

private struct HomeShelfTileWidth: ViewModifier {
    func body(content: Content) -> some View {
        let visible: CGFloat = 2.5
        let whole = visible.rounded(.down)
        // The container is the shelf's scroll view; the margin is padding inside it, so its
        // whole width is `length`.
        content.containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in
            max(0, (length - HomeLayout.margin - whole * Spacing.medium) / visible)
        }
    }
}

/// A titled horizontal row of song tiles; hidden when empty. A tap plays the song and the
/// shelf's other songs follow, as in a playlist.
struct SongShelf: View {
    let title: String
    let tracks: [Track]
    /// For UI tests: the row of tiles.
    let identifier: String

    var body: some View {
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.small) {
                ShelfHeader<SmartPlaylistKind>(title: title, destination: nil)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Spacing.medium) {
                        // By the song, so a tile keeps its cover when the shelf changes (a song is
                        // on a shelf once); a tap plays the shelf from the tile's own position.
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, _ in
                            SongTile(tracks: tracks, index: index, source: QueueSource(kind: .playlist, name: title))
                        }
                    }
                    .padding(.horizontal, HomeLayout.margin)
                }
                .scrollIndicators(.hidden)
                // One element for the row, which holds the tiles (the app's own precedent).
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(identifier)
            }
        }
    }
}

/// A song on a shelf: the cover, the title, the artist. One button for VoiceOver, with
/// the usual song menu on a long press.
struct SongTile: View {
    @Environment(PlaybackCoordinator.self) private var player
    let tracks: [Track]
    let index: Int
    let source: QueueSource

    var body: some View {
        let track = tracks[index]
        Button {
            player.play(tracks, startAt: index, from: source)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                TrackArtwork(track: track)
                Text(track.title)
                    .font(.subheadline)
                    .adaptiveLineLimit()
                Text(track.artistName)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondaryText)
                    .adaptiveLineLimit()
            }
            .homeShelfTileWidth()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(track.title), \(track.artistName)")
        .accessibilityIdentifier("homeSongTile")
        .songContextMenu(for: track)
    }
}
