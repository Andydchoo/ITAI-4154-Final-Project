#if DEBUG
import AVFoundation
import Foundation
import JellyfinMusicCore
import UIKit

/// The proof's own audio session handling (Phase 33): `PlaybackSystem` activates the session
/// only when the app's player plays and hands interruptions and a lost route to the coordinator
/// only, so the proof does both itself.
///
/// - The category is the app's (`.playback`, mode `.default`, policy `.longFormAudio`), set again
///   before each activation (the same values: a no-op when nothing changed).
/// - **It never deactivates the session.** `PlaybackSystem` keeps its own "active" flag; leaving
///   the session active (as it was after the app's player last played) means the app's player
///   plays again without anything to redo, and a deactivation could cut the app's own player.
/// - An interruption that begins pauses the proof; one that ends changes nothing (the user plays
///   again from the screen). A route lost because a device went away (`.oldDeviceUnavailable`)
///   pauses it, so no sound comes from the speaker.
/// - **What it reports for the log** (after the iPhone's first timer test, whose cause isn't
///   known): every route change's reason, an interruption's reason, the media services lost
///   and reset, and the app going to the background and back. Enum words only: never a port's
///   or a device's name.
@MainActor
final class EngineProofSession {
    var onInterruptionBegan: ((_ reason: EngineProofInterruptionReason?) -> Void)?
    var onInterruptionEnded: ((_ shouldResume: Bool) -> Void)?
    var onOutputRouteLost: (() -> Void)?
    var onRouteChange: ((EngineProofRouteReason) -> Void)?
    var onMediaServicesLost: (() -> Void)?
    var onMediaServicesReset: (() -> Void)?
    var onAppTransition: ((EngineProofAppTransition) -> Void)?

    private var observers: [any NSObjectProtocol] = []

    func startObserving() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            // Only a beginning carries a reason (iOS 14.5 on); the number is mapped in the package.
            let reason = (note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt).map(EngineProofInterruptionReason.init(code:))
            MainActor.assumeIsolated {
                switch type {
                case .began: self?.onInterruptionBegan?(reason)
                case .ended: self?.onInterruptionEnded?(options.contains(.shouldResume))
                default: break
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            let code = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                self?.onRouteChange?(EngineProofRouteReason(code: code ?? 0))
                if code == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.onOutputRouteLost?() }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereLostNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onMediaServicesLost?() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onMediaServicesReset?() }
        })
        let transitions: [(Notification.Name, EngineProofAppTransition)] = [
            (UIApplication.didEnterBackgroundNotification, .enteredBackground),
            (UIApplication.willEnterForegroundNotification, .willEnterForeground),
            (UIApplication.didBecomeActiveNotification, .becameActive),
            (UIApplication.willResignActiveNotification, .willResignActive)
        ]
        for (name, transition) in transitions {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onAppTransition?(transition) }
            })
        }
    }

    func stopObserving() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }

    /// The app's state now, for a log line.
    var appState: EngineProofAppState {
        switch UIApplication.shared.applicationState {
        case .active: .active
        case .inactive: .inactive
        case .background: .background
        @unknown default: .inactive
        }
    }

    /// The session's two facts about other audio, for a log line.
    var facts: EngineProofSessionFacts {
        let session = AVAudioSession.sharedInstance()
        return EngineProofSessionFacts(
            isOtherAudioPlaying: session.isOtherAudioPlaying,
            secondaryAudioShouldBeSilencedHint: session.secondaryAudioShouldBeSilencedHint
        )
    }

    /// The kind of the current route's first output, from its port's type (never its name);
    /// nil when there is no output.
    var routeKind: EngineProofRouteKind? {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType else { return nil }
        switch port {
        case .builtInSpeaker: return .builtInSpeaker
        case .headphones: return .headphones
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return .bluetooth
        case .airPlay: return .airplay
        case .carAudio: return .car
        default: return .other
        }
    }

    /// Sets the app's category and activates the session. Activation waits for the audio
    /// server, so it runs off the main thread (as `PlaybackSystem` does).
    func activate() async throws {
        try await Self.activateSession()
    }

    /// Sets the app's category without activating the session (after a media services reset
    /// while the proof is paused: the reset forgets the category).
    func setCategory() async throws {
        try await Self.setSessionCategory()
    }

    @concurrent
    nonisolated private static func activateSession() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try session.setActive(true)
    }

    @concurrent
    nonisolated private static func setSessionCategory() async throws {
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
    }
}
#endif
