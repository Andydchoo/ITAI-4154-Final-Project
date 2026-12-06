import JellyfinMusicCore

/// Favorites, listening history and playlist edits of the signed-in account, sent through
/// its verified connection; with `-FinMusicMockLibrary`, through the fixture source's
/// in-memory server.
enum PersonalFactory {
    static func make(options: LaunchOptions, accounts: AccountsModel) -> PersonalModel {
        if let behavior = options.mockLibrary {
            return PersonalModel(clients: SampleLibrarySource(behavior: behavior))
        }
        return PersonalModel(clients: accounts)
    }
}
