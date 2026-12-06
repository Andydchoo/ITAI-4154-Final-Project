import AVFoundation
import JellyfinMusicCore
import MediaPlayer
import Network
import os
import UIKit

/// Connects the playback coordinator to iOS: the audio session (category, interruptions,
/// route changes), Lock Screen and Control Center (Now Playing info and remote commands),
/// and network changes (to retry a waiting recovery at once).
@MainActor
final class PlaybackSystem {
    let coordinator: PlaybackCoordinator
    let artwork: ArtworkStore
    /// Keeps the widgets' snapshot current; nil without the App Group entitlement.
    let widgets: WidgetSnapshotPublisher?

    private var observers: [any NSObjectProtocol] = []
    private let pathMonitor = NWPathMonitor()
    private var lastPath: (satisfied: Bool, interfaces: [NWInterface.InterfaceType])?
    /// What the current network allows (downloads gate on it; cellular picks the stream quality).
    private(set) var networkAccess: NetworkAccess = .unmetered
    var onNetworkChange: ((NetworkAccess) -> Void)?
    /// A usable path appeared or its interfaces changed (e.g. Wi-Fi → cellular, VPN on/off):
    /// the app checks the server's addresses again.
    var onPathChange: (() -> Void)?
    private var artworkTrackID: String?
    /// The coordinator's `connectionRevision` when the artwork was last requested.
    private var artworkRevision: Int?
    private var artworkTask: Task<Void, Never>?
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var sessionActive = false
    /// The last activation started (`activateSessionIfNeeded`), for FinMusic's own engine to wait on.
    private var sessionActivation: Task<Bool, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private static let logger = Logger.finMusic("playback")

    init(coordinator: PlaybackCoordinator, artwork: ArtworkStore, widgets: WidgetSnapshotPublisher?) {
        self.coordinator = coordinator
        self.artwork = artwork
        self.widgets = widgets
        configureSession()
        observeSession()
        observeTermination()
        configureRemoteCommands()
        monitorNetwork()
        coordinator.onNowPlayingChange = { [weak self] in self?.update() }
    }

    // MARK: - Audio session

    private func configureSession() {
        let signpost = Signposts.poi.beginInterval("Audio session category")
        defer { Signposts.poi.endInterval("Audio session category", signpost) }
        do {
            // Long-form audio: music, routed as a whole to AirPlay 2 or Bluetooth.
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        } catch {
            Self.logger.error("Audio session category failed: \(Redactor.describe(error), privacy: .public)")
        }
    }

    /// The category is set at launch (it must be in place before anything plays); activation
    /// waits for the audio server, and iOS warns that calling it on the main thread can make
    /// the UI unresponsive, so it runs off it. The engine's clock waits for it
    /// (`activateSessionForEngine`).
    private func activateSessionIfNeeded() {
        guard !sessionActive else { return }
        sessionActive = true
        sessionActivation = Task { [weak self] in
            do {
                try await Self.activateSession()
                return true
            } catch {
                Self.logger.error("Audio session activation failed: \(Redactor.describe(error), privacy: .public)")
                self?.sessionActive = false
                return false
            }
        }
    }

    /// For FinMusic's own engine (Phase 34, C5), whose renderer doesn't activate the session by
    /// itself: the same activation, awaited. It starts one if none is active (the
    /// same flag and off-main call as above) and returns its answer; with the session active
    /// already, the finished activation answers at once.
    func activateSessionForEngine() async -> Bool {
        activateSessionIfNeeded()
        guard let sessionActivation else { return sessionActive }
        return await sessionActivation.value
    }

    @concurrent
    nonisolated private static func activateSession() async throws {
        let signpost = Signposts.poi.beginInterval("Audio session activation")
        defer { Signposts.poi.endInterval("Audio session activation", signpost) }
        try AVAudioSession.sharedInstance().setActive(true)
    }

