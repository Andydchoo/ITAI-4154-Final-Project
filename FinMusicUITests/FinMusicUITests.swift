import CryptoKit
import XCTest

final class FinMusicUITests: XCTestCase {
    private let timeout: TimeInterval = 10

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Every launch uses in-memory server storage, so UI tests never read or change the
    /// simulator's Keychain or saved servers.
    /// `mock` picks the sample library (synced into a fresh temporary store each launch);
    /// nil means the real, account-backed library, which is empty without a server.
    /// `resetPlayback` clears the fixture library's saved queue first (on by default).
    /// `sampleListens` gives three sample songs two listens each, so Smart Cache keeps them.
    /// `contentSize` is a text size category name (`UICTContentSizeCategory…`) to launch with.
    @MainActor
    private func launch(mock: String? = "sample", resetPlayback: Bool = true, resetPreferences: Bool = true,
                        preferences: String? = nil, aboutLinks: String? = nil, sampleListens: Bool = false,
                        contentSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-FinMusicInMemoryAccounts"]
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        if sampleListens {
            app.launchArguments += ["-FinMusicSampleListens"]
        }
        if let mock {
            app.launchArguments += ["-FinMusicMockLibrary", mock]
        }
        if resetPlayback {
            app.launchArguments += ["-FinMusicResetPlayback"]
        }
        if resetPreferences {
            app.launchArguments += ["-FinMusicResetPreferences"]
        }
        if let preferences {
            app.launchArguments += ["-FinMusicPreferencesJSON", preferences]
        }
        if let aboutLinks {
            app.launchArguments += ["-FinMusicAboutLinksJSON", aboutLinks]
        }
        app.launch()
        return app
    }

    @MainActor
    private func button(beginningWith text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    /// Tab bar buttons are looked up in the tab bar first; newer iOS designs may expose
    /// the search tab outside it.
    @MainActor
    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let inTabBar = app.tabBars.buttons[name]
        return inTabBar.exists ? inTabBar : app.buttons[name].firstMatch
    }

