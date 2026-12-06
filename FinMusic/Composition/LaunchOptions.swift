import Foundation
import JellyfinMusicCore

/// What the launch arguments ask for, parsed once at start-up (`LaunchOptions.current`). UI
/// tests and manual checks use them; a normal launch has none.
struct LaunchOptions: Sendable {
    static let mockLibraryArgument = "-FinMusicMockLibrary"
    static let inMemoryAccountsArgument = "-FinMusicInMemoryAccounts"
    static let resetPlaybackArgument = "-FinMusicResetPlayback"
    static let resetPreferencesArgument = "-FinMusicResetPreferences"
    static let preferencesJSONArgument = "-FinMusicPreferencesJSON"
    static let aboutLinksJSONArgument = "-FinMusicAboutLinksJSON"
    static let crashForTestingArgument = "-FinMusicCrashForTesting"
    static let sampleListensArgument = "-FinMusicSampleListens"

    /// `-FinMusicMockLibrary sample|empty|failure`: the bundled sample library instead of a
    /// server. Nil for the real, account-backed library.
    let mockLibrary: MockLibraryClient.Behavior?
    /// `-FinMusicInMemoryAccounts`: the Keychain and the profile file are neither read nor written.
    let inMemoryAccounts: Bool
    /// `-FinMusicResetPlayback`: the sample library's saved queue and caches start empty.
    /// Otherwise they survive a relaunch, so UI tests can check one.
    let resetsPlayback: Bool
    /// `-FinMusicResetPreferences`: the preferences start from their defaults.
    let resetsPreferences: Bool
    /// `-FinMusicPreferencesJSON '<AppPreferences JSON>'`: the preferences to start from, e.g.
    /// light mode or Reduce Motion for screenshots.
    let preferencesJSON: Data?
    /// `-FinMusicAboutLinksJSON '<{"FinMusicTermsURL": "…"}>'`: About rows for a build without
    /// configured addresses.
    let aboutLinksJSON: Data?
    /// `-FinMusicSampleListens`, only with the sample library: a few of its songs get two
    /// listens each after the first sync, so Smart Cache keeps them (UI tests of the
    /// Downloads screen). Ignored for a real account.
    let seedsSampleListens: Bool
    #if DEBUG
    /// `-FinMusicCrashForTesting`: the app crashes 3 s after launch (Debug builds only), so
    /// the crash-report path can be checked on a device.
    let crashesForTesting: Bool
    #endif

    static let current = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)

    init(arguments: [String]) {
        mockLibrary = MockLaunchOption.behavior(from: arguments)
        inMemoryAccounts = arguments.contains(Self.inMemoryAccountsArgument)
        resetsPlayback = arguments.contains(Self.resetPlaybackArgument)
        resetsPreferences = arguments.contains(Self.resetPreferencesArgument)
        preferencesJSON = Self.value(after: Self.preferencesJSONArgument, in: arguments)
        aboutLinksJSON = Self.value(after: Self.aboutLinksJSONArgument, in: arguments)
        seedsSampleListens = mockLibrary == .sampleLibrary && arguments.contains(Self.sampleListensArgument)
        #if DEBUG
        crashesForTesting = arguments.contains(Self.crashForTestingArgument)
        #endif
    }

    /// The app runs on the sample library: fixtures, temporary folders, no Keychain.
    var usesSampleLibrary: Bool { mockLibrary != nil }

    /// A folder for the sample library's data, `<tmp>/FinMusicSample<name>`: emptied at every
    /// launch, or, if `keptAcrossLaunches`, only with `-FinMusicResetPlayback`.
    func sampleDirectory(_ name: String, keptAcrossLaunches: Bool = false) -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "FinMusicSample\(name)", directoryHint: .isDirectory)
        if !keptAcrossLaunches || resetsPlayback {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private static func value(after argument: String, in arguments: [String]) -> Data? {
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1) else { return nil }
        return Data(arguments[index + 1].utf8)
    }
}

/// `-FinMusicMockLibrary sample|empty|failure`: lets UI tests and manual checks use the
/// bundled sample library instead of a server.
enum MockLaunchOption {
    static let argument = LaunchOptions.mockLibraryArgument

    /// Nil when the argument is absent (the real, account-backed library).
    static func behavior(from arguments: [String]) -> MockLibraryClient.Behavior? {
        guard let index = arguments.firstIndex(of: argument) else { return nil }
        guard arguments.indices.contains(index + 1) else { return .sampleLibrary }
        switch arguments[index + 1] {
        case "empty": return .empty
        case "failure": return .failure(.unavailable)
        default: return .sampleLibrary
        }
    }
}
