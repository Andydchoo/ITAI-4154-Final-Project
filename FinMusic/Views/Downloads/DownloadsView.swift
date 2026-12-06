import JellyfinMusicCore
import SwiftUI

/// The Downloads tab: transfers in progress, downloaded albums, playlists and songs, the
/// Smart Cache, and storage use (audio and artwork counted separately).
///
/// Removal (Phase 29): one row by swiping or from its menu, or several at once with
/// "Select": the downloads and the Smart Cache songs form one selection, removed after one
/// confirmation. What may be chosen and what a removal deletes are the package's rules
/// (`DownloadsSnapshot.removableItems`, `DownloadRemoval`).
struct DownloadsView: View {
    @Environment(DownloadsModel.self) private var downloads
    @Environment(LibraryModel.self) private var library
    /// The album or playlist whose removal waits for confirmation.
    @State private var removal: DownloadCollection?
    @State private var editMode: EditMode = .inactive
    @State private var selected: Set<DownloadRemoval.Item> = []
    /// The selection whose removal waits for confirmation, with what it would free.
    @State private var pending: PendingRemoval?

    private struct PendingRemoval {
        let removal: DownloadRemoval
        let estimate: RemovalEstimate?
    }

    private var isSelecting: Bool { editMode.isEditing }

    var body: some View {
        let snapshot = downloads.snapshot
        let removable = snapshot.removableItems
        Group {
            if downloads.scope == nil, library.presentation == .loading {
                // The signed-in account's library is still opening (launch): not "Sign in".
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if downloads.scope == nil {
                ContentUnavailableView(
                    "No Downloads", systemImage: "arrow.down.circle",
                    description: Text("Sign in to a server to download music.")
                )
            } else if snapshot.isEmpty {
                ContentUnavailableView {
                    Label("No Downloads", systemImage: "arrow.down.circle")
                } description: {
                    Text("Download albums, playlists or songs to play them without a connection. Songs you play often are also kept automatically when Smart Cache is on.")
                }
                .accessibilityIdentifier("downloadsEmpty")
            } else {
                List(selection: $selected) {
                    Group {
                        if !snapshot.jobs.isEmpty {
                            TransfersSection(jobs: snapshot.jobs)
                                .selectionDisabled()
                        }
                        if !snapshot.albums.isEmpty {
                            Section("Albums") {
                                ForEach(snapshot.albums) { album in
                                    let collection = DownloadCollection(kind: .album, itemID: album.id)
                                    NavigationLink(value: album) {
                                        DownloadedAlbumRow(album: album)
                                    }
                                    .tag(DownloadRemoval.Item.collection(collection))
                                    .contextMenu { removeButton(collection) }
                                    .swipeActions(allowsFullSwipe: false) { askToRemove(collection) }
                                }
                            }
                        }
                        if !snapshot.playlists.isEmpty {
                            Section("Playlists") {
                                ForEach(snapshot.playlists) { playlist in
                                    let collection = DownloadCollection(kind: .playlist, itemID: playlist.id)
                                    NavigationLink(value: playlist) {
                                        DownloadedPlaylistRow(playlist: playlist)
                                    }
                                    .tag(DownloadRemoval.Item.collection(collection))
                                    .contextMenu { removeButton(collection) }
                                    .swipeActions(allowsFullSwipe: false) { askToRemove(collection) }
                                }
                            }
                        }
                        // Songs downloaded on their own; an album's or playlist's songs are inside it.
                        let songs = snapshot.songsDownloadedOnTheirOwn
                        if !songs.isEmpty {
                            SongsSection(songs: songs)
                        }
                        SmartCacheSection(items: snapshot.cached, usage: snapshot.usage)
                        StorageSection(usage: snapshot.usage)
                            .selectionDisabled()
                    }
                    .themedRows()
                }
                .environment(\.editMode, $editMode)
                .accessibilityIdentifier("downloadsList")
            }
        }
        .themedBackground()
        .navigationTitle(title)
        .toolbar {
            if isSelecting {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { endSelection() }
                        .accessibilityIdentifier("downloadsCancelSelection")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Remove", role: .destructive) { askToRemoveSelection(removable) }
                        .tint(.red)
                        .disabled(selected.isEmpty)
                        .accessibilityIdentifier("downloadsRemoveSelected")
                }
            } else if downloads.scope != nil, !removable.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Select") {
                        withAnimation { editMode = .active }
                    }
                    .accessibilityIdentifier("downloadsSelect")
                }
            }
        }
        .hidesSettingsButton(isSelecting)
        .removeDownloadDialog(for: $removal)
        .confirmationDialog(
            pending?.removal.confirmationTitle ?? "", isPresented: isShowing($pending), titleVisibility: .visible,
            presenting: pending
        ) { pending in
            Button(pending.removal.confirmationButton, role: .destructive) {
                let removal = pending.removal
                endSelection()
                Task { await downloads.remove(removal) }
            }
        } message: { pending in
            Text(pending.removal.confirmationMessage(pending.estimate))
        }
        // What was chosen can go meanwhile (a cached song evicted, a download removed elsewhere).
        .onChange(of: removable) { _, removable in
            selected.formIntersection(removable)
            if removable.isEmpty { endSelection() }
        }
    }

    private var title: String {
        guard isSelecting else { return "Downloads" }
        return selected.isEmpty ? "Select Items" : "\(selected.count) Selected"
    }

    private func endSelection() {
        selected = []
        withAnimation { editMode = .inactive }
    }

    /// One confirmation for everything chosen, with what it would free.
    private func askToRemoveSelection(_ removable: Set<DownloadRemoval.Item>) {
        let removal = DownloadRemoval(selected.intersection(removable))
        guard !removal.isEmpty else { return }
        Task {
            let estimate = await downloads.estimate(removal)
            pending = PendingRemoval(removal: removal, estimate: estimate)
        }
    }

    private func removeButton(_ collection: DownloadCollection) -> some View {
        Button("Remove Download", systemImage: "trash", role: .destructive) {
            removal = collection
        }
    }

    /// The swipe action of an album or playlist: it asks first, like its menu.
    private func askToRemove(_ collection: DownloadCollection) -> some View {
        Button("Remove", systemImage: "trash") {
            removal = collection
        }
        .tint(.red)
    }
}

