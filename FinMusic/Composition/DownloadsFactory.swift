import Foundation
import JellyfinMusicCore
import os

/// Builds the downloads model.
///
/// - Real accounts: files under `<Application Support>/JellyfinMusic` (Pinned, SmartCache,
///   Staging), transfers through a **background** `URLSession` so they continue while the
///   app is suspended. iOS decides when background transfers run (they may wait for Wi-Fi,
///   pause in Low Power Mode, or be delayed; force-quitting the app cancels them until the
///   next launch). A transfer that sends nothing for 20 s, or can't connect, is redone with a
///   foreground session (`FallbackDownloadTransport`), e.g. if the system's transfer daemon
///   can't reach a server on the local network.
/// - `-FinMusicMockLibrary`: a fresh temporary folder each launch (like the fixture
///   library) and a foreground session, since the fixture "server" is local files.
enum DownloadsFactory {
    static let backgroundSessionIdentifier = "com.AC.FinMusic.downloads"
    static let settingsKey = "downloadSettings"

    /// The model, and the background session's transport (nil with fixtures) for relaunch events.
    static func make(options: LaunchOptions, accounts: AccountsModel) -> (DownloadsModel, URLSessionDownloadTransport?) {
        let location: DownloadLocation
        let transport: any DownloadTransport
        var background: URLSessionDownloadTransport?
        let sources: any DownloadSourceProvider
        if let behavior = options.mockLibrary {
            location = DownloadLocation(baseDirectory: options.sampleDirectory("Downloads"))
            transport = URLSessionDownloadTransport(mode: .foreground, stagingDirectory: location.stagingDirectory)
            sources = SampleLibrarySource(behavior: behavior)
        } else {
            do {
                location = try DownloadLocation.applicationSupport()
            } catch {
                Logger.finMusic("downloads")
                    .error("No Application Support directory: \(Redactor.describe(error), privacy: .public)")
                location = DownloadLocation(baseDirectory: FileManager.default.temporaryDirectory.appending(path: "JellyfinMusic"))
            }
            let session = URLSessionDownloadTransport(
                mode: .background(identifier: backgroundSessionIdentifier), stagingDirectory: location.stagingDirectory
            )
            background = session
            transport = FallbackDownloadTransport(
                primary: session,
                fallback: URLSessionDownloadTransport(mode: .foreground, stagingDirectory: location.stagingDirectory)
            )
            sources = accounts
        }
        let model = DownloadsModel(
            location: location, transport: transport, sources: sources,
            settings: loadSettings(), persistSettings: saveSettings
        )
        return (model, background)
    }

    static func loadSettings() -> DownloadSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              let settings = try? JSONDecoder().decode(DownloadSettings.self, from: data)
        else { return DownloadSettings() }
        return settings
    }

    static func saveSettings(_ settings: DownloadSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }
}
