import Foundation
import JellyfinMusicCore

/// The disposable artwork and lyrics caches live under `<Caches>/JellyfinMusic` (fixtures:
/// a temporary folder, emptied with `-FinMusicResetPlayback`).
enum CachesFactory {
    static func base(options: LaunchOptions) -> URL {
        if options.usesSampleLibrary {
            return options.sampleDirectory("Caches", keptAcrossLaunches: true)
        }
        return (try? ArtworkCache.base())
            ?? FileManager.default.temporaryDirectory.appending(path: "JellyfinMusic", directoryHint: .isDirectory)
    }
}
