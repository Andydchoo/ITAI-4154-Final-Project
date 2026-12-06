import AVKit
import JellyfinMusicCore
import MediaPlayer
import SwiftUI

extension EnvironmentValues {
    /// Whether the full-screen Now Playing sheet is shown; the mini-player opens it.
    @Entry var isShowingNowPlaying: Binding<Bool> = .constant(false)
    @Entry var artworkStore: ArtworkStore?
}

// MARK: - Mini-player

/// Above the tab bar. Tap (or swipe up) opens Now Playing; swipe left for the next song and
/// right for the previous one. VoiceOver gets the same as actions.
struct MiniPlayerView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.isShowingNowPlaying) private var isShowingNowPlaying
    @Environment(\.playerTransition) private var transition
    @Environment(\.reducesMotion) private var reducesMotion
    /// Identifies this tab's mini-player as the zoom transition's source.
    var transitionID: AppTab = .home
    @State private var dragOffset: CGFloat = 0

    static let shape = RoundedRectangle(cornerRadius: CornerRadius.miniPlayer, style: .continuous)
    private static let skipDistance: CGFloat = 60
    private static let openDistance: CGFloat = 40

    var body: some View {
        if let item = player.current {
            HStack(spacing: Spacing.medium) {
                TrackArtwork(track: item.track)
                    .frame(width: HitTarget.minimum)
                    .modifier(TransitionSource(id: transitionID, namespace: transition))
                // A larger title in regular weight (bold read as heavy); long names scroll.
                VStack(alignment: .leading, spacing: 1) {
                    MarqueeText(text: item.track.title)
                        .font(.body)
                        .accessibilityIdentifier("miniPlayerTitle")
                    MarqueeText(text: player.status.note ?? item.track.artistName)
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                        .accessibilityIdentifier("miniPlayerSubtitle")
                }
                .offset(x: dragOffset)
                Spacer(minLength: 0)
                PlayPauseButton(font: .title3)
                    .accessibilityIdentifier("miniPlayerPlayPause")
                Button("Next", systemImage: "forward.fill") { player.next() }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                    .disabled(!player.canSkipForward)
            }
            .buttonStyle(.plain)
            .padding(.leading, Spacing.medium)
            .padding(.trailing, Spacing.small)
            .padding(.vertical, Spacing.xSmall)
            .background(.regularMaterial, in: Self.shape)
            // Edge to edge along the bottom, inside the bar's rounded corners: an inset 2 pt
            // line was hard to see and didn't reach the edges.
            .overlay {
                MiniPlayerProgressBar(fraction: player.progress.fraction)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .clipShape(Self.shape)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .contentShape(Self.shape)
            .onTapGesture { open() }
            .simultaneousGesture(swipe)
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Open Now Playing") { open() }
            .accessibilityAction(named: "Next Song") { player.next() }
            .accessibilityAction(named: "Previous Song") { player.previous() }
            .accessibilityIdentifier("miniPlayer")
            // A compact bar like the tab bar: it stops growing at the largest standard size.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, Spacing.small)
            .padding(.bottom, Spacing.xSmall)
        }
    }

    private func open() {
        isShowingNowPlaying.wrappedValue = true
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard !reducesMotion, abs(value.translation.width) > abs(value.translation.height) else { return }
                dragOffset = value.translation.width / 2
            }
            .onEnded { value in
                let (x, y) = (value.translation.width, value.translation.height)
                if -y > Self.openDistance, abs(y) > abs(x) {
                    open()
                } else if x < -Self.skipDistance, abs(x) > abs(y), player.canSkipForward {
                    player.next()
                } else if x > Self.skipDistance, abs(x) > abs(y) {
                    player.previous()
                }
                withAnimation(reducesMotion ? nil : .spring(duration: 0.3)) { dragOffset = 0 }
            }
    }
}

