#if DEBUG
import JellyfinMusicCore
import SwiftUI

/// Settings › Privacy & Diagnostics › Engine Proof (debug builds only): plays the song that is
/// current in the app's player through the engine's own output and shows the measurements of
/// Phase 33. The same numbers go to the playback log, so a Diagnostics export carries them.
struct EngineProofView: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    @Environment(AccountsModel.self) private var accounts
    @State private var player: EngineProofPlayer?

    var body: some View {
        Group {
            if let player {
                EngineProofList(player: player)
            } else {
                ProgressView()
            }
        }
        .themedBackground()
        .navigationTitle("Engine Proof")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard player == nil else { return }
            let made = EngineProofPlayer(coordinator: coordinator, sources: accounts)
            player = made
            made.open()
        }
        // Leaving the screen stops the proof, closes the fetchers and empties the cache folder.
        .onDisappear {
            player?.close()
            player = nil
        }
    }
}

private struct EngineProofList: View {
    let player: EngineProofPlayer
    @State private var isDragging = false
    @State private var dragValue = 0.0

    var body: some View {
        List {
            songSection
            controlsSection
            positionSection
            soundSection(title: "Pick to First Sound", sounds: player.picks.suffix(1), identifier: "engineProofPick")
            soundSection(title: "Latest Scrub", sounds: player.scrubs.suffix(1), identifier: "engineProofScrub")
            outputSection
            soundSection(title: "Latest Rebuild", sounds: player.recoverySounds.suffix(1), identifier: "engineProofRecovery")
            scrubListSection
            joinSection
            logSection
        }
        .accessibilityIdentifier("engineProofList")
    }

    // MARK: - Sections

    private var songSection: some View {
        Section {
            LabeledContent("Song", value: player.title ?? "None")
                .accessibilityIdentifier("engineProofTitle")
            LabeledContent("Format", value: player.format ?? "Not opened")
            LabeledContent("Network", value: player.network.map { $0.text + (player.isMetered ? ", metered" : "") } ?? "Checking…")
                .accessibilityIdentifier("engineProofNetwork")
            LabeledContent("State", value: stateText)
            if let notice = player.notice {
                Text(notice.text)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("engineProofNotice")
            }
            if let failure = player.failureText {
                Text("Failed: \(failure)")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("engineProofFailure")
            }
        } header: {
            Text("Song")
        } footer: {
            Text("Plays the song that is current in the player, as its FLAC original, through the engine's own output. The app's player is paused meanwhile and the proof stops when it plays again.")
        }
        .themedRows()
    }

    private var controlsSection: some View {
        Section {
            Button("Start") { player.start() }
                .disabled(!player.canStart)
                .accessibilityIdentifier("engineProofStart")
            if player.wantsToPlay {
                Button("Pause") { player.pause() }
                    .disabled(!player.canPause)
                    .accessibilityIdentifier("engineProofPause")
            } else {
                Button("Play") { player.play() }
                    .disabled(!player.canControl)
                    .accessibilityIdentifier("engineProofPlay")
            }
            Button("Stop", role: .destructive) { player.stop() }
                .disabled(!player.isActive)
                .accessibilityIdentifier("engineProofStop")
            Button("Then Play the Next Song") { player.queueNext() }
                .disabled(!player.canControl || player.nextQueued)
                .accessibilityIdentifier("engineProofNext")
            if let next = player.nextTitle {
                LabeledContent("Next", value: next)
            }
        } header: {
            Text("Controls")
        }
        .themedRows()
    }

    private var positionSection: some View {
        Section {
            Slider(
                value: Binding(get: { isDragging ? dragValue : player.fraction }, set: { dragValue = $0 }),
                in: 0...1
            ) { editing in
                if editing {
                    dragValue = player.fraction
                    isDragging = true
                } else {
                    // The seek happens on release, not while dragging.
                    isDragging = false
                    player.scrub(toFraction: dragValue)
                }
            }
            .disabled(!player.canScrub)
            .accessibilityIdentifier("engineProofSlider")
            LabeledContent("Position") {
                Text("\(EngineProofMath.text(seconds: player.positionSeconds)) of \(EngineProofMath.text(seconds: player.durationSeconds)) s")
                    .monospacedDigit()
            }
            ArrivedBar(parts: player.parts, position: player.fraction)
                .accessibilityIdentifier("engineProofBar")
        } header: {
            Text("Scrub")
        } footer: {
            Text("The bar marks the parts of the file that have arrived, from the audio's first byte. Bytes are mapped to time by the song's average bitrate, so a mark is approximate: off by more where the music's bitrate varies. Whether a scrub's landing had arrived is measured exactly, from the fetcher.")
        }
        .themedRows()
    }

