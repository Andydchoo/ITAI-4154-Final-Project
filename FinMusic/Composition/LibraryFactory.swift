import Foundation
import JellyfinMusicCore
import os

/// The library follows the signed-in account and stores it under Application Support. With
/// `-FinMusicMockLibrary` it syncs the fixtures into a fresh temporary store on every launch.
enum LibraryFactory {
    static func make(options: LaunchOptions, accounts: AccountsModel) -> LibraryModel {
        if let behavior = options.mockLibrary {
            return LibraryModel(source: SampleLibrarySource(behavior: behavior),
                                location: LibraryLocation(baseDirectory: options.sampleDirectory("Library")))
        }
        let location: LibraryLocation
        do {
            location = try LibraryLocation.applicationSupport()
        } catch {
            Logger.finMusic("library")
                .error("No Application Support directory: \(Redactor.describe(error), privacy: .public)")
            location = LibraryLocation(baseDirectory: FileManager.default.temporaryDirectory.appending(path: "JellyfinMusic/Library"))
        }
        return LibraryModel(source: accounts, location: location)
    }
}
