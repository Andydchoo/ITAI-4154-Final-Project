import JellyfinMusicCore
import SwiftUI

/// Now Playing's lyrics: synced lines follow the song (the current one highlighted and kept
/// in view, tap a line to play from there), plain lyrics scroll freely, and the states where
/// there are none say why.
struct LyricsPanel: View {
    @Environment(LyricsModel.self) private var lyrics
    @Environment(PreferencesModel.self) private var preferences

    var body: some View {
        Group {
            switch lyrics.state {
            case .idle:
                Color.clear
            case .loading, .searchable, .searching:
                VStack(spacing: Spacing.medium) {
                    ProgressView()
                    Text(lyrics.state == .searching ? "Looking on LRCLIB…" : "Loading lyrics…")
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            case .lyrics(let found):
                if found.isInstrumental {
                    LyricsMessage(title: "Instrumental", systemImage: "music.note", text: "This song has no words.")
                } else if found.isSynced {
                    SyncedLyricsView(lyrics: found)
                } else {
                    PlainLyricsView(lyrics: found)
                }
            case .none:
                LyricsMessage(title: "No Lyrics", systemImage: "quote.bubble",
                              text: noneHint)
            case .offline:
                LyricsMessage(title: "Lyrics Unavailable Offline", systemImage: "wifi.slash",
                              text: "Lyrics for this song aren't saved on this iPhone. They load when your server can be reached.",
                              retry: lyrics.retry)
            case .providerUnavailable:
                LyricsMessage(title: "Couldn't Reach LRCLIB", systemImage: "exclamationmark.icloud",
                              text: "Try again in a moment.", retry: lyrics.retry)
            }
        }
        .onAppear { lyrics.isVisible = true }
        .onDisappear { lyrics.isVisible = false }
    }

    private var noneHint: String {
        if preferences.preferences.lyricsProviderEnabled {
            return "Neither your server nor LRCLIB has lyrics for this song."
        }
        if lyrics.hasProvider {
            return "Your server has no lyrics for this song. You can look up missing lyrics on LRCLIB in Settings › Lyrics."
        }
        return "Your server has no lyrics for this song."
    }
}

private struct LyricsMessage: View {
    let title: String
    let systemImage: String
    let text: String
    var retry: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(text)
        } actions: {
            if let retry {
                Button("Try Again", action: retry)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Where the lyrics came from, under them; LRCLIB results always say so.
private struct LyricsFooter: View {
    let lyrics: Lyrics

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !lyrics.isSynced {
                Text("These lyrics aren't synced to the song.")
            }
            if lyrics.source == .lrclib {
                Text("Lyrics from LRCLIB (lrclib.net)")
            }
        }
        .font(.footnote)
        .foregroundStyle(Palette.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Spacing.large)
    }
}

/// The same with Reduce Motion: the word sweep, the current line's scale-up and the scrolling
/// (a deliberate choice).
struct SyncedLyricsView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(PreferencesModel.self) private var preferences
    let lyrics: Lyrics
    /// Following pauses while the user scrolls, and for a few seconds after.
    @State private var userScrolledAt: Date?
    @State private var shownIndex: Int?
    /// Drops the tap of a touch that scrolled the lyrics (after a hold, a drag still ends as
    /// the line's tap).
    @State private var taps = LyricTapGuard()

    private static let followPause: TimeInterval = 3

    var body: some View {
        let current = LyricsTimeline.index(at: player.elapsed, in: lyrics.lines)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.large) {
                    ForEach(lyrics.lines) { line in
                        let state = state(of: line.id, current: current)
                        let words = state == .current && preferences.preferences.lyricsWordHighlight
                            ? LyricsTimeline.words(of: line.id, in: lyrics.lines) : []
                        LyricLineButton(line: line, state: state, words: words) {
                            guard taps.allowsTap(at: .now) else { return }
                            if let time = line.time { player.seek(to: time) }
                            userScrolledAt = nil
                        }
                        .id(line.id)
                    }
                    LyricsFooter(lyrics: lyrics)
                }
                .padding(.vertical, 120)
            }
            .scrollIndicators(.hidden)
            .mask {
                // Lines fade out at the top and bottom edges instead of being cut off.
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                       .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .onScrollPhaseChange { _, phase in
                taps.scrollChanged(isDragging: phase == .interacting, at: .now)
                if phase == .interacting || phase == .decelerating { userScrolledAt = .now }
            }
            .onChange(of: current, initial: true) { _, index in
                guard index != shownIndex else { return }
                shownIndex = index
                guard let index, userScrolledAt.map({ Date.now.timeIntervalSince($0) > Self.followPause }) ?? true else { return }
                withAnimation(.smooth(duration: 0.5)) { proxy.scrollTo(index, anchor: UnitPoint(x: 0, y: 0.3)) }
            }
        }
        .accessibilityIdentifier("syncedLyrics")
    }

    private func state(of id: Int, current: Int?) -> LyricLineButton.State {
        guard let current else { return .upcoming }
        return id == current ? .current : (id < current ? .past : .upcoming)
    }
}