    @ViewBuilder
    private func soundSection(title: String, sounds: ArraySlice<EngineProofSound>, identifier: String) -> some View {
        if let sound = sounds.last {
            Section {
                ForEach(sound.rows, id: \.label) { row in
                    LabeledContent(row.label, value: row.value)
                }
            } header: {
                Text(title)
            }
            .accessibilityIdentifier(identifier)
            .themedRows()
        }
    }

    private var outputSection: some View {
        Section {
            LabeledContent("Renderer", value: rendererText)
                .accessibilityIdentifier("engineProofRenderer")
            LabeledContent("Rebuilds", value: "\(player.recoveries)")
                .accessibilityIdentifier("engineProofRecoveries")
        } header: {
            Text("Output")
        } footer: {
            Text("When the output's clock doesn't move for a second while it should play, the proof rebuilds the output's renderer once, from the bytes that have arrived.")
        }
        .themedRows()
    }

    private var rendererText: String {
        switch player.rendererStatus {
        case .unknown?: "No audio yet"
        case .rendering?: "Rendering"
        case .failed?: "Failed"
        case nil: "None"
        }
    }

    @ViewBuilder
    private var scrubListSection: some View {
        let scrubs = player.scrubs
        if !scrubs.isEmpty || player.stalls > 0 {
            Section {
                ForEach(Array(scrubs.enumerated()), id: \.offset) { index, sound in
                    LabeledContent("Scrub \(index + 1)") {
                        Text("\(EngineProofMath.text(seconds: sound.toSoundSeconds)) s, \(sound.landingArrivedBefore.map { $0 ? "arrived" : "not arrived" } ?? "?"), \(sound.requestsSinceRequest.map { "\($0) requests with the fill" } ?? "? requests")")
                            .monospacedDigit()
                    }
                }
                LabeledContent("Stalls", value: "\(player.stalls)")
            } header: {
                Text("Scrubs and Stalls")
            }
            .themedRows()
        }
    }

    @ViewBuilder
    private var joinSection: some View {
        if let join = player.join {
            Section {
                LabeledContent("Song at the clock", value: "\(join.song)")
                LabeledContent("Its sample when seen", value: join.clockSample.map(String.init) ?? "none")
                LabeledContent("Join tick (the engine's)", value: join.tick.map(String.init) ?? "none")
            } header: {
                Text("Two Songs in a Row")
            } footer: {
                Text("The second song starts on the tick after the first one's last sample: the join tick is where the engine placed it on the timeline.")
            }
            .themedRows()
        }
    }

    private var logSection: some View {
        Section {
            if player.lines.isEmpty {
                Text("Nothing yet.")
                    .foregroundStyle(Palette.secondaryText)
            }
            ForEach(Array(player.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        } header: {
            Text("Log Lines")
        } footer: {
            Text("The same lines go to the playback log (Diagnostics), with numbers only.")
        }
        .themedRows()
    }

    private var stateText: String {
        switch player.phase {
        case .idle: "Stopped"
        case .preparing: "Preparing"
        case .stopping: "Stopping"
        case .running:
            switch player.engineState {
            case .idle?, nil: "Opening"
            case .waiting?: "Waiting for data"
            case .playing?: "Playing"
            case .paused?: "Paused"
            case .ended?: "Ended"
            case .failed?: "Failed"
            }
        }
    }
}

/// The song's bar with the arrived parts marked and the position as a thin line.
private struct ArrivedBar: View {
    let parts: [EngineProofBar.Part]
    let position: Double

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: bounds, cornerRadius: 3), with: .color(Palette.secondaryText.opacity(0.25)))
            for part in parts {
                let rect = CGRect(x: part.start * size.width, y: 0, width: max(1, (part.end - part.start) * size.width), height: size.height)
                context.fill(Path(rect), with: .color(.accentColor))
            }
            context.fill(Path(CGRect(x: min(max(position, 0), 1) * size.width - 1, y: 0, width: 2, height: size.height)), with: .color(.primary))
        }
        .frame(height: 12)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .accessibilityElement()
        .accessibilityLabel("Arrived parts of the file, approximate")
    }
}
#endif