/// The songs downloaded on their own: each can be removed alone (swipe, menu, selection).
private struct SongsSection: View {
    @Environment(DownloadsModel.self) private var downloads
    @Environment(\.editMode) private var editMode
    let songs: [Track]

    var body: some View {
        let isSelecting = editMode?.wrappedValue.isEditing == true
        Section("Songs") {
            ForEach(songs.indices, id: \.self) { index in
                let collection = DownloadCollection(kind: .song, itemID: songs[index].id)
                Group {
                    // While selecting, a row is only something to tick: tapping it doesn't play.
                    if isSelecting {
                        TrackRow(track: songs[index], leading: .artwork)
                    } else {
                        PlayableTrackRow(tracks: songs, index: index, leading: .artwork, source: .downloads("Downloaded Songs"))
                    }
                }
                .tag(DownloadRemoval.Item.collection(collection))
                .swipeActions(allowsFullSwipe: false) {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        Task { await downloads.remove(collection) }
                    }
                }
            }
        }
    }
}

/// Queued, running and failed transfers.
private struct TransfersSection: View {
    @Environment(DownloadsModel.self) private var downloads
    let jobs: [DownloadItem]

    var body: some View {
        Section {
            ForEach(jobs.prefix(50)) { item in
                TransferRow(item: item, progress: downloads.progress[item.id])
            }
            if jobs.count > 50 {
                Text("and \(jobs.count - 50) more")
                    .foregroundStyle(Palette.secondaryText)
            }
            if downloads.failedCount > 0 {
                Button("Retry Failed Downloads", systemImage: "arrow.clockwise") {
                    Task { await downloads.retryFailed() }
                }
                .accessibilityIdentifier("retryFailedDownloads")
            }
        } header: {
            Text("Downloading")
        } footer: {
            TransfersFooter()
        }
    }
}

private struct TransfersFooter: View {
    @Environment(DownloadsModel.self) private var downloads

    var body: some View {
        switch downloads.network {
        case .offline:
            Text("Waiting for a connection.")
        case .metered where !downloads.settings.downloadsUseCellular:
            Text("Waiting for Wi-Fi. Downloads over cellular are off in Settings.")
        default:
            Text("Downloads continue in the background when you leave the app. iOS decides when they run, and they may pause in Low Power Mode or wait for a better network.")
        }
    }
}

private struct TransferRow: View {
    let item: DownloadItem
    let progress: DownloadProgress?

