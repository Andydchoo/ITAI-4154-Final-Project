import JellyfinMusicCore
import os
import SwiftUI

/// Play and Smart Shuffle buttons above a list of songs.
struct PlayShuffleButtons: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let tracks: [Track]
    var source: QueueSource?

    var body: some View {
        // Side by side; one above the other at accessibility text sizes.
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Spacing.small))
            : AnyLayout(HStackLayout(spacing: Spacing.medium))
        layout {
            Button {
                player.play(tracks, startAt: 0, from: source)
            } label: {
                Label("Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("playAll")
            Button {
                player.playShuffled(tracks, from: source)
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("shufflePlay")
        }
        .font(.headline)
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(tracks.isEmpty)
    }
}

// MARK: - Playlists list

struct PlaylistListView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PersonalModel.self) private var personal
    @Environment(ListDirections.self) private var directions
    @State private var playlists: [Playlist]?
    @State private var isCreating = false

    private struct Load: Equatable {
        var library: Int
        var personal: Int
        var direction: ListDirection
    }

    var body: some View {
        let direction = directions.playlists
        list
            .refreshable { await library.refresh() }
            .navigationTitle("Playlists")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    // The direction of "On Your Server" only: the Smart Playlists keep their order.
                    NameSortMenu(direction: Binding(
                        get: { directions.playlists },
                        set: { directions.playlists = $0 }
                    ), accessibilityLabel: "Sort Playlists", identifier: "playlistSortMenu")
                    Button("New Playlist", systemImage: "plus") {
                        Signposts.poi.emitEvent("New Playlist")
                        isCreating = true
                    }
                        .disabled(!personal.isConnected)
                        .accessibilityIdentifier("newPlaylist")
                }
            }
            .modifier(NewPlaylistAlert(isPresented: $isCreating))
            // Personal changes too: edits made here show at once, before the server has them.
            .task(id: Load(library: library.revision, personal: personal.revision, direction: direction)) {
                playlists = await personal.playlists(direction: direction)
            }
    }

    private var list: some View {
        List {
            // The user's own playlists first, the ones made on this iPhone under them (the
            // user's order, Phase 27).
            Section("On Your Server") {
                ForEach(playlists ?? []) { playlist in
                    NavigationLink(value: playlist) {
                        PlaylistRow(playlist: playlist)
                    }
                }
                if playlists?.isEmpty == true {
                    Text("No playlists yet.")
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            .themedRows()

            Section {
                ForEach(SmartPlaylistKind.allCases) { kind in
                    NavigationLink(value: kind) {
                        SmartPlaylistRow(kind: kind)
                    }
                }
            } header: {
                Text("Smart Playlists")
            } footer: {
                Text("Made on this iPhone from your listening. They aren't saved to your Jellyfin server.")
            }
            .themedRows()
        }
        .themedBackground()
    }
}

/// "New Playlist" with a name field; creates a private playlist on the server (online),
/// optionally with songs.
struct NewPlaylistAlert: ViewModifier {
    @Environment(PersonalModel.self) private var personal
    @Binding var isPresented: Bool
    var tracks: [Track] = []
    var onCreated: () -> Void = {}
    @State private var name = ""
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .alert("New Playlist", isPresented: $isPresented) {
                TextField("Name", text: $name)
                Button("Create") { create() }
                Button("Cancel", role: .cancel) { name = "" }
            } message: {
                Text("A private playlist on your Jellyfin server.")
            }
            .alert("Couldn't Create the Playlist", isPresented: isShowing($errorMessage)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func create() {
        let name = name
        self.name = ""
        Task {
            do throws(PlaylistActionError) {
                _ = try await personal.createPlaylist(name: name, tracks: tracks)
                onCreated()
            } catch {
                errorMessage = error.message
            }
        }
    }
}

struct PlaylistRow: View {
    let playlist: Playlist

    var body: some View {
        HStack(spacing: Spacing.medium) {
            playlist.artworkView
                .frame(width: ArtworkSize.row)
            VStack(alignment: .leading) {
                Text(playlist.name)
                if let count = playlist.trackCount {
                    Text("^[\(count) song](inflect: true)")
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A Smart Playlist: a different icon and "On this iPhone", so it isn't mistaken for a
/// server playlist.
struct SmartPlaylistRow: View {
    let kind: SmartPlaylistKind

    var body: some View {
        HStack(spacing: Spacing.medium) {
            ArtworkPlaceholder(id: kind.rawValue, systemImage: kind.systemImage)
                .frame(width: ArtworkSize.row)
            VStack(alignment: .leading) {
                Text(kind.title)
                Text("Smart Playlist · On this iPhone")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Playlist detail

struct PlaylistDetailView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PersonalModel.self) private var personal
    @Environment(\.dismiss) private var dismiss
    let playlist: Playlist
    @State private var contents: PlaylistContents?
    @State private var editMode: EditMode = .inactive
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    private var shown: Playlist { contents?.playlist ?? playlist }
    /// Unknown until the server was asked (online); edits are allowed then, and a refusal
    /// shows as a conflict.
    private var canEdit: Bool { contents?.access?.canEdit ?? true }
    private var canDelete: Bool { contents?.access?.canDelete ?? false }

    var body: some View {
        withDialogs
            .alert("Couldn't Change the Playlist", isPresented: isShowing($errorMessage)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .task(id: [library.revision, personal.revision]) { await reload() }
            // Online: what this account may do with it, and the server's current version.
            .task(id: personal.isConnected) {
                guard personal.isConnected else { return }
                await personal.refresh(playlistID: playlist.id)
                await reload()
            }
    }

    private var list: some View {
        Group {
            if canEdit, editMode.isEditing {
                editingRows
            } else {
                browsingList
            }
        }
        .navigationTitle(shown.name)
    }

    /// Edit mode: songs move by their handles, only up and down (`ReorderableRows`), and are
    /// deleted with the red button.
    private var editingRows: some View {
        ReorderableRows(items: contents?.rows ?? [], rowBackground: Palette.card,
                        onMove: { move(from: $0, to: $1) }, onDelete: { delete(at: $0) }) { row in
            PendingMark(isPending: row.isPending) {
                TrackRow(track: row.track, leading: .artwork)
            }
        }
        .background(Palette.background, ignoresSafeAreaEdges: .all)
    }

    private var browsingList: some View {
        let rows = contents?.rows ?? []
        let tracks = rows.map(\.track)
        let source = QueueSource.playlist(id: playlist.id, name: shown.name)
        let onDelete: ((IndexSet) -> Void)? = canEdit ? { if let index = $0.first { delete(at: index) } } : nil
        return List {
            // Only conflicts above the songs: a note that comes and goes there moved the whole
            // list down and back up a second after a drop.
            if let contents, !contents.conflicts.isEmpty {
                Section {
                    PlaylistSyncStatus(contents: contents)
                }
                .themedRows()
            }
            Section {
                PlayShuffleButtons(tracks: tracks, source: source)
                    .listRowBackground(Color.clear)
            }
            Section {
                // Rows are identified by song and copy, so a reload after an edit finds the
                // same rows and nothing is redrawn as removed and inserted.
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    PendingMark(isPending: row.isPending) {
                        PlayableTrackRow(tracks: tracks, index: index, leading: .artwork, source: source)
                    }
                }
                .onDelete(perform: onDelete)
            } footer: {
                if contents?.access?.canEdit == false {
                    Text("This playlist belongs to someone else; you can play it but not change it.")
                } else if let contents, contents.conflicts.isEmpty, contents.pendingCount > 0 {
                    PlaylistSyncStatus(contents: contents)
                }
            }
            .themedRows()
        }
        .themedBackground()
        .overlay { if contents?.rows.isEmpty == true { EmptyListView(title: "No Songs", systemImage: "music.note.list") } }
        .refreshable {
            await library.refresh()
            await personal.refresh(playlistID: playlist.id)
        }
    }

    /// The edit mode is set outside the toolbar, so the toolbar's Edit button and the list
    /// share it (set on the list alone, the button toggled another one and the list never
    /// showed its handles).
    private var withToolbar: some View {
        list.toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                DownloadButton(collection: DownloadCollection(kind: .playlist, itemID: playlist.id))
                if canEdit, contents?.rows.isEmpty == false {
                    EditButton()
                }
                Menu("Playlist Actions", systemImage: "ellipsis.circle") {
                    Button("Rename…", systemImage: "pencil") {
                        newName = shown.name
                        isRenaming = true
                    }
                    .disabled(!canEdit)
                    Button("Delete Playlist…", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                        .disabled(!canDelete || !personal.isConnected)
                }
                .accessibilityIdentifier("playlistActions")
            }
        }
        .environment(\.editMode, $editMode)
    }

    private var withDialogs: some View {
        withToolbar
            .alert("Rename Playlist", isPresented: $isRenaming) {
                TextField("Name", text: $newName)
                Button("Rename") { rename() }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete “\(shown.name)”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete Playlist", role: .destructive) { deletePlaylist() }
            } message: {
                Text("It's deleted from your Jellyfin server, for every device. If it's downloaded, its songs leave this iPhone unless another download keeps them.")
            }
    }

    private func rename() {
        guard let contents else { return }
        let name = newName
        Task {
            await personal.rename(contents, to: name)
            await reload()
        }
    }

    private func deletePlaylist() {
        Task {
            do throws(PlaylistActionError) {
                try await personal.deletePlaylist(playlist.id)
                dismiss()
            } catch {
                errorMessage = error.message
            }
        }
    }

    private func reload() async {
        contents = await personal.contents(of: playlist.id)
    }

    /// Shows the result at once (computed by the package, the same way a reload computes it);
    /// the store's change then reloads once, to the same rows.
    private func move(from: Int, to: Int) {
        guard let contents else { return }
        if let moved = personal.move(from: from, to: to, in: contents) {
            self.contents = moved
        }
    }

    private func delete(at index: Int) {
        guard let contents, contents.rows.indices.contains(index) else { return }
        if let removed = personal.remove(contents.rows[index], in: contents) {
            self.contents = removed
        }
    }
}

/// A playlist song, marked while the server doesn't have it yet.
private struct PendingMark<Content: View>: View {
    let isPending: Bool
    @ViewBuilder let content: Content

    var body: some View {
        content
            .overlay(alignment: .topLeading) {
                if isPending {
                    Image(systemName: "icloud.and.arrow.up")
                        .font(.caption2)
                        .foregroundStyle(Palette.secondaryText)
                        .accessibilityLabel("Not saved to the server yet")
                }
            }
    }
}

/// Edits waiting for the server, or ones that couldn't be made, with what to do about them.
private struct PlaylistSyncStatus: View {
    @Environment(PersonalModel.self) private var personal
    let contents: PlaylistContents

    var body: some View {
        if let conflict = contents.conflicts.first {
            VStack(alignment: .leading, spacing: Spacing.small) {
                Label("Some changes couldn't be made", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(conflict.message)
                    .font(.subheadline)
                Text(conflict == .interrupted
                     ? "The list shows the server's version. Try Again finishes it if the list still fits."
                     : "Nothing was changed on the server. The list shows the server's version.")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
                HStack {
                    Button("Try Again") { Task { await personal.retry(playlistID: contents.playlist.id) } }
                        .disabled(!personal.isConnected)
                    Button("Discard My Changes", role: .destructive) {
                        Task { await personal.discardChanges(playlistID: contents.playlist.id) }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.vertical, Spacing.xSmall)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("playlistConflict")
        } else if personal.isConnected {
            Label("Saving changes to your server…", systemImage: "arrow.triangle.2.circlepath")
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
        } else {
            Label("^[\(contents.pendingCount) change](inflect: true) saved on this iPhone. They're sent when you're back online.",
                  systemImage: "icloud.slash")
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
                .accessibilityIdentifier("playlistPending")
        }
    }
}

// MARK: - Smart Playlists

struct SmartPlaylistView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PersonalModel.self) private var personal
    let kind: SmartPlaylistKind
    @State private var tracks: [Track]?

    var body: some View {
        let tracks = tracks ?? []
        let source = QueueSource(kind: .playlist, name: kind.title)
        List {
            Section {
                PlayShuffleButtons(tracks: tracks, source: source)
                    .listRowBackground(Color.clear)
            }
            Section {
                ForEach(tracks.indices, id: \.self) { index in
                    PlayableTrackRow(tracks: tracks, index: index, leading: .artwork, source: source)
                }
            } footer: {
                Text("\(kind.explanation) Made on this iPhone; not saved to your server.")
            }
            .themedRows()
        }
        .themedBackground()
        .overlay {
            if self.tracks?.isEmpty == true {
                ContentUnavailableView("Nothing Here Yet", systemImage: kind.systemImage,
                                       description: Text(kind.explanation))
            }
        }
        .navigationTitle(kind.title)
        .task(id: [library.revision, personal.revision]) { self.tracks = await personal.smartPlaylist(kind) }
    }
}

// MARK: - Add to Playlist

struct AddToPlaylistView: View {
    @Environment(PersonalModel.self) private var personal
    @Environment(\.dismiss) private var dismiss
    let tracks: [Track]
    @State private var playlists: [Playlist]?
    @State private var isCreating = false
    @State private var duplicate: Playlist?

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Add to Playlist")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .task { playlists = await personal.editablePlaylists() }
                .modifier(NewPlaylistAlert(isPresented: $isCreating, tracks: tracks, onCreated: { dismiss() }))
                .confirmationDialog("Already in “\(duplicate?.name ?? "")”", isPresented: isShowing($duplicate), titleVisibility: .visible) {
                    Button("Add Again") { addAgain() }
                } message: {
                    Text("This song is already in the playlist.")
                }
        }
    }

    private var list: some View {
        List {
            Section {
                Button {
                    isCreating = true
                } label: {
                    Label("New Playlist…", systemImage: "plus")
                }
                .disabled(!personal.isConnected)
            } footer: {
                if !personal.isConnected {
                    Text("A new playlist needs a connection to your server. Songs can be added to your playlists offline; they're sent later.")
                }
            }
            .themedRows()
            Section("Playlists") {
                ForEach(playlists ?? []) { playlist in
                    Button {
                        Task { await choose(playlist) }
                    } label: {
                        // As wide as the row, so the empty space after the name taps too.
                        PlaylistRow(playlist: playlist)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("addToPlaylistRow")
                }
            }
            .themedRows()
        }
        .themedBackground()
    }

    private func choose(_ playlist: Playlist) async {
        let contents = await personal.contents(of: playlist.id)
        if contents?.alreadyHolds(tracks) == true {
            duplicate = playlist
            return
        }
        await personal.add(tracks, to: playlist.id)
        dismiss()
    }

    private func addAgain() {
        guard let duplicate else { return }
        Task {
            await personal.add(tracks, to: duplicate.id)
            dismiss()
        }
    }
}

/// Opens a playlist known only by ID (a widget's "Playing from" link).
struct PlaylistRoute: Hashable {
    let playlistID: String
}

/// Finds the playlist in the saved library, then shows it like any other.
struct PlaylistRouteView: View {
    @Environment(LibraryModel.self) private var library
    let route: PlaylistRoute
    /// Nil until looked up; then the playlist, or nil inside when it isn't in the library.
    @State private var lookup: Playlist??

    var body: some View {
        Group {
            switch lookup {
            case .some(.some(let playlist)):
                PlaylistDetailView(playlist: playlist)
            case .some(.none):
                ContentUnavailableView("Playlist Not Found", systemImage: "music.note.list",
                                       description: Text("It may have been deleted, or the library hasn't been updated yet."))
                    .themedBackground()
            case .none:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .themedBackground()
            }
        }
        .task(id: library.revision) {
            let found = await library.playlist(linkedAs: route.playlistID)
            // Keep showing a found playlist while a sync replaces the list.
            if found != nil || lookup == nil { lookup = .some(found) }
        }
    }
}
