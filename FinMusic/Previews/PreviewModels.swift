import Foundation
import JellyfinMusicCore

// The package models on the sample library and in-memory storage, for SwiftUI previews only.

extension LaunchOptions {
    /// The sample library, as the previews run it.
    static let previews = LaunchOptions(arguments: [LaunchOptions.mockLibraryArgument])
}

extension PlaybackCoordinator {
    /// The real player on the fixture tones, for SwiftUI previews.
    static func preview() -> PlaybackCoordinator {
        PlaybackFactory.make(options: .previews, accounts: AccountsModel.preview()).coordinator
    }
}

extension LyricsModel {
    /// No lyrics source, for SwiftUI previews.
    static func preview() -> LyricsModel {
        LyricsModel(serverLyrics: { _ in nil }, serverID: { nil }, provider: nil, cache: nil, isProviderEnabled: false)
    }
}

extension PersonalModel {
    /// Fixture personal data (in memory), for SwiftUI previews.
    static func preview() -> PersonalModel {
        PersonalFactory.make(options: .previews, accounts: AccountsModel.preview())
    }
}

extension DownloadsModel {
    /// Fixture downloads in a temporary folder, for SwiftUI previews.
    static func preview() -> DownloadsModel {
        DownloadsFactory.make(options: .previews, accounts: AccountsModel.preview()).0
    }
}

extension LibraryModel {
    /// The sample library in a temporary store, for SwiftUI previews.
    static func preview(_ behavior: MockLibraryClient.Behavior = .sampleLibrary) -> LibraryModel {
        let base = FileManager.default.temporaryDirectory.appending(path: "FinMusicPreview-\(UUID().uuidString)")
        let model = LibraryModel(source: SampleLibrarySource(behavior: behavior), location: LibraryLocation(baseDirectory: base))
        Task { await model.activate() }
        return model
    }
}

extension AccountsModel {
    /// No servers and in-memory storage, for SwiftUI previews.
    static func preview() -> AccountsModel {
        AccountsFactory.make(options: LaunchOptions(arguments: [LaunchOptions.inMemoryAccountsArgument]))
    }
}
