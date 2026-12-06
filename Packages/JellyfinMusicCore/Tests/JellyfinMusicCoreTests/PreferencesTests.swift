import Foundation
import Testing
@testable import JellyfinMusicCore

@MainActor
@Suite("Preferences")
struct PreferencesTests {
    func defaults() -> UserDefaults {
        let name = "FinMusicPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsAreSystemAppearanceAndNoThirdPartyLookups() {
        let model = PreferencesModel(defaults: defaults())
        #expect(model.preferences.appearance == .system)
        #expect(model.preferences.accent == .standard)
        #expect(model.preferences.artworkSize == .medium)
        #expect(!model.preferences.reduceMotion)
        #expect(model.preferences.artworkBackground)
        #expect(!model.preferences.lyricsProviderEnabled, "LRCLIB is off until the user turns it on")
        #expect(model.preferences.lyricsWordHighlight)
    }

    @Test func changesAreSavedAtOnceAndReadBackNextLaunch() {
        let store = defaults()
        let model = PreferencesModel(defaults: store)
        var changes: [AppPreferences] = []
        model.onChange = { changes.append($0) }
        model.preferences.appearance = .dark
        model.preferences.accent = .teal
        model.preferences.artworkSize = .large
        model.preferences.reduceMotion = true
        model.preferences.artworkBackground = false
        model.preferences.lyricsProviderEnabled = true
        model.preferences.lyricsWordHighlight = false
        #expect(changes.count == 7)
        model.preferences.accent = .teal
        #expect(changes.count == 7, "an unchanged value isn't saved again")

        let relaunched = PreferencesModel(defaults: store)
        #expect(relaunched.preferences == model.preferences)
        #expect(relaunched.preferences.appearance == .dark && relaunched.preferences.accent == .teal)
    }

    /// Volume normalization keeps its own key and plain Bool: what the Settings toggle saved
    /// before the model owned it is found again, and the JSON of the other preferences
    /// doesn't change.
    @Test func normalizationIsItsOwnBoolUnderItsOldKey() throws {
        #expect(PreferencesModel.normalizationKey == "normalizationEnabled")
        let store = defaults()
        #expect(!PreferencesModel(defaults: store).normalizationEnabled, "off until switched on")
        #expect(!PreferencesModel.normalizationEnabled(in: store))

        // As the earlier builds saved it.
        store.set(true, forKey: "normalizationEnabled")
        let model = PreferencesModel(defaults: store)
        #expect(model.normalizationEnabled)
        #expect(PreferencesModel.normalizationEnabled(in: store))

        var changes = 0
        model.onChange = { _ in changes += 1 }
        model.normalizationEnabled = false
        #expect(store.object(forKey: "normalizationEnabled") as? Bool == false)
        #expect(store.data(forKey: PreferencesModel.defaultsKey) == nil, "the other preferences' JSON isn't written")
        #expect(changes == 0)
        #expect(!PreferencesModel(defaults: store).normalizationEnabled)

        model.preferences.accent = .teal
        let json = try #require(store.data(forKey: PreferencesModel.defaultsKey))
        #expect(!String(decoding: json, as: UTF8.self).contains("normalization"))
    }

    /// Phase 38: autoplay of similar songs is on until switched off, for installs that never saved
    /// a value too. It keeps its own Bool under its own key, like normalization.
    @Test func autoplayIsOnByDefaultAndKeepsItsOwnBool() throws {
        #expect(PreferencesModel.autoplayKey == "autoplayEnabled")
        let store = defaults()
        #expect(PreferencesModel(defaults: store).autoplayEnabled, "on when nothing was ever saved")
        #expect(PreferencesModel.autoplayEnabled(in: store))

        let model = PreferencesModel(defaults: store)
        model.autoplayEnabled = false
        #expect(store.object(forKey: "autoplayEnabled") as? Bool == false)
        #expect(!PreferencesModel.autoplayEnabled(in: store))
        #expect(!PreferencesModel(defaults: store).autoplayEnabled, "off survives a new model")
        #expect(store.data(forKey: PreferencesModel.defaultsKey) == nil, "the other preferences' JSON isn't written")

        model.autoplayEnabled = true
        #expect(store.object(forKey: "autoplayEnabled") as? Bool == true)
        #expect(PreferencesModel(defaults: store).autoplayEnabled, "on survives a new model")

        model.preferences.accent = .teal
        let json = try #require(store.data(forKey: PreferencesModel.defaultsKey))
        #expect(!String(decoding: json, as: UTF8.self).contains("autoplay"))
    }

