import Foundation

/// The number-only lines the proof writes to the playback log (so a Diagnostics export carries
/// them) and shows on its screen.
///
/// Every line is the prefix, then words from a fixed list and numbers: song tags (small integers
/// the caller picked), samples, ticks, bytes, counts and seconds with millisecond precision.
/// None of these functions takes a title, an artist, an album, a lyric or a URL, so none can
/// carry one.
public enum EngineProofLog {
    public static let prefix = "ENGINE-PROOF"

    /// The fixed words of every line except the failure ones (whose words are the names of the
    /// engine's failure cases: letters only, no text from a song or a server).
    public static let vocabulary: Set<String> = [
        "network", "refused", "start", "pause", "play", "stop", "scrub", "song", "sample", "sound", "pick",
        "refill", "asked", "resumed", "landing", "dropped", "askedTick", "bufferTick", "bufferEnd", "engine",
        "toSound", "bytes", "requests", "arrived", "yes", "no", "none", "clockSample", "opened", "rate", "bits",
        "channels", "total", "stalled", "songChanged", "join", "joinTick", "ended", "nextFailed", "nextDropped",
        "failed", "flushedAutomatically", "outputConfigurationChanged", "interruption", "began", "shouldResume",
        "routeLost", "reason", "user", "appPlayer", "screen", "engineFailure", "nextQueued", "session",
        "activated", "wifi", "wired", "cellular", "other", "playing", "paused", "waiting", "idle", "metered",
        "landingByte", "clockRan", "sinceStarted", "audioStart", "length", "parts", "source", "loadSent",
        // The app, the audio session and the renderer (after the iPhone's first timer test).
        "app", "enteredBackground", "willEnterForeground", "becameActive", "willResignActive", "active", "inactive",
        "background", "mediaServicesLost", "mediaServicesReset", "route", "unknown", "newDeviceAvailable",
        "oldDeviceUnavailable", "categoryChange", "override", "wakeFromSleep", "noSuitableRouteForCategory",
        "routeConfigurationChange", "default", "appWasSuspended", "builtInMicMuted", "sceneWasBackgrounded",
        "routeDisconnected", "deviceUnauthenticated", "activationFailed", "code", "otherAudio", "silenceHint",
        "renderer", "status", "rendering", "made", "ahead", "state", "stuck", "stuckAfterRecovery", "recovered",
        "recovery", "categorySet", "needsRebuild", "builtInSpeaker", "headphones", "bluetooth", "airplay", "car",
        // The notices' words.
        "noSong", "noAccount", "offline", "notFLAC", "notDirect", "nextNotFLAC", "nextNotDirect", "nextUnavailable",
        "outputNotStarted"
    ]

    private static func line(_ tokens: [String]) -> String {
        ([prefix] + tokens).joined(separator: " ")
    }

    private static func number(_ value: Int64?) -> String { value.map(String.init) ?? "none" }
    private static func yesNo(_ value: Bool?) -> String { value.map { $0 ? "yes" : "no" } ?? "none" }

    /// The network's kind, and whether the app's rule calls it metered (expensive or constrained).
    public static func network(_ kind: EngineProofNetwork, isMetered: Bool) -> String {
        line(["network", kind.rawValue, "metered", yesNo(isMetered)])
    }

    public static func refused(_ notice: EngineProofNotice) -> String {
        line(["refused", notice.word])
    }

    /// What the user tapped.
    public enum UserAction: String, Sendable {
        case start, pause, play, stop
    }

    public static func user(_ action: UserAction) -> String {
        line([action.rawValue])
    }

    public static func stop(reason: StopReason) -> String {
        line(["stop", "reason", reason.rawValue])
    }

    public enum StopReason: String, Sendable {
        case user, appPlayer, screen, engineFailure, network
    }

    public static func scrub(song: Int, sample: Int64) -> String {
        line(["scrub", "song", String(song), "sample", String(sample)])
    }

    public static func opened(
        song: Int, sampleRate: Int, bitsPerSample: Int, channels: Int, totalSamples: Int64, audioStart: Int64, fileLength: Int64
    ) -> String {
        line(["opened", "song", String(song), "rate", String(sampleRate), "bits", String(bitsPerSample),
              "channels", String(channels), "total", String(totalSamples), "audioStart", String(audioStart),
              "length", String(fileLength)])
    }

    /// The parts of a pick's "to sound", seconds from the tap: the source known, the audio
    /// session active, the load sent to the engine.
    public static func pickParts(source: Double?, session: Double?, loadSent: Double?) -> String {
        line(["parts", "source", EngineProofMath.text(seconds: source), "session", EngineProofMath.text(seconds: session),
              "loadSent", EngineProofMath.text(seconds: loadSent)])
    }

