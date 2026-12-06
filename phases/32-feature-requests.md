# Phase 32 — Feature requests from the device checks (search, library order, Home, adding and editing servers)

**Phase status: `APPROVED` on 2026-11-28** ("Approve Phase 32"; tag `phase-32-approved`; the record is in `docs/PROGRESS.md`). Before that `AWAITING_USER_VALIDATION` since 2026-11-28 (built in increments 1 to 8; iPhone runs 1 and 2 are below; the end gate is in `docs/PROGRESS.md`).

**Status of this file:** written by Claude on 2026-11-15 at Phase 27's approval, for the user's review. **Approved by the user on 2026-11-27 with nine corrections** ("Approve with corrections"), and the start decisions answered the same day: see "The user's answers" below, which says what is built. **By decision 1 this phase is the first of two:** search, library order, Home, R35-1 and R36-1. Adding and editing servers (R27-21, R27-23, R27-24, R27-26; decisions 10 to 13) move to the next free phase number, **Phase 37**, whose file is written at this phase's approval. The decision texts below are kept as they were asked. **The current phase since 2026-11-27** (the user's choice at Phase 36's approval); additions since it was written are under "Origin and decisions already made" (R35-1; "From Phase 36").

## Goal
Build the features the user asked for during the Phase 27 iPhone checks and chose to leave for a later phase. They fall into two groups:

- **Search, library order and Home:** what a half-typed or mistyped word does to the search results, short names, search by a name's Latin spelling, a direction choice for Artists, Albums and Playlists, "Shuffle All" and "Shuffle All Downloaded" on Home, songs instead of albums in two Home shelves, a higher place for Smart Playlists on Home.
- **Adding and editing servers:** a setup flow when the app has no server, a choice of `https` or `http` before the address, a note before iOS's Local Network prompt, editing a server address.

One more item, a streaming quality of its own for remote addresses on Wi-Fi (R27-28), is optional now: whether it is built at all is decision 14.

Nothing here is decided in its details. Every request has a decision below, asked with options at the start of the phase.