/// The mini-player's progress: a 3 pt bar across its whole width, the played part in the
/// accent color on a faint track.
struct MiniPlayerProgressBar: View {
    static let height: CGFloat = 3
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            Rectangle()
                .fill(.tint)
                .frame(width: Self.filledWidth(fraction, of: proxy.size.width))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.secondaryText.opacity(0.25))
        }
        .frame(height: Self.height)
    }

    static func filledWidth(_ fraction: Double, of width: CGFloat) -> CGFloat {
        width * CGFloat(min(max(fraction, 0), 1))
    }
}

/// Registers the view as the source of Now Playing's zoom transition (when there is one).
private struct TransitionSource: ViewModifier {
    let id: AppTab
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

struct PlayPauseButton: View {
    @Environment(PlaybackCoordinator.self) private var player
    var font: Font = .largeTitle

    var body: some View {
        Button {
            player.togglePlayPause()
        } label: {
            Label(player.wantsToPlay ? "Pause" : "Play", systemImage: player.wantsToPlay ? "pause.fill" : "play.fill")
                .labelStyle(.iconOnly)
                .font(font)
                .contentTransition(.symbolEffect(.replace))
                .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                // The whole 44 pt square is tappable, not just the glyph (accessibility audit).
                .contentShape(Rectangle())
        }
        .disabled(player.current == nil)
    }
}

// MARK: - Now Playing

struct NowPlayingView: View {
    enum Panel { case artwork, lyrics, upNext }

    @Environment(PlaybackCoordinator.self) private var player
    @Environment(PreferencesModel.self) private var preferences
    @Environment(\.artworkStore) private var artworkStore
    @Environment(\.reducesMotion) private var reducesMotion
    @Environment(\.dismiss) private var dismiss
    @State private var panel: Panel = .artwork
    @State private var editMode: EditMode = .inactive
    @State private var palette: ArtworkPalette?

    /// Side margin shared by the artwork, the controls and the volume, as in Apple Music.
    static let margin: CGFloat = 28

    private var usesArtworkBackground: Bool { preferences.preferences.artworkBackground }