private struct LyricLineButton: View {
    enum State { case past, current, upcoming }
    let line: Lyrics.Line
    let state: State
    /// The current line's words, to light up as they're sung; empty shows the line at once.
    let words: [LyricsTimeline.TimedWord]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if words.isEmpty {
                    Text(line.text.isEmpty ? "♪" : line.text)
                } else {
                    SungLineText(words: words)
                }
            }
            .font(.title2.weight(.bold))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(state == .current ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(state == .past ? 0.35 : 0.5)))
            .scaleEffect(state == .current ? 1.03 : 1, anchor: .leading)
            .animation(.smooth(duration: 0.35), value: state)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(line.text.isEmpty ? "Instrumental break" : line.text)
        .accessibilityValue(state == .current ? "Now" : "")
        .accessibilityHint(line.time.map { "Plays from \(PlaybackProgress.format($0))" } ?? "")
        .accessibilityAddTraits(state == .current ? .isSelected : [])
    }
}

/// The current line, lit word by word: each word sweeps from dim to full as it's sung, at
/// 30 fps while playing, with the time from `LyricsClock`, also with Reduce Motion.
/// Only lyrics with word timings get here; lines timed as a whole light up at once.
private struct SungLineText: View {
    @Environment(PlaybackCoordinator.self) private var player
    let words: [LyricsTimeline.TimedWord]
    @State private var clock = LyricsClock(elapsed: 0, reportedAt: .distantPast)

    private var isPlaying: Bool { player.status == .playing }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying)) { context in
            let time = isPlaying ? clock.time(at: context.date, isPlaying: true) : player.elapsed
            text.textRenderer(WordSweep(progress: words.map { $0.progress(at: time) }))
        }
        .onChange(of: player.elapsed, initial: true) { _, elapsed in clock = LyricsClock(elapsed: elapsed, reportedAt: .now) }
    }

    private var text: Text {
        words.enumerated().reduce(Text(verbatim: "")) { line, word in
            Text("\(line)\(Text(verbatim: word.element.text).customAttribute(WordIndex(index: word.offset)))")
        }
    }
}

private nonisolated struct WordIndex: TextAttribute {
    let index: Int
}

/// Draws unsung words dim (like upcoming lines) and sung ones full, with a soft edge moving
/// through the word being sung. Nonisolated: SwiftUI may draw text off the main thread
/// (measured: main-actor code here trapped in `swift_task_checkIsolated`).
private nonisolated struct WordSweep: TextRenderer {
    let progress: [Double]
    static let unsungOpacity = 0.5
    static let feather: CGFloat = 12

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                let sung = run[WordIndex.self].map { $0.index < progress.count ? progress[$0.index] : 0 } ?? 1
                if sung >= 1 {
                    context.draw(run)
                    continue
                }
                var dim = context
                dim.opacity = Self.unsungOpacity
                dim.draw(run)
                guard sung > 0 else { continue }
                let bounds = run.typographicBounds.rect
                let leftToRight = run.layoutDirection == .leftToRight
                let edge = leftToRight ? bounds.minX + bounds.width * sung : bounds.maxX - bounds.width * sung
                let half = Self.feather / 2
                context.drawLayer { layer in
                    layer.draw(run)
                    layer.blendMode = .destinationIn
                    layer.fill(Path(bounds.insetBy(dx: -half, dy: -bounds.height)), with: .linearGradient(
                        Gradient(colors: [.black, .clear]),
                        startPoint: CGPoint(x: edge - (leftToRight ? half : -half), y: bounds.midY),
                        endPoint: CGPoint(x: edge + (leftToRight ? half : -half), y: bounds.midY)
                    ))
                }
            }
        }
    }
}

struct PlainLyricsView: View {
    let lyrics: Lyrics

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.small) {
                ForEach(lyrics.lines) { line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                LyricsFooter(lyrics: lyrics)
            }
            .padding(.vertical, Spacing.large)
            .textSelection(.enabled)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("plainLyrics")
    }
}

/// Colors from the artwork behind Now Playing: a gradient that drifts slowly (still with
/// Reduce Motion). The palette keeps white text at 4.5:1 or more.
struct NowPlayingBackground: View {
    let palette: ArtworkPalette
    let animated: Bool
    @State private var phase = false

    var body: some View {
        let top = palette.backgroundTop.color
        let bottom = palette.backgroundBottom.color
        let middle = palette.backgroundTop.mixed(toward: palette.backgroundBottom).color
        let shift: Float = phase ? 0.12 : -0.12
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [0.5 + shift, 0.45 - shift / 2], [1, 0.5],
            [0, 1], [0.5, 1], [1, 1],
        ], colors: [
            top, top, middle,
            middle, top, bottom,
            bottom, bottom, bottom,
        ])
        .ignoresSafeArea()
        .onAppear {
            guard animated else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { phase = true }
        }
        .onChange(of: animated) { _, animated in
            if animated {
                withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { phase = true }
            } else {
                withAnimation(nil) { phase = false }
            }
        }
        .accessibilityHidden(true)
    }
}