    var body: some View {
        HStack(spacing: Spacing.medium) {
            TrackArtwork(track: item.track)
                .frame(width: ArtworkSize.row)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.track.title)
                    .adaptiveLineLimit()
                Group {
                    switch item.status {
                    case .failed(let failure):
                        Label(failure.message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    case .queued where progress != nil:
                        if let fraction = progress?.fraction {
                            ProgressView(value: fraction)
                        } else {
                            Text("\((progress?.received ?? 0).fileSizeText) received")
                        }
                    case .queued, .downloaded:
                        Text(item.partition == .cache ? "Smart Cache · waiting" : "Waiting")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
            }
            Spacer()
            if progress != nil, progress?.fraction == nil {
                ProgressView()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("transferRow")
    }
}

private struct DownloadedAlbumRow: View {
    @Environment(DownloadsModel.self) private var downloads
    let album: Album

    var body: some View {
        ItemRow(album.title, subtitle: album.artistName) {
            album.artworkView()
        } trailing: {
            DownloadStateIcon(state: downloads.state(of: DownloadCollection(kind: .album, itemID: album.id)))
        }
    }
}

/// A downloaded playlist with its download state, like a downloaded album's row.
private struct DownloadedPlaylistRow: View {
    @Environment(DownloadsModel.self) private var downloads
    let playlist: Playlist

    var body: some View {
        HStack(spacing: Spacing.medium) {
            PlaylistRow(playlist: playlist)
                .frame(maxWidth: .infinity, alignment: .leading)
            DownloadStateIcon(state: downloads.state(of: DownloadCollection(kind: .playlist, itemID: playlist.id)))
        }
    }
}

private struct SmartCacheSection: View {
    @Environment(DownloadsModel.self) private var downloads
    @Environment(\.editMode) private var editMode
    let items: [DownloadItem]
    let usage: StorageUsage
    @State private var isClearing = false

    var body: some View {
        let isSelecting = editMode?.wrappedValue.isEditing == true
        Section {
            if items.isEmpty {
                Text(downloads.settings.smartCacheEnabled
                     ? "Songs you play often will appear here."
                     : "Smart Cache is off.")
                    .foregroundStyle(Palette.secondaryText)
                    .selectionDisabled()
            } else {
                let tracks = items.map(\.track)
                ForEach(tracks.indices, id: \.self) { index in
                    let id = tracks[index].id
                    Group {
                        if isSelecting {
                            TrackRow(track: tracks[index], leading: .artwork)
                        } else {
                            PlayableTrackRow(tracks: tracks, index: index, leading: .artwork, source: .downloads("Smart Cache"),
                                             removeFromSmartCache: { remove(id) })
                        }
                    }
                    .tag(DownloadRemoval.Item.cachedSong(id))
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Remove", systemImage: "trash", role: .destructive) { remove(id) }
                    }
                }
                if !isSelecting {
                    Button("Clear Smart Cache", role: .destructive) { isClearing = true }
                        .accessibilityIdentifier("clearSmartCache")
                        .selectionDisabled()
                        .confirmationDialog("Clear Smart Cache?", isPresented: $isClearing, titleVisibility: .visible) {
                            Button("Clear Smart Cache", role: .destructive) {
                                Task { await downloads.clearSmartCache() }
                            }
                        } message: {
                            Text(DownloadRemoval.clearSmartCacheMessage(songs: items.count, bytes: usage.cachedAudio))
                        }
                }
            }
        } header: {
            Text("Smart Cache")
        } footer: {
            Text(downloads.settings.smartCacheFooter())
        }
    }

    /// One cached song goes at once, like a single downloaded song (the user's choice).
    private func remove(_ trackID: String) {
        Task { await downloads.remove(DownloadRemoval(cachedSongs: [trackID])) }
    }
}

private struct StorageSection: View {
    @Environment(DownloadsModel.self) private var downloads
    @Environment(\.artworkStore) private var artwork
    let usage: StorageUsage
    @State private var artworkCacheBytes: Int64?

    var body: some View {
        Section {
            LabeledContent("Downloads") {
                Text("\(usage.pinnedAudio.fileSizeText) · ^[\(usage.pinnedSongs) song](inflect: true)")
            }
            .accessibilityIdentifier("storageDownloads")
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                LabeledContent("Smart Cache") {
                    Text("\(usage.cachedAudio.fileSizeText) of \(downloads.settings.smartCacheLimit.fileSizeText)")
                }
                ProgressView(value: min(1, Double(usage.cachedAudio) / Double(max(downloads.settings.smartCacheLimit, 1))))
                    .accessibilityHidden(true)
            }
            LabeledContent("Artwork for Downloads", value: usage.pinnedArtwork.fileSizeText)
            LabeledContent("Artwork Cache") {
                Text("\(artworkCacheBytes?.fileSizeText ?? "…") of \(downloads.settings.artworkCacheLimit.fileSizeText)")
            }
            if let free = downloads.availableCapacity {
                LabeledContent("Available on iPhone", value: free.fileSizeText)
            }
        } header: {
            Text("Storage")
        } footer: {
            Text("Audio and artwork are counted separately. Downloads and Smart Cache aren't included in iCloud backups.")
        }
        .task { artworkCacheBytes = await artwork?.cache.usage() }
    }

}

#Preview("Downloads") {
    NavigationStack { DownloadsView() }
        .environment(DownloadsModel.preview())
        .environment(LibraryModel.preview())
        .environment(PlaybackCoordinator.preview())
}