    @Test func aChangeOfAutoplayIsSavedAndReportedOnce() {
        let store = defaults()
        let model = PreferencesModel(defaults: store)
        var reported: [Bool] = []
        var preferenceChanges = 0
        model.onAutoplayChange = { reported.append($0) }
        model.onChange = { _ in preferenceChanges += 1 }
        model.autoplayEnabled = true
        #expect(reported.isEmpty, "an unchanged value isn't reported")
        #expect(store.object(forKey: "autoplayEnabled") == nil, "nor written")
        model.autoplayEnabled = false
        model.autoplayEnabled = false
        #expect(reported == [false])
        model.autoplayEnabled = true
        #expect(reported == [false, true])
        #expect(preferenceChanges == 0)
    }

    /// Phase 34's switch "Fast Start for Originals (Beta)" went at Phase 35's router increment: a
    /// value an older build saved is deleted when the model is made, and nothing else changes.
    @Test func theRetiredFastStartSwitchIsDeletedWhenTheModelIsMade() {
        let store = defaults()
        store.set(true, forKey: "fastStartForOriginals")
        store.set(true, forKey: PreferencesModel.normalizationKey)
        let model = PreferencesModel(defaults: store)
        #expect(store.object(forKey: "fastStartForOriginals") == nil)
        #expect(model.normalizationEnabled)
    }