    var body: some View {
        VStack(spacing: 0) {
            NowPlayingTopBar(showsUpNext: panel == .upNext) { dismiss() }
            Group {
                switch panel {
                case .upNext:
                    UpNextView()
                        .scrollContentBackground(.hidden)
                case .lyrics:
                    LyricsPanel()
                        .padding(.horizontal, Self.margin)
                case .artwork:
                    if let item = player.current {
                        VStack {
                            Spacer(minLength: Spacing.medium)
                            TrackArtwork(track: item.track, cornerRadius: CornerRadius.artworkLarge, label: "Album artwork")
                                .accessibilityIdentifier("nowPlayingArtwork")
                                .scaleEffect(player.wantsToPlay || reducesMotion ? 1 : 0.85)
                                .shadow(color: .black.opacity(player.wantsToPlay ? 0.35 : 0.2), radius: player.wantsToPlay ? 24 : 10, y: 10)
                                .animation(reducesMotion ? nil : .spring(duration: 0.45, bounce: 0.25), value: player.wantsToPlay)
                                .padding(.horizontal, Self.margin)
                            Spacer(minLength: Spacing.medium)
                        }
                    } else {
                        ContentUnavailableView("Not Playing", systemImage: "music.note")
                            .frame(maxHeight: .infinity)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .transition(.opacity)

            VStack(spacing: Spacing.large) {
                if let item = player.current {
                    TrackHeading(track: item.track)
                    ProgressScrubber()
                    TransportControls()
                    VolumeRow()
                }
                HStack {
                    PanelButton(title: "Lyrics", systemImage: "quote.bubble", isOn: panel == .lyrics, identifier: "lyricsButton") {
                        toggle(.lyrics)
                    }
                    Spacer()
                    ShuffleButton()
                    Spacer()
                    RoutePicker()
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    Spacer()
                    RepeatButton()
                    Spacer()
                    PanelButton(title: "Up Next", systemImage: "list.bullet", isOn: panel == .upNext, identifier: "upNextButton") {
                        toggle(.upNext)
                    }
                }
                // Gray icons; white on a soft highlight when on.
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Self.margin)
            .padding(.top, Spacing.medium)
        }
        .padding(.bottom, Spacing.small)
        .environment(\.editMode, $editMode)
        .onChange(of: panel) { _, panel in
            if panel != .upNext { editMode = .inactive }
        }
        // Colors from the artwork, with white text on them (the palette keeps 4.5:1).
        .presentationBackground {
            if usesArtworkBackground {
                NowPlayingBackground(palette: palette ?? .neutral, animated: !reducesMotion)
                    .animation(reducesMotion ? nil : .easeInOut(duration: 0.8), value: palette)
            } else {
                Rectangle().fill(Palette.background)
            }
        }
        .preferredColorScheme(usesArtworkBackground ? .dark : nil)
        // The accent color can clash with the artwork's colors; white always reads on them.
        .tint(usesArtworkBackground ? Color.white : preferences.preferences.accent.color ?? .accentColor)
        .task(id: player.current?.track.artwork) {
            guard let item = player.current?.track.artwork else {
                palette = nil
                return
            }
            if item.tag == nil {
                palette = .neutral
                return
            }
            if let found = await artworkStore?.image(for: item, size: .header, palette: true)?.palette, !Task.isCancelled {
                palette = found
            }
        }
    }

    private func toggle(_ shown: Panel) {
        withAnimation(reducesMotion ? nil : .easeInOut(duration: 0.25)) {
            panel = panel == shown ? .artwork : shown
        }
    }
}

/// Lyrics and Up Next: show their panel in place of the artwork.
private struct PanelButton: View {
    let title: String
    let systemImage: String
    let isOn: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .font(.title3)
            .toggleIcon(isOn: isOn)
            .accessibilityIdentifier(identifier)
            .accessibilityValue(isOn ? "Shown" : "Hidden")
    }
}

extension View {
    /// Now Playing's on/off icons: gray when off, primary on a soft rounded highlight when on,
    /// so the state doesn't depend on the accent color alone. 44 × 44 pt.
    func toggleIcon(isOn: Bool) -> some View {
        foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(Palette.secondaryText))
            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            .background(isOn ? AnyShapeStyle(.primary.opacity(0.16)) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// Below the sheet's grabber: close on the left, "Playing from" in the middle, and Up
/// Next's Edit button on the right while the queue shows. No navigation bar, as in Apple Music.
private struct NowPlayingTopBar: View {
    @Environment(PlaybackCoordinator.self) private var player
    let showsUpNext: Bool
    let close: () -> Void

    var body: some View {
        ZStack {
            if let source = player.queue.source {
                PlayingFromHeader(source: source)
                    .padding(.horizontal, 72)
            }
            HStack {
                Button("Close", systemImage: "chevron.down", action: close)
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("closeNowPlaying")
                Spacer()
                if showsUpNext {
                    EditButton()
                        .font(.body.weight(.semibold))
                        .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                        .accessibilityIdentifier("upNextEdit")
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.medium)
        .padding(.top, Spacing.large)
    }
}

/// "PLAYING FROM ALBUM" over the album or playlist name: small and quiet, centered.
private struct PlayingFromHeader: View {
    let source: QueueSource

    var body: some View {
        VStack(spacing: 1) {
            Text(source.heading)
                .textCase(.uppercase)
                .font(.caption2.weight(.semibold))
                .kerning(0.6)
                .foregroundStyle(Palette.secondaryText)
            Text(source.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(source.heading), \(source.title)")
        .accessibilityIdentifier("playingFrom")
    }
}

/// Title and artist on the left, the `…` menu on the right, as in Apple Music.
private struct TrackHeading: View {
    @Environment(PlaybackCoordinator.self) private var player
    let track: Track

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack(spacing: Spacing.medium) {
                // Long names scroll, as in the mini-player.
                VStack(alignment: .leading, spacing: 2) {
                    MarqueeText(text: track.title)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("nowPlayingTitle")
                    MarqueeText(text: [track.artistName, track.albumTitle].compactMap { $0 }.joined(separator: " — "))
                        .font(.title3)
                        .foregroundStyle(Palette.secondaryText)
                        .accessibilityIdentifier("nowPlayingArtist")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                FavoriteButton(track: track)
                MoreMenu(track: track)
            }
            if let note = player.status.note {
                HStack(spacing: Spacing.small) {
                    Text(note)
                    if case .failed = player.status {
                        Button("Try Again") { player.play() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .font(.footnote)
                .foregroundStyle(Palette.secondaryText)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("playbackStatus")
            } else if let note = player.fallbackQualityNote {
                // In place of the converted line: why this song is at a lower quality.
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .accessibilityIdentifier("fallbackQualityNote")
            } else if case .transcode = player.delivery {
                Text("Converted to AAC \(AudioQuality.kilobitsPerSecond(player.transcodeBitRate)) kbps by your server")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
    }
}

/// A capsule bar like Apple Music's: no knob, it thickens while dragged. Dragging moves the
/// position relative to where the finger started, so a tap doesn't seek. VoiceOver sees an
/// ordinary "Position" slider.
private struct ProgressScrubber: View {
    @Environment(PlaybackCoordinator.self) private var player
    /// The fraction shown while dragging, and where the drag started.
    @State private var drag: (fraction: Double, start: Double)?

    private static let trackHeight: CGFloat = 7
    private static let activeTrackHeight: CGFloat = 12

    var body: some View {
        let progress = player.progress
        let duration = progress.duration
        let fraction = drag?.fraction ?? progress.fraction
        let active = drag != nil
        VStack(spacing: Spacing.small) {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.primary.opacity(0.15))
                    Capsule()
                        .fill(.primary.opacity(active ? 0.9 : 0.55))
                        .frame(width: width * min(max(fraction, 0), 1))
                }
                .frame(height: active ? Self.activeTrackHeight : Self.trackHeight)
                .clipShape(Capsule())
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard duration != nil else { return }
                            let start = drag?.start ?? progress.fraction
                            drag = (min(max(start + value.translation.width / width, 0), 1), start)
                        }
                        .onEnded { value in
                            defer { drag = nil }
                            guard let drag, abs(value.translation.width) >= 1,
                                  let target = PlaybackProgress.seekTarget(fraction: drag.fraction, duration: duration)
                            else { return }
                            player.seek(to: target)
                        }
                )
            }
            .frame(height: 28)
            .animation(.spring(duration: 0.25), value: active)

            HStack {
                Text(PlaybackProgress.format(duration.map { fraction * $0 } ?? progress.elapsed))
                Spacer()
                Text(duration.map { "-" + PlaybackProgress.format(max(0, $0 - fraction * $0)) } ?? "--:--")
            }
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(active ? AnyShapeStyle(.primary) : AnyShapeStyle(Palette.secondaryText))
            .padding(.top, -Spacing.small)
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { progress.fraction }, set: { fraction in
                if let target = PlaybackProgress.seekTarget(fraction: fraction, duration: duration) {
                    player.seek(to: target)
                }
            }), in: 0...1)
            .accessibilityLabel("Position")
            .accessibilityValue(PlaybackProgress.format(progress.elapsed))
            .disabled(duration == nil)
        }
    }
}

private struct TransportControls: View {
    @Environment(PlaybackCoordinator.self) private var player

    var body: some View {
        HStack(spacing: 48) {
            Button("Previous", systemImage: "backward.fill") { player.previous() }
                .disabled(!player.canSkipBack)
            PlayPauseButton(font: .system(size: 44))
                .accessibilityIdentifier("nowPlayingPlayPause")
            Button("Next", systemImage: "forward.fill") { player.next() }
                .disabled(!player.canSkipForward)
                .accessibilityIdentifier("nowPlayingNext")
        }
        .labelStyle(.iconOnly)
        .font(.title)
        .buttonStyle(.plain)
    }
}

private struct RepeatButton: View {
    @Environment(PlaybackCoordinator.self) private var player

    var body: some View {
        let mode = player.queue.repeatMode
        Button {
            player.cycleRepeatMode()
        } label: {
            Label("Repeat", systemImage: mode == .one ? "repeat.1" : "repeat")
                .labelStyle(.iconOnly)
                .font(.title3)
                .toggleIcon(isOn: mode != .off)
        }
        .accessibilityValue(Self.label(mode))
        .accessibilityIdentifier("nowPlayingRepeat")
    }
}

extension RepeatButton {
    static func label(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: "Off"
        case .all: "All"
        case .one: "One"
        }
    }
}

/// Smart Shuffle on or off for the queue; the current song keeps playing.
private struct ShuffleButton: View {
    @Environment(PlaybackCoordinator.self) private var player

    var body: some View {
        Button {
            player.toggleShuffle()
        } label: {
            Label("Shuffle", systemImage: "shuffle")
                .labelStyle(.iconOnly)
                .font(.title3)
                .toggleIcon(isOn: player.isShuffled)
        }
        .disabled(player.current == nil)
        .accessibilityValue(player.isShuffled ? "On" : "Off")
        .accessibilityIdentifier("nowPlayingShuffle")
    }
}

/// The heart: marks the song as a favorite in Jellyfin. Shown at once; sent now or as
/// soon as the server can be reached.
struct FavoriteButton: View {
    @Environment(PersonalModel.self) private var personal: PersonalModel?
    let track: Track

    var body: some View {
        let on = personal?.isFavorite(track.id) == true
        Button {
            personal?.toggleFavorite(track)
        } label: {
            Label(on ? "Unfavorite" : "Favorite", systemImage: on ? "heart.fill" : "heart")
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Palette.secondaryText))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(personal?.scope == nil)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityIdentifier("favoriteButton")
    }
}

/// `…`: Go to Album, Go to Artist, Add to Playlist, Favorite, Download or Remove Download (the
/// song rows' items, `SongDownloadMenuItems`, for the song that is playing now).
private struct MoreMenu: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PersonalModel.self) private var personal: PersonalModel?
    @Environment(\.libraryNavigator) private var navigator
    let track: Track
    @State private var artist: Artist?
    @State private var isAddingToPlaylist = false

    var body: some View {
        Menu {
            if let albumID = track.albumID {
                Button("Go to Album", systemImage: "square.stack") { navigator.openAlbum(albumID) }
            }
            Button("Go to Artist", systemImage: "music.microphone") {
                if let artist { navigator.openArtist(artist) }
            }
            .disabled(artist == nil)
            Button("Add to Playlist…", systemImage: "text.badge.plus") { isAddingToPlaylist = true }
                .disabled(personal?.scope == nil)
            if let personal {
                let on = personal.isFavorite(track.id)
                Button(on ? "Unfavorite" : "Favorite", systemImage: on ? "heart.slash" : "heart") {
                    personal.toggleFavorite(track)
                }
            }
            SongDownloadMenuItems(track: track)
        } label: {
            Label("More", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .font(.body.weight(.bold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .background(.quaternary, in: Circle())
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nowPlayingMore")
        .task(id: track.id) { artist = await library.artist(for: track) }
        .sheet(isPresented: $isAddingToPlaylist) {
            AddToPlaylistView(tracks: [track])
        }
    }
}

// MARK: - Up Next

struct UpNextView: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.editMode) private var editMode

    var body: some View {
        if editMode?.wrappedValue.isEditing == true {
            editList
        } else {
            list
        }
    }

    /// Songs move by their handles, only up and down (`ReorderableRows`): the user's own songs
    /// among themselves, and the autoplayed ones under their own heading among themselves.
    /// `moveUpNext` takes positions within the whole Up Next, so the autoplayed rows' positions
    /// start after the user's own songs.
    private var editList: some View {
        ReorderableRows(
            items: Array(player.queue.ownUpNext), style: .plain,
            second: player.current == nil ? nil : .init(
                items: Array(player.queue.upcomingAutoplay), header: AnyView(AutoplayHeader(explicitStyle: true)),
                onMove: { from, to in
                    let own = player.queue.ownUpNext.count
                    player.moveUpNext(fromOffsets: IndexSet(integer: own + from), toOffset: own + (to > from ? to + 1 : to))
                },
                onDelete: { index in
                    let upcoming = Array(player.queue.upcomingAutoplay)
                    if upcoming.indices.contains(index) { player.remove([upcoming[index].id]) }
                }),
            onMove: { from, to in player.moveUpNext(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) },
            onDelete: { index in
                let upcoming = Array(player.queue.ownUpNext)
                if upcoming.indices.contains(index) { player.remove([upcoming[index].id]) }
            }
        ) { entry in
            if player.queue.autoplayEntryIDs.contains(entry.id) {
                QueueRow(track: entry.track).accessibilityIdentifier("upNextAutoplayRow")
            } else {
                QueueRow(track: entry.track)
            }
        }
        .accessibilityIdentifier("upNextList")
    }

    private var list: some View {
        List {
            if let current = player.current {
                Section("Now Playing") {
                    QueueRow(track: current.track)
                        .listRowBackground(Color.clear)
                }
            }
            Section {
                // Arrays, so the offsets `onDelete` gives are zero-based indices into them.
                let own = Array(player.queue.ownUpNext)
                ForEach(own) { entry in
                    row(entry, identifier: nil)
                }
                .onDelete { offsets in
                    player.remove(Set(offsets.compactMap { own.indices.contains($0) ? own[$0].id : nil }))
                }
            } header: {
                HStack {
                    Text("Up Next")
                    if player.isShuffled {
                        Text("Shuffled")
                            .foregroundStyle(.tint)
                    }
                    Spacer()
                    // Removes the user's own upcoming songs only; autoplayed ones stay.
                    if !player.queue.ownUpNext.isEmpty {
                        Button("Clear") { player.remove(Set(player.queue.ownUpNext.map(\.id))) }
                            .font(.footnote)
                            .accessibilityIdentifier("clearUpNext")
                    }
                }
            } footer: {
                // Nothing is said to be missing above a list of autoplayed songs, or while
                // autoplay is on and about to add some.
                if player.queue.upNext.isEmpty,
                   player.current == nil || player.queue.repeatMode != .off || !player.autoplayEnabled {
                    Text(player.queue.repeatMode == .off ? "Nothing else is queued." : "The queue repeats.")
                }
            }
            if player.current != nil {
                Section {
                    let autoplayed = Array(player.queue.upcomingAutoplay)
                    ForEach(autoplayed) { entry in
                        row(entry, identifier: "upNextAutoplayRow")
                    }
                    .onDelete { offsets in
                        player.remove(Set(offsets.compactMap { autoplayed.indices.contains($0) ? autoplayed[$0].id : nil }))
                    }
                } header: {
                    AutoplayHeader(explicitStyle: false)
                }
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("upNextList")
    }

    @ViewBuilder
    private func row(_ entry: QueueItem, identifier: String?) -> some View {
        let button = Button {
            player.jump(to: entry.id)
        } label: {
            QueueRow(track: entry.track)
        }
        .buttonStyle(.plain)
        // Over Now Playing's background (artwork colors or the plain one).
        .listRowBackground(Color.clear)
        if let identifier {
            button.accessibilityIdentifier(identifier)
        } else {
            button
        }
    }
}

/// The heading of Up Next's autoplay part: "Autoplay" and the switch of Settings › Playback (the
/// same preference). With Repeat on, autoplay adds nothing; one short line says so. At the
/// accessibility text sizes the switch goes under the word, so neither is clipped.
private struct AutoplayHeader: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(PreferencesModel.self) private var preferences
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// True where the heading isn't styled by a `List` (the edit mode's table): the look of a
    /// plain list's section heading is set here.
    let explicitStyle: Bool

    var body: some View {
        @Bindable var preferences = preferences
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xSmall))
            : AnyLayout(HStackLayout(spacing: Spacing.small))
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Text("Autoplay")
                    .modifier(HeadingStyle(explicit: explicitStyle))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("upNextAutoplayHeader")
                if !stacked { Spacer(minLength: 0) }
                Toggle("Autoplay Similar Songs", isOn: $preferences.autoplayEnabled)
                    .labelsHidden()
                    // Now Playing's tint is white over the artwork's colors, which made the "on"
                    // switch a white pill with a white knob: a translucent white track keeps the
                    // knob visible. Without the artwork background the tint is the accent color.
                    .tint(preferences.preferences.artworkBackground ? Color.white.opacity(0.4) : nil)
                    .accessibilityIdentifier("upNextAutoplayToggle")
            }
            if player.queue.repeatMode != .off, preferences.autoplayEnabled {
                Text("Off while Repeat is on.")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct HeadingStyle: ViewModifier {
        let explicit: Bool

        func body(content: Content) -> some View {
            if explicit {
                content.font(.subheadline.weight(.semibold)).foregroundStyle(Palette.secondaryText)
            } else {
                content
            }
        }
    }
}

private struct QueueRow: View {
    let track: Track

    var body: some View {
        ItemRow(track.title, subtitle: track.artistName) { TrackArtwork(track: track) }
            .contentShape(Rectangle())
    }
}

// MARK: - System controls

/// The system volume between a quiet and a loud speaker icon, as wide as the scrubber.
private struct VolumeRow: View {
    var body: some View {
        HStack(spacing: Spacing.medium) {
            Image(systemName: "speaker.fill")
                .accessibilityHidden(true)
            // Half a knob wider than the bar on each side; the slider masks those ends.
            SystemVolumeSlider()
                .padding(.horizontal, -SystemVolumeSlider.knobSize / 2)
                .frame(height: 34)
            Image(systemName: "speaker.wave.3.fill")
                .accessibilityHidden(true)
        }
        .font(.footnote)
        .foregroundStyle(Palette.secondaryText)
    }
}

/// The system volume slider (hardware volume), drawn as a thin capsule without a visible
/// knob like the scrubber. The system keeps it current (volume buttons, Control Center),
/// even before FinMusic has played anything. It draws nothing on the Simulator.
struct SystemVolumeSlider: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme

    static let knobSize: CGFloat = 28
    static let trackHeight: CGFloat = 7

    func makeUIView(context: Context) -> MaskedVolumeView {
        let view = MaskedVolumeView(frame: .zero)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // A clear knob keeps the slider draggable while only the bar shows.
        view.setVolumeThumbImage(UIGraphicsImageRenderer(size: CGSize(width: Self.knobSize, height: Self.knobSize)).image { _ in }, for: .normal)
        style(view)
        return view
    }

    func updateUIView(_ view: MaskedVolumeView, context: Context) {
        style(view)
    }

    /// Track images use the current appearance's colors, so they're redrawn when it changes.
    private func style(_ view: MPVolumeView) {
        let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        let label = UIColor.label.resolvedColor(with: traits)
        view.setMinimumVolumeSliderImage(Self.capsule(label.withAlphaComponent(0.55)), for: .normal)
        view.setMaximumVolumeSliderImage(Self.capsule(label.withAlphaComponent(0.15)), for: .normal)
    }

    private static func capsule(_ color: UIColor) -> UIImage {
        let side = trackHeight
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            color.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).fill()
        }
        return image.resizableImage(withCapInsets: UIEdgeInsets(top: 0, left: side / 2, bottom: 0, right: side / 2))
    }
}

/// `MPVolumeView` showing only its track between the knob's centers at 0 and at full
/// volume, as a capsule. UIKit fills the track from its edge to the knob's center, so with
/// a clear knob a 14 pt stub showed at volume 0 (seen on the iPhone). The hidden ends are
/// half a knob wide; a layer mask doesn't stop touches there.
final class MaskedVolumeView: MPVolumeView {
    private let trackMask = CAShapeLayer()