## Origin and decisions already made
- **Phase 27 (device checks D) was approved on 2026-11-15** ("APPROVE PHASE 27"; tag `phase-27-approved`). Its record is `docs/PROGRESS.md` › "Phase 27" and `phases/27-device-checks-d.md` › "The user's answers". The requests below are numbered there (R27-n).
- **From Part A (2026-11-11).** The user's words:
  - "a13 did not work for a 3 letter name. Also if the name is comprised of 2 words then the typo in each word is counted seperately." (R27-4)
  - "A18 it would be nice to add an autotranslation feature. Such as if i type [a Japanese artist's name in Latin letters] it would show results for [that name in Japanese script] and [a Korean artist's name in Latin letters] would return [that name in Korean script]." (R27-5; the names are left out in the record, as here.)
  - "A23 i would like the option to change the direction of the alphabetical sort in the Artists, Albums, and Playlists as well. I also would like to add a shuffle all button on the home page directly above the Recently Played along with a Shuffle All Downloaded button." (R27-6, R27-7)
  - "We could also have the smart playlist options on the homepage as well. Also for the Recommended for you section on the homepage i would like for it to just be songs and not albums. Same for recently played." (R27-9, R27-10)
  - Asked where the ten requests of Part A go, the user chose **"Small ones now, rest later (Recommended)"**: R27-1, R27-2, R27-3 and R27-8 were done in Phase 27. The record of that choice: "The features (R27-4, R27-5, R27-6, R27-7, R27-10, and R27-9 as far as it means a higher place on Home) become a new Phase 32, whose file is written for the user's review at Phase 27's approval."
  - **R27-4 in its exact form** (the user's later explanation, recorded where A13 is explained): typing a two-word name with a typo in each word finds the artist "as expected". But typing the first word and then the first, mistyped letter of the second shows no results, and none appear "until i correctly type the rest" of the mistyped second word. So R27-4 is: what a half-typed word that matches nothing should do to the results. The 3-letter name is its second part.
- **From Part C (2026-11-12), about the fresh install (C15).** The user's words: "C15 i think we should make it so if there is no servers connected in the app, then it should automatically start the user in a setup section. If its a fresh install maybe we make a quick intro page/graphic and guide them through the quickstart process where they must enter their server first." And: "I think we could also automatically have them select either http or https as a dropdown menu before the server address to make it easier and clearer. Default value should be https. Also after pressing connect once it gives the apple popup for allowing the app the view your local network. Maybe we give a forewarning about that and let the user know they need to allow the app to access the local network to access their jellyfin server. But once the user then sets up their address, then we make them login to an account on the server, then let them know theyre all set and take them to the Home page." (R27-21, R27-23, R27-24)
  - Asked where the ten requests of that report go, the user chose **"Small now, setup later (Recommended)"**. The record of that choice names for Phase 32 "R27-21 (the setup flow), R27-23 (the `https`/`http` choice) and R27-24 (the note before the Local Network prompt), because they change Add Server together." The HTTP warning's new text (R27-22) was done in Phase 27.
- **From the round-3 re-checks (2026-11-12, RC10).** The user's words: "rc10 pass. I would also like if we could hold down on an address to get the options to edit it, or delete it. Clicking edit would allow you to edit the address, clicking delete would bring the same bottom popup when doing a swipe delete." (R27-26)
  - The user chose **"Dots and Delete now, Edit later (Recommended)"**: Delete on a long press was built in Phase 27. The record of that choice: "Editing an address (the rest of R27-26) goes to **Phase 32**: an edited address has to prove it is the same server before it is saved, and the form is the one Phase 32 changes."
- **From the playback reports (2026-11-14, F27-5).** A 90 MB original took 20 s to start over Tailscale on Wi-Fi. For that remainder the user chose **"Yes, for Phase 32 (Recommended)"**. The record calls it R27-28, "a separate audio quality for when the server is reached over Tailscale or the internet, also on Wi-Fi." Nothing was built for it.
  - **Changed since (2026-11-15).** The user said: "high-quality AAC would be fine for cellular and such, but lossless would be nice to have when connected to wifi." And chose a playback engine of the app's own: "I see, lets go with building our own playback engine beside the current one." (phases 33 to 35; `docs/research/FAST_START.md` § 9 to § 11). That engine is meant to make lossless starts fast on remote Wi-Fi too. The research records: "R27-28 (a quality of its own for remote addresses on Wi-Fi) becomes an optional setting, not the fix." So R27-28 is no longer a fix. Decision 14 asks whether it is built.
- **From Phase 35's iPhone run 1 (2026-11-25).** The user's words: "I just realized there is no download option when pressing the 3 dots in the big player but i want there to be one." (R35-1: a Download action, and its state when the song is downloaded or downloading, in the "…" menu of the full-screen player.) Asked where it goes, the user chose **"Phase 32 list (Recommended)"**. Re-check at the start which actions that menu has and how the song rows' menus offer Download.
- **From Phase 36 (2026-11-27).**
  - **A carried iPhone check, not a feature.** In Phase 36's iPhone run 1 the user deferred the bad-network check ("Bad network defer for another phase"); asked which phase carries it, they chose **"Phase 32's iPhone run (Recommended)"**. It is `docs/DEVICE_TEST_GUIDE.md` § 9, steps 9 and 10: on a Network Link Conditioner profile the user picks, a FLAC original shows "Reconnecting… (1 of 5)", "(2 of 5)", then plays with the big player's line "Lower quality · slow connection" (the AAC 128 fallback of Phase 36, increment 5); one scrub inside it; the next song without the line; then a converted song, one pick and one scrub. Read from the export with `scripts/pass_lines.py` (the row "connection fallbacks"). Item 13 under "Manual user validation".
  - **Two more carried checks** (the user, after run 1b, "Carry to Phase 32's run"): a WAV picked and scrubbed (run 1b's export had none), and a join between two songs of different sample rates (for example a 44.1 kHz song running into a 48 kHz one; run 1b had the 48 kHz song picked, not joined). Item 13 too.
  - **R36-1, a candidate for this phase's list** (the user, 2026-11-27: "Keep as is, note it"): 2 AAC songs of the library play converted because the server names their container `mov,mp4,m4a,3gp,3g2,mj2`, a word the app doesn't read as MP4. Reading that word as MP4 would play them as originals. Asked at this phase's start whether it is built.
  - **Not for this phase unless the user says so:** R36-2 (after a stopped request the next one's answer is late on a slow link; `phases/36-engine-only.md` › "iPhone run 1") and R36-3 (a scrub back before a reopened conversion's start asks the server again; › "iPhone run 1b"), recorded for a later playback phase.
- **Order.** Phase 33 (the engine's proof) is the next phase to run. Phase 32 is planned after the engine phases 33 to 35 unless the user chooses otherwise (decision 2). **Settled on 2026-11-27:** the engine phases 33 to 36 are approved, and at Phase 36's approval the user chose Phase 32 as the next phase.
- **Not part of this phase:** the playback findings of Phase 27 (F27-1, F27-2, F27-4, what remains of F27-5 and F27-6, R29-B finding 2). They belong to the engine phases and the playback work.

## State of the code (read 2026-11-15; re-checked 2026-11-27 at the start)
Paths under "Package" are in `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/`.

**The re-check of 2026-11-27** (a Sonnet 5.5 agent, read-only, every claim below against the tree at `e6966ee`; correction 1 and 9 of the user's approval): search, library order and the addresses are as written. What differs or was missing:
- The engine phases are done (33 to 36): `StreamProxy`, `AVQueuePlayerEngine` and `RoutingPlayerEngine` no longer exist; every song plays through `OwnPlayerEngine`. The last bullet under "Streaming quality" was written before them.
- **Streaming quality:** the coordinator now chooses the quality for each song. `PlaybackCoordinator.currentQuality` returns `ConnectionFallback.quality` (AAC 128, `Playback/PlaybackRecovery.swift`) from the third failed network try, otherwise `streamQuality`. `StreamClient.source(for:startAt:forceTranscode:quality:)` and `route` are as written; `route` is still used for the log only.
- **Home:** `HomeContent` also has `favorites`, `favoriteCount`, `smartPlaylists` and `hasHistory`; `HomeView` shows a footnote while there is no history. `HomeView.swift` has **no accessibility identifiers**: UI tests of Home need new ones. `SongListView`'s "Shuffle All" reads the first `shuffleLimit` (5,000) songs in title order, whatever order the list shows.
- **No server:** `noLibraryTitle` is the identifier of both "No Server" and "Signed Out". Settings has a second "Add Server…" button (the "Servers" section) without an identifier. `ServerAccounts.makeAlias` is `private static`. `LocalNetworkProbe` is a protocol with two implementations.
- **R35-1:** the big player's "…" menu is `MoreMenu` (`FinMusic/Views/Player/PlayerViews.swift`, identifier `nowPlayingMore`): "Go to Album", "Go to Artist", "Add to Playlist…", "Favorite"/"Unfavorite"; no Download. Song rows (`PlayableTrackRow`) use the shared `SongDownloadMenuItems(track:)` (`FinMusic/Views/Downloads/DownloadControls.swift`: "Download" or "Remove Download", from the `DownloadsModel` in the environment).
- **R36-1:** `DirectPlayPolicy.canPlayDirectly(container:)` (`Playback/StreamSource.swift`) looks the whole lowercased container word up in a set (flac, mp3, m4a, m4b, mp4, mov, aac, wav, aif, aiff, caf); a comma list is not in it. `EngineReaderKind.forContainer` (`Playback/Engine/EngineTrackReader.swift`) maps m4a, m4b, mp4 and mov to the MP4 reader. The stream client and `DownloadSource` both ask the policy. `LibraryFormatVerdictTests` expects `.converted` for the comma list today.
- **The benchmark:** `CANDIDATES=app scripts/benchmark.sh` (`FinMusicTests/Benchmark/AppSyncBenchmarkTests.swift`, 50,000 songs, Release) gives the shipping search's keystroke numbers; the earlier ones (2026-10-29, `docs/ARCHITECTURE.md` › "Phase 16" › "Shipping benchmark") were measured on the iPhone 18 Pro simulator. `CANDIDATES=fuzzy` is Phase 16's comparison of options.
- **UI tests:** one file, 40 tests. Search: `testSearchAsYouTypeAndRecentSearches`, `testTypoSearchAndASuggestionFromRecentSearches`. Sort: `testSongsSortByLengthAndTheOrderIsRemembered`. Home: `testHomeLabelsSampleData`. None for Home's shelves or the Artists and Albums lists.

**Search (R27-4, R27-5)**
- Package `Storage/LibrarySearch.swift` (468 lines), `LibraryReader.search`. The passes, in order: every typed word must start a word of the same item (FTS5, the words joined with `AND`); albums and songs of matching genres; a typo pass when fewer than 5 names were found (`typoPassThreshold`); a join pass for a one-word name typed with a space (Phase 27, R27-3); saved lyrics; a Top Hit.
- Typo tolerance is counted for each typed word by itself: none below 4 letters, one typo for 4 to 6, two from 7 (`Storage/FuzzyMatch.swift`, `FuzzyMatch.limit(forLength:)`).
- `LibraryReader.correct`: a typed word is corrected only when no word of the library starts with it (`SearchVocabulary.contains(word, prefix: true)`). The last typed word counts as still being typed (`prefix: isLast`). If one word can be neither corrected nor split, `correct` returns nil and the typo pass adds nothing.
- So two things empty the results while a second word is begun with a wrong letter. The begun word is under 4 letters and gets no tolerance. And a begun word that starts some other word of the library is never corrected, although nothing has both words. There is no pass that leaves a word out.
- The indexes are FTS5 with `unicode61 remove_diacritics 2` and prefix indexes for 1 to 3 letters (`Storage/LibrarySchema.swift`, `fts`). Indexed columns: an artist's name; an album's title and artist; a song's title, artist, album, album artist and composer (`trackSearchColumns`); a playlist's name.
- Every item's `sort_name` is synced from the server (`Fields=SortName`, `Jellyfin/JellyfinLibraryClient.swift`) and stored. It is used for ordering only. It is in no search index.
- Nothing in the package or the app turns text from one script into another (no `applyingTransform`, `CFStringTransform` or similar was found).
- `LibrarySchema.currentVersion` is 7. FTS5 can't add a column to an index: version 5 dropped and rebuilt the song index from its table, without a server request.
- The app: `FinMusic/Views/SearchView.swift` shows "Showing results for “…”" when the search was corrected (`correctedText`), and iOS's own "No Results" screen when nothing was found.
- Tests: `Packages/JellyfinMusicCore/Tests/JellyfinMusicCoreTests/SearchTests.swift`, with made-up names. The sample library's fixtures (`Resources/Mock*.json`) hold no name in Japanese or Korean script (scanned 2026-11-15).

**Library order (R27-6)**
- Songs have an order with a direction: `SongOrder` (a field and `ascending`), saved in `AppPreferences.songOrder` (package `Preferences.swift`; JSON in `UserDefaults` under `appPreferences`, each value decoded by itself with a default). The menu is `SongSortMenu` in `FinMusic/Views/LibraryView.swift` (identifier `songSortMenu`, pickers "Sort By" and "Direction").
- Artists and Albums have no order to choose. `LibraryReader.artists(offset:limit:)` and `albums(offset:limit:)` (package `Storage/LibraryReader.swift`) read pages in `ORDER BY sort_name COLLATE NOCASE, id`, with the indexes `artist_sort` and `album_sort`. `ArtistListView` and `AlbumListView` load them through `PagedList`.
- Playlists: `LibraryReader.playlists()` reads all of them in the same order (index `playlist_sort`), not paged. `PersonalModel.playlists()` lays unsent edits over that list. `PlaylistListView` (`FinMusic/Views/Playlists/PlaylistViews.swift`) shows "On Your Server" first and "Smart Playlists" under it (Phase 27, R27-8). The Smart Playlists are a fixed list (`SmartPlaylistKind.allCases`).
- Nothing is stored about an order for Artists, Albums or Playlists.

**Home (R27-7, R27-9, R27-10)**
- `FinMusic/Views/HomeView.swift` (174 lines) builds Home in this order: the sample and sync notes; "Recently Played", "Heavy Rotation" and "Recently Added" as album shelves (`AlbumShelf`); "Favorite Songs" as up to five song rows; "Recommended for You" as an album shelf; "Smart Playlists" last (`SmartPlaylistShelf`, one tile for each Smart Playlist that has songs).
- The content comes from `PersonalModel.home()` (package `Personal/PersonalModel.swift`) as `HomeContent` (`Personal/PersonalTypes.swift`): `recentlyPlayed`, `heavyRotation` and `recommended` are lists of albums. The rules are in `Personal/ListeningInsights.swift`: `recentlyPlayedAlbums`, `heavyRotation`, `recommendedAlbums` (albums by the artists, then in the genres, listened to most, that weren't played lately).
- A song list "Recently Played" exists already as a Smart Playlist (`SmartPlaylistKind.recentlyPlayed`, `ListeningInsights.smartPlaylist`). No rule recommends songs.
- Home has no Shuffle button. "Shuffle All" exists in Library › Songs only (`SongListView`, identifier `shuffleAll`): it reads up to `PlaybackCoordinator.shuffleLimit` (5,000) songs in title order and calls `playShuffled`. For a library with more songs, only the first 5,000 by title are shuffled.
- Downloaded songs: `DownloadsSnapshot` (package `Downloads/LibraryReader+Downloads.swift`) has `songs` (pinned songs with a file), `cached` (Smart Cache songs) and `files` (song ID to file, pinned before cache). Nothing shuffles them today.

**Adding a server and the app without one (R27-21, R27-23, R27-24)**
- With no server, `LibraryStateView` (`FinMusic/Views/LibraryStateView.swift`) shows "No Server", "Add your Jellyfin server in Settings to see your music." and the button "Open Settings" (identifiers `noLibraryTitle`, `openSettingsButton`). Settings › Server shows "Not connected" and "Add Server…" (`FinMusic/Views/Settings/ServerSections.swift`, identifier `addServerButton`). There is no intro, no setup flow and no stored fact about a first launch.
- With a server but no account (signed out), the same view shows "Signed Out".
- `AddServerView` (`FinMusic/Views/Servers/AddServerView.swift`, a sheet): step 1, the address and "Continue" (`AccountsModel.discover`, no credentials sent); step 2, the server's name and version, the account fields and "Sign In". After signing in the sheet closes. There is no "all set" step.
- The address field is `ServerAddressFields` (`FinMusic/Views/Servers/ServerComponents.swift`, identifier `serverAddressField`), shared by Add Server and Add Address. It takes the whole address with its scheme. Without a scheme, `https` is assumed (`ServerURL.parse`, package `Networking/ServerAddress.swift`). When a local `http://` address is typed, the switch "Allow Unencrypted Connection" (`allowInsecureToggle`) and the warning of R27-22 appear. For a public `http://` address a note says HTTP only works locally.
- The rules behind the form: `TransportPolicy` (same file): HTTPS always; plain HTTP only for a private host and only with the per-address opt-in. `ServerAccounts.makeAlias` refuses an address that could never receive credentials before any request.
- Local Network: iOS shows its prompt at the first request to a local address, with no word from the app before it (recorded 2026-11-12). The prompt's own text is `NSLocalNetworkUsageDescription` in `Config/FinMusic-Info.plist`. After a failure, `LocalNetworkProbe` (package `Accounts/LocalNetworkProbe.swift`) tells whether the permission is the cause; the error then says "FinMusic can't access your local network." and where to turn it on. Nothing in the code knows whether the prompt was already answered.
- UI tests name these and must keep working: `testNoServerShowsAddServerState` (the text "No Server", `openSettingsButton`), and the add-server tests (`settingsButton`, `addServerButton`, `serverAddressField`, `continueButton`, `allowInsecureToggle`). They launch with `-FinMusicInMemoryAccounts` and type whole addresses with a scheme into the field.

**Addresses of a server (R27-26, the Edit half)**
- A server's addresses are `ServerAlias` values (an ID, a URL, the HTTP opt-in) in its `ServerProfile` (package `Accounts/ServerProfile.swift`), saved without secrets in `servers.json` (`Accounts/ProfileStore.swift`). The address the user chose is `preferredAliasID`. Tokens are in the Keychain only.
- `ServerAccounts` (package `Accounts/ServerAccounts.swift`, an actor) has `addAlias` and `removeAlias`, no edit. `addAlias` probes the new address without credentials and saves it only if it answers with the profile's `ServerId` (otherwise `ConnectionError.serverMismatch`). `removeAlias` refuses the last address and clears the choice if the chosen address is removed.
- Before any token is sent, `resolveAlias` probes the addresses and uses only one that answers with the profile's `ServerId`. Every client starts from `credentials(for:)`, which needs the connection's address ID to be still in the profile.
- `AccountsModel` (package `Accounts/AccountsModel.swift`, `@MainActor`) wraps these for the UI. `ServerDetailView` (`FinMusic/Views/Servers/ServerDetailView.swift`) lists the addresses; a swipe or a long press offers "Delete" with the confirmation "Delete This Address?"; "Add Address…" opens `AddAliasView` (`FinMusic/Views/Servers/SignInView.swift`).
- The server screens can't be opened in a UI test (the sample library has no server). Phase 30 drew them with a hosted render test over a server inside the test: `FinMusicTests/ConnectViaRenderTests.swift`, opt-in through `FINMUSIC_RENDER_DIR`.

**Streaming quality (R27-28)**
- `DownloadSettings` (package `Downloads/DownloadModels.swift`) has `wifiStreamingQuality` (default Original) and `cellularStreamingQuality` (default AAC 128 kbps). `streamingQuality(onExpensiveNetwork:)` picks between the two.
- `FinMusic/FinMusicApp.swift` (`applyQuality`) sets `PlaybackCoordinator.streamQuality` from that whenever the network or the settings change. "Expensive" is cellular, a hotspot or Low Data Mode (`FinMusic/Playback/PlaybackSystem.swift`).
- The coordinator passes the quality to `StreamClient.source(for:startAt:forceTranscode:quality:)` (package `Playback/StreamSource.swift`) when a song is opened. A stream client knows the kind of its address (`route`: local network, Tailscale, internet), but that is used for the playback log only. The quality doesn't look at it: on Wi-Fi over Tailscale the Wi-Fi quality applies.
- Settings › "Audio Quality" has four pickers: "Wi-Fi Streaming", "Cellular Streaming", "Downloads", "Smart Cache" (`FinMusic/Views/Settings/DownloadSettingsSections.swift`).
- Phases 33 to 35 replace the player and the proxy behind `PlayerEngine`. Where the quality is applied may have moved by the time this phase starts. *(Done by Phase 36; see the re-check of 2026-11-27 above.)*

## Decisions asked at the start (with options)
Looks are shown as mock-ups or simulator pictures before they are built. Search behaviour is shown as examples with made-up names.

**The phase itself**
1. **One phase or two.** Options:
   - Two phases, each with its own checks and approval (recommended): first search, library order and Home; then adding and editing servers. The two groups share no code. The second needs a fresh install or a removed server to check, the first doesn't. The second gets the next free phase number when the first is approved.
   - One phase with two parts, one approval at the end.
   - One phase, all at once.
2. **The order.** Phase 33 runs next. Options:
   - After the engine phases 33 to 35 (as planned, recommended). The user said earlier that playback comes next. The engine phases change playback and Settings files; this phase then starts from the final code, and decision 14 can use their results.
   - Between two engine phases, while the user tests one of them on the iPhone.
   - In its own worktree beside an engine phase, like phases 28 and 31 (the user's exception each time). Only the server group would suit this: it touches no playback file.
   - And the finishing part of Phase 28 (the screenshots and listing re-checked against the final build): after this phase (recommended, since Home and Add Server change here), or before it, with the screenshots taken again later.

**Search**
3. **R27-4, a begun word that matches nothing together with the others.** Options:
   - Keep what the other words find (recommended): while the last typed word finds nothing with the others, the results of the words before it stay, and a line says what is shown. The typo rules stay as they are.
   - Give a begun word tolerance sooner: one typo from 2 or 3 letters, only for the last word and only when the words before it found something.
   - Count typos over the whole typed text, not per word.
   - Leave it as built.
4. **R27-4, a name of 3 letters.** Today no typo is allowed below 4 letters, because short words match too much. Options:
   - One typo for a 3-letter word, only when the word as typed found nothing; those results come last and are marked as corrected (recommended, after the false matches are counted on the sample library and the 50,000-song benchmark).
   - Only two swapped neighbours count for a 3-letter word.
   - Leave it as built.
5. **R27-5, search by a name's Latin spelling.** This is a reading in Latin letters, not a translation. Options:
   - Made on the iPhone: each name in Japanese or Korean script gets a Latin reading from Apple's text conversion when the library is saved, kept in a search column of its own. No server request. Its limits are checked first on the Mac with made-up names: kana and Hangul convert by rule, names in kanji may get a wrong reading, and a spelling an artist chose for themselves can't be guessed.
   - From the server: the sort name, which is synced already, joins the search index. It helps only where the library's tags hold a Latin sort name. The app guesses nothing.
   - Both: the server's sort name first, the iPhone's reading for names without one (recommended, if the check on the Mac is good enough; otherwise the server's sort name alone).
   - Not now.
   - Each built option needs migration 8 and a rebuilt index. Also asked: artists only, or albums, songs and playlists too (recommended: all names the search covers).

**Library order**
6. **R27-6, the direction for Artists, Albums and Playlists.** Options:
   - A direction only (A to Z, Z to A) in each of the three lists, in a menu like the one of Songs, remembered for each list on this iPhone (recommended: it is what was asked). Saved with the other preferences, no migration.
   - A direction and more fields where the data exists (Albums by title, artist, year or date added; Playlists by name or date added).
   - One direction for all three lists together.
   - In Playlists only "On Your Server" follows it; the Smart Playlists keep their fixed order (asked to confirm).

**Home**
7. **R27-7, "Shuffle All" and "Shuffle All Downloaded" above "Recently Played".** Asked:
   - The look: two buttons side by side, like Play and Shuffle on an album (recommended), or one row with a menu.
   - What "Downloaded" covers: every song that plays offline, downloads and Smart Cache (recommended), or the user's own downloads only.
   - With nothing downloaded: the second button is hidden (recommended) or greyed out.
   - "Shuffle All" does what Library › Songs' button does today, with its limit of 5,000 songs (recommended: unchanged), or the limit is looked at.
8. **R27-10, songs instead of albums in "Recently Played" and "Recommended for You".** Asked:
   - The look: a shelf of song tiles that scrolls sideways (recommended, it keeps Home short), or song rows like "Favorite Songs".
   - What a tap does: it plays that song and the rest of the shelf follows as the queue (recommended), or only that song plays.
   - "Recommended for You" needs a rule for songs; none exists. Options: songs from the albums today's rule recommends, a few of each (recommended: the same taste, the smallest change); or a rule of its own for songs, proposed in words first.
   - "Heavy Rotation" and "Recently Added" stay album shelves (recommended: the user named two shelves), or change too.
9. **R27-9, the place of Smart Playlists on Home, and Home's order as a whole.** Options, shown as one mock-up of the whole page:
   - Right under "Recently Played" (recommended).
   - At the top, under the Shuffle buttons.
   - Where it is, last.
   - Also asked: with "Recently Played" as songs on Home, whether the Smart Playlist tile of the same name stays in the shelf.

**Adding and editing servers**
10. **R27-21, the setup flow.** Asked:
    - When it starts: whenever the app has no server, with the intro page only on a fresh install (recommended: the user's words); or on a fresh install only. A server that is signed out keeps today's "Signed Out" state.
    - Whether it can be left without a server. The user's words say the user "must enter their server first". Options: a "Not Now" that leads to today's "No Server" state with "Open Settings" (recommended: the state, its text and its UI test stay); or no way out, and the "No Server" state and its test are replaced with the user's consent.
    - Its steps: intro, address, sign-in, "all set", then Home. The address and sign-in steps reuse today's fields and their identifiers (recommended), or are new screens.
    - How a fresh install is known: a flag saved once the intro was seen (recommended; it goes when the app is deleted), or "no server list was ever saved".
    - The intro's text and graphic and the "all set" step, as mock-ups.
11. **R27-23, `https` or `http` before the address.** Options:
    - A menu before the field with `https` (the default) and `http`; the field takes the rest. An address typed or pasted with its own scheme sets the menu (recommended; the UI tests type whole addresses).
    - Two buttons side by side above the field.
    - Leave the single field.
    - Also asked: with `http` picked, the switch "Allow Unencrypted Connection" and its warning stay as a second, deliberate step (recommended), or the menu's `http` counts as that consent. In both cases `http` works for local addresses only, as today.
    - It applies to Add Server, Add Address and Edit, which share the field.
12. **R27-24, the note before iOS's Local Network prompt.** Options:
    - A line under the address field whenever the address is a local one, before "Continue", and a line in the setup flow (recommended: the app can't tell whether the prompt was already answered, so the note doesn't depend on it).
    - A page of its own before the first request to a local address, shown once.
    - In the setup flow only.
    - Also asked: its wording, and whether the text inside iOS's own prompt is reworded too.
13. **R27-26, editing an address.** An edited address is never saved, and never sent a token, before it answered with this server's `ServerId`. Asked:
    - What Edit does: the address form opens filled in; on Save the new address is checked and then replaces the old one in place, so a chosen address stays chosen (recommended); or Edit is "add the new one, delete the old one" with today's two operations, and a chosen address falls back to Automatic.
    - The address in use is edited: the app connects again through the usual choice and the music keeps playing (recommended), or the address in use can't be edited.
    - A server's only address: it can be edited (recommended; it can't be deleted today), or not.
    - When the new address doesn't answer, or answers as another server: nothing is saved, the old address stays, the form says why. This is a rule, not an option.

**Streaming quality**
14. **R27-28, a quality of its own for remote addresses on Wi-Fi: build it or not.** It was recorded as a fix for slow lossless starts away from home. The engine phases are meant to fix those, and the user wants lossless on Wi-Fi. Options:
    - Leave it out until the engine phases show whether it is still wanted (recommended). It is recorded as not built by the user's choice, not as done.
    - Build it as an optional setting: a third streaming quality for Wi-Fi when the address in use is a Tailscale or internet one. Its default is the Wi-Fi quality, so nothing changes until the user sets it. Then also asked: its name, and whether a chosen Tailscale address used at home counts as remote.
    - Drop it.
    - *(Correction 3, 2026-11-27: the engine phases are done. FLAC originals started in 1.34 to 1.68 s on Wi-Fi through the tailnet address in Phase 36's iPhone run 1, and since the server moved that address is used at home too, so a "remote" quality would apply at home. The recommendation asked was "Not in this phase", recorded as the user's choice.)*

**Added at the start, 2026-11-27 (correction 5)**
18. **R35-1, a Download action in the big player's "…" menu.** Options: build it now with the song rows' shared menu items (recommended: one UI piece and its test); or later.
19. **R36-1, the container word `mov,mp4,m4a,3gp,3g2,mj2`.** Options: build it now (recommended): a container word that is a comma list is read by its parts, and a list that names the MP4 family counts as MP4; the codec check still refuses anything but AAC and Apple Lossless; an existing test's expectation changes on purpose; or later, in the playback phase with R36-2 and R36-3; or keep it as it is for good.

**How the phase is worked on**
15. **Live checks against the user's server.** None (recommended): the rules are tested in the package against a server inside the test, the screens are drawn by a hosted render test, and the iPhone is where it is shown. Or read-only probes from the Mac, announced before each run. No writes in either case.
16. **Commits:** one per increment, local only (recommended), or one at approval. Never pushed.
17. **Baseline:** the package suite and both builds before any change (recommended); the full `scripts/test.sh` once at the end, asked first.

## The user's answers (2026-11-27, at the start; every question asked with options)

**The file.** After a summary and nine proposed corrections the user answered **"Approve with corrections"**. The corrections:
1. The header and the sentences of "State of the code" that speak of the engine phases as still to come are brought up to date (re-checked 2026-11-27).
2. "Streaming quality" names the AAC 128 connection fallback, under which R27-28 would sit.
3. Decision 14's recommendation is changed to "not in this phase" (the engine phases are done; the numbers and the server's move are named).
4. Decision 2 is settled (this phase runs now); the question about Phase 28's finishing part is asked at this phase's approval.
5. Decisions 18 (R35-1) and 19 (R36-1) are added, with scope, acceptance and iPhone lines.
6. Decision 5 carries the Mac check of Apple's text conversion (under "API gotchas" below).
7. The search benchmark's baseline is measured again on the iPhone 18 Pro Max simulator before any search change, asked first (the earlier numbers are from another simulator model).
8. The process rules of 2026-11-21 are added: "API gotchas" before code that relies on an Apple API; hostile tests for network-dependent work (here that is the edited-address check, which moves to Phase 37 with it); no `nonisolated(unsafe)`.
9. Small facts from the re-check (Home has no identifiers; `noLibraryTitle` is shared; the second "Add Server…" button; "Shuffle All" takes the first 5,000 by title).

**The decisions.**

| Decision | The user's answer | What it means here |
|---|---|---|
| 1, one phase or two | **"Two phases (Recommended)"** | Phase 32: search, library order, Home, R35-1, R36-1, with its own iPhone run (including the three carried Phase 36 checks) and approval. The server group (decisions 10 to 13) becomes **Phase 37**; its decisions are asked at its start and are **not answered here** |
| 2, the order | settled before the start | Phase 32 runs now. Phase 28's finishing part: asked at this phase's approval |
| 3, a begun word (R27-4) | **"Keep the other words' results (Recommended)"** | While the last typed word finds nothing together with the words before it, the results of the words before it stay, and a line says what is shown. The typo rules stay and take over once enough letters are typed |
| 3, a whole last word (asked after increment 1 was written: the rule can't tell a finished word from a begun one) | **"Marlow's results, with the line (Recommended)"** | The rule applies to any last word that finds nothing with the others: with a made-up artist "Marlow Quince" and, elsewhere, a song "Winter", typing "marlow winter" shows what "marlow" finds under "Showing results for “marlow”" instead of "No Results" |
| 4, a 3-letter name (R27-4) | **"One typo, only as a last resort (Recommended)"** | A 3-letter word gets one typo only when the word as typed found nothing; those results come last and are marked as corrected. The false matches are counted first on the sample library and the 50,000-song benchmark and shown to the user if they look bad |
| 5, the Latin spelling (R27-5) | **"Both sources (Recommended)"** | The server's sort name joins the search index, and names without a Latin one get a reading made on the iPhone, with long vowels also in their short form. No server request. Migration 8 and a rebuilt index. The limits (a kanji reading can be wrong; Korean comes out in the official romanization; a spelling an artist chose can't be guessed) are written down |
| 5, which names | first answer: "i think we could try to REA or figure out how apple music, amazon music, spotify, and other big music streaming service companies do it and implement it into ours."; asked again after the research below: **"All searched names (Recommended)"** | Artists, albums, songs (all their searched fields) and playlists |
| 5, aliases (new, from that answer) | **"Later, built to fit (Recommended)"** | This phase builds one "other names" search column, filled from the sort name and the iPhone's reading, made so more names can be added later without another index rebuild. **R32-2: MusicBrainz aliases as a third source** (an opt-in setting, requests to an outside service) is recorded as a candidate, not built |
| 5, which scripts (asked later the same evening, before increment 2) | **"Every non-Latin script (Recommended)"** | Any name not written in Latin letters gets a Latin reading in the "other names" column (Japanese, Korean, Chinese, Cyrillic, Greek and so on), by one rule. The limits are written down for each script as far as made-up names can show them |
| 5, a name in kanji only | **"Japanese reading only"** (not the recommended "Both readings") | A name written only in Han characters is read as Japanese. A Chinese name therefore gets a Japanese reading and is not found by its pinyin. (The session's default, not asked: where the Japanese reader gives no reading for a piece, the general conversion's result for that piece is used) |
| 5, Korean (asked after increment 2 was written: Apple's conversion gives "nolae" and "balam" for made-up words usually typed "norae" and "baram") | **"Add the usual spelling (Recommended)"** | A second reading by the Revised Romanization's letter table (r at the start of a syllable, l at its end) is indexed beside Apple's. Family names still come out as "gim" |
| 5, Cyrillic (asked with it: the general conversion gives "zuk" for a made-up Жук, usually typed "zhuk") | **"Both spellings (Recommended)"** | Cyrillic names also get Apple's English-style conversion, indexed beside the general one |
| 5, the rank of a reading (asked after the benchmark, 2026-11-28: when hundreds of songs share the start of a typed reading, a song found through its reading can rank too low to be shown, because a song's title, artist and album readings share one column and an exact reading doesn't rank above longer ones) | **"Record it, check on the iPhone (Recommended)"** | A known limit, **R32-3**. The iPhone run types a song title of the user's in another script in Latin letters and looks whether the song is listed. If it bites in the user's library it is fixed in this phase; otherwise it goes with R32-2, which touches the same column |
| The benchmark's first keystroke (327 ms in the run of 2026-11-28, 21 ms before; not reproduced on the Mac) | **"Yes, once more (Recommended)"** | The benchmark runs once more on a quiet Mac; both runs are recorded |
| When the full test run happens (asked 2026-11-28, with both builds at 0 warnings and the build ready for iPhone run 1) | **"New UI test now, full run later (Recommended)"** | The one new search UI test ran alone on the simulator (passed). The full `scripts/test.sh` runs once, after iPhone run 1 and any fix from it, asked before it starts. |
| iPhone run 1, 6: the Shuffle buttons (the user, 2026-11-28: "way too huge. should make them smaller and we can add more buttons in the future to scroll sideways. I think there should be about 4 buttons at a time for reference for the size. Maybe 3, whichever looks better"; asked with three drawn shapes) | **"Small pills (Recommended)"** | **Replaces "7, the look".** One row of small rounded buttons that scrolls sideways, icon and text on one line, each as wide as its text (about 3 show). The second reads "Shuffle Downloaded". With nothing downloaded only "Shuffle All" shows, as a pill (no longer full width). At the largest text sizes the row still scrolls; nothing stacks |
| iPhone run 1, 7: the tiles (the user: the cards "are also too big and should be smaller so maybe 3.5 or 4 songs can fit on the screen. Same goes for all the other sections tiles, i have to scroll too much to see anything and it feels like im just zoomed in on the app too much") | **"3.5 across (Recommended)"** | In every Home shelf three whole tiles and half of the fourth show (about 2.3 before); the texts under a tile one step smaller. The session's own choice, said to the user: 2.5 across at accessibility text sizes; only Home changes |
| iPhone run 1, 5: the direction (the user: "pass, although i think it doesnt need to survive closing the app. It should just default to A-Z") | the user's own words | **Replaces the "remembered" part of "6, the direction".** Artists, Albums and Playlists start A to Z at each launch; a chosen direction is kept while the app runs (the session's reading, said to the user). Nothing of it is saved |
| iPhone run 1, 5: Songs' own Sort choice (remembered since Phase 16) | **"Keep Songs remembered (Recommended)"** | Unchanged |
| iPhone run 1, 4: the search field after Cancel (the user: "after searching a song, pressing search, then cancel, the search bar wasnt visible and i had to drag down to pull the search bar back into view") | not asked (a defect in the phase's own area) | Fixed in increment 7: the field is always shown on the Search tab |
| iPhone run 1, 11: the two playback matters the export showed (F32-1 and F32-2, under "iPhone run 1") | **"Record both for later (Recommended)"** | Candidates for a playback follow-up phase. Phase 32 changes no playback code |
| iPhone run 1, 7: autoplay (the user: "I am still expecting us to have suggestions play in the queue after tapping on either of those section's songs"; asked where R32-1's phase goes) | **"Right after Phase 32 (Recommended)"** | R32-1 becomes **Phase 38**, the next phase after this one and before Phase 37 (servers). Its file is written at Phase 32's approval and reviewed by the user before any code |
| Testing and Diagnostics sharing (the user: "I would love for a way to make testing on my end more streamlined and efficient. Also for diagnostics sharing as well"; asked with four options, any number) | all four: **"Screenshots first"**, **"Short iPhone lists"**, **"Export over the cable"**, **"Checklist inside the app"** | The first two are process rules from now on (`docs/WORKFLOW.md`). **R32-4**, the export copied from the plugged-in iPhone by one command on the Mac, and **R32-5**, a checklist screen in Diagnostics whose answers land in the export, are new requests; where they are built: the next row |
| Where R32-4 and R32-5 are built (asked 2026-11-28) | **"Small phase before autoplay (Recommended)"** | **Phase 39**, a small phase right after Phase 32. The order then: 39 (testing tools), 38 (autoplay), 37 (servers) |
| The simulator run for increment 7 (asked 2026-11-28: the changed and new UI tests and the screenshots, on the iPhone 18 Pro Max simulator, after waiting for a quiet Mac) | **"Yes, when it's ready (Recommended)"** | Run before the review, not after it as the question had said, so one review covers what the run changed (the session's choice, said to the user) |
| The look of increment 7, from four simulator screenshots sent before any iPhone run (asked 2026-11-28: "Do the new Home buttons and tiles look right in the screenshots?") | "yes the home buttons and tiles look good" | The pills and the 3.5-across tiles stay as built. The iPhone's own width is step 2 of run 2 (`docs/DEVICE_TEST_GUIDE.md` § 11) |
| iPhone run 2, 2: the tiles (the user, 2026-11-28: "pass but it does feel a bit *too* small now. maybe the size we had before was right if apple music and other streaming services have that size as well"; asked with four sizes, and told from memory, not measured, that Apple Music shows about 2.2 album tiles across and Spotify about 2.5 in most rows) | **"2.5 across (Recommended)"** | **Replaces "3.5 across".** Two whole tiles and half of the third in every Home shelf, about 141 pt on a 393 pt iPhone, with the text size of before. Increment 8 |
| iPhone run 2, 2: the pills | **"Pills are fine (Recommended)"** | Unchanged |
| The simulator run for increment 8 (asked: the affected UI tests and new screenshots before any install) | **"Yes, run them (Recommended)"** | Five Home UI tests ran and passed; two screenshots sent |
| The full test run at the end (asked 2026-11-28: "May I run the full test suite now", about 30 minutes) | "yes run it" | Run once; its package stage missed on one load-dependent test (passed alone twice), so the script stopped before its app stage |
| What to run after that miss (asked before anything was repeated) | **"Only the app stage (Recommended)"** | The script's second command by itself, once: 91 tests, 73 passed, 0 failed, 18 opt-in skipped |
| The approval (the end-gate report listed what is not verified and asked: "Do you approve Phase 32: 'approve Phase 32', or 'not yet' with what you want changed first (for example the tile size)?") | "Approve Phase 32" | `APPROVED` on 2026-11-28; the tag `phase-32-approved`. Home's tile size of increment 8 (2.5 across) got no separate word and stays not verified on the iPhone |
| 6, the direction (R27-6) | **"Direction per list (Recommended)"** | A to Z or Z to A in Artists, Albums and Playlists, each remembered on this iPhone, in a menu like the one of Songs. In Playlists only "On Your Server" follows it; the Smart Playlists keep their fixed order. No migration |
| 7, the look | **"Two buttons side by side (Recommended)"** | "Shuffle All" and "Shuffle All Downloaded" above "Recently Played", like Play and Shuffle on an album; at the largest text sizes they stack |
| 7, what "Downloaded" covers | **"Everything that plays offline (Recommended)"** | The user's own downloads and the Smart Cache songs |
| 7, nothing downloaded | **"Hidden (Recommended)"** | Only "Shuffle All" shows, full width |
| 7, the limit | **"Unchanged (Recommended)"** | Both buttons use today's rule (up to 5,000 songs, taken in title order) |
| 8, the look | **"Tiles that scroll sideways (Recommended)"** | The cover, the song's title, the artist under it, like the album shelves |
| 8, a tap | first answer: "play the song, and it would be nice to have it autoplay similar songs like how all the other popular music streaming services do it so the user has a better experience. That was one major drawback to other music player apps not having that feature. We might need to put it in another phase with all the research, analyzing, planning, and building that may potentially be needed for such a feature."; then, for this phase: **"Play it, the shelf follows (Recommended)"** | The tapped song plays and the shelf's other songs follow as the queue; a long press offers the usual song menu |
| Autoplay of similar songs (new, from that answer) | **"A phase of its own (Recommended)"** | **R32-1**, recorded for a later phase that starts with research and a plan the user reviews. Nothing of it is built here |
| 8, the rule for recommended songs | **"Songs from the recommended albums (Recommended)"** | Today's album rule stays; the shelf shows a few songs of each such album, mixed so one album doesn't fill it |
| 8, the other shelves | **"Stay albums (Recommended)"** | "Heavy Rotation" and "Recently Added" keep showing albums |
| 9, the place of Smart Playlists | **"Under Recently Played (Recommended)"** | Home, top to bottom: the Shuffle buttons, "Recently Played" (songs), "Smart Playlists", "Heavy Rotation", "Recently Added", "Favorite Songs", "Recommended for You" (songs) |
| 9, the tile of the same name | **"Keep it (Recommended)"** | The "Recently Played" Smart Playlist tile stays in Home's shelf and opens the whole list |
| 10 to 13, servers | not asked | Phase 37 |
| 14, R27-28 | **"Not in this phase (Recommended)"** | Not built, by the user's choice; it stays a candidate |
| 15, live checks | **"None (Recommended)"** | No probe of the user's server in this phase; `.env.test` is not needed |
| 16, commits | settled by the session's prompt | One local commit for each increment, never pushed |
| 17, the baseline | **"Yes, run both now (Recommended)"** | Both builds and `CANDIDATES=app scripts/benchmark.sh` on the iPhone 18 Pro Max simulator before any code change (the user confirmed the simulator is free) |
| 18, R35-1 | **"Build it now (Recommended)"** | "Download" or "Remove Download" for the playing song in the big player's "…" menu, by the song rows' rules |
| 19, R36-1 | **"Build it now (Recommended)"** | A comma list that names the MP4 family is read as MP4; the codec check is unchanged; the 2 songs are checked in the iPhone run |
| The agents | **"As proposed (Recommended)"** | Opus 5.5 high writes the search rules (the begun word, the 3-letter typo, the Latin spelling with migration 8). Sonnet 5.5 high writes the smaller pieces (the directions, Home, R35-1, R36-1), drafts the documents and reviews every piece on its diff. Haiku 5.5 for mechanical or read-only chores. The Fable 5.2 session orchestrates and writes a piece itself where a brief would cost more than the change. Fixes go back to the same author and are re-checked by the same reviewer |

**The research behind the alias answer (2026-11-27, web search; no engineering write-up was found for any service, so the mechanism is read from their public rules and from user reports).** The large services don't convert text while the user types: their catalogs hold several names for an artist or a title, and search covers all of them. Apple's Music Style Guide asks labels for the native name, localizations and a phonetic name. Spotify appears to keep alternate names for an artist (user reports). Amazon's documentation only says its search is "auto-corrected". The open equivalent is MusicBrainz's aliases, which carry a locale and can be read at about one request a second; Jellyfin can hold an artist's MusicBrainz ID. For a self-hosted library the sources are therefore: the names the server already has (the sort name), aliases from MusicBrainz (R32-2, later), and a reading made on the device for what has neither.

**Recorded for later, not built in this phase:** R32-1 (autoplay of similar songs: a phase of its own, research first), R32-2 (MusicBrainz aliases in search, opt-in), R27-28 (kept as a candidate), the server group (Phase 37). **Added on 2026-11-28:** R32-3 (the rank of a reading), R32-4 (the Diagnostics export over the cable), R32-5 (a test checklist inside the app), F32-1 and F32-2 (playback, from iPhone run 1's export); R32-1 is Phase 38, right after this phase.

## API gotchas (the rule of 2026-11-21; listed before the code that relies on the API)

**Text conversion for the Latin spelling (decision 5).** Checked on the Mac on 2026-11-27 with made-up names (a script outside the repository: `String.applyingTransform(.toLatin, reverse: false)` and `CFStringTokenizer` with the locale `ja` and `kCFStringTokenizerAttributeLatinTranscription`; macOS 27, not the iPhone's iOS 18.5):
- `.toLatin` reads kana and Hangul by rule, but **reads kanji as Chinese** (the placeholder name 山田花子 gives "shan tian hua zi"; 青い鳥居 gives "qingi niao ju"). It leaves the tone marks and diacritics, which a fold removes.
- The Japanese tokenizer reads kanji as Japanese (山田花子 gives "yamada hanako", 青い鳥居 "aoi torii", 北京の朝 "pekin no asa"). A reading can be wrong for a name, and a Chinese name gets a Japanese reading: the text alone doesn't say which language it is.
- **Long vowels come out as they are written in kana** (東京 gives "toukyou"), not as people type them ("tokyo"). The short form has to be made and indexed too.
- **The tokenizer splits words:** a katakana word can come out in pieces (a made-up ホシゾラ gives "hoshi zora", while `.toLatin` gives "hoshizora"; another came out syllable by syllable), and particles are split off (さくらの うみ gives "sakura no umi"). The pieces can't be indexed as separate words without a rule for joining them.
- **Hangul comes out in the Revised Romanization** (a made-up 하늘바다 gives "haneulbada"): the family name people write "Kim" comes out as "gim", and a name comes out without a space between family and given name.
- A spelling an artist chose for themselves can't be made from the script at all.
- **Read in the SDK headers before the code (increment 2's author, 2026-11-27; `CFStringTokenizer.h`, `CFString.h`, `NSString.h` of the installed iOS SDK):**
  - `CFStringTokenizerCopyCurrentTokenAttribute` is documented to return NULL when a token has no attribute; in practice an unknown kanji gives an **empty string**. Both get the fallback.
  - `kCFStringTokenizerAttributeLatinTranscription` works only with the units `kCFStringTokenizerUnitWord` and `…UnitWordBoundary`. A NULL locale means auto-detect, so "ja" is passed explicitly.
  - Ranges are UTF-16 (`CFRange`); the token type is an option set, and the end of the string is the empty set.
  - Availability: the tokenizer functions since iOS 3.0, `applyingTransform` and `.toLatin` since iOS 9.0.
  - The headers say nothing about thread safety. A tokenizer keeps a cursor and is not Sendable: it lives in a reader that one owner uses alone: the writer actor keeps one for its upserts (never passed out of the actor, its cache emptied at 10,000 names), the migration and each search call make a local one. Never a global.
  - Readings can contain spacing modifier letters (U+02B0 to U+02FF: the general conversion writes the Russian ь as one) and combining marks. They are dropped from a reading before it is folded; left in, the whole word was thrown away as "not Latin" (found by the review).
  - **Creating a tokenizer is the cost:** about 300 to 430 µs for each name with a new one, 23 µs when one is reused through `CFStringTokenizerSetString`.
  - `applyingTransform` returns nil for an unknown transform. `CFStringTransform` may look at text outside the given range; the fallback therefore converts the piece alone.
  - The general conversion's style: Hangul's ㄹ is always "l" and a "-" is inserted between some syllables; a katakana long-vowel mark becomes a macron (folded away); Cyrillic comes out in the scholarly style (Щ as "ŝ").
- **To read before the code** (the brief's list, kept as written): the documentation and headers of `StringTransform`, `CFStringTransform` and `CFStringTokenizer` (availability on iOS 18, thread safety, the cost of a tokenizer for each call, what a missing transcription returns), and whether iOS 18.5 gives the same results as macOS 27 (the simulator has only iOS 27: the iPhone run shows it; a difference is recorded).

## Scope
What is built follows the answers. **After them (2026-11-27):** of the list below, the "Servers" line of the package, and in the app the setup flow, the scheme choice, the Local Network note and Edit on an address row, move to Phase 37; R27-28 is not built. Added: R35-1 (the app: the big player's "…" menu) and R36-1 (the package: the container word, for streams and downloads alike), and for decision 5 one "other names" search column. Increments, each with its tests first, its review and one local commit: (1) the begun word and the 3-letter typo; (2) the Latin spelling with migration 8; (3) the directions of the three lists; (4) Home: the Shuffle buttons, the song shelves, the recommended-songs rule and the order; (5) R35-1 and R36-1; (6) the UI tests, the accessibility audit and the documents.

As far as it could be said before the answers:

- **Package (`Packages/JellyfinMusicCore`):**
  - Search: the rule of decision 3, the rule of decision 4, the Latin reading of decision 5. Tests first, with made-up names, each failing against the unchanged code. The speed of a keystroke is measured again on the 50,000-song benchmark; it must not get slower than it is today.
  - Library order: a direction for the artist, album and playlist listings; the preference that remembers it.
  - Home: the content for the Shuffle buttons (all songs; the songs that play offline), the song lists for the two shelves, the rule for recommended songs.
  - Servers: editing an address in `ServerAccounts` and `AccountsModel`, with the identity check before anything is saved; what the setup flow needs to know (no server, a fresh install).
  - R27-28 only if decision 14 says so.
  - A schema change only where an answer needs one: an append-only migration, version 8 next.
- **App (`FinMusic/`):** the sort menus of Artists, Albums and Playlists; Home's buttons, shelves and order; the setup flow; the scheme choice and the Local Network note in the address form; Edit on an address row beside Delete. New accessibility identifiers for new controls.
- **Accessibility:** new controls are spoken by VoiceOver with their state, work at the largest text size and keep the existing minimum hit targets.
- **Tests:** package tests for each rule; UI tests on the sample library for search, the sort menus and Home; a hosted render test for the server screens and the setup flow, as in Phase 30.
- **Documents:** `docs/PRODUCT_REQUIREMENTS.md` (search, Library, Home, servers, as the user decides), `docs/ARCHITECTURE.md`, `docs/PROGRESS.md`, `docs/DEVICE_TEST_GUIDE.md`, `docs/RELEASE_NOTES.md`.

## Rules for this phase
- Swift 6 language mode. `@MainActor` for UI models; actors only where state is owned; state is checked again after every `await` inside an actor; no `@unchecked Sendable` and no `nonisolated(unsafe)`.
- The process rules of 2026-11-21 (`docs/WORKFLOW.md`): an Apple API's documentation and headers are read before code relies on it, and what was found is listed under "API gotchas" above with its source. Network-dependent work gets hostile tests; in this phase nothing new talks to the network (the edited-address check, which does, is Phase 37's).
- Never hand-edit `project.pbxproj`. New files go into the synchronized folders or the package. A target or capability change is a GUI step for the user, with exact instructions.
- A schema change is an append-only migration (the next is version 8); a shipped migration is never edited. Storage path strings stay as they are.
- Existing accessibility identifiers, label texts the tests name and launch arguments stay unchanged. Where an answer would change one (decision 10), the user is asked first and the change is named in `docs/PROGRESS.md`.
- No album, song, artist or lyric text from the user's library in committed files, tests or documents. Examples use made-up names.
- Claude sends no writes to the user's server. Server writes during the checks are the user's own taps.
- An address is never sent a token before it answered with the server's `ServerId`. This holds for an edited address and inside the setup flow. No relaxed TLS and no new ATS exception. `http` stays limited to local addresses with the per-address opt-in.
- Tokens only in the Keychain and in memory. Every logged URL, header or body goes through the redactor. Never read or print `.env*`, `Config/Local.xcconfig`, signing files, tokens, passwords or server addresses.
- While iterating, run only the relevant tests. Simulator runs only with `SIMULATOR_NAME="iPhone 18 Pro Max"`, and asked first; wait when other projects load the Mac. The full `scripts/test.sh` once at the end, asked first.
- Playback is not changed here, apart from what starts it (the Shuffle buttons, a tap on a song tile) and R27-28 if chosen.

## Acceptance and actual verification
**After the answers (2026-11-27):** the lines about the edited address, the fresh-install fact, the server screens' hosted render test and the add-server UI tests belong to Phase 37 (the existing add-server UI tests and `testNoServerShowsAddServerState` still PASS unchanged here). Added: package tests for R36-1 (a comma list naming the MP4 family is read as MP4 for a stream and for a download; a list without it, and another codec inside it, stay converted or refused as today); a test of the big player's menu for R35-1 (a UI test on the sample library if the sample library allows a download there, otherwise a package or hosted test of the rule, recorded as such). The benchmark's "before" numbers are measured on the iPhone 18 Pro Max simulator before any search change.

- Package tests for every rule that was decided PASS: the begun word, the 3-letter name, the Latin reading, the direction of each list, the Shuffle lists, the song shelves and the recommended-songs rule, the edited address (saved only after the same `ServerId`; a mismatch saves nothing; no token sent before the check), the fresh-install fact. `swift test --package-path Packages/JellyfinMusicCore` PASS, counts recorded.
- The search benchmark run again, its numbers recorded beside the earlier ones.
- UI tests on the iPhone 18 Pro Max simulator with the sample library PASS: search while typing a second word, the three sort menus and their memory across a relaunch, Home's buttons and shelves. The sample library has no name in Japanese or Korean script, so R27-5 is shown in a UI test only if such a made-up name is added to the fixtures; otherwise it is covered by package tests and recorded as such.
- The server screens (the setup flow, the scheme choice, the note, Edit) drawn by a hosted render test over a server inside the test, and looked at before the iPhone check. The existing add-server UI tests and `testNoServerShowsAddServerState` PASS unchanged, unless the user allowed a change in decision 10.
- XCTest's accessibility audit on the new screens.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh` and the signed `generic/platform=iOS` build: PASS, no new warnings.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh`: once at the end, asked first.
- The documents updated. Anything decided as "not now" is recorded as not built by the user's choice. Then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, install over the existing build with Product › Run)
Written from the built behaviour at the end of the phase. **After the answers (2026-11-27):** items 8 to 11 (the server screens, the fresh install, removing the server) move to Phase 37; items 14 and 15 are added. At least:
1. After the update: still signed in, the library, downloads, history and queue as before. The setup flow doesn't appear.
2. Search: type a two-word name and mistype the first letter of the second word. The results behave as decided in decision 3.
3. Search: a 3-letter name with one wrong letter, as decided in decision 4.
4. Search: a name in Japanese or Korean script typed in Latin letters, as decided in decision 5. Also a name where it is expected not to work.
5. Artists, Albums and Playlists: change the direction; it is kept after the app is closed and opened again.
6. Home: "Shuffle All" and "Shuffle All Downloaded", the second also in Airplane Mode.
7. Home: the two shelves show songs; a tap plays as decided; Smart Playlists are where decided.
8. A server's screen: a long press on an address offers Edit and Delete. Edit to an address of the same server is saved; an address of no server, or of another one, is refused and the old address stays.
9. Add Address and Add Server: the `https`/`http` choice; an `http` address outside the local network is still refused.
10. Last, because it deletes the downloads, history and queue on the iPhone (the user's choice whether to run it): delete the app and install it again. The intro, the note before the Local Network prompt, the address, the sign-in, "all set", then Home.
11. Remove the server in Settings: the app behaves as decided in decision 10.
12. VoiceOver and the largest text size on the new controls.
13. **Carried from Phase 36 (the user, 2026-11-27):** the bad network. `docs/DEVICE_TEST_GUIDE.md` § 9, steps 9 and 10 (the AAC 128 fallback and its line "Lower quality · slow connection"), a WAV picked and scrubbed; a join between two songs of different sample rates; then the Diagnostics export.
14. **R35-1:** the big player's "…" menu offers "Download" for a song that isn't downloaded and "Remove Download" for one that is; the download shows up in the Downloads tab.
15. **R36-1:** the 2 AAC songs the library count of 2026-11-27 found as converted now play as originals (a pick, a scrub, and one of them downloaded and played in Airplane Mode); read from the export with `scripts/pass_lines.py`.

## iPhone run 1 (2026-11-28, the build of `1fcea29`; the user's report, checklist `docs/DEVICE_TEST_GUIDE.md` § 10)

| Step | The user's report | Result |
|---|---|---|
| 1, the update (migration 8 on the real library) | "still signed in. First launch time unknown since debugger was attaching for a while. search finds songs at once" | Pass; **the launch time is not measured** |
| 2, a begun word | "pass" | Pass |
| 3, a 3-letter name | "pass" | Pass |
| 4, another script in Latin letters | "pass. songs are listed and are at the top if they are the only song with that name" | Pass. R32-3 (a reading's rank when many names share the letters) is **not shown either way**: the report covers a song that is the only one with its name. The known limits (a kanji reading, "Kim", an artist's own spelling) were not reported |
| 4, a note | The search field was out of sight after Search and Cancel | A defect; fixed in increment 7 |
| 5, the directions | "pass", and the wish that a relaunch starts A to Z | Pass as built; changed in increment 7 at the user's wish |
| 6, the Shuffle buttons | "Visible but way too large as stated earlier. The buttons both seem to function properly so pass" | They work; the look is changed in increment 7. Airplane Mode for the second button: not reported |
| 7, the shelves | "pressing the song tiles worked. recommended for you works", the tiles too big, and autoplay expected | They work; the size is changed in increment 7; autoplay is R32-1, Phase 38 |
| 8, R35-1 | "pass" | Pass |
| 9, R36-1 (the 2 AAC songs) | "defer. dont need to test" | **NOT VERIFIED**, by the user's choice |
| 10, VoiceOver and the largest text size | "defer. dont need to test" | **NOT VERIFIED** on the iPhone, by the user's choice (the UI tests and the accessibility audit ran on the simulator) |
| 11, the bad network | "very bad network test just straight up told me \"cant reach your server\" after trying 5 times with original" | The AAC 128 fallback was **not shown**: see F32-1 |
| 11, a WAV | "dont know which songs are wav on my server" | **NOT VERIFIED** (the export has no WAV) |
| 11, a join between two sample rates | "join pass" | Pass by the user's ear; the export has one join in the run |
| 12, the export | shared | Read with `scripts/pass_lines.py` and `build/phase33/tools/log_lines.py` only |

**What the export shows (numbers and fixed words only; 3 launches, the run from 07:28 to 07:39 UTC).** 33 opens: 24 direct FLAC, 5 downloaded FLAC, 2 downloaded MP3, 2 conversions. Starts: 7, median 1.46 s.

- **F32-1, the bad network ("Very Bad Network").** A pick at Original at 07:34:45: try 1 failed after 20.3 s with no byte; try 2's request failed after 25.7 s with no byte; tries 3 to 6 each ended in "address failed (network)" after 8.0, 12.6, 8.0 and 8.0 s; the give-up came 93 s after the pick. **The fallback was chosen 0 times, as the rule is built:** it needs an address check that answered (Phase 36, increment 5), and here every check timed out. The user then chose AAC 128 by hand: the first try failed after 15.0 s with no byte; the second got its first byte after 12.6 s and its first sound after 26.3 s (25,863 bytes), stalled after 1.2 s for 14.8 s and failed. So the link carried about 1 to 2 KB/s where AAC 128 needs about 16.5 KB/s: on this profile nothing can play, with or without the fallback. **What it leaves open for a playback phase:** whether the address check's 8 s limit should give way on a link whose first byte takes 12 s, and a slower-but-usable profile (for example "3G" or "Edge") for the check of the fallback's line.
- **F32-2, a downloaded song the engine refused.** At 07:29:41, during "Shuffle Downloaded", a downloaded song (source word `local m4a`) was refused as `mp4` with the problem word `unsupportedEncoding` and played as a conversion from the server 0.52 s later; one more refusal of a song opened ahead followed at 07:29:52 (the same song or another: not established). The exports of 2026-11-27 had no refusal. The reader gives that word for three causes (a QuickTime sound description it can't rewrite, sound chunks out of the file's order, a codec it doesn't take); the log doesn't say which. **The consequence:** such a download needs the server, so it can't play in Airplane Mode. Not caused by Phase 32's code (the container word is a plain `m4a`, and the reader is unchanged); it showed because "Shuffle Downloaded" plays downloads that were not played before.

## iPhone run 2 (2026-11-28, the build of `ce5c434`; checklist `docs/DEVICE_TEST_GUIDE.md` § 11)

| Step | The user's report | Result |
|---|---|---|
| 1, the search field after Search and Cancel (iOS 18.5) | "pass" | **Pass. This is the only proof of increment 7's change D**: the simulator runs iOS 27 |
| 2, the pills and tiles at the iPhone's width | "pass but it does feel a bit *too* small now" | The layout is as built; the tiles are changed to 2.5 across in increment 8; the pills stay |
| 3, Artists Z to A: kept across a tab switch, A to Z after a relaunch | "pass" | Pass |

## Out of scope
- **After the answers (2026-11-27):** adding and editing servers (Phase 37); R27-28 (not built, a candidate); R32-1, autoplay of similar songs (a phase of its own); R32-2, MusicBrainz aliases (a candidate); any request to an outside service.
- **After iPhone run 1 (2026-11-28):** R32-1 is Phase 38; R32-3, R32-4 and R32-5; the playback matters F32-1 and F32-2.
- The playback engine (phases 33 to 35) and the playback findings F27-1, F27-2, F27-4, F27-5, F27-6 and R29-B finding 2.
- Search filters, search on the server, translating names (their meaning), scripts other than those decided in decision 5.
- Sort orders for Genres, for an artist's albums or inside playlists; selection in the Library lists.
- Changing how Smart Playlists, "Heavy Rotation" or Smart Cache choose their songs.
- Finding servers on the network automatically, several accounts on one server, changing the Tailscale or server set-up (the user's).
- Changing the transcode format or the existing three streaming qualities.
- CarPlay (Phase 21, `BLOCKED`), StoreKit, the website (Phase 31), the store material (Phase 28), anything uploaded or submitted.
