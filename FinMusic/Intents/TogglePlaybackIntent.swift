import AppIntents
import JellyfinMusicShared

/// The widgets' playback buttons. This file belongs to both the app and the widget
/// extension (Target Membership): the widget needs the types for `Button(intent:)`, and
/// because they're `AudioPlaybackIntent`s, iOS runs `perform()` in the app's process
/// (launching the app in the background if needed), never in the widget. So the widget
/// holds no token and starts no audio itself. Apple: "if the intent conforms to
/// AudioPlaybackIntent … the system performs the app intent in the app's process", and the
/// widget's timeline is reloaded when `perform()` returns.
/// Set by the app at launch. In the widget extension it stays nil (never called there).
enum WidgetPlaybackHandler {
    @MainActor static var perform: (@MainActor (WidgetCommand) async -> Void)?
}

nonisolated struct TogglePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"
    static let description = IntentDescription("Plays or pauses the music in FinMusic.")
    /// Only the widget's button; not offered in Shortcuts or Siri suggestions.
    static let isDiscoverable = false
    /// Works on the locked iPhone, like the system's own play/pause on the Lock Screen.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await WidgetPlaybackHandler.perform?(.togglePlayPause)
        return .result()
    }
}

/// The medium widget's next button.
nonisolated struct NextSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next Song"
    static let description = IntentDescription("Skips to the next song in FinMusic.")
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await WidgetPlaybackHandler.perform?(.next)
        return .result()
    }
}

/// The medium widget's previous button: like the app's, it restarts a song that is past its
/// first seconds.
nonisolated struct PreviousSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Previous Song"
    static let description = IntentDescription("Goes back to the previous song in FinMusic.")
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await WidgetPlaybackHandler.perform?(.previous)
        return .result()
    }
}