    override func layoutSubviews() {
        super.layoutSubviews()
        // The slider's track, where iOS draws one; otherwise the middle (the Simulator).
        let trackMidY = subviews.lazy.compactMap { $0 as? UISlider }.first.map { slider in
            slider.convert(slider.trackRect(forBounds: slider.bounds), to: self).midY
        } ?? bounds.midY
        let visible = Self.visibleTrack(in: bounds, trackMidY: trackMidY)
        trackMask.path = UIBezierPath(roundedRect: visible, cornerRadius: visible.height / 2).cgPath
        layer.mask = trackMask
    }

    static func visibleTrack(in bounds: CGRect, trackMidY: CGFloat) -> CGRect {
        let inset = SystemVolumeSlider.knobSize / 2
        let height = SystemVolumeSlider.trackHeight
        return CGRect(x: bounds.minX + inset, y: trackMidY - height / 2,
                      width: max(bounds.width - 2 * inset, 0), height: height)
    }
}

/// The audio output picker (AirPlay, Bluetooth, iPhone).
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .secondaryLabel
        view.accessibilityIdentifier = "routePicker"
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

// MARK: - Song rows that play

/// A song in a list: tapping plays `tracks` from this song; the context menu queues it,
/// marks it as a favorite or adds it to a playlist.
struct PlayableTrackRow: View {
    @Environment(PlaybackCoordinator.self) private var player
    let tracks: [Track]
    let index: Int
    let leading: TrackRow.Leading
    /// The list the songs come from, for "Playing from …" in Now Playing.
    var source: QueueSource?
    /// A third line under the artist (see `TrackRow.detail`).
    var detail: String?
    /// Set for a Smart Cache row of the Downloads screen: the menu gets "Remove from Smart Cache".
    var removeFromSmartCache: (() -> Void)?

