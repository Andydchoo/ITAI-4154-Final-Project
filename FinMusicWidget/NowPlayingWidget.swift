import AppIntents
import JellyfinMusicShared
import SwiftUI
import UIKit
import WidgetKit

/// Home Screen: the current or last song with play/pause (medium: also previous and next).
/// Tapping opens Now Playing; the medium size also links to where it plays from and to
/// Favorite Songs.
struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.nowPlaying, provider: SnapshotProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Now Playing")
        .description("What's playing in FinMusic, with playback buttons.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        Group {
            switch entry.content {
            case .track(let track):
                if family == .systemMedium {
                    MediumTrackView(track: track, artwork: entry.artwork)
                } else {
                    SmallTrackView(track: track, artwork: entry.artwork)
                }
            case .nothingPlaying(let favorites):
                MessageView(symbol: "music.note", title: "Nothing Playing",
                            message: "Play something in FinMusic.", favorites: family == .systemMedium ? favorites : nil)
            case .notSetUp:
                MessageView(symbol: "music.note", title: "FinMusic", message: "Open FinMusic to show your music here.")
            case .locked:
                MessageView(symbol: "lock.fill", title: "FinMusic", message: "Unlock your iPhone to show your music.")
            case .needsUpdate:
                MessageView(symbol: "arrow.clockwise", title: "FinMusic", message: "Open FinMusic to update this widget.")
            }
        }
        .widgetURL(DeepLink.nowPlaying.url)
    }
}

// MARK: - Sizes

/// Text follows the user's text size up to this one; larger sizes would push it out of the
/// widget (checked by rendering both sizes at each text size).
let widgetTextSizes = DynamicTypeSize.xSmall ... .xxLarge

private struct SmallTrackView: View {
    let track: WidgetContent.Track
    let artwork: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                ArtworkView(url: artwork, size: 48)
                Spacer(minLength: 4)
                PlayPauseButton(playback: track.playback)
            }
            Spacer(minLength: 0)
            TrackText(track: track, titleFont: .headline)
        }
        .dynamicTypeSize(widgetTextSizes)
    }
}

/// The top line names where the song plays
/// from, with a list (playlist) or album icon, instead of NOW PLAYING / PAUSED (the
/// play/pause button shows that). Below: previous, play/pause and next, like iOS's own media
/// controls, and Favorite Songs. Long text is cut with "…" and never shrunk (widgets
/// can't scroll text).
private struct MediumTrackView: View {
    let track: WidgetContent.Track
    let artwork: URL?

    var body: some View {
        HStack(spacing: 14) {
            ArtworkView(url: artwork, size: 104)
            VStack(alignment: .leading, spacing: 2) {
                TrackText(track: track, titleFont: .title3.weight(.semibold), showsSource: true)
                ProgressBar(playback: track.playback)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    SkipButton(intent: PreviousSongIntent(), symbol: "backward.fill", label: "Previous Song")
                    PlayPauseButton(playback: track.playback, style: .plain)
                    SkipButton(intent: NextSongIntent(), symbol: "forward.fill", label: "Next Song")
                    Spacer(minLength: 0)
                    if let favorites = track.favorites {
                        Link(destination: favorites.url) {
                            Image(systemName: "heart.fill")
                                .font(.body)
                                .frame(width: 28, height: 40)
                                .accessibilityLabel("Favorite Songs")
                        }
                    }
                }
            }
        }
        .dynamicTypeSize(widgetTextSizes)
    }
}

// MARK: - Parts

/// Title, artist and, on top, what the song is doing (for a stale one, "Last Played"). With
/// `showsSource`, the top line is the album or playlist it plays from instead, when there is
/// one and the song isn't stale.
private struct TrackText: View {
    let track: WidgetContent.Track
    let titleFont: Font
    var showsSource = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsSource, !isStale, let from = track.playingFrom, let link = from.link {
                SourceLine(name: from.name, link: link)
            } else {
                Text(status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }
            Text(track.title)
                .font(titleFont)
                .lineLimit(2)
                .privacySensitive()
            Text(track.artist)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .privacySensitive()
        }
    }

    private var isStale: Bool {
        if case .lastPlayed = track.playback { true } else { false }
    }

    private var status: String {
        switch track.playback {
        case .playing: "Now Playing"
        case .paused: "Paused"
        case .lastPlayed: "Last Played"
        }
    }
}

/// "Playing from": the list icon with the playlist name, or an album icon with the album
/// title. Opens it in the app.
private struct SourceLine: View {
    let name: String?
    let link: DeepLink

    private var isPlaylist: Bool {
        if case .playlist = link { true } else { false }
    }

    var body: some View {
        Link(destination: link.url) {
            Label {
                Text(name ?? (isPlaylist ? "Playlist" : "Album"))
                    .lineLimit(1)
                    .privacySensitive()
            } icon: {
                Image(systemName: isPlaylist ? "music.note.list" : "square.stack")
            }
            .labelStyle(SourceLabelStyle())
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .accessibilityLabel("Playing from \(name ?? (isPlaylist ? "a playlist" : "an album"))")
    }
}

/// Icon and name close together, the name cut with "…" when long.
private struct SourceLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

private struct ProgressBar: View {
    let playback: WidgetContent.Playback

    var body: some View {
        switch playback {
        case .playing(let start, let end?) where end > start:
            // Moves by itself, without reloads.
            ProgressView(timerInterval: start...end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .progressViewStyle(.linear)
        case .paused(let elapsed, let duration?) where duration > 0:
            ProgressView(value: min(elapsed, duration), total: duration)
                .progressViewStyle(.linear)
        default:
            EmptyView()
        }
    }
}

/// Plays or pauses in the app's process (`TogglePlaybackIntent` is an
/// `AudioPlaybackIntent`); the widget itself never plays anything. The small widget shows it
/// on a circle; the medium one as a plain glyph between previous and next.
private struct PlayPauseButton: View {
    enum Style { case circle, plain }

    let playback: WidgetContent.Playback
    var style = Style.circle

    private var isPlaying: Bool {
        if case .playing = playback { true } else { false }
    }

    var body: some View {
        Button(intent: TogglePlaybackIntent()) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(style == .plain ? .title2 : .title3)
                .frame(width: 40, height: 40)
                .background(style == .circle ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: Circle())
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

/// Previous or next song, run in the app's process like play/pause. Next at the end of the
/// queue does nothing, as in the app.
private struct SkipButton<Intent: AudioPlaybackIntent>: View {
    let intent: Intent
    let symbol: String
    let label: String

    var body: some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The thumbnail the app wrote, or a note on a colored square.
struct ArtworkView: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        Group {
            if let url, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(.fill.secondary)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.35))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct MessageView: View {
    let symbol: String
    let title: String
    let message: String
    var favorites: DeepLink?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
            Spacer(minLength: 0)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let favorites {
                Link(destination: favorites.url) {
                    Label("Favorite Songs", systemImage: "heart.fill")
                        .font(.caption.weight(.medium))
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(widgetTextSizes)
    }
}
