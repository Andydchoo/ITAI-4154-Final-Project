import JellyfinMusicCore
import os

/// `-FinMusicSampleListens` (sample library only): records listens for a few sample songs
/// once the library has synced, through the same path as a real play (`PersonalModel.record`
/// writes the history and tells the downloads), so the real Smart Cache planner caches them.
@MainActor
final class SampleListens {
    private var done = false

    /// Called after each library sync; does its work once, when the account is open.
    func seed(into personal: PersonalModel) {
        guard !done, personal.scope != nil else { return }
        done = true
        do {
            for event in try MockLibraryClient.sampleListens() {
                personal.record(event)
            }
        } catch {
            Logger.finMusic("downloads").error("Sample listens unavailable: \(Redactor.describe(error), privacy: .public)")
        }
    }
}
