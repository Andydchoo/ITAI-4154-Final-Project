import Foundation

/// The bundled fixture library as a source: previews, UI tests, and the
/// `-FinMusicMockLibrary` launch option.
@MainActor
public final class SampleLibrarySource: LibrarySource {
    public let behavior: MockLibraryClient.Behavior
    /// Favorites, plays and playlist edits of this launch (in memory).
    public let personalServer = SamplePersonalServer()

    public init(behavior: MockLibraryClient.Behavior = .sampleLibrary) {
        self.behavior = behavior
    }

    public var libraryScope: LibraryScope? { .sample }
    public var isConnected: Bool { true }

    public func libraryClient(for scope: LibraryScope) async throws -> any LibraryClient {
        MockLibraryClient(behavior: behavior)
    }

    public func reconnect() async {}
}

extension SampleLibrarySource: PersonalClientProvider {
    public func personalClient(for scope: LibraryScope) async throws -> any PersonalClient {
        guard scope == .sample else { throw ConnectionError.notCurrentAccount }
        return SamplePersonalClient(server: personalServer, scope: scope)
    }
}