    public static func sound(_ sound: EngineProofSound) -> String {
        line([
            "sound", sound.kind.rawValue, "song", String(sound.song), "asked", String(sound.askedSample),
            "resumed", number(sound.resumedAtSample), "landing", number(sound.landingFirstSample),
            "dropped", number(sound.samplesDropped), "landingByte", number(sound.landingFrameBytes?.lowerBound),
            "askedTick", number(sound.askedTick),
            "bufferTick", number(sound.firstBufferTick), "bufferEnd", number(sound.firstBufferEndSample),
            "engine", EngineProofMath.text(seconds: sound.engineSeconds),
            "toSound", EngineProofMath.text(seconds: sound.toSoundSeconds),
            "bytes", number(sound.bytesAtSound), "requests", sound.requestsSinceRequest.map(String.init) ?? "none",
            "arrived", yesNo(sound.landingArrivedBefore), "clockSample", number(sound.clockSampleAtFirstMove),
            "clockRan", EngineProofMath.text(seconds: sound.clockRanSeconds),
            "sinceStarted", EngineProofMath.text(seconds: sound.sinceStartedSeconds)
        ])
    }

    public static func stalled(song: Int, sample: Int64) -> String {
        line(["stalled", "song", String(song), "sample", String(sample)])
    }

    public static func resumed(song: Int, sample: Int64, stalledSeconds: Double) -> String {
        line(["resumed", "song", String(song), "sample", String(sample), "stalled", EngineProofMath.text(seconds: stalledSeconds)])
    }

    /// The clock went on into the next song: its sample when the proof saw it, and the join's
    /// tick on the timeline as the engine said it.
    public static func join(song: Int, clockSample: Int64?, joinTick: Int64?) -> String {
        line(["join", "song", String(song), "clockSample", number(clockSample), "joinTick", number(joinTick)])
    }

    public static func ended(song: Int) -> String {
        line(["ended", "song", String(song)])
    }

    public static func nextQueued(song: Int) -> String {
        line(["nextQueued", "song", String(song)])
    }

    public static func nextFailed(song: Int, failure: EngineFailure) -> String {
        line(["nextFailed", "song", String(song)] + words(of: failure))
    }

    public static func nextDropped(song: Int) -> String {
        line(["nextDropped", "song", String(song)])
    }

    public static func failed(_ failure: EngineFailure) -> String {
        line(["failed"] + words(of: failure))
    }

    public static func flushedAutomatically(song: Int?, sample: Int64?) -> String {
        line(["flushedAutomatically", "song", song.map(String.init) ?? "none", "sample", number(sample)])
    }

    public static var outputConfigurationChanged: String { line(["outputConfigurationChanged"]) }
    /// An interruption began, with its reason when the notification carries one.
    public static func interruptionBegan(reason: EngineProofInterruptionReason?) -> String {
        line(["interruption", "began", "reason", reason?.rawValue ?? "none"])
    }
    public static func interruptionEnded(shouldResume: Bool) -> String {
        line(["interruption", "ended", "shouldResume", shouldResume ? "yes" : "no"])
    }
    public static var routeLost: String { line(["routeLost"]) }
    public static var sessionActivated: String { line(["session", "activated"]) }

    /// Every route change, by its reason's word (never a port's name).
    public static func routeChange(_ reason: EngineProofRouteReason) -> String {
        line(["route", "reason", reason.rawValue])
    }

    public static func app(_ transition: EngineProofAppTransition) -> String {
        line(["app", transition.rawValue])
    }

    public static var mediaServicesLost: String { line(["session", "mediaServicesLost"]) }
    public static var mediaServicesReset: String { line(["session", "mediaServicesReset"]) }
    /// After a media services reset while paused: the category set again, the session not activated.
    public static var categorySet: String { line(["session", "categorySet"]) }

    /// A Play's activation of the session: nil when it activated, otherwise the error's code.
    public static func activation(errorCode: Int?) -> String {
        guard let errorCode else { return sessionActivated }
        return line(["session", "activationFailed", "code", String(errorCode)])
    }

    public static func sessionFacts(_ facts: EngineProofSessionFacts) -> String {
        line(["session"] + factWords(facts))
    }

    private static func factWords(_ facts: EngineProofSessionFacts) -> [String] {
        ["otherAudio", yesNo(facts.isOtherAudioPlaying), "silenceHint", yesNo(facts.secondaryAudioShouldBeSilencedHint)]
    }