    var body: some View {
        let track = tracks[index]
        Button {
            player.play(tracks, startAt: index, from: source)
        } label: {
            TrackRow(track: track, leading: leading, isCurrent: player.current?.track.id == track.id, detail: detail)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .songContextMenu(for: track, removeFromSmartCache: removeFromSmartCache)
    }
}

/// What a long press on a song offers (a song row, a tile on Home), and the playlist sheet
/// "Add to Playlist…" opens.
private struct SongContextMenu: ViewModifier {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(PersonalModel.self) private var personal: PersonalModel?
    @State private var isAddingToPlaylist = false
    let track: Track
    var removeFromSmartCache: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext([track]) }
                Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { player.addToQueue([track]) }
                if let personal, personal.scope != nil {
                    Button("Add to Playlist…", systemImage: "text.badge.plus") { isAddingToPlaylist = true }
                    let on = personal.isFavorite(track.id)
                    Button(on ? "Unfavorite" : "Favorite", systemImage: on ? "heart.slash" : "heart") {
                        personal.toggleFavorite(track)
                    }
                }
                SongDownloadMenuItems(track: track)
                if let removeFromSmartCache {
                    Button("Remove from Smart Cache", systemImage: "trash", role: .destructive, action: removeFromSmartCache)
                }
            }
            .sheet(isPresented: $isAddingToPlaylist) {
                AddToPlaylistView(tracks: [track])
            }
    }
}

extension View {
    func songContextMenu(for track: Track, removeFromSmartCache: (() -> Void)? = nil) -> some View {
        modifier(SongContextMenu(track: track, removeFromSmartCache: removeFromSmartCache))
    }
}