    private func observeSession() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                guard let self else { return }
                switch type {
                case .began:
                    self.sessionActive = false
                    self.coordinator.interruptionBegan()
                case .ended:
                    self.coordinator.interruptionEnded(shouldResume: options.contains(.shouldResume))
                default:
                    break
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                // Headphones unplugged or a Bluetooth device gone: pause, as iOS apps should.
                if reason == .oldDeviceUnavailable {
                    self?.coordinator.outputRouteLost()
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sessionActive = false
                self.configureSession()
                // The player is orphaned too: paused, and a new one opens the song on play.
                self.coordinator.mediaServicesWereReset()
            }
        })
    }

    /// iOS posts this when it ends a running app, also when the user swipes it away in the app
    /// switcher while it plays in the background (not when it was suspended: then the widget
    /// already shows it paused). The audio stops, so the widgets say "Paused" at once.
    private func observeTermination() {
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.widgets?.appWillTerminate(self.coordinator.widgetState)
            }
        })
    }

    // MARK: - Remote commands (Lock Screen, Control Center, headphones, CarPlay later)
    // Handlers and the network monitor's callback are `@Sendable`, so they carry no main-actor
    // isolation of their own (iOS may call them off the main thread); they hop to the main
    // actor themselves.

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlaybackCoordinator) -> Void) {
            command.isEnabled = true
            command.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    action(self.coordinator)
                }
                return .success
            }
        }
        handle(center.playCommand) { $0.play() }
        handle(center.pauseCommand) { $0.pause() }
        handle(center.togglePlayPauseCommand) { $0.togglePlayPause() }
        handle(center.nextTrackCommand) { $0.next() }
        handle(center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.coordinator.seek(to: position) }
            return .success
        }
        center.changeRepeatModeCommand.isEnabled = true
        center.changeRepeatModeCommand.addTarget { @Sendable [weak self] event in
            guard let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            let mode: RepeatMode = switch event.repeatType {
            case .one: .one
            case .all: .all
            default: .off
            }
            Task { @MainActor in self?.coordinator.setRepeatMode(mode) }
            return .success
        }
        // Smart Shuffle (any shuffle request from the system turns it on).
        center.changeShuffleModeCommand.isEnabled = true
        center.changeShuffleModeCommand.addTarget { @Sendable [weak self] event in
            guard let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            let on = event.shuffleType != .off
            Task { @MainActor in self?.coordinator.setShuffle(on) }
            return .success
        }
        // Not offered: skip intervals, seeking by holding.
        for command in [center.skipForwardCommand, center.skipBackwardCommand,
                        center.seekForwardCommand, center.seekBackwardCommand, center.likeCommand,
                        center.dislikeCommand, center.bookmarkCommand] {
            command.isEnabled = false
        }
    }

    // MARK: - Now Playing info

    private func update() {
        if coordinator.wantsToPlay {
            activateSessionIfNeeded()
        }
        holdBackgroundTimeWhileRecovering()
        // Song, play state, a seek or another account: written only if the widget would change.
        widgets?.publish(coordinator.widgetState, revision: coordinator.connectionRevision)
        let center = MPNowPlayingInfoCenter.default()
        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = coordinator.canSkipForward
        commands.previousTrackCommand.isEnabled = coordinator.canSkipBack
        guard let item = coordinator.current else {
            center.nowPlayingInfo = nil
            artworkTrackID = nil
            nowPlayingArtwork = nil
            return
        }
        let track = item.track
        if artworkTrackID != track.id {
            artworkTrackID = track.id
            nowPlayingArtwork = nil
            loadArtwork(for: track)
        } else if nowPlayingArtwork == nil, artworkRevision != coordinator.connectionRevision {
            // The last attempt may have failed before or without a working connection.
            loadArtwork(for: track)
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistName,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: coordinator.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: coordinator.status == .playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let album = track.albumTitle { info[MPMediaItemPropertyAlbumTitle] = album }
        if let duration = coordinator.duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let index = coordinator.queue.currentIndex {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = index
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = coordinator.queue.items.count
        }
        if let nowPlayingArtwork { info[MPMediaItemPropertyArtwork] = nowPlayingArtwork }
        center.nowPlayingInfo = info
        commands.changeRepeatModeCommand.currentRepeatType = switch coordinator.queue.repeatMode {
        case .off: .off
        case .all: .all
        case .one: .one
        }
        commands.changeShuffleModeCommand.currentShuffleType = coordinator.isShuffled ? .items : .off
    }

    /// With no audio playing, iOS may suspend a background app within seconds, which would
    /// stop the retries after a network loss on the Lock Screen. A background task gives
    /// them about 30 s, which covers the backoff (1 + 2 + 4 + 8 + 16 s).
    private func holdBackgroundTimeWhileRecovering() {
        let needsTime: Bool
        switch coordinator.status {
        case .recovering, .buffering, .loading: needsTime = coordinator.wantsToPlay
        default: needsTime = false
        }
        if needsTime, backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Playback recovery") { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
        } else if !needsTime {
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func loadArtwork(for track: Track) {
        artworkRevision = coordinator.connectionRevision
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let self, let image = await self.artwork.image(for: track, size: .header),
                  !Task.isCancelled, self.artworkTrackID == track.id else { return }
            self.nowPlayingArtwork = Self.lockScreenArtwork(image)
            self.update()
        }
    }

    /// The app target is main-actor isolated by default, so a closure written in a
    /// main-actor method is main-actor code. iOS calls the artwork handler on a background
    /// queue, which then crashed in `_dispatch_assert_queue_fail` (on the iPhone).
    /// Built here, outside the main actor, the handler has no isolation.
    nonisolated static func lockScreenArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    // MARK: - Network

    /// A path that becomes usable again, or switches between Wi-Fi and cellular, lets a
    /// waiting recovery retry now (with fresh alias checks) instead of after its backoff.
    /// Without a path, a song that isn't downloaded waits for one (`waitingForNetwork`).
    private func monitorNetwork() {
        pathMonitor.pathUpdateHandler = { @Sendable [weak self] path in
            let satisfied = path.status == .satisfied
            let interfaces = path.availableInterfaces.map(\.type)
            let access: NetworkAccess = !satisfied ? .offline : (path.isExpensive || path.isConstrained ? .metered : .unmetered)
            Task { @MainActor in
                guard let self else { return }
                self.coordinator.isNetworkAvailable = satisfied
                if access != self.networkAccess {
                    self.networkAccess = access
                    self.onNetworkChange?(access)
                }
                let previous = self.lastPath
                self.lastPath = (satisfied, interfaces)
                guard satisfied, let previous, !previous.satisfied || previous.interfaces != interfaces else { return }
                self.coordinator.networkBecameAvailable()
                self.onPathChange?()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.AC.FinMusic.path"))
    }
}