    /// The renderer as the output's snapshot says it: status, error code, the clock's rate, the
    /// renderers made, the seconds enqueued ahead, the engine's state.
    public static func renderer(_ snapshot: EngineOutput.Snapshot) -> String {
        line(["renderer"] + rendererWords(snapshot))
    }

    private static func rendererWords(_ snapshot: EngineOutput.Snapshot) -> [String] {
        ["status", snapshot.rendererStatus.rawValue, "code", snapshot.rendererErrorCode.map(String.init) ?? "none",
         "rate", decimal(snapshot.clockRate), "made", String(snapshot.renderersMade),
         "ahead", EngineProofMath.text(seconds: snapshot.secondsAhead), "state", stateWord(snapshot.state),
         "song", snapshot.song.map(String.init) ?? "none", "sample", number(snapshot.sample)]
    }

    /// A rate as a plain number with three decimals (`1.000`), the same on every locale.
    private static func decimal(_ value: Float) -> String {
        let value = Double(value)
        guard value.isFinite else { return "none" }
        return String(format: "%.3f", locale: nil, value)
    }

    /// The watchdog found the clock standing while it should run (`afterRecovery`: still, after
    /// the renderer was rebuilt; the proof stops trying). `route`: the kind of the current
    /// output (nil: none), so a slow Bluetooth start can be told apart.
    public static func stuck(
        _ snapshot: EngineOutput.Snapshot, app: EngineProofAppState, route: EngineProofRouteKind?, facts: EngineProofSessionFacts,
        afterRecovery: Bool
    ) -> String {
        line([afterRecovery ? "stuckAfterRecovery" : "stuck"] + rendererWords(snapshot) + ["app", app.rawValue, "route", route?.rawValue ?? "none"]
            + factWords(facts))
    }

    /// The renderer was lost with the audio server (its error's code): the output waits for a
    /// rebuild.
    public static func rendererNeedsRebuild(code: Int) -> String {
        line(["renderer", "needsRebuild", "code", String(code)])
    }

    public static func recovered(song: Int, sample: Int64) -> String {
        line(["recovered", "song", String(song), "sample", String(sample)])
    }

    /// The engine's state as one word (a failure's details go in the `failed` line).
    static func stateWord(_ state: EngineState) -> String {
        switch state {
        case .idle: "idle"
        case .waiting: "waiting"
        case .playing: "playing"
        case .paused: "paused"
        case .ended: "ended"
        case .failed: "failed"
        }
    }

    /// What an engine failure says on the screen and in the log: the names of its cases and the
    /// numbers in them (offsets, samples, statuses), never a URL or a song's text.
    public static func failureText(_ failure: EngineFailure) -> String {
        words(of: failure).joined(separator: " ")
    }

    static func words(of failure: EngineFailure) -> [String] {
        switch failure {
        case .playback(let inner):
            return ["playback", caseName(inner)]
        case .reader(let inner):
            if case .badFrame(let offset) = inner { return ["reader", "badFrame", "offset", String(offset)] }
            return ["reader", caseName(inner)]
        case .decoder(let inner):
            return ["decoder", decoderName(inner)] + (inner.status.map { ["status", String($0)] } ?? [])
        case .unreadable(let reader, let problem):
            return ["unreadable", reader.rawValue, caseName(problem)]
        case .frameOutOfOrder(let expected, let found):
            return ["frameOutOfOrder", "expected", String(expected), "found", String(found)]
        case .unsupportedSampleRate(let rate):
            return ["unsupportedSampleRate", String(rate)]
        case .unknownLength:
            return ["unknownLength"]
        case .output(let status):
            return ["output", "status", String(status)]
        case .renderer(let code):
            return ["renderer", "code", String(code)]
        case .cancelled:
            return ["cancelled"]
        case .fetcherInUse:
            return ["fetcherInUse"]
        case .inconsistent(let inner):
            return ["inconsistent", caseName(inner)]
        }
    }

    /// Written out: the decoder's error describes itself in sentences.
    private static func decoderName(_ error: FLACDecoderError) -> String {
        switch error {
        case .converterNotCreated: "converterNotCreated"
        case .magicCookieRefused: "magicCookieRefused"
        case .unexpectedOutputFormat: "unexpectedOutputFormat"
        case .decodeFailed: "decodeFailed"
        case .wrongLength: "wrongLength"
        case .unusableFrame: "unusableFrame"
        case .frameTooLarge: "frameTooLarge"
        }
    }

    /// The name of an enum case without its payload (for enums of plain cases).
    private static func caseName<T>(_ value: T) -> String {
        Mirror(reflecting: value).children.first?.label ?? String(describing: value)
    }
}
