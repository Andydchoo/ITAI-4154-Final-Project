import AppIntents
import JellyfinMusicShared
import SwiftUI
import WidgetKit

/// Lock Screen: the song (rectangular, inline) and a play/pause button (circular). Text is
/// `privacySensitive`, so iOS hides it when the user turned off Lock Screen widget data.
struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.lockScreen, provider: SnapshotProvider()) { entry in
            LockScreenWidgetView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("FinMusic")
        .description("The song in FinMusic, or play and pause.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct LockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    private var track: WidgetContent.Track? {
        if case .track(let track) = entry.content { track } else { nil }
    }

    private var isPlaying: Bool {
        if case .playing = track?.playback { true } else { false }
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                circular
            case .accessoryInline:
                inline
            default:
                rectangular
            }
        }
        .widgetURL(DeepLink.nowPlaying.url)
    }

    @ViewBuilder
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if track != nil {
                Button(intent: TogglePlaybackIntent()) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .widgetAccentable()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
            } else {
                Image(systemName: "music.note")
                    .font(.title2)
                    .widgetAccentable()
                    .accessibilityLabel("FinMusic")
            }
        }
    }

    private var inline: some View {
        Group {
            if let track {
                Label {
                    Text("\(track.title) · \(track.artist)").privacySensitive()
                } icon: {
                    Image(systemName: isPlaying ? "play.fill" : "music.note")
                }
            } else {
                Label("FinMusic", systemImage: "music.note")
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(caption, systemImage: isPlaying ? "waveform" : "music.note")
                .font(.caption2.weight(.semibold))
                .widgetAccentable()
            if let track {
                Text(track.title)
                    .font(.headline)
                    .lineLimit(1)
                    .privacySensitive()
                Text(track.artist)
                    .font(.caption)
                    .lineLimit(1)
                    .privacySensitive()
            } else {
                Text(message)
                    .font(.caption)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var caption: String {
        switch track?.playback {
        case .playing: "Now Playing"
        case .paused: "Paused"
        case .lastPlayed: "Last Played"
        case nil: "FinMusic"
        }
    }

    private var message: String {
        switch entry.content {
        case .locked: "Unlock to show your music."
        case .needsUpdate: "Open FinMusic to update."
        case .nothingPlaying: "Nothing playing."
        default: "Open FinMusic."
        }
    }
}
