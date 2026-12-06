import Foundation

/// What the proof logs of the app and the audio session around it (after the iPhone's first
/// timer test: Play gave no sound after an interruption, cause unknown), as enum words. The app
/// target maps UIKit's and AVAudioSession's values onto these; the numbers are the SDK's
/// (`AVAudioSessionTypes.h`), so the mapping is tested on the Mac, where AVAudioSession doesn't
/// exist. Nothing here carries a port's or a device's name.

/// The app going to the background and back (`UIApplication`'s notifications).
public enum EngineProofAppTransition: String, Equatable, Sendable {
    case enteredBackground, willEnterForeground, becameActive, willResignActive
}

/// `UIApplication.applicationState` at a moment the proof logs.
public enum EngineProofAppState: String, Equatable, Sendable {
    case active, inactive, background
}

/// `AVAudioSession.RouteChangeReason`, by its number.
public enum EngineProofRouteReason: String, Equatable, Sendable {
    case unknown, newDeviceAvailable, oldDeviceUnavailable, categoryChange, override, wakeFromSleep,
         noSuitableRouteForCategory, routeConfigurationChange

    /// From `AVAudioSessionRouteChangeReasonKey`'s value: 0 unknown, 1 new device, 2 old device
    /// unavailable, 3 category change, 4 override, 6 wake from sleep, 7 no suitable route, 8 route
    /// configuration change (5 isn't used); anything else is `unknown`.
    public init(code: UInt) {
        self = switch code {
        case 1: .newDeviceAvailable
        case 2: .oldDeviceUnavailable
        case 3: .categoryChange
        case 4: .override
        case 6: .wakeFromSleep
        case 7: .noSuitableRouteForCategory
        case 8: .routeConfigurationChange
        default: .unknown
        }
    }
}

/// The kind of the current route's output, from its port's type (never its name): the app maps
/// `AVAudioSession.Port` onto these.
public enum EngineProofRouteKind: String, Equatable, Sendable {
    /// `.builtInSpeaker`.
    case builtInSpeaker
    /// `.headphones` (wired).
    case headphones
    /// `.bluetoothA2DP`, `.bluetoothLE`, `.bluetoothHFP`.
    case bluetooth
    /// `.airPlay`.
    case airplay
    /// `.carAudio`.
    case car
    /// Anything else (the receiver, USB, HDMI, line out and the like).
    case other
}

/// `AVAudioSession.InterruptionReason`, by its number (only an interruption's beginning has one).
public enum EngineProofInterruptionReason: String, Equatable, Sendable {
    /// Another session was activated (the SDK's "default").
    case otherSession = "default"
    case appWasSuspended, builtInMicMuted, sceneWasBackgrounded, routeDisconnected, deviceUnauthenticated
    /// A number the SDK of this build doesn't list.
    case unknown

    /// From `AVAudioSessionInterruptionReasonKey`'s value: 0 default, 1 app was suspended (until
    /// iOS 16), 2 built-in mic muted, 3 scene was backgrounded, 4 route disconnected, 5 device
    /// unauthenticated (3 and 5 are visionOS's).
    public init(code: UInt) {
        self = switch code {
        case 0: .otherSession
        case 1: .appWasSuspended
        case 2: .builtInMicMuted
        case 3: .sceneWasBackgrounded
        case 4: .routeDisconnected
        case 5: .deviceUnauthenticated
        default: .unknown
        }
    }
}

/// The audio session's two facts about other audio, read when the proof plays or is stuck.
public struct EngineProofSessionFacts: Equatable, Sendable {
    public let isOtherAudioPlaying: Bool
    public let secondaryAudioShouldBeSilencedHint: Bool

    public init(isOtherAudioPlaying: Bool, secondaryAudioShouldBeSilencedHint: Bool) {
        self.isOtherAudioPlaying = isOtherAudioPlaying
        self.secondaryAudioShouldBeSilencedHint = secondaryAudioShouldBeSilencedHint
    }
}