    @MainActor
    func testSwitchingAllTabsShowsEachScreen() throws {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))

        for name in ["Library", "Downloads", "Search", "Home", "Library"] {
            let button = tab(name, in: app)
            XCTAssertTrue(button.waitForExistence(timeout: timeout), "Missing tab \(name)")
            button.tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: timeout), "Tab \(name) did not show its screen")
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testLibraryDrillDownToAlbumTracks() throws {
        let app = launch()
        tab("Library", in: app).tap()

        let albums = button(beginningWith: "Albums", in: app)
        XCTAssertTrue(albums.waitForExistence(timeout: timeout))
        albums.tap()
        XCTAssertTrue(app.navigationBars["Albums"].waitForExistence(timeout: timeout))

        let album = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Coordinates")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: timeout))
        album.tap()

        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Due North")).firstMatch
            .waitForExistence(timeout: timeout))
    }

    @MainActor
    func testHomeLabelsSampleData() throws {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["sampleLibraryNotice"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.staticTexts["Recently Added"].exists)
    }

    /// Without a server the library says so and leads to Settings.
    @MainActor
    func testNoServerShowsAddServerState() throws {
        let app = launch(mock: nil)
        XCTAssertTrue(app.staticTexts["No Server"].waitForExistence(timeout: timeout))
        app.buttons["openSettingsButton"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))
    }

    @MainActor
    func testPlaylistAndGenreBrowsing() throws {
        let app = launch()
        tab("Library", in: app).tap()

        let playlists = button(beginningWith: "Playlists", in: app)
        XCTAssertTrue(playlists.waitForExistence(timeout: timeout))
        playlists.tap()
        // The server's playlists come first, the Smart Playlists under them (the user's order, Phase 27).
        let onServer = app.staticTexts["On Your Server"]
        let smart = app.staticTexts["Smart Playlists"]
        XCTAssertTrue(onServer.waitForExistence(timeout: timeout))
        XCTAssertTrue(smart.waitForExistence(timeout: timeout))
        XCTAssertLessThan(onServer.frame.minY, smart.frame.minY, "\"On Your Server\" is above \"Smart Playlists\"")
        button(beginningWith: "Night Drive", in: app).tap()
        XCTAssertTrue(app.navigationBars["Night Drive"].waitForExistence(timeout: timeout))
        let rows = app.descendants(matching: .any).matching(identifier: "trackRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: timeout))
        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows.matching(NSPredicate(format: "label CONTAINS %@", "Undertow")).count, 2,
                       "the playlist has the song twice")

        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        button(beginningWith: "Genres", in: app).tap()
        button(beginningWith: "Electronic", in: app).tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Coordinates")).firstMatch
            .waitForExistence(timeout: timeout))
    }

    @MainActor
    func testSearchAsYouTypeAndRecentSearches() throws {
        let app = launch()
        tab("Search", in: app).tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: timeout))
        field.tap()
        field.typeText("copp")
        XCTAssertTrue(app.staticTexts["Copper Rain"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.staticTexts["The Copper Lanterns"].exists)
        field.typeText("\n")

        // Back to an empty query: the search is listed under Recent Searches.
        let clearText = field.buttons.firstMatch
        if clearText.exists { clearText.tap() } else { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4)) }
        let recent = app.buttons["recentSearch"].firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: timeout))
        XCTAssertTrue(recent.label.contains("copp"), recent.label)

        app.buttons["clearRecentSearches"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Search Your Library"].waitForExistence(timeout: timeout))
    }

    /// Phase 16: a mistyped name is still found (with "Showing results for"), and a recent
    /// search is suggested while typing and fills in the search when tapped.
    @MainActor
    func testTypoSearchAndASuggestionFromRecentSearches() throws {
        let app = launch()
        tab("Search", in: app).tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: timeout))
        field.tap()
        field.typeText("coper rain")
        XCTAssertTrue(app.staticTexts["Copper Rain"].waitForExistence(timeout: timeout))
        let note = app.staticTexts["correctedSearch"]
        XCTAssertTrue(note.exists)
        XCTAssertTrue(note.label.contains("copper rain"), note.label)
        XCTAssertTrue(app.buttons["topHit"].exists)
        field.typeText("\n")

        // Clear the field and type the start again: the search is suggested above the results.
        let clearText = field.buttons.firstMatch
        if clearText.exists { clearText.tap() } else { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10)) }
        field.tap()
        field.typeText("cop")
        let suggestion = app.buttons["searchSuggestion"].firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: timeout))
        XCTAssertTrue(suggestion.label.contains("coper rain"), suggestion.label)
        suggestion.tap()
        XCTAssertTrue(app.staticTexts["correctedSearch"].waitForExistence(timeout: timeout))
        XCTAssertEqual(field.value as? String, "coper rain")
        XCTAssertFalse(app.buttons["searchSuggestion"].exists, "a search equal to the text isn't suggested")
    }

    /// Phase 32 increment 7: after a search and Cancel the search field is still in view; it
    /// is not left hidden above the list, to be pulled down.
    @MainActor
    func testTheSearchFieldIsStillShownAfterCancel() throws {
        let app = launch()
        tab("Search", in: app).tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: timeout))
        XCTAssertTrue(field.isHittable, "shown before the first search")
        field.tap()
        field.typeText("copp")
        XCTAssertTrue(app.staticTexts["Copper Rain"].waitForExistence(timeout: timeout))
        let searchKey = app.keyboards.buttons["Search"]
        if searchKey.waitForExistence(timeout: 2) { searchKey.tap() } else { field.typeText("\n") }
        // The button that ends the search: "Cancel" up to iOS 18, "Close" from iOS 26.
        let cancel = app.buttons["Cancel"].firstMatch
        let close = app.buttons["Close"].firstMatch
        if cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        } else {
            XCTAssertTrue(close.waitForExistence(timeout: timeout), "a Cancel or Close button ends the search")
            close.tap()
        }
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: timeout))
        XCTAssertTrue(field.waitForExistence(timeout: timeout))
        XCTAssertTrue(field.isHittable, "the field is in view without a drag")
        attachScreenshot(app, named: "Search after Cancel")
    }

    /// Phase 32 (R27-4): while a begun last word finds nothing together with the word before
    /// it, the results of the word before it stay, under "Showing results for".
    @MainActor
    func testSearchKeepsTheFirstWordsResultsWhileASecondWordIsBegun() throws {
        let app = launch()
        tab("Search", in: app).tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: timeout))
        field.tap()
        field.typeText("mira x")
        XCTAssertTrue(app.staticTexts["Mira Solano"].firstMatch.waitForExistence(timeout: timeout))
        let note = app.staticTexts["correctedSearch"]
        XCTAssertTrue(note.waitForExistence(timeout: timeout))
        XCTAssertTrue(note.label.contains("mira"), note.label)
        XCTAssertFalse(note.label.contains("mira x"), note.label)
        XCTAssertFalse(app.staticTexts["No Results"].exists)
    }

    @MainActor
    func testLoadFailureShowsErrorState() throws {
        let app = launch(mock: "failure")
        XCTAssertTrue(app.staticTexts["Couldn't Load Library"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.buttons["Try Again"].exists)
    }

    @MainActor
    func testEmptyLibraryShowsEmptyState() throws {
        let app = launch(mock: "empty")
        XCTAssertTrue(app.staticTexts["No Music"].waitForExistence(timeout: timeout))
    }

    /// iPhone UI is portrait-only (user decision 2026-10-21).
    @MainActor
    func testStaysPortraitWhenDeviceRotates() throws {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
        let frame = app.windows.firstMatch.frame
        XCTAssertGreaterThan(frame.height, frame.width, "App rotated to landscape")
    }

    @MainActor
    func testSettingsButtonIsLabeledAndOpensSettings() throws {
        let app = launch()
        let settings = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: timeout))
        XCTAssertEqual(settings.label, "Settings")
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
    }

    @MainActor
    private func openAddServer(in app: XCUIApplication) -> XCUIElement {
        let settings = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: timeout))
        settings.tap()
        XCTAssertTrue(app.descendants(matching: .any)["serverStatus"].waitForExistence(timeout: timeout))
        app.buttons["addServerButton"].tap()
        let field = app.textFields["serverAddressField"]
        XCTAssertTrue(field.waitForExistence(timeout: timeout))
        return field
    }

    /// Both cases are refused by the transport policy before any request is sent, so this
    /// needs no server.
    @MainActor
    func testAddServerRefusesPlainHTTPToPublicHost() throws {
        let app = launch()
        let field = openAddServer(in: app)
        field.tap()
        field.typeText("http://music.example.com")
        XCTAssertFalse(app.switches["allowInsecureToggle"].exists)
        app.buttons["continueButton"].tap()
        let error = app.descendants(matching: .any)["connectionError"]
        XCTAssertTrue(error.waitForExistence(timeout: timeout))
        XCTAssertTrue(error.label.contains("needs HTTPS"), error.label)
    }

    @MainActor
    func testAddServerRequiresOptInForLocalHTTP() throws {
        let app = launch()
        let field = openAddServer(in: app)
        field.tap()
        field.typeText("http://192.168.1.20:8096")
        XCTAssertTrue(app.switches["allowInsecureToggle"].waitForExistence(timeout: timeout))
        app.buttons["continueButton"].tap()
        let error = app.descendants(matching: .any)["connectionError"]
        XCTAssertTrue(error.waitForExistence(timeout: timeout))
        XCTAssertTrue(error.label.contains("unencrypted HTTP"), error.label)
    }

    // MARK: - Playback (fixture songs play short generated tones)

    /// Library › Albums › "Low Tide Signals" › its first song.
    @MainActor
    private func playFirstSongOfLowTideSignals(_ app: XCUIApplication) {
        tab("Library", in: app).tap()
        let albums = button(beginningWith: "Albums", in: app)
        XCTAssertTrue(albums.waitForExistence(timeout: timeout))
        albums.tap()
        let album = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: timeout))
        album.tap()
        let song = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: timeout))
        song.tap()
    }

    /// Kept in the result bundle, for checking the player's look.
    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func miniPlayerTitle(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(identifier: "miniPlayerTitle").firstMatch
    }

    @MainActor
    private func waitForLabel(_ element: XCUIElement, _ label: String) -> Bool {
        let predicate = NSPredicate(format: "label == %@", label)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }

    @MainActor
    func testTappingASongPlaysItInTheMiniPlayer() throws {
        let app = launch()
        XCTAssertFalse(miniPlayerTitle(app).exists, "no mini-player before anything is queued")
        playFirstSongOfLowTideSignals(app)

        let title = miniPlayerTitle(app)
        XCTAssertTrue(title.waitForExistence(timeout: timeout))
        XCTAssertEqual(title.label, "Harbor Lights")
        let playPause = app.buttons.matching(identifier: "miniPlayerPlayPause").firstMatch
        XCTAssertTrue(waitForLabel(playPause, "Pause"))
        playPause.tap()
        XCTAssertTrue(waitForLabel(playPause, "Play"))
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Now Playing")).firstMatch.exists
            || app.images["Now Playing"].exists, "the playing song is marked in the list")
    }

    @MainActor
    func testNowPlayingTransportRepeatAndUpNext() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()

        let title = app.staticTexts["nowPlayingTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: timeout))
        XCTAssertEqual(title.label, "Harbor Lights")
        let playingFrom = app.descendants(matching: .any)["playingFrom"]
        XCTAssertTrue(playingFrom.waitForExistence(timeout: timeout))
        XCTAssertEqual(playingFrom.label, "Playing from Album, Low Tide Signals")
        XCTAssertTrue(app.descendants(matching: .any)["nowPlayingArtwork"].waitForExistence(timeout: timeout),
                      "the album artwork replaces the placeholder")
        attachScreenshot(app, named: "Now Playing")
        app.buttons["nowPlayingNext"].tap()
        XCTAssertTrue(waitForLabel(title, "Undertow"))

        let repeatButton = app.buttons["nowPlayingRepeat"]
        for expected in ["All", "One", "Off"] {
            repeatButton.tap()
            XCTAssertEqual(repeatButton.value as? String, expected)
        }

        app.buttons["upNextButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["playingFrom"].exists, "the header stays above Up Next")
        attachScreenshot(app, named: "Up Next")
        let later = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Morning Fog")).firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: timeout))
        later.tap()
        XCTAssertTrue(waitForLabel(title, "Morning Fog"))

        app.buttons["closeNowPlaying"].tap()
        XCTAssertTrue(waitForLabel(miniPlayerTitle(app), "Morning Fog"))
    }

    // MARK: - Autoplay of similar songs (Phase 38)

    /// A small drag inside Up Next's area (about a third of the screen above the transport
    /// controls): `up` moves the content up, to reach what is below. The list's own identifier
    /// isn't exposed by the plain list, so the drag is made by screen position.
    @MainActor
    private func dragUpNext(_ app: XCUIApplication, up: Bool) {
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.45 : 0.25))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.25 : 0.45))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    /// Scrolls Up Next until the element is there and can be tapped: down the list first (rows of
    /// the Autoplay section start below the screen), then back up; `towardTop` tries up first.
    /// Waits a few seconds for it at each stop, so a batch that is still being picked is found
    /// when it arrives.
    @MainActor
    private func scrollUpNext(to element: XCUIElement, in app: XCUIApplication, towardTop: Bool = false) -> Bool {
        for down in towardTop ? [false, true] : [true, false] {
            for _ in 0..<6 {
                if element.waitForExistence(timeout: 5), element.isHittable { return true }
                dragUpNext(app, up: down)
            }
        }
        return element.exists && element.isHittable
    }

    /// Taps a switch: the element with the identifier, or the switch inside it (a labelled
    /// toggle exposes both).
    @MainActor
    private func flip(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        (inner.exists ? inner : toggle).tap()
    }

    /// Settings › Playback shows the Autoplay switch with the value; the sheet is left open.
    /// Scrolls up to 25 swipes (`reveal` makes 8, which may not reach Playback at the largest
    /// text size), with `reveal`'s own test for "can be tapped, clear of the bars".
    @MainActor
    private func autoplaySettingsValue(_ app: XCUIApplication) -> String? {
        let toggle = app.switches["autoplayToggle"]
        let list = app.collectionViews.firstMatch
        let tabBar = app.tabBars.firstMatch
        let bottom = tabBar.exists ? tabBar.frame.minY : app.windows.firstMatch.frame.maxY
        for _ in 0..<25 where !(toggle.exists && toggle.isHittable && toggle.frame.minY > 120 && toggle.frame.maxY < bottom) {
            if toggle.exists, toggle.frame.minY <= 120 {
                list.swipeDown()
            } else {
                list.swipeUp()
            }
        }
        XCTAssertTrue(toggle.isHittable, "can't reach the Autoplay switch in Settings")
        return toggle.value as? String
    }

    /// The scenario of both autoplay tests. `suffix` names the screenshots; `stacked` is whether
    /// the heading's switch is expected under the word (accessibility text sizes).
    @MainActor
    private func runAutoplaySwitchAndUpNextScenario(_ app: XCUIApplication, suffix: String, stacked: Bool) {
        // Settings › Playback: on at first launch.
        openSettings(app)
        XCTAssertEqual(autoplaySettingsValue(app), "1", "autoplay is on at first launch")
        XCTAssertTrue(app.descendants(matching: .any)["normalizationToggle"].exists, "volume normalization is still there")
        attachScreenshot(app, named: "Autoplay: Settings Playback\(suffix)")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))

        // A short album, one song on: two songs follow the current one, so a batch is asked.
        tab("Library", in: app).tap()
        let albums = button(beginningWith: "Albums", in: app)
        XCTAssertTrue(albums.waitForExistence(timeout: timeout))
        albums.tap()
        let album = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: timeout))
        album.tap()
        // At large text sizes the songs start below the header.
        let song = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        for _ in 0..<6 where !(song.exists && song.isHittable) { app.swipeUp() }
        XCTAssertTrue(song.waitForExistence(timeout: timeout))
        song.tap()
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()
        let title = app.staticTexts["nowPlayingTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: timeout))
        app.buttons["nowPlayingNext"].tap()
        XCTAssertTrue(waitForLabel(title, "Undertow"))
        // The sample songs last about 19 s: paused, the queue stays as it is for the whole test.
        app.buttons["nowPlayingPlayPause"].tap()

        // Up Next: the user's songs, then the Autoplay section with songs under it.
        let rows = app.descendants(matching: .any).matching(identifier: "upNextAutoplayRow")
        let header = app.descendants(matching: .any)["upNextAutoplayHeader"]
        let toggle = app.switches["upNextAutoplayToggle"]
        app.buttons["upNextButton"].tap()
        XCTAssertTrue(scrollUpNext(to: rows.firstMatch, in: app), "autoplayed songs are listed under Autoplay")
        XCTAssertTrue(scrollUpNext(to: header, in: app), "the Autoplay heading")
        XCTAssertTrue(scrollUpNext(to: toggle, in: app), "the heading's switch")
        XCTAssertEqual(toggle.value as? String, "1")
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(toggle.isHittable)
        XCTAssertGreaterThanOrEqual(toggle.frame.minX, screen.minX, "the switch isn't cut off on the left")
        XCTAssertLessThanOrEqual(toggle.frame.maxX, screen.maxX, "the switch isn't cut off on the right")
        if stacked {
            XCTAssertGreaterThanOrEqual(toggle.frame.minY, header.frame.minY - 2, "the switch is not above the heading's text")
        }
        attachScreenshot(app, named: "Autoplay: Up Next with the Autoplay section on\(suffix)")

        // The switch off: the autoplayed songs go, the heading and the switch stay.
        flip(toggle)
        XCTAssertTrue(waitForValue(toggle, "0"))
        let none = NSPredicate(format: "count == 0")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: none, object: rows)], timeout: timeout), .completed,
                       "the autoplayed songs are removed")
        XCTAssertTrue(header.exists, "the heading stays with the switch off")
        attachScreenshot(app, named: "Autoplay: Up Next with the Autoplay section off\(suffix)")

        // Settings shows the same switch, off.
        app.buttons["closeNowPlaying"].tap()
        tab("Home", in: app).tap()
        openSettings(app)
        XCTAssertEqual(autoplaySettingsValue(app), "0", "Settings follows the switch in Up Next")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))

        // On again in Up Next: the songs return.
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()
        XCTAssertTrue(app.buttons["upNextButton"].waitForExistence(timeout: timeout))
        app.buttons["upNextButton"].tap()
        XCTAssertTrue(scrollUpNext(to: toggle, in: app))
        XCTAssertEqual(toggle.value as? String, "0")
        flip(toggle)
        XCTAssertTrue(waitForValue(toggle, "1"))
        XCTAssertTrue(scrollUpNext(to: rows.firstMatch, in: app), "the autoplayed songs return")

        // Clear removes the user's own upcoming songs and leaves the autoplayed ones. Two own
        // songs follow the current one here ("Tidepool Radio" and "Morning Fog").
        let own = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Tidepool Radio")).firstMatch
        let clear = app.buttons["clearUpNext"]
        XCTAssertTrue(scrollUpNext(to: own, in: app, towardTop: true), "an own upcoming song is listed")
        XCTAssertTrue(scrollUpNext(to: clear, in: app, towardTop: true), "Clear is offered while own songs are queued")
        XCTAssertTrue(own.isHittable, "the song and Clear are on screen together")
        clear.tap()
        XCTAssertTrue(own.waitForNonExistence(timeout: timeout), "the own song is gone")
        XCTAssertFalse(clear.waitForExistence(timeout: 1), "no own song left: no Clear")
        XCTAssertTrue(scrollUpNext(to: rows.firstMatch, in: app), "the autoplayed songs stay")
    }

    /// Phase 38 (increment 5): Settings › Playback has the Autoplay switch, on at first launch;
    /// Up Next has an Autoplay section with songs under it once the queue is nearly at its end,
    /// and the switch in its heading (the same setting) removes them and brings them back.
    @MainActor
    func testAutoplaySwitchAndUpNextSection() throws {
        runAutoplaySwitchAndUpNextScenario(launch(), suffix: "", stacked: false)
    }

    /// The same at the largest text size (Now Playing itself stops at the first accessibility
    /// size): the heading's switch is stacked under the word and isn't cut off.
    @MainActor
    func testAutoplaySwitchAndUpNextSectionAtTheLargestTextSize() throws {
        runAutoplaySwitchAndUpNextScenario(launch(contentSize: largestTextSize), suffix: " (largest text)", stacked: true)
    }

    @MainActor
    func testQueueAndPositionSurviveARelaunch() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        let playPause = app.buttons.matching(identifier: "miniPlayerPlayPause").firstMatch
        XCTAssertTrue(waitForLabel(playPause, "Pause"))
        sleep(2)
        playPause.tap()
        XCTAssertTrue(waitForLabel(playPause, "Play"))
        app.terminate()

        let relaunched = launch(resetPlayback: false)
        let title = miniPlayerTitle(relaunched)
        XCTAssertTrue(title.waitForExistence(timeout: timeout), "the saved queue is shown after a relaunch")
        XCTAssertEqual(title.label, "Harbor Lights")
        XCTAssertEqual(relaunched.buttons.matching(identifier: "miniPlayerPlayPause").firstMatch.label, "Play",
                       "a restored queue waits for play")
        title.tap()
        let elapsed = relaunched.sliders["Position"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: timeout))
        XCTAssertNotEqual(elapsed.value as? String, "0:00", "the position was restored")
        XCTAssertEqual(relaunched.descendants(matching: .any)["playingFrom"].label, "Playing from Album, Low Tide Signals",
                       "the queue's source was restored")
    }

    /// Phase 20: the queue is also saved when the window leaves the screen (`AppSession` on
    /// the scenes' notifications), not only on pause. A song plays a few seconds, the app goes
    /// to the background still playing and is then ended: the relaunch resumes near that
    /// position, not where the song started (the save before it).
    @MainActor
    func testGoingToTheBackgroundSavesThePosition() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        let playPause = app.buttons.matching(identifier: "miniPlayerPlayPause").firstMatch
        XCTAssertTrue(waitForLabel(playPause, "Pause"))
        sleep(4)
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.terminate()

        let relaunched = launch(resetPlayback: false)
        let title = miniPlayerTitle(relaunched)
        XCTAssertTrue(title.waitForExistence(timeout: timeout), "the saved queue is shown after a relaunch")
        XCTAssertEqual(title.label, "Harbor Lights")
        title.tap()
        let elapsed = relaunched.sliders["Position"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: timeout))
        let parts = ((elapsed.value as? String) ?? "").split(separator: ":").compactMap { Int($0) }
        let seconds = parts.count == 2 ? parts[0] * 60 + parts[1] : 0
        XCTAssertGreaterThanOrEqual(seconds, 3, "saved when the app went to the background (restored \(elapsed.value ?? "nil"))")
    }

    /// Fixture "server" files go through the real transport, AVFoundation verification and
    /// the atomic commit; the Downloads tab lists the album and its songs, they play from
    /// the device, and removing the download empties the tab again.
    @MainActor
    func testDownloadingAnAlbumShowsItInDownloadsAndPlaysIt() throws {
        let app = launch()
        tab("Downloads", in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["downloadsEmpty"].waitForExistence(timeout: timeout))

        tab("Library", in: app).tap()
        let albums = button(beginningWith: "Albums", in: app)
        XCTAssertTrue(albums.waitForExistence(timeout: timeout))
        albums.tap()
        let album = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: timeout))
        album.tap()
        let download = app.buttons.matching(identifier: "downloadButton").firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: timeout))
        XCTAssertEqual(download.label, "Download")
        download.tap()
        XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == 'Downloaded'"), object: download)], timeout: 30) == .completed,
            "all songs downloaded and verified")
        let offlineRow = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Available offline")).firstMatch
        XCTAssertTrue(offlineRow.waitForExistence(timeout: timeout), "songs are marked as available offline")
        attachScreenshot(app, named: "Album downloaded")
        // A song row without a cover (track numbers), to compare with a row that has one.
        let numberedRow = app.cells.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(numberedRow.waitForExistence(timeout: timeout))
        let heightWithoutCover = numberedRow.frame.height

        tab("Downloads", in: app).tap()
        let downloadedAlbum = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch
        XCTAssertTrue(downloadedAlbum.waitForExistence(timeout: timeout))
        // Rows with a cover are as tall as rows without one (the user's request, Phase 29 round 1).
        let coverRow = app.cells.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch
        XCTAssertTrue(coverRow.waitForExistence(timeout: timeout))
        XCTAssertEqual(coverRow.frame.height, heightWithoutCover, accuracy: 0.6,
                       "a row with a cover (\(coverRow.frame.height) pt) and one without (\(heightWithoutCover) pt)")
        // The album's songs aren't listed one by one (Phase 29, the user's choice): Songs
        // holds only songs downloaded on their own.
        XCTAssertFalse(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch.exists)
        attachScreenshot(app, named: "Downloads tab")
        let storage = app.descendants(matching: .any)["storageDownloads"]
        for _ in 0..<4 where !storage.exists { app.swipeUp() }
        XCTAssertTrue(storage.waitForExistence(timeout: timeout), "storage use is shown")
        XCTAssertTrue(storage.label.contains("4 songs"), "every downloaded song is counted: \(storage.label)")
        attachScreenshot(app, named: "Downloads storage")
        for _ in 0..<4 where !downloadedAlbum.isHittable { app.swipeDown() }
        downloadedAlbum.tap()
        let song = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: timeout))
        song.tap()
        XCTAssertTrue(waitForLabel(miniPlayerTitle(app), "Harbor Lights"))
        miniPlayerTitle(app).tap()
        let playingFrom = app.descendants(matching: .any)["playingFrom"]
        XCTAssertTrue(playingFrom.waitForExistence(timeout: timeout))
        XCTAssertEqual(playingFrom.label, "Playing from Album, Low Tide Signals")
        app.buttons["closeNowPlaying"].tap()
        // Back to the Downloads list (the album was opened on this tab).
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: timeout))

        // Remove it again from the album screen.
        tab("Library", in: app).tap()
        XCTAssertTrue(download.waitForExistence(timeout: timeout))
        download.tap()
        let remove = app.buttons["Remove Download"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: timeout))
        remove.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Remove Download'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: timeout))
        confirm.tap()
        XCTAssertTrue(waitForLabel(download, "Download"))
        tab("Downloads", in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["downloadsEmpty"].waitForExistence(timeout: timeout))
    }

    /// iPhone feedback 2026-10-22: a single song showed no progress, and removing an album
    /// was only possible from the album's download button.
    @MainActor
    func testASingleSongFromItsMenuAndRemovingAnAlbumByLongPressInDownloads() throws {
        let app = launch()
        tab("Library", in: app).tap()
        let albums = button(beginningWith: "Albums", in: app)
        XCTAssertTrue(albums.waitForExistence(timeout: timeout))
        albums.tap()
        let album = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: timeout))
        album.tap()

        // One song from its context menu.
        let song = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: timeout))
        song.press(forDuration: 1.0)
        let downloadSong = app.buttons["Download"].firstMatch
        XCTAssertTrue(downloadSong.waitForExistence(timeout: timeout))
        downloadSong.tap()
        let offline = app.buttons.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                         "Harbor Lights", "Available offline")).firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 30), "the song row shows it's downloaded")

        // The whole album, then removed from the Downloads tab by long press.
        let download = app.buttons.matching(identifier: "downloadButton").firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: timeout))
        download.tap()
        XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == 'Downloaded'"), object: download)], timeout: 30) == .completed)
        tab("Downloads", in: app).tap()
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout))
        row.press(forDuration: 1.0)
        let remove = app.buttons["Remove Download"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: timeout))
        remove.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Remove Download'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: timeout))
        confirm.tap()
        XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: row)], timeout: timeout) == .completed,
            "the album left Downloads")
        attachScreenshot(app, named: "Album removed by long press")
        // The single-song download stays, in Songs, and plays from there.
        let ownSong = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(ownSong.waitForExistence(timeout: timeout))
        ownSong.tap()
        XCTAssertTrue(waitForLabel(miniPlayerTitle(app), "Harbor Lights"))
        miniPlayerTitle(app).tap()
        let playingFrom = app.descendants(matching: .any)["playingFrom"]
        XCTAssertTrue(playingFrom.waitForExistence(timeout: timeout))
        XCTAssertEqual(playingFrom.label, "Playing from Downloads, Downloaded Songs")
    }

    /// R35-1: the full-screen player's `…` offers Download for the playing song, as a song row
    /// does, and Remove Download once it is on the device.
    @MainActor
    func testNowPlayingMenuDownloadsThePlayingSongAndThenOffersRemoveDownload() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(waitForLabel(miniPlayerTitle(app), "Harbor Lights"))
        miniPlayerTitle(app).tap()
        let more = app.buttons["nowPlayingMore"]
        XCTAssertTrue(more.waitForExistence(timeout: timeout))
        more.tap()
        XCTAssertTrue(app.buttons["Go to Album"].waitForExistence(timeout: timeout))
        XCTAssertFalse(app.buttons["Remove Download"].exists, "nothing is downloaded yet")
        // Not the album screen's own button (`downloadButton`, also labeled "Download").
        let menuDownload = app.buttons.matching(NSPredicate(format: "label == 'Download' AND identifier != 'downloadButton'")).firstMatch
        XCTAssertTrue(menuDownload.waitForExistence(timeout: timeout))
        menuDownload.tap()

        // The song's row, behind the player, shows it is on the device.
        app.buttons["closeNowPlaying"].tap()
        let offline = app.buttons.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                         "Harbor Lights", "Available offline")).firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 30), "the song row shows it's downloaded")

        // The menu now offers its removal, not another download.
        miniPlayerTitle(app).tap()
        XCTAssertTrue(more.waitForExistence(timeout: timeout))
        more.tap()
        let remove = app.buttons["Remove Download"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: timeout))
        XCTAssertFalse(menuDownload.exists, "a downloaded song isn't offered again")
        attachScreenshot(app, named: "Now Playing menu with Remove Download")
    }

    // MARK: - Phase 29: removing from Smart Cache, selecting several downloads

    /// Anything on screen whose label contains `text`: a row is a button while it plays on
    /// tap, and a plain cell while the list is in selection mode.
    @MainActor
    private func element(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func waitUntilGone(_ element: XCUIElement, timeout seconds: TimeInterval? = nil) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)],
                         timeout: seconds ?? timeout) == .completed
    }

    /// The Downloads tab once Smart Cache holds the three seeded songs.
    @MainActor
    private func openDownloadsWithCachedSongs(_ app: XCUIApplication) {
        tab("Downloads", in: app).tap()
        for name in ["Harbor Lights", "Undertow", "Tidepool Radio"] {
            XCTAssertTrue(element(containing: name, in: app).waitForExistence(timeout: 40), "\(name) wasn't cached")
        }
    }

    /// One selection across a downloaded album and a Smart Cache song, one confirmation that
    /// names the count, and both are gone; the cached song doesn't come back by itself. The
    /// album's songs aren't listed one by one, and the downloaded playlist's row has a
    /// download mark like the album's. Selection mode passes XCTest's accessibility audit.
    @MainActor
    func testASelectionOfADownloadAndACachedSongIsRemovedAfterOneConfirmation() throws {
        let app = launch(sampleListens: true)
        tab("Library", in: app).tap()
        let download = app.buttons.matching(identifier: "downloadButton").firstMatch
        func downloadIt() {
            XCTAssertTrue(download.waitForExistence(timeout: timeout))
            XCTAssertEqual(download.label, "Download")
            download.tap()
            XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == 'Downloaded'"), object: download)], timeout: 30) == .completed)
        }
        // A playlist and an album that share two songs (the sample library's Sunday Morning
        // holds two songs of Salt & Saffron).
        let playlists = button(beginningWith: "Playlists", in: app)
        XCTAssertTrue(playlists.waitForExistence(timeout: timeout))
        playlists.tap()
        button(beginningWith: "Sunday Morning", in: app).tap()
        downloadIt()
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        let albums = button(beginningWith: "Albums", in: app)
        XCTAssertTrue(albums.waitForExistence(timeout: timeout))
        albums.tap()
        let album = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Salt & Saffron")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: timeout))
        album.tap()
        downloadIt()

        openDownloadsWithCachedSongs(app)
        // Both rows carry the download mark (the playlist's had none before round 1).
        for name in ["Salt & Saffron", "Sunday Morning"] {
            let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: timeout), name)
            XCTAssertTrue(row.label.contains("Downloaded"), "\(name) has no download mark: \(row.label)")
        }
        attachScreenshot(app, named: "Downloads before selecting")

        let select = app.buttons["downloadsSelect"]
        XCTAssertTrue(select.waitForExistence(timeout: timeout))
        select.tap()
        XCTAssertTrue(app.navigationBars["Select Items"].waitForExistence(timeout: timeout))
        let remove = app.buttons["downloadsRemoveSelected"]
        XCTAssertTrue(remove.waitForExistence(timeout: timeout))
        XCTAssertFalse(remove.isEnabled, "nothing is selected yet")
        XCTAssertFalse(app.buttons["settingsButton"].exists, "the bar belongs to the selection")
        XCTAssertFalse(app.buttons["clearSmartCache"].exists)

        element(containing: "Salt & Saffron", in: app).tap()
        XCTAssertTrue(app.navigationBars["1 Selected"].waitForExistence(timeout: timeout))
        let undertow = element(containing: "Undertow", in: app)
        for _ in 0..<4 where !undertow.isHittable { app.swipeUp() }
        undertow.tap()
        XCTAssertTrue(app.navigationBars["2 Selected"].waitForExistence(timeout: timeout))
        // A song that came with the album has no row of its own to tick.
        XCTAssertFalse(element(containing: "Marigold", in: app).exists, "an album's song is listed on its own")
        XCTAssertTrue(remove.isEnabled)
        attachScreenshot(app, named: "Downloads selecting")

        var failing: [String] = []
        try app.performAccessibilityAudit { issue in
            if ![.contrast, .dynamicType, .textClipped].contains(issue.auditType) {
                failing.append("\(issue.compactDescription) [\(issue.element?.identifier ?? "-") '\(issue.element?.label ?? "")']")
            }
            return true
        }
        XCTAssertTrue(failing.isEmpty, failing.joined(separator: "\n"))

        remove.tap()
        XCTAssertTrue(app.staticTexts["Remove 2 Items?"].waitForExistence(timeout: timeout))
        attachScreenshot(app, named: "Downloads removal confirmation")
        let confirm = app.buttons["Remove 2 Items"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: timeout))
        confirm.tap()

        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: timeout), "the selection ended")
        XCTAssertTrue(waitUntilGone(element(containing: "Salt & Saffron", in: app)))
        XCTAssertTrue(waitUntilGone(element(containing: "Undertow", in: app)))
        XCTAssertTrue(element(containing: "Sunday Morning", in: app).exists, "the playlist wasn't selected")
        XCTAssertTrue(element(containing: "Harbor Lights", in: app).exists, "what wasn't selected stays")
        XCTAssertTrue(element(containing: "Tidepool Radio", in: app).exists)
        // Smart Cache plans again 3 s after a change: the removed song must not return.
        XCTAssertFalse(element(containing: "Undertow", in: app).waitForExistence(timeout: 8), "the removed song was cached again")
        attachScreenshot(app, named: "Downloads after removal")

        // A song the removed album shared with the playlist still has its file.
        let playlistRow = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Sunday Morning")).firstMatch
        for _ in 0..<4 where !playlistRow.isHittable { app.swipeDown() }
        playlistRow.tap()
        let shared = app.buttons.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                         "Marigold", "Available offline")).firstMatch
        XCTAssertTrue(shared.waitForExistence(timeout: timeout), "the shared song was deleted with the album")
    }

    /// Cancelling changes nothing; one cached song goes at once by swipe and by its menu;
    /// "Clear Smart Cache" asks and then empties the cache.
    @MainActor
    func testCancellingKeepsEverythingAndCachedSongsGoBySwipeMenuAndClear() throws {
        let app = launch(sampleListens: true)
        openDownloadsWithCachedSongs(app)
        let names = ["Harbor Lights", "Undertow", "Tidepool Radio"]

        // Select two, cancel: nothing is removed.
        app.buttons["downloadsSelect"].tap()
        element(containing: "Harbor Lights", in: app).tap()
        element(containing: "Undertow", in: app).tap()
        XCTAssertTrue(app.navigationBars["2 Selected"].waitForExistence(timeout: timeout))
        app.buttons["downloadsCancelSelection"].tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: timeout))
        for name in names { XCTAssertTrue(element(containing: name, in: app).exists, name) }

        // Select one, ask, cancel the confirmation: nothing is removed either.
        app.buttons["downloadsSelect"].tap()
        element(containing: "Harbor Lights", in: app).tap()
        app.buttons["downloadsRemoveSelected"].tap()
        XCTAssertTrue(app.staticTexts["Remove 1 Song from Smart Cache?"].waitForExistence(timeout: timeout))
        attachScreenshot(app, named: "Smart Cache removal confirmation")
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists, cancel.identifier != "downloadsCancelSelection" {
            cancel.tap()
        } else {
            // Shown as a popover on this iOS: tapping outside dismisses it.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        XCTAssertTrue(waitUntilGone(app.staticTexts["Remove 1 Song from Smart Cache?"]))
        if app.buttons["downloadsCancelSelection"].exists { app.buttons["downloadsCancelSelection"].tap() }
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: timeout))
        for name in names { XCTAssertTrue(element(containing: name, in: app).exists, name) }

        // Swipe: one cached song goes at once, without a question.
        let tidepool = element(containing: "Tidepool Radio", in: app)
        tidepool.swipeLeft()
        let swipeRemove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(swipeRemove.waitForExistence(timeout: timeout))
        swipeRemove.tap()
        XCTAssertTrue(waitUntilGone(tidepool))

        // Its menu.
        element(containing: "Harbor Lights", in: app).press(forDuration: 1.0)
        let menuRemove = app.buttons["Remove from Smart Cache"].firstMatch
        XCTAssertTrue(menuRemove.waitForExistence(timeout: timeout))
        menuRemove.tap()
        XCTAssertTrue(waitUntilGone(element(containing: "Harbor Lights", in: app)))
        XCTAssertTrue(element(containing: "Undertow", in: app).exists)

        // Clear Smart Cache asks first, then nothing is left.
        let clear = app.buttons["clearSmartCache"]
        XCTAssertTrue(clear.waitForExistence(timeout: timeout))
        clear.tap()
        XCTAssertTrue(app.staticTexts["Clear Smart Cache?"].waitForExistence(timeout: timeout))
        attachScreenshot(app, named: "Clear Smart Cache confirmation")
        let confirmClear = app.buttons.matching(NSPredicate(format: "label == 'Clear Smart Cache' AND identifier != 'clearSmartCache'")).firstMatch
        XCTAssertTrue(confirmClear.waitForExistence(timeout: timeout))
        confirmClear.tap()
        XCTAssertTrue(app.descendants(matching: .any)["downloadsEmpty"].waitForExistence(timeout: timeout))
        // Nothing is cached again from the listens made before.
        XCTAssertFalse(element(containing: "Undertow", in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["downloadsEmpty"].exists)
    }

    /// Phase 06 with the fixture server: the heart in Now Playing fills the Favorite Songs
    /// Smart Playlist, Smart Shuffle turns on for the queue, and a song swiped out of a
    /// playlist is gone (the in-memory server applies it and the playlist is read back).
    @MainActor
    func testFavoriteShuffleAndPlaylistEditing() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()

        let heart = app.buttons["favoriteButton"]
        XCTAssertTrue(heart.waitForExistence(timeout: timeout))
        XCTAssertEqual(heart.value as? String, "Off")
        heart.tap()
        XCTAssertEqual(heart.value as? String, "On")

        let shuffle = app.buttons["nowPlayingShuffle"]
        XCTAssertEqual(shuffle.value as? String, "Off")
        shuffle.tap()
        XCTAssertEqual(shuffle.value as? String, "On")
        XCTAssertEqual(app.staticTexts["nowPlayingTitle"].label, "Harbor Lights", "the current song keeps playing")
        app.buttons["upNextButton"].tap()
        XCTAssertTrue(app.staticTexts["Shuffled"].waitForExistence(timeout: timeout))
        attachScreenshot(app, named: "Up Next shuffled")
        app.buttons["closeNowPlaying"].tap()

        // Library › Playlists: Smart Playlists (on this iPhone) are listed apart from the server's.
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        let playlists = button(beginningWith: "Playlists", in: app)
        XCTAssertTrue(playlists.waitForExistence(timeout: timeout))
        playlists.tap()
        XCTAssertTrue(app.staticTexts["Smart Playlists"].waitForExistence(timeout: timeout))
        button(beginningWith: "Favorite Songs", in: app).tap()
        let favorite = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(favorite.waitForExistence(timeout: timeout), "the favorite is in Favorite Songs")
        app.navigationBars.buttons.firstMatch.tap()

        button(beginningWith: "Focus", in: app).tap()
        XCTAssertTrue(app.navigationBars["Focus"].waitForExistence(timeout: timeout))
        let rows = app.descendants(matching: .any).matching(identifier: "trackRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: timeout))
        let before = rows.count
        let first = rows.element(boundBy: 0)
        let removedTitle = first.label
        first.swipeLeft()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: timeout))
        delete.tap()
        let fewer = NSPredicate(format: "count == %d", before - 1)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: fewer, object: rows)], timeout: timeout), .completed)
        attachScreenshot(app, named: "Playlist after removing a song")
        // Still gone after leaving and coming back (read back from the server, not just hidden).
        app.navigationBars.buttons.firstMatch.tap()
        button(beginningWith: "Focus", in: app).tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: timeout))
        XCTAssertEqual(rows.count, before - 1)
        XCTAssertFalse(rows.matching(NSPredicate(format: "label == %@", removedTitle)).firstMatch.exists)
    }

    /// Now Playing's `…` › Go to Album closes the player and opens the album.
    @MainActor
    func testNowPlayingMenuGoesToTheAlbum() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        tab("Home", in: app).tap()
        miniPlayerTitle(app).tap()
        let more = app.buttons["nowPlayingMore"]
        XCTAssertTrue(more.waitForExistence(timeout: timeout))
        more.tap()
        let goToAlbum = app.buttons["Go to Album"]
        XCTAssertTrue(goToAlbum.waitForExistence(timeout: timeout))
        XCTAssertTrue(app.buttons["Go to Artist"].exists)
        XCTAssertTrue(app.buttons["Add to Playlist…"].exists)
        goToAlbum.tap()
        XCTAssertTrue(app.navigationBars["Low Tide Signals"].waitForExistence(timeout: timeout))
        XCTAssertFalse(app.staticTexts["nowPlayingTitle"].exists, "Now Playing closed")
    }

    /// Phase 08: widget links (`finmusic://`) open their place for the signed-in account
    /// (here the sample library's scope) and are refused for another one.
    @MainActor
    func testWidgetLinksOpenTheirPlaceForTheirAccountOnly() throws {
        let app = launch()
        XCTAssertTrue(tab("Library", in: app).waitForExistence(timeout: timeout))
        // `WidgetScopeID` of the sample scope: SHA-256 of "sample\nsample", first 16 bytes.
        let scope = SHA256.hash(data: Data("sample\nsample".utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()

        // `app.open` relaunches the app with the link (a widget tap when FinMusic isn't running).
        app.open(URL(string: "finmusic://playlist/cb187935bc8d5278b5e347b0e67e9ac8?scope=\(scope)")!)
        XCTAssertTrue(app.navigationBars["Night Drive"].waitForExistence(timeout: timeout))

        // The system opens the others in the running app (a widget tap while it runs).
        func open(_ link: String) {
            XCUIDevice.shared.system.open(URL(string: link)!)
        }
        open("finmusic://album/243160483b88514c907906f227aedf50?scope=\(scope)")
        XCTAssertTrue(app.navigationBars["Low Tide Signals"].waitForExistence(timeout: timeout))
        open("finmusic://favorites?scope=\(scope)")
        XCTAssertTrue(app.navigationBars["Favorite Songs"].waitForExistence(timeout: timeout))
        open("finmusic://playlists")
        XCTAssertTrue(app.navigationBars["Playlists"].waitForExistence(timeout: timeout))

        // Another account's link: refused with a message, nothing opens.
        open("finmusic://playlist/cb187935bc8d5278b5e347b0e67e9ac8?scope=\(String(repeating: "0", count: 32))")
        let alert = app.alerts["From Another Server"]
        XCTAssertTrue(alert.waitForExistence(timeout: timeout))
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.navigationBars["Playlists"].waitForExistence(timeout: timeout))
        XCTAssertFalse(app.navigationBars["Night Drive"].exists)

        // Now Playing opens when something is queued.
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        tab("Home", in: app).tap()
        open("finmusic://now-playing")
        XCTAssertTrue(app.staticTexts["nowPlayingTitle"].waitForExistence(timeout: timeout))
    }

    /// Round 1 (R1): the first song, the first `…`, the first heart and the first New
    /// Playlist each answer promptly after a fresh launch. Records how long each took from
    /// the tap until its result was on screen (an attachment; Instruments shows the same
    /// steps as Points of Interest). The limit only catches gross hangs: UI-test queries add
    /// their own delay.
    @MainActor
    func testFirstUseStepsRespond() throws {
        var timings: [String] = []
        func step(_ name: String, _ action: () -> Void, until element: XCUIElement) {
            let start = Date()
            action()
            XCTAssertTrue(element.waitForExistence(timeout: timeout), name)
            let seconds = Date().timeIntervalSince(start)
            timings.append(String(format: "%@: %.2f s", name, seconds))
            XCTAssertLessThan(seconds, 5, name)
        }
        let start = Date()
        // FINMUSIC_ATTACH=1 (TEST_RUNNER_FINMUSIC_ATTACH with xcodebuild): drive the app that
        // Instruments launched and is recording (with the mock-library arguments) instead of
        // launching another.
        let app: XCUIApplication
        if ProcessInfo.processInfo.environment["FINMUSIC_ATTACH"] == "1" {
            app = XCUIApplication()
            app.activate()
        } else {
            app = launch()
        }
        XCTAssertTrue(tab("Library", in: app).waitForExistence(timeout: timeout))
        timings.append(String(format: "launch: %.2f s", Date().timeIntervalSince(start)))

        tab("Library", in: app).tap()
        button(beginningWith: "Albums", in: app).tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch.tap()
        let song = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: timeout))
        step("first song", { song.tap() }, until: miniPlayerTitle(app))
        step("open Now Playing", { miniPlayerTitle(app).tap() }, until: app.buttons["nowPlayingMore"])
        step("first …", { app.buttons["nowPlayingMore"].tap() }, until: app.buttons["Go to Album"])
        // Close the menu by tapping outside it (the title area).
        app.staticTexts["nowPlayingTitle"].tap()
        let heart = app.buttons["favoriteButton"]
        let on = NSPredicate(format: "value == %@", "On")
        step("first heart", { heart.tap() }, until: app.buttons.matching(identifier: "favoriteButton").matching(on).firstMatch)
        app.buttons["closeNowPlaying"].tap()

        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        button(beginningWith: "Playlists", in: app).tap()
        let plus = app.buttons["newPlaylist"]
        XCTAssertTrue(plus.waitForExistence(timeout: timeout))
        step("first New Playlist", { plus.tap() }, until: app.alerts["New Playlist"].textFields.firstMatch)
        app.alerts["New Playlist"].buttons["Cancel"].tap()

        let report = XCTAttachment(string: timings.joined(separator: "\n"))
        report.name = "First-use timings"
        report.lifetime = .keepAlways
        add(report)
        print("First-use timings:\n" + timings.joined(separator: "\n"))
    }

    /// Round 1 (R2, R5): a playlist in Add to Playlist answers a tap anywhere on its row,
    /// and deleting one copy of a song that is in a playlist twice ("Undertow" in the sample
    /// "Night Drive", whose copies share one entry ID as on Jellyfin 12.1) removes only that copy.
    @MainActor
    func testAddToPlaylistRowAndRemovingOneCopy() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()

        // Into "Night Drive" by tapping the empty right end of its row.
        let more = app.buttons["nowPlayingMore"]
        XCTAssertTrue(more.waitForExistence(timeout: timeout))
        more.tap()
        app.buttons["Add to Playlist…"].tap()
        let row = app.cells.containing(.button, identifier: "addToPlaylistRow")
            .containing(NSPredicate(format: "label BEGINSWITH %@", "Night Drive")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout))
        // The sheet has settled (its rows are hit-testable where they're drawn).
        let hittable = NSPredicate(format: "hittable == true")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: row)], timeout: timeout), .completed)
        attachScreenshot(app, named: "Add to Playlist")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        attachScreenshot(app, named: "After tapping the right end of Night Drive")
        let closed = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: closed, object: row)], timeout: timeout), .completed,
                       "the sheet closed: the song was added")
        app.buttons["closeNowPlaying"].tap()

        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        button(beginningWith: "Playlists", in: app).tap()
        // The server playlists are at the bottom, partly under the mini player.
        app.swipeUp()
        button(beginningWith: "Night Drive", in: app).tap()
        let rows = app.descendants(matching: .any).matching(identifier: "trackRow")
        let added = rows.matching(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: timeout))

        let copies = rows.matching(NSPredicate(format: "label CONTAINS %@", "Undertow"))
        let two = NSPredicate(format: "count == 2")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: two, object: copies)], timeout: timeout), .completed)
        let before = rows.count
        copies.element(boundBy: 1).swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove All")).firstMatch.exists)
        let one = NSPredicate(format: "count == 1")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: one, object: copies)], timeout: timeout), .completed)
        XCTAssertEqual(rows.count, before - 1, "exactly one row went")
        XCTAssertFalse(app.staticTexts["Some changes couldn't be made"].exists)
        // Still so after leaving and coming back (read back from the server).
        app.navigationBars.buttons.firstMatch.tap()
        app.swipeUp()
        button(beginningWith: "Night Drive", in: app).tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: timeout))
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(rows.count, before - 1)
        // The first copy (row 1) is the one left.
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Undertow"))
    }

    /// Round 1 (R4): songs are reordered only in edit mode, by their handles, and the drop
    /// lands where it was dropped even if the finger wandered sideways. Outside edit mode a
    /// long press opens the song's menu instead of picking the row up.
    @MainActor
    func testPlaylistReorderingUsesTheEditHandles() throws {
        let app = launch()
        tab("Library", in: app).tap()
        button(beginningWith: "Playlists", in: app).tap()
        button(beginningWith: "Sunday Morning", in: app).tap()
        let rows = app.descendants(matching: .any).matching(identifier: "trackRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: timeout))
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Marigold"))

        rows.element(boundBy: 2).press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Play Next"].waitForExistence(timeout: timeout), "a long press opens the menu")
        app.buttons["Play Next"].tap()
        let playButton = app.buttons["Play"].firstMatch
        let playButtonTop = playButton.frame.minY

        app.buttons["Edit"].tap()
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder"))
        let handle = handles.element(boundBy: 2)
        XCTAssertTrue(handle.waitForExistence(timeout: timeout))
        // Up two rows (just above the first row's middle) and far to the left.
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let up = handles.element(boundBy: 0).frame.midY - handle.frame.midY - 10
        let end = start.withOffset(CGVector(dx: -220, dy: up))
        start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 2.5)
        app.buttons["Done"].tap()
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Wick & Ember"), rows.element(boundBy: 0).label)
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Marigold"))
        // Phase 06 R3 follow-up: no note above the songs that comes and goes after an edit.
        XCTAssertEqual(playButton.frame.minY, playButtonTop, accuracy: 1, "the list didn't move down")
        attachScreenshot(app, named: "After a sideways drag")
    }

    /// Phase 06 R3 follow-up (user report, 2026-10-25): the last rows of a list scroll above
    /// the mini-player instead of staying under it.
    @MainActor
    func testTheLastRowsScrollAboveTheMiniPlayer() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        let miniPlayer = app.descendants(matching: .any)["miniPlayer"].firstMatch
        XCTAssertTrue(miniPlayer.waitForExistence(timeout: timeout))
        for _ in 0..<3 where !button(beginningWith: "Songs", in: app).exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        button(beginningWith: "Songs", in: app).tap()
        let rows = app.descendants(matching: .any).matching(identifier: "trackRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: timeout))
        for _ in 0..<6 { app.collectionViews.firstMatch.swipeUp() }
        let last = rows.allElementsBoundByIndex.last
        XCTAssertNotNil(last)
        XCTAssertLessThanOrEqual(last?.frame.maxY ?? .infinity, miniPlayer.frame.minY + 1, "the last song isn't under the mini-player")
        attachScreenshot(app, named: "Songs, scrolled to the end")
    }

    /// Phase 09 F09-3: Library › Songs sorts by Length (shortest first when chosen, then
    /// Descending), and opens in that order after a relaunch. The sample song without a
    /// length comes last either way.
    @MainActor
    func testSongsSortByLengthAndTheOrderIsRemembered() throws {
        func openSongs(_ app: XCUIApplication) -> XCUIElementQuery {
            XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
            tab("Library", in: app).tap()
            button(beginningWith: "Songs", in: app).tap()
            let rows = app.descendants(matching: .any).matching(identifier: "trackRow")
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: timeout))
            return rows
        }
        func row(_ index: Int, of rows: XCUIElementQuery, contains title: String) -> Bool {
            let label = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", title),
                                                  object: rows.element(boundBy: index))
            return XCTWaiter.wait(for: [label], timeout: timeout) == .completed
        }

        var app = launch()
        var rows = openSongs(app)
        XCTAssertTrue(row(1, of: rows, contains: "Contour Lines"), "Title A–Z by default: \(rows.element(boundBy: 1).label)")
        let sort = app.buttons["songSortMenu"]
        sort.tap()
        app.buttons["Length"].tap()
        XCTAssertTrue(row(1, of: rows, contains: "Morning Fog"), "the shortest first: \(rows.element(boundBy: 1).label)")
        sort.tap()
        app.buttons["Descending"].tap()
        XCTAssertTrue(row(0, of: rows, contains: "Signal Lost"), "the longest first: \(rows.firstMatch.label)")
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Last Call"), rows.element(boundBy: 1).label)
        attachScreenshot(app, named: "Songs by length, descending")

        app.terminate()
        app = launch(resetPreferences: false)
        rows = openSongs(app)
        XCTAssertTrue(row(0, of: rows, contains: "Signal Lost"), "remembered after a relaunch: \(rows.firstMatch.label)")
    }

    /// Every element of a snapshot, the element itself first. A snapshot is read in one go, so
    /// rows that a reload removes meanwhile can't fail a later lookup.
    @MainActor
    private func flattened(_ snapshot: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
        [snapshot] + snapshot.children.flatMap { flattened($0) }
    }

    /// The names, from `names`, that are on screen as buttons, in reading order (top to bottom,
    /// left to right): the order a list or a grid shows them in.
    @MainActor
    private func shownOrder(of names: [String], in app: XCUIApplication) -> [String] {
        guard let snapshot = try? app.snapshot() else { return [] }
        let buttons = flattened(snapshot).filter { $0.elementType == .button }
        let found = names.compactMap { name -> (name: String, frame: CGRect)? in
            buttons.first { $0.label.contains(name) }.map { (name, $0.frame) }
        }
        return found.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }.map(\.name)
    }

    /// Waits until the names are shown in exactly this order (a list reloads a moment after a
    /// new direction is chosen).
    @MainActor
    private func waitForOrder(_ expected: [String], in app: XCUIApplication) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if shownOrder(of: expected, in: app) == expected { return true }
            Thread.sleep(forTimeInterval: 0.3)
        } while Date() < deadline
        return false
    }

    /// Opens Library › `list` ("Artists", "Albums", "Playlists").
    @MainActor
    private func openLibraryList(_ list: String, in app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
        tab("Library", in: app).tap()
        let row = button(beginningWith: list, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "Library › \(list)")
        row.tap()
        XCTAssertTrue(app.navigationBars[list].waitForExistence(timeout: timeout))
    }

    /// Back to Library's list of lists, then into `list` again.
    @MainActor
    private func leaveAndReopenLibraryList(_ list: String, in app: XCUIApplication) {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: timeout))
        let row = button(beginningWith: list, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: timeout))
        row.tap()
        XCTAssertTrue(app.navigationBars[list].waitForExistence(timeout: timeout))
    }

    /// To another tab and back to Library; its stack may still be in `list` or at its start.
    @MainActor
    private func switchTabsAndReturnToLibraryList(_ list: String, in app: XCUIApplication) {
        tab("Home", in: app).tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
        tab("Library", in: app).tap()
        let bar = app.navigationBars[list]
        let root = app.navigationBars["Library"]
        let deadline = Date().addingTimeInterval(timeout)
        while !bar.exists, !root.exists, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if !bar.exists {
            let row = button(beginningWith: list, in: app)
            XCTAssertTrue(row.waitForExistence(timeout: timeout))
            row.tap()
        }
        XCTAssertTrue(bar.waitForExistence(timeout: timeout))
    }

    /// Phase 32 R27-6, changed in increment 7 (the owner: the direction "doesn't need to
    /// survive closing the app"): Library › Artists sorts Z to A through its menu and keeps
    /// that while the app runs (leaving the list, switching tabs); after a relaunch it is A to Z
    /// again. Albums, which was left alone, stays A to Z. (The Copper Lanterns, sorted as
    /// "Copper Lanterns", stays out of the comparison.)
    @MainActor
    func testArtistsDirectionLastsWhileTheAppRunsAndIsAToZAfterARelaunch() throws {
        let names = ["Aurora Field", "Mira Solano", "Northbound Echo", "Velvet Cartography"]
        var app = launch()
        openLibraryList("Artists", in: app)
        XCTAssertTrue(waitForOrder(names, in: app), "A to Z by default: \(shownOrder(of: names, in: app))")
        let sort = app.buttons["artistSortMenu"]
        XCTAssertTrue(sort.waitForExistence(timeout: timeout))
        XCTAssertTrue(sort.label.hasSuffix(", A to Z"), sort.label)
        sort.tap()
        app.buttons["Z to A"].tap()
        XCTAssertTrue(waitForOrder(names.reversed(), in: app), "Z to A: \(shownOrder(of: names, in: app))")
        XCTAssertTrue(sort.label.hasSuffix(", Z to A"), sort.label)
        attachScreenshot(app, named: "Artists, Z to A")

        leaveAndReopenLibraryList("Artists", in: app)
        XCTAssertTrue(waitForOrder(names.reversed(), in: app), "kept after leaving the list: \(shownOrder(of: names, in: app))")
        XCTAssertTrue(app.buttons["artistSortMenu"].label.hasSuffix(", Z to A"), app.buttons["artistSortMenu"].label)
        switchTabsAndReturnToLibraryList("Artists", in: app)
        XCTAssertTrue(waitForOrder(names.reversed(), in: app), "kept after switching tabs: \(shownOrder(of: names, in: app))")
        XCTAssertTrue(app.buttons["artistSortMenu"].label.hasSuffix(", Z to A"), app.buttons["artistSortMenu"].label)

        // Albums has its own direction, still A to Z.
        app.navigationBars.buttons.firstMatch.tap()
        let albums = ["Coordinates", "Lamplight Sessions", "Low Tide Signals", "Maps Without Borders", "Paper Satellites", "Salt & Saffron"]
        button(beginningWith: "Albums", in: app).tap()
        XCTAssertTrue(app.navigationBars["Albums"].waitForExistence(timeout: timeout))
        XCTAssertTrue(waitForOrder(albums, in: app), "Albums keeps its own direction: \(shownOrder(of: albums, in: app))")

        app.terminate()
        app = launch(resetPreferences: false)
        openLibraryList("Artists", in: app)
        XCTAssertTrue(waitForOrder(names, in: app), "A to Z again after a relaunch: \(shownOrder(of: names, in: app))")
        let relaunchedSort = app.buttons["artistSortMenu"]
        XCTAssertTrue(relaunchedSort.waitForExistence(timeout: timeout))
        XCTAssertTrue(relaunchedSort.label.hasSuffix(", A to Z"), relaunchedSort.label)
    }

    /// Phase 32 R27-6, changed in increment 7: Library › Albums sorts Z to A through its menu
    /// (the tiles of the grid follow it from the top left) and keeps that while the app runs;
    /// after a relaunch it is A to Z again.
    @MainActor
    func testAlbumsDirectionLastsWhileTheAppRunsAndIsAToZAfterARelaunch() throws {
        let titles = ["Coordinates", "Lamplight Sessions", "Low Tide Signals", "Maps Without Borders", "Paper Satellites", "Salt & Saffron"]
        var app = launch()
        openLibraryList("Albums", in: app)
        XCTAssertTrue(waitForOrder(titles, in: app), "A to Z by default: \(shownOrder(of: titles, in: app))")
        let sort = app.buttons["albumSortMenu"]
        XCTAssertTrue(sort.waitForExistence(timeout: timeout))
        XCTAssertTrue(sort.label.hasSuffix(", A to Z"), sort.label)
        sort.tap()
        app.buttons["Z to A"].tap()
        XCTAssertTrue(waitForOrder(titles.reversed(), in: app), "Z to A: \(shownOrder(of: titles, in: app))")
        XCTAssertTrue(sort.label.hasSuffix(", Z to A"), sort.label)
        attachScreenshot(app, named: "Albums, Z to A")

        leaveAndReopenLibraryList("Albums", in: app)
        XCTAssertTrue(waitForOrder(titles.reversed(), in: app), "kept after leaving the list: \(shownOrder(of: titles, in: app))")
        XCTAssertTrue(app.buttons["albumSortMenu"].label.hasSuffix(", Z to A"), app.buttons["albumSortMenu"].label)
        switchTabsAndReturnToLibraryList("Albums", in: app)
        XCTAssertTrue(waitForOrder(titles.reversed(), in: app), "kept after switching tabs: \(shownOrder(of: titles, in: app))")
        XCTAssertTrue(app.buttons["albumSortMenu"].label.hasSuffix(", Z to A"), app.buttons["albumSortMenu"].label)

        app.terminate()
        app = launch(resetPreferences: false)
        openLibraryList("Albums", in: app)
        XCTAssertTrue(waitForOrder(titles, in: app), "A to Z again after a relaunch: \(shownOrder(of: titles, in: app))")
        let relaunchedSort = app.buttons["albumSortMenu"]
        XCTAssertTrue(relaunchedSort.waitForExistence(timeout: timeout))
        XCTAssertTrue(relaunchedSort.label.hasSuffix(", A to Z"), relaunchedSort.label)
    }

    /// Phase 32 R27-6, changed in increment 7: Library › Playlists sorts "On Your Server" Z to A
    /// through its menu and keeps that while the app runs; after a relaunch it is A to Z again.
    /// The Smart Playlists keep their order, under it, throughout.
    @MainActor
    func testPlaylistsDirectionLastsWhileTheAppRunsAndTheSmartPlaylistsKeepTheirOrder() throws {
        let names = ["Focus", "Night Drive", "Sunday Morning"]
        /// The Smart Playlists' rows, top to bottom (the buttons under their header, in the
        /// list that holds it), read from one snapshot.
        func smartPlaylistRows(_ app: XCUIApplication) -> [String] {
            guard let snapshot = try? app.snapshot() else { return [] }
            let lists = flattened(snapshot).filter { $0.elementType == .collectionView }
            for list in lists {
                let inside = flattened(list)
                guard let header = inside.first(where: { $0.elementType == .staticText && $0.label == "Smart Playlists" }) else { continue }
                return inside.filter { $0.elementType == .button && $0.frame.minY > header.frame.maxY }
                    .sorted { $0.frame.minY < $1.frame.minY }
                    .map(\.label)
            }
            return []
        }
        var app = launch()
        openLibraryList("Playlists", in: app)
        XCTAssertTrue(waitForOrder(names, in: app), "A to Z by default: \(shownOrder(of: names, in: app))")
        XCTAssertTrue(app.staticTexts["Smart Playlists"].waitForExistence(timeout: timeout))
        let smartBefore = smartPlaylistRows(app)
        XCTAssertFalse(smartBefore.isEmpty, "the Smart Playlists are listed")

        let sort = app.buttons["playlistSortMenu"]
        XCTAssertTrue(sort.waitForExistence(timeout: timeout))
        XCTAssertTrue(sort.label.hasSuffix(", A to Z"), sort.label)
        sort.tap()
        app.buttons["Z to A"].tap()
        XCTAssertTrue(waitForOrder(names.reversed(), in: app), "Z to A: \(shownOrder(of: names, in: app))")
        XCTAssertTrue(sort.label.hasSuffix(", Z to A"), sort.label)
        let onServer = app.staticTexts["On Your Server"]
        let smart = app.staticTexts["Smart Playlists"]
        XCTAssertLessThan(onServer.frame.minY, smart.frame.minY, "\"On Your Server\" stays above \"Smart Playlists\"")
        XCTAssertEqual(smartPlaylistRows(app), smartBefore, "the Smart Playlists keep their order")
        attachScreenshot(app, named: "Playlists, Z to A")

        leaveAndReopenLibraryList("Playlists", in: app)
        XCTAssertTrue(waitForOrder(names.reversed(), in: app), "kept after leaving the list: \(shownOrder(of: names, in: app))")
        XCTAssertTrue(app.buttons["playlistSortMenu"].label.hasSuffix(", Z to A"), app.buttons["playlistSortMenu"].label)
        switchTabsAndReturnToLibraryList("Playlists", in: app)
        XCTAssertTrue(waitForOrder(names.reversed(), in: app), "kept after switching tabs: \(shownOrder(of: names, in: app))")
        XCTAssertTrue(app.buttons["playlistSortMenu"].label.hasSuffix(", Z to A"), app.buttons["playlistSortMenu"].label)
        XCTAssertTrue(app.staticTexts["Smart Playlists"].waitForExistence(timeout: timeout))
        XCTAssertEqual(smartPlaylistRows(app), smartBefore, "the Smart Playlists keep their order after navigating")

        app.terminate()
        app = launch(resetPreferences: false)
        openLibraryList("Playlists", in: app)
        XCTAssertTrue(waitForOrder(names, in: app), "A to Z again after a relaunch: \(shownOrder(of: names, in: app))")
        let relaunchedSort = app.buttons["playlistSortMenu"]
        XCTAssertTrue(relaunchedSort.waitForExistence(timeout: timeout))
        XCTAssertTrue(relaunchedSort.label.hasSuffix(", A to Z"), relaunchedSort.label)
        XCTAssertTrue(app.staticTexts["Smart Playlists"].waitForExistence(timeout: timeout))
        XCTAssertEqual(smartPlaylistRows(app), smartBefore, "the Smart Playlists keep their order after a relaunch")
    }

    // MARK: - Phase 07: lyrics, preferences, screenshots

    /// Phase 19 round 1 (user decision 2026-11-03, "Whole lines again"): a line without word
    /// timings lights whole as soon as it's current, also with Reduce Motion. Fixture line 2
    /// runs from 3.5 s to 5.5 s; the song is paused at 4.5 s, halfway through it.
    @MainActor
    func testLineTimedLyricsLightTheWholeLine() throws {
        for (label, preferences) in [("default", nil), ("Reduce Motion", #"{"reduceMotion":true}"#)] {
            let app = launch(preferences: preferences)
            playFirstSongOfLowTideSignals(app)
            XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
            miniPlayerTitle(app).tap()
            let lyricsButton = app.buttons["lyricsButton"]
            XCTAssertTrue(lyricsButton.waitForExistence(timeout: timeout))
            lyricsButton.tap()
            XCTAssertTrue(app.descendants(matching: .any)["syncedLyrics"].waitForExistence(timeout: timeout))
            let playPause = app.buttons["nowPlayingPlayPause"]
            playPause.tap()
            XCTAssertTrue(waitForLabel(playPause, "Play"))
            // A tap on the line seeks to its start (3.5 s); the scrubber moves by the drag's
            // share of its width, so 5 % of it is about 1 s on the 20 s clip.
            let line = app.buttons["Sample line 2 of Harbor Lights"]
            XCTAssertTrue(line.waitForExistence(timeout: timeout))
            line.tap()
            XCTAssertTrue(waitForValue(line, "Now"), "\(label): the tapped line is current")
            let position = app.sliders["Position"]
            let track = position.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 14 / position.frame.height))
            track.press(forDuration: 0.05, thenDragTo: track.withOffset(CGVector(dx: position.frame.width * 0.05, dy: 0)))
            XCTAssertTrue(waitForValue(position, "0:04"), "\(label): paused at 0:04, got \(position.value ?? "?")")
            XCTAssertEqual(line.value as? String, "Now", "\(label): line 2 is still current")
            sleep(1)
            let levels = textLevels(of: line, in: app)
            attachScreenshot(app, named: "Whole line, \(label) (start \(levels.start), end \(levels.end))")
            XCTAssertLessThan(abs(levels.start - levels.end), 15, "\(label): the whole line is lit")
            app.terminate()
        }
    }

    /// Phase 19 CPU sample (opt-in, `TEST_RUNNER_FINMUSIC_CPU_SAMPLE=1`): the synced fixture
    /// song on repeat with its lyrics on screen for 60 s, then the artwork for 30 s, while the
    /// test sleeps (no queries) and a script outside samples the app's CPU time. The windows
    /// are counted back from the app's exit.
    @MainActor
    func testLyricsOnScreenCPUSample() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FINMUSIC_CPU_SAMPLE"] == "1", "opt-in CPU sample")
        let app = launch(preferences: ProcessInfo.processInfo.environment["FINMUSIC_CPU_SAMPLE_PREFERENCES"])
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()
        let repeatButton = app.buttons["nowPlayingRepeat"]
        XCTAssertTrue(repeatButton.waitForExistence(timeout: timeout))
        repeatButton.tap()
        repeatButton.tap()
        XCTAssertEqual(repeatButton.value as? String, "One")
        app.buttons["lyricsButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["syncedLyrics"].waitForExistence(timeout: timeout))
        sleep(60)
        app.buttons["lyricsButton"].tap()
        sleep(30)
        app.terminate()
    }

    /// Phase 27, R27-19: a finger that rests on a lyric line and then scrolls doesn't seek to
    /// that line (on the iPhone a hold of half a second followed by a drag ended as a tap).
    @MainActor
    func testAHoldThenAScrollOnTheLyricsIsNotATap() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()
        let lyricsButton = app.buttons["lyricsButton"]
        XCTAssertTrue(lyricsButton.waitForExistence(timeout: timeout))
        lyricsButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["syncedLyrics"].waitForExistence(timeout: timeout))
        // Paused at the start, so the current line stays where it is while the test looks.
        let playPause = app.buttons["nowPlayingPlayPause"]
        playPause.tap()
        XCTAssertTrue(waitForLabel(playPause, "Play"))

        let line = app.buttons["Sample line 6 of Harbor Lights"]
        XCTAssertTrue(line.waitForExistence(timeout: timeout))
        XCTAssertNotEqual(line.value as? String, "Now")
        let start = line.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)))
        let becameCurrent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Now"), object: line)
        XCTAssertNotEqual(XCTWaiter().wait(for: [becameCurrent], timeout: 2), .completed,
                          "a hold followed by a scroll isn't a tap on the line")
        XCTAssertEqual(playPause.label, "Play")

        // A tap still seeks.
        line.tap()
        XCTAssertTrue(waitForValue(line, "Now"), "the tapped line is current")
        app.terminate()
    }

    /// The fixture songs have lyrics timed to their 20 s clip: track 1 synced, track 2 plain
    /// text, the others none.
    @MainActor
    func testSyncedLyricsFollowThePlaybackAndATapSeeks() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()
        let lyricsButton = app.buttons["lyricsButton"]
        XCTAssertTrue(lyricsButton.waitForExistence(timeout: timeout))
        lyricsButton.tap()
        XCTAssertEqual(lyricsButton.value as? String, "Shown")
        XCTAssertTrue(app.descendants(matching: .any)["syncedLyrics"].waitForExistence(timeout: timeout))

        // The highlighted line follows the song.
        let current = app.buttons.matching(NSPredicate(format: "value == %@", "Now")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: timeout), "a line becomes current while the song plays")
        attachScreenshot(app, named: "Synced lyrics")

        // Paused (so the line stays current while the test looks): tapping a later line
        // moves there and makes it current, without starting playback.
        let playPause = app.buttons["nowPlayingPlayPause"]
        playPause.tap()
        XCTAssertTrue(waitForLabel(playPause, "Play"))
        let line = app.buttons["Sample line 6 of Harbor Lights"]
        XCTAssertTrue(line.waitForExistence(timeout: timeout))
        line.tap()
        XCTAssertTrue(waitForValue(line, "Now"), "the tapped line is current")
        XCTAssertEqual(playPause.label, "Play", "a tap while paused doesn't start playback")
        let position = app.sliders["Position"]
        if position.exists, let value = position.value as? String {
            XCTAssertTrue(value.hasPrefix("0:1"), "seeked to about 0:11, got \(value)")
        }
        // Playing on from there, the next line follows.
        playPause.tap()
        XCTAssertTrue(waitForLabel(playPause, "Pause"))
        XCTAssertTrue(waitForValue(app.buttons["Sample line 7 of Harbor Lights"], "Now"), "the lyrics follow from the tapped line")

        // Plain text for the next song, then the missing state.
        app.buttons["nowPlayingNext"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["plainLyrics"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.staticTexts["These lyrics aren't synced to the song."].exists)
        attachScreenshot(app, named: "Plain lyrics")
        app.buttons["nowPlayingNext"].tap()
        XCTAssertTrue(app.staticTexts["No Lyrics"].waitForExistence(timeout: timeout))
        attachScreenshot(app, named: "No lyrics")
        lyricsButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["nowPlayingArtwork"].waitForExistence(timeout: timeout))
    }

    /// Waits for the button (e.g. while Now Playing closes) and for the Settings sheet.
    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        let settings = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: timeout))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.collectionViews.firstMatch.waitForExistence(timeout: timeout))
    }

    @MainActor
    private func waitForValue(_ element: XCUIElement, _ value: String) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }

    @MainActor
    func testAppearanceAccentAndMotionSettingsAreKeptAfterARelaunch() throws {
        var app = launch()
        openSettings(app)
        let teal = app.buttons["accent-teal"]
        reveal(teal, in: app)
        teal.tap()
        XCTAssertTrue(waitForValue(teal, "Selected"))
        let reduceMotion = app.switches["reduceMotionToggle"]
        reveal(reduceMotion, in: app)
        reduceMotion.switches.firstMatch.tap()
        let background = app.switches["artworkBackgroundToggle"]
        reveal(background, in: app)
        background.switches.firstMatch.tap()
        let lrclib = app.descendants(matching: .any)["lrclibToggle"]
        if lrclib.exists {
            XCTAssertEqual(lrclib.value as? String, "0", "LRCLIB is off by default")
        }
        attachScreenshot(app, named: "Settings appearance")

        app.terminate()
        app = launch(resetPreferences: false)
        openSettings(app)
        let kept = app.switches["reduceMotionToggle"]
        reveal(kept, in: app)
        XCTAssertEqual(kept.value as? String, "1")
        XCTAssertEqual(app.switches["artworkBackgroundToggle"].value as? String, "0")
        XCTAssertEqual(app.buttons["accent-teal"].value as? String, "Selected")
    }

    /// Scrolls the Settings list until the element can be tapped (not under the bars).
    @MainActor
    /// Phase 13 (T2): the element must also end above the tab bar. A row stopped half under it
    /// counted as hittable, and the row after it stayed off-screen, out of the accessibility tree.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let list = app.collectionViews.firstMatch
        let tabBar = app.tabBars.firstMatch
        let bottom = tabBar.exists ? tabBar.frame.minY : app.windows.firstMatch.frame.maxY
        for _ in 0..<8 where !(element.exists && element.isHittable && element.frame.minY > 120 && element.frame.maxY < bottom) {
            if element.exists, element.frame.minY <= 120 {
                list.swipeDown()
            } else {
                list.swipeUp()
            }
        }
        XCTAssertTrue(element.isHittable, "can't reach \(element)")
    }

    /// Phase 09: crash-report saving is off by default and can be turned on and off; the
    /// Diagnostics screen shows the scrubbed file (playback log, reports, app log) with a
    /// share button. Nothing is sent: fixtures never subscribe to MetricKit.
    @MainActor
    func testCrashReportConsentAndDiagnosticsExport() throws {
        let app = launch()
        openSettings(app)
        let toggle = app.switches["crashReportsToggle"]
        reveal(toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "0", "off by default")
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(waitForValue(toggle, "1"))
        XCTAssertTrue(app.descendants(matching: .any)["crashReportCount"].waitForExistence(timeout: timeout))
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(waitForValue(toggle, "0"), "with no saved reports it turns off without asking")
        XCTAssertFalse(app.descendants(matching: .any)["crashReportCount"].exists)

        let link = app.buttons["diagnosticsLink"]
        reveal(link, in: app)
        link.tap()
        XCTAssertTrue(app.navigationBars["Diagnostics"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.staticTexts["== Playback log =="].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["== Crash and hang reports (0) =="].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "== Recent app log")).firstMatch.exists)
        XCTAssertTrue(app.buttons["shareDiagnostics"].exists)
        attachScreenshot(app, named: "Diagnostics")
    }

    /// Phase 17 (N2): Settings › About shows the name, version and build. With the committed
    /// build settings it has no link rows; with values, as in a configured build, the four
    /// rows appear (fictional addresses). Both pass the accessibility audit, with the same
    /// hand-triaged types as `testAccessibilityAuditOfTheMainScreens`.
    @MainActor
    func testAboutScreenShowsTheVersionAndOnlyConfiguredLinks() throws {
        let configured = #"{"FinMusicPrivacyPolicyURL":"finmusic.example.org/privacy","FinMusicTermsURL":"finmusic.example.org/terms","FinMusicSupportURL":"finmusic.example.org/support","FinMusicSupportEmail":"support@finmusic.example.org"}"#
        let rows = ["privacyPolicy", "terms", "support", "email"]
        var failing: [String] = []
        for links in [nil, configured] {
            let app = launch(aboutLinks: links)
            openSettings(app)
            let about = app.buttons["aboutLink"]
            reveal(about, in: app)
            about.tap()
            XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: timeout))
            XCTAssertTrue(app.descendants(matching: .any)["aboutTitle"].exists)
            XCTAssertTrue(app.descendants(matching: .any)["aboutVersion"].exists)
            XCTAssertTrue(app.descendants(matching: .any)["aboutBuild"].exists)
            for row in rows {
                XCTAssertEqual(app.descendants(matching: .any)["aboutLink-\(row)"].exists, links != nil, row)
            }
            let screen = links == nil ? "About" : "About with links"
            attachScreenshot(app, named: screen)
            try app.performAccessibilityAudit { issue in
                if ![.contrast, .dynamicType, .textClipped].contains(issue.auditType) {
                    failing.append("\(screen): \(issue.compactDescription) [\(issue.element?.identifier ?? "-")]")
                }
                return true
            }
            app.terminate()
        }
        XCTAssertTrue(failing.isEmpty, failing.joined(separator: "\n"))
    }

    /// Phase 09 accessibility audit (Xcode's `performAccessibilityAudit`) of the main
    /// screens with the sample library. Every issue is attached as text with a screenshot of
    /// each screen. Structural problems (hit areas, missing labels, traits, …) fail the test.
    /// Contrast, Dynamic Type and clipped-text findings are triaged by hand
    /// (docs/ARCHITECTURE.md › "Phase 09" › "Accessibility audit"): on these screens they come
    /// from truncation by design, the capped mini-player and Now Playing, text under the
    /// translucent bars, the moving Now Playing background and iOS's own controls.
    @MainActor
    func testAccessibilityAuditOfTheMainScreens() throws {
        let app = launch()
        let triagedByHand: [XCUIAccessibilityAuditType] = [.contrast, .dynamicType, .textClipped]
        // The mini-player's artist line is part of the whole bar's tap target (56 pt high).
        let partOfALargerTarget: Set<String> = ["miniPlayerSubtitle"]
        var noted: [String] = []
        var failing: [String] = []
        func audit(_ screen: String) throws {
            attachScreenshot(app, named: "Audit: \(screen)")
            try app.performAccessibilityAudit { issue in
                let element = issue.element.map { "\($0.elementType.rawValue) '\($0.label)' id '\($0.identifier)'" } ?? "-"
                let line = "\(screen): \(issue.compactDescription) [\(element)]"
                let identifier = issue.element?.identifier ?? ""
                if triagedByHand.contains(issue.auditType)
                    || (issue.auditType == .hitRegion && partOfALargerTarget.contains(identifier)) {
                    noted.append(line)
                } else {
                    failing.append(line)
                }
                return true
            }
        }
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
        try audit("Home")
        tab("Library", in: app).tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: timeout))
        try audit("Library")
        playFirstSongOfLowTideSignals(app)
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        try audit("Album with mini-player")
        miniPlayerTitle(app).tap()
        XCTAssertTrue(app.staticTexts["nowPlayingTitle"].waitForExistence(timeout: timeout))
        try audit("Now Playing")
        app.swipeDown(velocity: .fast)
        tab("Downloads", in: app).tap()
        try audit("Downloads")
        tab("Search", in: app).tap()
        try audit("Search")
        tab("Home", in: app).tap()
        openSettings(app)
        try audit("Settings")

        let attachment = XCTAttachment(string: (["Failing:"] + failing + ["", "Triaged by hand:"] + noted).joined(separator: "\n"))
        attachment.name = "Accessibility audit"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(failing.isEmpty, "\(failing.count) accessibility issues:\n" + failing.joined(separator: "\n"))
    }

    @MainActor
    func testMiniPlayerSwipesChangeTheSong() throws {
        let app = launch()
        playFirstSongOfLowTideSignals(app)
        let title = miniPlayerTitle(app)
        XCTAssertTrue(waitForLabel(title, "Harbor Lights"))
        let miniPlayer = app.descendants(matching: .any)["miniPlayer"].firstMatch
        miniPlayer.swipeLeft()
        XCTAssertTrue(waitForLabel(title, "Undertow"), "swipe left: next song")
        miniPlayer.swipeRight()
        XCTAssertTrue(waitForLabel(title, "Harbor Lights"), "swipe right: previous song")
        miniPlayer.swipeUp()
        XCTAssertTrue(app.staticTexts["nowPlayingTitle"].waitForExistence(timeout: timeout), "swipe up opens Now Playing")
    }

    /// Phase 10 (iPhone, 2026-10-27): after Next from Library › Songs, the new artist line
    /// stayed blank for seconds and then slid in, because the old song's scroll was still
    /// running. Skips while "Velvet Cartography — Maps Without Borders" scrolls; the next
    /// line ("The Copper Lanterns — Lamplight Sessions") must be drawn at once.
    @MainActor
    func testTheArtistLineShowsAtOnceAfterASkipDuringItsScroll() throws {
        // The plain background, so drawn text is easy to tell from it.
        let app = launch(preferences: #"{"artworkBackground":false}"#)
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
        tab("Library", in: app).tap()
        button(beginningWith: "Songs", in: app).tap()
        let song = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Contour Lines")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: timeout))
        song.tap()
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        miniPlayerTitle(app).tap()
        let title = app.staticTexts["nowPlayingTitle"]
        XCTAssertTrue(waitForLabel(title, "Contour Lines"))
        let artist = app.staticTexts["nowPlayingArtist"]
        XCTAssertTrue(artist.waitForExistence(timeout: timeout))
        XCTAssertGreaterThan(inkFraction(of: artist, in: app), 0.02, "the long line is drawn before it scrolls")

        // The scroll starts after a 5 s pause and takes about 12 s; skip 2 s into it.
        sleep(7)
        app.buttons["nowPlayingNext"].tap()
        XCTAssertTrue(waitForLabel(title, "Copper Rain"))
        for check in 1...3 {
            let ink = inkFraction(of: artist, in: app)
            if ink <= 0.02 { attachScreenshot(app, named: "Blank artist line, check \(check)") }
            XCTAssertGreaterThan(ink, 0.02, "check \(check): the new artist line is drawn")
            usleep(700_000)
        }
    }

    /// The share of pixels in the first 100 pt of the element's frame (where a line of text
    /// starts; a scrolling line's frame is as wide as its whole text) that differ clearly
    /// from the bottom-left pixel (the background): about 0 when nothing is drawn there.
    @MainActor
    private func inkFraction(of element: XCUIElement, in app: XCUIApplication) -> Double {
        let image = app.screenshot().image
        let scale = image.scale
        let frame = element.frame
        guard let full = image.cgImage,
              let cropped = full.cropping(to: CGRect(x: frame.minX * scale, y: frame.minY * scale,
                                                     width: min(frame.width, 100) * scale, height: frame.height * scale))
        else { return 0 }
        let (width, height) = (cropped.width, cropped.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, width > 0, height > 0 else { return 0 }
        // Row 0 of the buffer is the image's bottom row; the line's corners are background.
        let background = Array(pixels[0..<3])
        var ink = 0
        for pixel in stride(from: 0, to: pixels.count, by: 4) {
            let difference = (0..<3).map { abs(Int(pixels[pixel + $0]) - Int(background[$0])) }.max() ?? 0
            if difference > 48 { ink += 1 }
        }
        return Double(ink) / Double(width * height)
    }

    /// How bright a line's text is at its start and at its end (0–255 luma): for each pixel
    /// column of the element's frame the brightest pixel; columns clearly above the background
    /// (the frame's right edge, where no text reaches) are text; the 90th percentile of the
    /// first and last 15 % of them. Columns stack wrapped lines, so a lit start shows through.
    @MainActor
    private func textLevels(of element: XCUIElement, in app: XCUIApplication) -> (start: Int, end: Int) {
        let image = app.screenshot().image
        let scale = image.scale
        let frame = element.frame
        guard let full = image.cgImage,
              let cropped = full.cropping(to: CGRect(x: frame.minX * scale, y: frame.minY * scale,
                                                     width: frame.width * scale, height: frame.height * scale))
        else { return (0, 0) }
        let (width, height) = (cropped.width, cropped.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, width > 20, height > 0 else { return (0, 0) }
        let columns = (0..<width).map { x in
            (0..<height).map { y -> Int in
                let pixel = (y * width + x) * 4
                return (299 * Int(pixels[pixel]) + 587 * Int(pixels[pixel + 1]) + 114 * Int(pixels[pixel + 2])) / 1000
            }.max() ?? 0
        }
        let background = columns.suffix(width / 20).sorted()[width / 40]
        let text = columns.filter { $0 > background + 40 }
        guard text.count > 20 else { return (0, 0) }
        func level(_ part: ArraySlice<Int>) -> Int { part.sorted()[part.count * 9 / 10] }
        let edge = max(text.count * 15 / 100, 1)
        return (level(text.prefix(edge)), level(text.suffix(edge)))
    }

    /// Screens for review on several devices, appearances and text sizes (run with
    /// `-only-testing:FinMusicUITests/FinMusicUITests/testScreenshotTour`; the simulator's
    /// appearance and text size are set with `xcrun simctl ui`). `FINMUSIC_TOUR_PREFERENCES`
    /// (as `TEST_RUNNER_…`) passes preferences JSON, e.g. Reduce Motion or no artwork colors.
    @MainActor
    func testScreenshotTour() throws {
        let preferences = ProcessInfo.processInfo.environment["FINMUSIC_TOUR_PREFERENCES"]
        let app = launch(preferences: preferences)
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: timeout))
        attachScreenshot(app, named: "1 Home")
        tab("Library", in: app).tap()
        let albums = button(beginningWith: "Albums", in: app)
        XCTAssertTrue(albums.waitForExistence(timeout: timeout))
        albums.tap()
        XCTAssertTrue(app.navigationBars["Albums"].waitForExistence(timeout: timeout))
        sleep(1)
        attachScreenshot(app, named: "2 Albums")
        let album = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Low Tide Signals")).firstMatch
        album.tap()
        let song = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Harbor Lights")).firstMatch
        sleep(1)
        attachScreenshot(app, named: "3 Album")
        // At large text sizes the songs start below the header.
        for _ in 0..<6 where !(song.exists && song.isHittable) { app.swipeUp() }
        XCTAssertTrue(song.waitForExistence(timeout: timeout))
        song.tap()
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        attachScreenshot(app, named: "4 Mini player")
        miniPlayerTitle(app).tap()
        XCTAssertTrue(app.staticTexts["nowPlayingTitle"].waitForExistence(timeout: timeout))
        sleep(2)
        attachScreenshot(app, named: "5 Now Playing")
        app.buttons["lyricsButton"].tap()
        sleep(3)
        attachScreenshot(app, named: "6 Lyrics")
        app.buttons["upNextButton"].tap()
        sleep(1)
        attachScreenshot(app, named: "7 Up Next")
        app.buttons["closeNowPlaying"].tap()
        tab("Home", in: app).tap()
        openSettings(app)
        let appearance = app.descendants(matching: .any)["appearancePicker"]
        for _ in 0..<6 where !appearance.isHittable { app.collectionViews.firstMatch.swipeUp() }
        attachScreenshot(app, named: "8 Settings")
        for _ in 0..<3 { app.collectionViews.firstMatch.swipeUp() }
        attachScreenshot(app, named: "9 Settings lyrics and artwork")
    }

    // MARK: - Home: Shuffle buttons and song shelves (Phase 32)

    private let largestTextSize = "UICTContentSizeCategoryAccessibilityXXXL"

    /// The tiles of one of Home's song shelves.
    @MainActor
    private func songTiles(_ shelf: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any)[shelf].buttons.matching(identifier: "homeSongTile")
    }

    /// Waits until all three sample songs are on Recently Played: the sample listens arrive one
    /// by one and each refreshes Home (a tile found earlier may move).
    @MainActor
    private func waitForSampleSongTiles(in app: XCUIApplication) {
        let tiles = songTiles("homeRecentlyPlayed", in: app)
        for title in ["Harbor Lights,", "Undertow,", "Tidepool Radio,"] {
            XCTAssertTrue(tiles.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.waitForExistence(timeout: 30), title)
        }
    }

    /// Scrolls Home up until the element can be tapped.
    @MainActor
    private func scrollHome(to element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
    }

    /// Sample listens give Recently Played its songs, and Recommended for You the unheard
    /// album of the same artist (and the albums in the same genres).
    @MainActor
    func testHomeShowsSongShelvesWithSmartPlaylistsUnderRecentlyPlayed() throws {
        let app = launch(sampleListens: true)
        let shuffleAll = app.buttons["homeShuffleAll"]
        XCTAssertTrue(shuffleAll.waitForExistence(timeout: timeout))
        XCTAssertEqual(shuffleAll.label, "Shuffle All")
        let recentlyPlayed = app.descendants(matching: .any)["homeRecentlyPlayed"]
        XCTAssertTrue(recentlyPlayed.waitForExistence(timeout: timeout))
        let smartPlaylists = app.descendants(matching: .any)["homeSmartPlaylists"]
        XCTAssertTrue(smartPlaylists.waitForExistence(timeout: timeout))
        let tiles = songTiles("homeRecentlyPlayed", in: app)
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: timeout))
        // The listens arrive one by one and each refreshes Home: wait for all three songs.
        // (Undertow has two artists in the fixture, and a tile names them all.)
        let expected = ["Harbor Lights, Aurora Field", "Undertow, Aurora Field, Mira Solano", "Tidepool Radio, Aurora Field"]
        for label in expected {
            XCTAssertTrue(tiles.matching(NSPredicate(format: "label == %@", label)).firstMatch.waitForExistence(timeout: 30), label)
        }
        let labels = Set((0..<tiles.count).map { tiles.element(boundBy: $0).label })
        XCTAssertEqual(labels, Set(expected))
        XCTAssertTrue(app.staticTexts["Heavy Rotation"].firstMatch.waitForExistence(timeout: timeout))

        // Top to bottom: the buttons, Recently Played (its header and songs), then Smart Playlists.
        let header = app.staticTexts["Recently Played"].firstMatch
        XCTAssertTrue(header.exists)
        XCTAssertTrue(app.staticTexts["Recently Added"].firstMatch.waitForExistence(timeout: timeout))
        XCTAssertTrue(app.staticTexts["Smart Playlists"].firstMatch.waitForExistence(timeout: timeout))
        XCTAssertLessThan(shuffleAll.frame.maxY, header.frame.minY, "the buttons are above Recently Played")
        XCTAssertLessThan(header.frame.minY, recentlyPlayed.frame.minY)
        XCTAssertLessThanOrEqual(recentlyPlayed.frame.maxY, app.staticTexts["Smart Playlists"].firstMatch.frame.minY,
                                 "Smart Playlists is directly under Recently Played")
        let heavyRotation = app.staticTexts["Heavy Rotation"].firstMatch
        XCTAssertTrue(heavyRotation.exists)
        XCTAssertLessThan(smartPlaylists.frame.minY, heavyRotation.frame.minY)
        XCTAssertLessThan(heavyRotation.frame.minY, app.staticTexts["Recently Added"].firstMatch.frame.minY)

        // Recommended for You comes last and holds songs of the unheard album and genres.
        let recommended = app.descendants(matching: .any)["homeRecommended"]
        scrollHome(to: recommended, in: app)
        XCTAssertTrue(recommended.waitForExistence(timeout: timeout))
        XCTAssertGreaterThan(recommended.frame.minY, app.staticTexts["Recently Added"].firstMatch.frame.minY)
        let recommendedTiles = songTiles("homeRecommended", in: app)
        XCTAssertTrue(recommendedTiles.firstMatch.waitForExistence(timeout: timeout))
        let paperSatellites = ["Orbit, Aurora Field", "Folded Sky, Aurora Field", "Signal Lost, Aurora Field"]
        XCTAssertTrue(paperSatellites.contains(recommendedTiles.element(boundBy: 0).label),
                      "the first song is of the unheard album by the artist heard most")
    }

    /// Without any song on this iPhone only the "Shuffle All" pill is there, as small as one of
    /// two (the pill is as wide as its text, not the whole row).
    @MainActor
    func testHomeShuffleDownloadedIsHiddenWhenNothingIsDownloaded() throws {
        let app = launch()
        let shuffleAll = app.buttons["homeShuffleAll"]
        XCTAssertTrue(shuffleAll.waitForExistence(timeout: timeout))
        // The sample library has finished loading once its newest albums are there.
        XCTAssertTrue(app.staticTexts["Recently Added"].waitForExistence(timeout: timeout))
        XCTAssertFalse(app.buttons["homeShuffleDownloaded"].exists)
        XCTAssertFalse(button(beginningWith: "Shuffle Downloaded", in: app).exists)
        // A pill: as wide as its text, a tap area of 44 pt.
        XCTAssertLessThan(shuffleAll.frame.width, app.windows.firstMatch.frame.width * 0.5)
        XCTAssertLessThanOrEqual(shuffleAll.frame.height, 44.5)
        // No song shelves without any listening.
        XCTAssertFalse(app.descendants(matching: .any)["homeRecentlyPlayed"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["homeRecommended"].exists)
    }

    @MainActor
    func testHomeShuffleAllStartsPlayback() throws {
        let app = launch()
        XCTAssertFalse(miniPlayerTitle(app).exists, "no mini-player before anything is queued")
        let shuffleAll = app.buttons["homeShuffleAll"]
        XCTAssertTrue(shuffleAll.waitForExistence(timeout: timeout))
        shuffleAll.tap()
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        XCTAssertFalse(miniPlayerTitle(app).label.isEmpty)
    }

    /// Both pills appear once Smart Cache holds the three sample songs; they sit on one line,
    /// small (a tap area of 44 pt, no more), the first at Home's margin, and "Shuffle
    /// Downloaded" plays only those songs.
    @MainActor
    func testHomeShuffleDownloadedPillSitsBesideShuffleAllAndPlaysTheDownloadedSongs() throws {
        let app = launch(sampleListens: true)
        let shuffleAll = app.buttons["homeShuffleAll"]
        let downloaded = app.buttons["homeShuffleDownloaded"]
        XCTAssertTrue(shuffleAll.waitForExistence(timeout: timeout))
        XCTAssertTrue(downloaded.waitForExistence(timeout: 40), "the cached songs make the pill appear")
        XCTAssertEqual(shuffleAll.label, "Shuffle All")
        XCTAssertEqual(downloaded.label, "Shuffle Downloaded")
        for pill in [shuffleAll, downloaded] {
            XCTAssertLessThanOrEqual(pill.frame.height, 44.5, "\(pill.label): a pill, not a large button")
            XCTAssertGreaterThanOrEqual(pill.frame.height, 43.5, "\(pill.label): the tap area is at least 44 pt high")
        }
        XCTAssertEqual(shuffleAll.frame.minY, downloaded.frame.minY, accuracy: 1, "on one line")
        XCTAssertLessThan(shuffleAll.frame.maxX, downloaded.frame.minX)
        XCTAssertEqual(shuffleAll.frame.minX, 16, accuracy: 1, "the first pill starts at Home's margin")
        XCTAssertLessThan(downloaded.frame.maxX, app.windows.firstMatch.frame.width, "both are in view at the standard size")
        attachScreenshot(app, named: "Home pills")
        downloaded.tap()
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        let cached = ["Harbor Lights", "Undertow", "Tidepool Radio"]
        XCTAssertTrue(cached.contains(miniPlayerTitle(app).label), "plays one of the downloaded songs: \(miniPlayerTitle(app).label)")
    }

    /// At the largest text size the pills stay one sideways-scrolling row (no stacking, no
    /// wrapping): the second is reached by scrolling the row and can be tapped.
    @MainActor
    func testHomeShufflePillsStayOneScrollingRowAtTheLargestTextSize() throws {
        let app = launch(sampleListens: true, contentSize: largestTextSize)
        let shuffleAll = app.buttons["homeShuffleAll"]
        let downloaded = app.buttons["homeShuffleDownloaded"]
        XCTAssertTrue(shuffleAll.waitForExistence(timeout: timeout))
        XCTAssertTrue(downloaded.waitForExistence(timeout: 40))
        XCTAssertEqual(shuffleAll.label, "Shuffle All")
        XCTAssertEqual(downloaded.label, "Shuffle Downloaded")
        XCTAssertEqual(shuffleAll.frame.minY, downloaded.frame.minY, accuracy: 1, "one row, not stacked")
        XCTAssertEqual(shuffleAll.frame.height, downloaded.frame.height, accuracy: 1, "neither label wraps")
        XCTAssertLessThan(shuffleAll.frame.maxX, downloaded.frame.minX)
        attachScreenshot(app, named: "Home at the largest text size")

        let row = app.descendants(matching: .any)["homeShuffleRow"]
        XCTAssertTrue(row.exists)
        for _ in 0..<5 where !downloaded.isHittable { row.swipeLeft() }
        XCTAssertTrue(downloaded.isHittable, "the row scrolls sideways to the second pill")
        for _ in 0..<5 where !shuffleAll.isHittable { row.swipeRight() }
        XCTAssertTrue(shuffleAll.isHittable, "and back to the first")
        for _ in 0..<5 where !downloaded.isHittable { row.swipeLeft() }
        downloaded.tap()
        XCTAssertTrue(miniPlayerTitle(app).waitForExistence(timeout: timeout))
        let cached = ["Harbor Lights", "Undertow", "Tidepool Radio"]
        XCTAssertTrue(cached.contains(miniPlayerTitle(app).label), "the tap played a downloaded song: \(miniPlayerTitle(app).label)")
    }

    /// Phase 32 increments 7 and 8: a shelf shows two whole tiles and about half of the third,
    /// so the row invites a sideways swipe (3.5 across was too small on the iPhone). Checked
    /// on Recommended for You, which holds more songs than the screen shows.
    @MainActor
    func testAHomeShelfShowsTwoWholeTilesAndHalfOfTheThird() throws {
        let app = launch(sampleListens: true)
        waitForSampleSongTiles(in: app)
        let recommended = app.descendants(matching: .any)["homeRecommended"]
        XCTAssertTrue(recommended.waitForExistence(timeout: timeout))
        scrollHome(to: recommended, in: app)
        let tiles = songTiles("homeRecommended", in: app)
        XCTAssertTrue(tiles.element(boundBy: 2).waitForExistence(timeout: timeout), "the shelf holds at least three songs")
        let screenWidth = app.windows.firstMatch.frame.width
        let frames = tiles.allElementsBoundByIndex.map(\.frame)
        let whole = frames.filter { $0.minX >= 0 && $0.maxX <= screenWidth + 0.5 }
        let partial = frames.filter { $0.minX < screenWidth - 0.5 && $0.maxX > screenWidth + 0.5 }
        XCTAssertEqual(whole.count, 2, "two whole tiles: \(frames)")
        XCTAssertEqual(partial.count, 1, "and a third that runs off the screen: \(frames)")
        if let third = partial.first {
            let shown = (screenWidth - third.minX) / third.width
            XCTAssertEqual(shown, 0.5, accuracy: 0.15, "about half of the third tile shows")
        }
        if let first = whole.first {
            XCTAssertEqual(first.minX, 16, accuracy: 1, "the first tile starts at Home's margin")
        }
        attachScreenshot(app, named: "Home shelf, 2.5 tiles")
    }

    @MainActor
    func testTappingASongTilePlaysItAndTheShelfFollows() throws {
        let app = launch(sampleListens: true)
        let tiles = songTiles("homeRecentlyPlayed", in: app)
        waitForSampleSongTiles(in: app)
        let tile = tiles.matching(NSPredicate(format: "label BEGINSWITH %@", "Undertow,")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 30))
        XCTAssertEqual(tile.label, "Undertow, Aurora Field, Mira Solano", "one button: the title, then the artists")
        tile.tap()
        XCTAssertTrue(waitForLabel(miniPlayerTitle(app), "Undertow"))
        miniPlayerTitle(app).tap()
        XCTAssertTrue(app.staticTexts["nowPlayingTitle"].waitForExistence(timeout: timeout))
        XCTAssertEqual(app.staticTexts["nowPlayingTitle"].label, "Undertow")
    }

    @MainActor
    func testALongPressOnASongTileOffersTheSongMenu() throws {
        let app = launch(sampleListens: true)
        waitForSampleSongTiles(in: app)
        let tile = songTiles("homeRecentlyPlayed", in: app).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: timeout))
        tile.press(forDuration: 1.0)
        for item in ["Play Next", "Add to Queue", "Add to Playlist…"] {
            XCTAssertTrue(app.buttons[item].waitForExistence(timeout: timeout), item)
        }
        XCTAssertTrue(app.buttons["Favorite"].exists || app.buttons["Unfavorite"].exists)
        XCTAssertFalse(miniPlayerTitle(app).exists, "a long press doesn't play the song")
    }

    /// The structural accessibility findings fail the test, as in `testAccessibilityAuditOfTheMainScreens`;
    /// contrast, Dynamic Type and clipped text are left to the hand triage there.
    @MainActor
    func testAccessibilityAuditOfHomeWithSongShelves() throws {
        let app = launch(sampleListens: true)
        XCTAssertTrue(app.buttons["homeShuffleDownloaded"].waitForExistence(timeout: 40))
        waitForSampleSongTiles(in: app)
        attachScreenshot(app, named: "Audit: Home with song shelves")
        var failing: [String] = []
        try app.performAccessibilityAudit { issue in
            if ![.contrast, .dynamicType, .textClipped].contains(issue.auditType) {
                failing.append("\(issue.compactDescription) [\(issue.element?.identifier ?? "-") '\(issue.element?.label ?? "")']")
            }
            return true
        }
        XCTAssertTrue(failing.isEmpty, failing.joined(separator: "\n"))
    }

    // MARK: - Test checklist (Phase 39)

    /// Settings › Privacy & Diagnostics › Test Checklist, as far as the link: the title is shown
    /// and the list of steps has loaded.
    @MainActor
    private func openTestChecklist(_ app: XCUIApplication, scrollingFar: Bool = false) {
        let link = app.buttons["testChecklistLink"]
        if scrollingFar {
            // At the largest text size Settings is many screens long.
            let list = app.collectionViews.firstMatch
            for _ in 0..<40 where !(link.exists && link.isHittable) { list.swipeUp() }
            XCTAssertTrue(link.isHittable, "can't reach the Test Checklist link")
        } else {
            reveal(link, in: app)
        }
        link.tap()
        XCTAssertTrue(app.navigationBars["Test Checklist"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.buttons["testChecklistResult-1-pass"].waitForExistence(timeout: timeout))
    }

    /// Scrolls the checklist down (swipes up) until the element can be tapped. The list
    /// changes with every test run and may be long, so the cap is generous.
    @MainActor
    private func scrollChecklist(to element: XCUIElement, in app: XCUIApplication) {
        let list = app.collectionViews.firstMatch
        for _ in 0..<40 where !(element.exists && element.isHittable) { list.swipeUp() }
        XCTAssertTrue(element.isHittable, "can't reach \(element)")
    }

    /// Scrolls the checklist back to its top: until the progress line can be tapped.
    @MainActor
    private func scrollChecklistToTop(in app: XCUIApplication) {
        let list = app.collectionViews.firstMatch
        let progress = checklistProgress(app)
        for _ in 0..<40 where !(progress.exists && progress.isHittable) { list.swipeDown() }
        XCTAssertTrue(progress.isHittable, "can't get back to the top of the checklist")
    }

    @MainActor
    private func checklistResult(_ number: Int, _ result: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["testChecklistResult-\(number)-\(result)"]
    }

    @MainActor
    private func checklistNote(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["testChecklistNote-\(number)"]
    }

    /// Ends editing of a note: the keyboard's Done button, or, if the keyboard has none (a
    /// hardware keyboard), the focus moves to the note of step 1.
    @MainActor
    private func endNoteEditing(_ app: XCUIApplication) {
        let done = app.buttons["testChecklistNoteDone"]
        if done.waitForExistence(timeout: 3) {
            done.tap()
        } else {
            let other = checklistNote(1, in: app)
            XCTAssertTrue(other.exists)
            other.tap()
        }
    }

    /// The answered-count text of the checklist, e.g. "2 of 5 answered".
    @MainActor
    private func checklistProgress(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["testChecklistProgress"]
    }

    @MainActor
    private func waitForChecklistProgress(_ app: XCUIApplication, answered: Int) -> Bool {
        let predicate = NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "\(answered) of ", " answered")
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: checklistProgress(app))], timeout: timeout) == .completed
    }

    /// The Diagnostics screen once its text is built (the playback log's heading is there).
    @MainActor
    private func openDiagnosticsFromSettings(_ app: XCUIApplication) {
        let link = app.buttons["diagnosticsLink"]
        reveal(link, in: app)
        link.tap()
        XCTAssertTrue(app.navigationBars["Diagnostics"].waitForExistence(timeout: timeout))
        XCTAssertTrue(app.staticTexts["== Playback log =="].waitForExistence(timeout: 20))
    }

    @MainActor
    private func diagnosticsLine(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Phase 39: answers marked on the checklist (a Debug-only screen) survive a relaunch, go
    /// into the Diagnostics file as its first section, and are removed by Clear Answers. The
    /// list changes with every test run, so only its first two steps are used.
    @MainActor
    func testTheTestChecklistKeepsAnswersAndShowsThemInDiagnostics() throws {
        let app = launch()
        openSettings(app)
        openTestChecklist(app)
        XCTAssertTrue(checklistProgress(app).exists)
        XCTAssertTrue(app.descendants(matching: .any)["testChecklistStep-1"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["testChecklistStep-2"].exists)
        let clear = app.buttons["clearTestChecklist"]
        scrollChecklist(to: clear, in: app)
        XCTAssertFalse(clear.isEnabled, "nothing to clear yet")
        scrollChecklistToTop(in: app)
        XCTAssertTrue(waitForChecklistProgress(app, answered: 0))
        for number in [1, 2] {
            for result in ["pass", "fail", "skip"] {
                let button = checklistResult(number, result, in: app)
                XCTAssertTrue(button.exists, "step \(number) \(result)")
                XCTAssertFalse(button.isSelected)
            }
            XCTAssertFalse(checklistNote(number, in: app).exists, "no note field before an answer")
        }
        attachScreenshot(app, named: "Test Checklist")

        checklistResult(1, "pass", in: app).tap()
        XCTAssertTrue(checklistResult(1, "pass", in: app).isSelected)
        checklistResult(2, "fail", in: app).tap()
        XCTAssertTrue(checklistResult(2, "fail", in: app).isSelected)
        XCTAssertFalse(checklistResult(2, "pass", in: app).isSelected)
        let note = checklistNote(2, in: app)
        XCTAssertTrue(note.waitForExistence(timeout: timeout))
        // A finger rarely lands on the text line: the tap goes 9 pt above it, inside the
        // 44 pt box. `typeText` fails unless that tap gave the field the keyboard.
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -9)).tap()
        note.typeText("the kettle was cold")
        endNoteEditing(app)
        XCTAssertTrue(waitForChecklistProgress(app, answered: 2))
        XCTAssertEqual(note.value as? String, "the kettle was cold")
        attachScreenshot(app, named: "Test Checklist answered")

        var failing: [String] = []
        try app.performAccessibilityAudit { issue in
            if ![.contrast, .dynamicType, .textClipped].contains(issue.auditType) {
                var line = "Test Checklist: \(String(describing: issue.auditType)) | \(issue.compactDescription) | \(issue.detailedDescription)"
                if let element = issue.element {
                    line += " | \(element.elementType.rawValue) label '\(element.label)' id '\(element.identifier)' frame \(element.frame)"
                } else {
                    line += " | no element"
                }
                failing.append(line)
            }
            return true
        }
        if !failing.isEmpty {
            // An audit issue often comes without its element: the hierarchy with every
            // frame is kept, so the element can be found by its size.
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Test Checklist hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        XCTAssertTrue(failing.isEmpty, failing.joined(separator: "\n"))
        app.terminate()

        let relaunched = launch(resetPlayback: false)
        openSettings(relaunched)
        openTestChecklist(relaunched)
        XCTAssertTrue(checklistResult(1, "pass", in: relaunched).isSelected, "step 1 is still Pass")
        XCTAssertTrue(checklistResult(2, "fail", in: relaunched).isSelected, "step 2 is still Fail")
        XCTAssertFalse(checklistResult(2, "pass", in: relaunched).isSelected)
        XCTAssertTrue(checklistNote(2, in: relaunched).waitForExistence(timeout: timeout))
        XCTAssertEqual(checklistNote(2, in: relaunched).value as? String, "the kettle was cold", "the note is still there")
        XCTAssertTrue(waitForChecklistProgress(relaunched, answered: 2))

        relaunched.navigationBars.buttons.firstMatch.tap()
        openDiagnosticsFromSettings(relaunched)
        let section = relaunched.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "== Test checklist (")).firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: timeout), "the checklist section is in the export")
        XCTAssertTrue(section.label.contains("2 of "), section.label)
        XCTAssertTrue(diagnosticsLine("step 1 pass", in: relaunched).exists)
        XCTAssertTrue(diagnosticsLine("step 2 fail (note ", in: relaunched).exists)
        XCTAssertTrue(relaunched.staticTexts["== Playback log =="].exists)
        attachScreenshot(relaunched, named: "Diagnostics with the Test checklist")

        relaunched.navigationBars.buttons.firstMatch.tap()
        openTestChecklist(relaunched)
        let clearAgain = relaunched.buttons["clearTestChecklist"]
        scrollChecklist(to: clearAgain, in: relaunched)
        XCTAssertTrue(clearAgain.isEnabled)
        clearAgain.tap()
        // iOS 27 nests the dialog's button in a second button with the same identifier.
        let confirm = relaunched.buttons["confirmClearTestChecklist"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: timeout), "the confirmation button has its identifier")
        confirm.tap()
        scrollChecklistToTop(in: relaunched)
        XCTAssertTrue(waitForChecklistProgress(relaunched, answered: 0))
        for number in [1, 2] {
            for result in ["pass", "fail", "skip"] {
                XCTAssertFalse(checklistResult(number, result, in: relaunched).isSelected, "step \(number) \(result) after clearing")
            }
        }
        XCTAssertFalse(checklistNote(2, in: relaunched).exists)

        relaunched.navigationBars.buttons.firstMatch.tap()
        openDiagnosticsFromSettings(relaunched)
        XCTAssertFalse(relaunched.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "== Test checklist (")).firstMatch.exists,
                       "no answers, no section")
    }

    /// Phase 39: at the largest text size the three buttons of a step are stacked, all can be
    /// tapped, and a tap marks the step.
    @MainActor
    func testTheTestChecklistAtTheLargestTextSize() throws {
        let app = launch(contentSize: largestTextSize)
        openSettings(app)
        openTestChecklist(app, scrollingFar: true)
        let pass = checklistResult(1, "pass", in: app)
        let fail = checklistResult(1, "fail", in: app)
        let skip = checklistResult(1, "skip", in: app)
        for button in [pass, fail, skip] {
            scrollChecklist(to: button, in: app)
            XCTAssertTrue(button.exists)
            XCTAssertTrue(button.isHittable)
        }
        XCTAssertLessThanOrEqual(pass.frame.maxY, fail.frame.minY + 1, "stacked, not overlapping")
        XCTAssertLessThanOrEqual(fail.frame.maxY, skip.frame.minY + 1, "stacked, not overlapping")
        fail.tap()
        XCTAssertTrue(fail.isSelected)
        XCTAssertFalse(pass.isSelected)
        attachScreenshot(app, named: "Test Checklist largest text")
    }
}