    @Test func unknownOrMissingValuesFallBackOneByOne() throws {
        let store = defaults()
        // A newer version's accent, an older version without most fields, a wrong type.
        store.set(Data(#"{"appearance":"light","accent":"chartreuse","reduceMotion":"yes"}"#.utf8), forKey: PreferencesModel.defaultsKey)
        let model = PreferencesModel(defaults: store)
        #expect(model.preferences.appearance == .light)
        #expect(model.preferences.accent == .standard)
        #expect(!model.preferences.reduceMotion)
        #expect(!model.preferences.lyricsProviderEnabled)
        #expect(model.preferences.lyricsWordHighlight, "saved before the setting existed: on")

        store.set(Data("not json".utf8), forKey: PreferencesModel.defaultsKey)
        #expect(PreferencesModel(defaults: store).preferences == AppPreferences())
    }

    /// F09-3: the Songs order is remembered; an older save without it, or an unknown field
    /// from a newer version, gives Title A–Z.
    @Test func songOrderIsRememberedAndFallsBackToTitle() {
        let store = defaults()
        let model = PreferencesModel(defaults: store)
        #expect(model.preferences.songOrder == SongOrder(field: .title, ascending: true))
        model.preferences.songOrder = .by(.dateAdded)
        #expect(model.preferences.songOrder == SongOrder(field: .dateAdded, ascending: false), "newest first")
        #expect(PreferencesModel(defaults: store).preferences.songOrder == SongOrder(field: .dateAdded, ascending: false))
        #expect(SongOrder.by(.artist).ascending && SongOrder.by(.length).ascending)

        store.set(Data(#"{"appearance":"dark"}"#.utf8), forKey: PreferencesModel.defaultsKey)
        #expect(PreferencesModel(defaults: store).preferences.songOrder == SongOrder())
        store.set(Data(#"{"songOrder":{"field":"rating","ascending":false}}"#.utf8), forKey: PreferencesModel.defaultsKey)
        #expect(PreferencesModel(defaults: store).preferences.songOrder == SongOrder())
    }

    /// Phase 32 increment 7: Artists, Albums and Playlists start A to Z on every launch; a
    /// chosen direction lives only as long as the app runs (the session object), and each list
    /// has its own.
    @Test func eachListsDirectionLivesForTheSessionOnlyAndStartsAToZ() {
        let session = ListDirections()
        #expect(session.artists == .ascending)
        #expect(session.albums == .ascending)
        #expect(session.playlists == .ascending)

        session.artists = .descending
        #expect(session.artists == .descending)
        #expect(session.albums == .ascending, "another list is untouched")
        #expect(session.playlists == .ascending)
        session.playlists = .descending
        session.artists = .ascending
        #expect(session.artists == .ascending && session.albums == .ascending && session.playlists == .descending)

        let nextLaunch = ListDirections()
        #expect(nextLaunch.artists == .ascending && nextLaunch.albums == .ascending && nextLaunch.playlists == .ascending)
    }

    /// The directions are no longer saved: the saved JSON has no trace of them, however the
    /// preferences change.
    @Test func theSavedPreferencesHoldNoListDirections() throws {
        let store = defaults()
        let model = PreferencesModel(defaults: store)
        model.preferences.accent = .pink
        model.preferences.songOrder = .by(.artist)
        let saved = try #require(store.data(forKey: PreferencesModel.defaultsKey))
        let text = String(decoding: saved, as: UTF8.self)
        #expect(!text.contains("Direction"), "no list direction is saved")
        #expect(text.contains("songOrder"), "the Songs order still is")
    }

    /// What the earlier build saved (Z to A in all three lists, beside other settings) still
    /// reads without loss of the other settings, brings no direction back, and is saved
    /// again without the directions at the next change.
    @Test func anEarlierSaveWithDirectionsKeepsTheOtherPreferencesAndDropsTheDirections() throws {
        let store = defaults()
        store.set(Data(#"{"appearance":"dark","accent":"green","reduceMotion":true,"songOrder":{"field":"length","ascending":false},"artistDirection":"descending","albumDirection":"descending","playlistDirection":"descending"}"#.utf8),
                  forKey: PreferencesModel.defaultsKey)
        let model = PreferencesModel(defaults: store)
        let preferences = model.preferences
        #expect(preferences.appearance == .dark && preferences.accent == .green && preferences.reduceMotion)
        #expect(preferences.songOrder == SongOrder(field: .length, ascending: false))
        #expect(ListDirections().artists == .ascending && ListDirections().albums == .ascending && ListDirections().playlists == .ascending,
                "a new launch's directions don't come from the save")

        model.preferences.accent = .red
        let resaved = String(decoding: try #require(store.data(forKey: PreferencesModel.defaultsKey)), as: UTF8.self)
        #expect(!resaved.contains("Direction"), "the old fields are gone after the next save")
        let reread = PreferencesModel(defaults: store).preferences
        #expect(reread.accent == .red && reread.appearance == .dark && reread.songOrder == SongOrder(field: .length, ascending: false))
    }

    /// An earlier save with an odd direction value (an older build's own fallback case) must
    /// not harm the other settings either.
    @Test func anEarlierSaveWithAnUnknownDirectionStillReadsTheOthers() {
        let store = defaults()
        store.set(Data(#"{"artistDirection":"sideways","albumDirection":"descending","playlistDirection":7,"accent":"red"}"#.utf8),
                  forKey: PreferencesModel.defaultsKey)
        let preferences = PreferencesModel(defaults: store).preferences
        #expect(preferences.accent == .red)
    }

    @Test func gridSizesGrowFromSmallToLarge() {
        let widths = AppPreferences.ArtworkSize.allCases.map(\.minimumTileWidth)
        #expect(widths == widths.sorted() && Set(widths).count == widths.count)
    }
}
