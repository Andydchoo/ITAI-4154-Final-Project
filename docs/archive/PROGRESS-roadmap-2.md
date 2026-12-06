# Archived progress log — roadmap 2: the work logs and iPhone checklists of phases 10–16 and the roadmap 2 planning entry, word for word from `docs/PROGRESS.md`
- Moved on 2026-11-10 in Phase 24 (docs archive). Nothing after line 3 was changed. The index is in `docs/PROGRESS.md` › "Archived phase logs".
- Cut from commit `cbd8b4f392d2c84b0bd7a0a112298a7c9b58bacd`: lines 1244–2072 and 2338–2614 of `docs/PROGRESS.md` there, in that order.
### Phase 16 — `APPROVED` (2026-10-30)

- **User, 2026-10-30 (after the `AWAITING_USER_VALIDATION` report):** **"APPROVE PHASE 16"**. Phase 16 → `APPROVED`. It was the last phase of roadmap 2, so no next phase is started; the final completion report and an optional future-roadmap prompt are in `docs/HANDOFF.md`. Approval commit "Phase 16: …" (not `AGENTS.md`) and annotated tag `phase-16-approved`; not pushed. The individual iPhone check results weren't reported (NOT VERIFIED).

#### Start and baseline

- **Read:** `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF.md` (Phase 15 → 16), this file (header, Phase 15 log, "Known risks"), `docs/ROADMAP.md`, `phases/16-advanced-search.md`, `docs/PRODUCT_REQUIREMENTS.md`, `docs/ARCHITECTURE.md` (Phase 03 store, benchmark and search; Phase 07 lyrics and `LyricsCache`; concurrency; storage).
- **State:** `git status`: only `AGENTS.md` untracked. HEAD `7472a5f` = `phase-15-approved`. Xcode 27.1 (27A9275). Simulators: iPhone 18 Pro etc. on iOS 27.0, iPhone Duo on 27.1; no iOS 18.x runtime. iPhone 15 Pro "Crazynuget" paired. **No difference from `docs/HANDOFF.md`.**
- **Baseline `scripts/test.sh`:** PASS, exit 0. Package 515 tests / 70 suites; app total 58, passed 46, failed 0, skipped 12 (same as Phase 13). T5 didn't recur. Full output kept in the session scratchpad.
- **Doc conflict settled:** `docs/PRODUCT_REQUIREMENTS.md` line 29 ("basic" search, no fuzzy search) vs line 30 (the user's 2026-10-27 approval of advanced search). Line 30 is the newer, approved scope (the user's prompt says so too). Line 29 now carries a note that its fuzzy-search part is superseded. Filters still need approval and weren't built.

#### Measurements before choosing (shown to the user)

- **Fuzzy options**, new opt-in benchmark `CANDIDATES=fuzzy scripts/benchmark.sh` (`FinMusicTests/Benchmark/FuzzySearchBenchmarkTests.swift`; simulator, Release, 50,000 songs, 3,000- and 30,000-word vocabularies). Results:
  - A, trigram index: 30 / 77 / 136 ms per keystroke (p50 / p95 / max), +10–12 MB, found 8–10 of 30;
  - **B, vocabulary + edit distance:** 3.1 / 7.8 / 11.4 ms, no index, about 1 MB, found 30 of 30;
  - C, deletion dictionary: up to 1 s and 98 MB to prepare.

  Table in `docs/ARCHITECTURE.md` › Phase 16.
- **Live field probe** (read-only; `LIVE_FILTER=searchFieldCoverage scripts/test-live.sh`). New test `LiveLibraryProbeTests.searchFieldCoverage`: GET only; it signs in and out with the test account like the earlier probes and prints counts only. Result: PASS, 1 test, 2.5 s.
  - `AlbumArtist`: 889 of 917 songs by default (differs from the artists for 153).
  - Composer only with `Fields=People`: 198 songs, +18 % payload (1,107 → 1,303 bytes per song). `People` types seen: AlbumArtist, Artist, Composer.
  - Song genres with `Fields=Genres`: 339 songs, +5 %.
  - Albums with genres: 32 of 52.
- SDK 3.3.0 (`jellyfin-sdk-swift` tag 3.3.0, downloaded to the scratchpad, read only): `BaseItemDto.people: [BaseItemPerson]`, `BaseItemPerson.type: PersonKind` with `composer = "Composer"`, `ItemFields.people`.

#### The user's decisions (asked with options, 2026-10-29)

| Question | Answer |
|---|---|
| Fuzzy approach | **"B: edit distance (Recommended)"** |
| Extra fields | **"+ composer (Recommended)"** (album artist, album genres, composer; accepts +18 % song payload and one full listing after the update) |
| How lyric matches show | **"Own Lyrics section"** |
| LRCLIB lyrics | **"Only while LRCLIB is on (Recommended)"** |
| Genre matches | **"Labeled items"** (albums and songs of the genre, "Genre: …"; no Genres section) |
| Best result | **"One Top Hit (Recommended)"** |
| Suggestions | **"Rows above results (Recommended)"** |
| Typo note | **"“Showing results for” (Recommended)"** |
| Downloads and lyrics (the phase file mentions "downloaded with lyrics", but downloads don't save lyrics) | **"Played songs only (Recommended)"**: no new requests |

#### What was implemented

- **Schema v5** (append-only, `LibrarySchema.version5`):
  - `track.album_artist` (filled from the stored albums at once) and `track.composer`;
  - the song FTS index rebuilt with both columns (local `'rebuild'`, no server request);
  - `lyrics` + `lyrics_fts`, and a trigger that deletes a song's lyrics with the song;
  - the watermark is dropped, so the next launch sync is one full listing, which fills composers.
- **Sync:** songs are requested with `Fields=DateCreated,SortName,People`. `TrackRecord.albumArtist`/`composer` come from `AlbumArtist` and the distinct `People` of type `Composer`.
- **Search** (`Storage/LibrarySearch.swift`, `Storage/FuzzyMatch.swift`; details in `docs/ARCHITECTURE.md` › Phase 16):
  1. prefix pass (explicit `AND`, weighted bm25; more than 1,000 matching songs are listed by title);
  2. genre matches labeled after name matches;
  3. typo pass when fewer than 5 names matched (edit distance 1 from 4 letters, 2 from 7, prefix-aware for the word being typed, word splits for punctuation), with "Showing results for" when nothing matched as typed;
  4. saved lyrics in their own list (from 3 characters; LRCLIB only while on);
  5. "why it matched" labels (Album, Album artist, Composer, Genre);
  6. one Top Hit.
- **Vocabulary:** typo-correction words come from `fts5vocab` (temporary tables on the reader). They are rebuilt only when names change (`meta.searchRevision`, bumped by the writer) and warmed after open and after each sync.
- **Lyrics index:** `LyricsModel.onSaved` → `LibraryModel.indexLyrics` (same server only). Lyrics already in `LyricsCache` (`savedLyrics(serverID:)`) are indexed once per library (`meta.lyricsIndexed`).
- **Suggestions:** `RecentSearch.suggestions(for:in:)`, up to 3, per account.
- **UI** (`SearchView`): suggestion rows, the note, the Top Hit (a song plays; others open), sections with a third line for reasons, a Lyrics section, prompt "Songs, Albums, Artists, Lyrics". `TrackRow`/`PlayableTrackRow` gained an optional `detail` line. One fixture song has a fictional composer.
- **Not changed:** the Phase 15 findings (privacy-manifest reason, icon, links…), filters, server-side search, Spotlight/Siri, voice search.

#### Changed files

| File | Change |
|---|---|
| `Packages/…/Storage/LibrarySchema.swift` | v5; `trackSearchColumns`; `matchExpression` removed (unused) |
| `Packages/…/Storage/LibrarySearch.swift` (new) | Search types and the search passes |
| `Packages/…/Storage/FuzzyMatch.swift` (new) | Edit distance, limits, folding |
| `Packages/…/Storage/LibraryReader.swift` | Results fields, vocabulary cache, `prepareSearch`, suggestions; old search removed |
| `Packages/…/Storage/LibraryWriter.swift` | New song columns, `indexLyrics`, `searchRevision` |
| `Packages/…/Personal/PersonalStore.swift` | Playlist store and delete bump `searchRevision` |
| `Packages/…/LibraryClient.swift`, `Jellyfin/BaseItemDTO.swift`, `Jellyfin/JellyfinLibraryClient.swift` | Album artist, composers, `Fields=…,People` |
| `Packages/…/Lyrics/LyricsModel.swift` | `LyricsCache.savedLyrics`, `LyricsModel.onSaved` |
| `Packages/…/LibraryModel.swift` | `search(_:includeProviderLyrics:)`, `suggestions(for:)`, `indexLyrics`, saved-lyrics indexing, search warm-up |
| `Packages/…/Resources/MockTracks.json` | One fixture composer |
| `FinMusic/Views/SearchView.swift`, `Views/LibraryView.swift`, `Views/Player/PlayerViews.swift`, `DesignSystem/Theme.swift`, `FinMusicApp.swift` | UI and wiring |
| `Packages/…/Tests/SearchTests.swift` (new) | 17 tests (with arguments) |
| `Packages/…/Tests/DownloadStorageTests.swift`, `PersonalSyncTests.swift` | Expect v5 and its dropped watermark |
| `Packages/…/Tests/LiveLibraryProbeTests.swift` | `searchFieldCoverage` probe |
| `FinMusicUITests/FinMusicUITests.swift` | `testTypoSearchAndASuggestionFromRecentSearches` |
| `FinMusicTests/Benchmark/FuzzySearchBenchmarkTests.swift` (new), `AppSyncBenchmarkTests.swift`, `BenchmarkSupport.swift`, `scripts/benchmark.sh` | Option benchmark; typo, lyrics and migration measurements |
| `docs/ARCHITECTURE.md`, `docs/PRODUCT_REQUIREMENTS.md`, `docs/RELEASE_NOTES.md`, this file | Docs |

#### Problems found and fixed during the phase

- **Prefix search over budget at first** (p95 20–27 ms): every search read the typo vocabulary, and any commit (lyrics, recent searches) made it rebuild (30–50 ms). Fixed with `searchRevision`, a separate genre read and warm-up.
- **One- and two-letter queries:** ranking 10,000+ matches took 15–45 ms, and that was already the case in the Phase 15 code (same Mac, same day: p95 19.9, max 41.4 ms). Now more than 1,000 matching songs are listed by title through the existing index (5–8 ms). A temporary profiling test (`TEMPSearchProfileTests`) was deleted.
- **FTS5 syntax:** an implicit AND next to a parenthesized OR group is a syntax error, so words are joined with explicit `AND`.
- **Accessibility audit timeout:** `testAccessibilityAuditOfTheMainScreens` failed 3 of 3 times with "Audit failed to complete in time" on the Search screen. Bisected:
  - the old `SearchView`: passes;
  - the new view without `LyricsModel`: fails;
  - the new view with the old texts: passes;
  - the new view with a one-line description "Find songs, albums, artists and lyrics.": passes.

  The two-line description "Find songs, albums, artists, playlists and lyrics." made XCTest's audit time out on iOS 27.0. The cause inside XCTest isn't identified; the shorter text is kept.

#### Automated results (final code)

| Command | Result |
|---|---|
| `scripts/test.sh` (`swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=<iPhone 18 Pro, iOS 27.0>' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`) | **PASS**, exit 0. Package **532 tests / 71 suites**; app **total 60, passed 47, failed 0, skipped 13** (+1 UI test, +1 opt-in benchmark skipped) |
| `scripts/build.sh` | **PASS**, exit 0, 0 errors, 0 warnings |
| iPhone build: `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -derivedDataPath build/DeviceDD -allowProvisioningUpdates -resultBundlePath build/DeviceBuild.xcresult -quiet` | **PASS**, exit 0, 0 errors, 0 warnings. Not installed (the user installs from Xcode). The free-team profile expires 2026-11-02 15:38 UTC (per the handoff; signing files weren't read) |
| `CANDIDATES=app scripts/benchmark.sh` (final run) | Prefix keystrokes **p50 1.1, p95 12.0, max 17.1 ms**; typo keystrokes **1.7 / 3.5 / 5.7 ms**, 30 of 30 mistyped names found; with 2,000 saved lyrics 2.2 / 6.3 / 19.3 ms (indexing 351 ms); **migration v4 → v5 at 50,000 songs 413 ms** (413–449 over 5 runs); full sync 3.60 s (Phase 15: 3.61 s); launch sync 20.1 ms (Phase 15: 14.1 ms); refresh 432 ms (437 ms); main-actor gaps > 16 ms: none |
| `CANDIDATES=fuzzy scripts/benchmark.sh` | Options table above (run before the choice) |
| `LIVE_FILTER=searchFieldCoverage scripts/test-live.sh` | PASS (read-only probe; counts above) |

- **Sync cost the user accepted:** composers make each full song listing about 18 % larger. The first launch after installing does one full listing (watermark dropped): about 1.2 MB for 917 songs. Launch syncs stay incremental afterwards.
- **Max over 16 ms:** single letters can still take up to about 17 ms on the simulator (p95 is within budget).
- **NOT VERIFIED:** everything on the iPhone (iOS 18.5), including its SQLite version, real typing speed and the migration on the real library; the live sync with `Fields=People` through the app (the probe used the same request shape).

#### iPhone checks for the user (given 2026-10-29; the phase was approved without per-step results, so NOT VERIFIED)

1. **Install:** in Xcode open `FinMusic.xcodeproj`, scheme **FinMusic**, destination **Crazynuget**, Product › Run (⌘R). The free-team profile expires 2026-11-02 15:38 UTC.
2. **First launch after the update:** the saved library shows at once, then "Updating library…" for one full listing (composers). Wait until it ends. Expected: no error; counts unchanged.
3. **Mistyped artist:** Search, type an artist name with one typo (two letters swapped, or one letter wrong, missing or extra). Expected: the artist is found, "Showing results for “…”" is on top, and the artist is the Top Hit.
4. **Mistyped album and song names:** the same with an album and a song title.
5. **Accents and punctuation:** a name with an accent typed without it; a name with "/", "'" or "-" typed without it or with a space. Expected: found.
6. **Lyrics:** play a song that has lyrics and open its lyrics in Now Playing (that saves them). In Search, type 2–3 words from one line. Expected: a "Lyrics" section with that song and `Lyrics: “…the line…”`; tapping plays it. Lyrics you'd opened before this update are searchable too.
7. **LRCLIB (only if you use it):** a song whose lyrics came from LRCLIB is found by a phrase while "Find Missing Lyrics on LRCLIB" is on, and not after you turn it off.
8. **Genre and album artist:** type a genre name. Expected: its albums and songs, each labeled "Genre: …", after any name matches. Type a compilation's album artist: songs labeled "Album artist: …". Type a composer's name (after step 2): songs labeled "Composer: …".
9. **Suggestions:** search something and press Search (or open a result). Clear the field and type its first letters. Expected: it appears as a row with a clock above the results; tapping it fills in the search.
10. **Recent searches:** with the field empty, swipe one recent search to delete it, then tap Clear. Expected: one goes, then all; "Search Your Library" shows.
11. **Typing speed:** type a long name quickly on the full library, and delete it quickly. Expected: no lag; results follow the text.
12. **Failure cases to try:** gibberish (expect "No Results", no strange corrections); a 1–3-letter typo (no corrections below 4 letters, by design); Airplane Mode (search still works, offline); if you have a second account, its recent searches and suggestions stay separate.

### Phase 15 — `APPROVED` (2026-10-29)

- **User, 2026-10-29 (after the `AWAITING_USER_VALIDATION` report):** **"APPROVE PHASE 15"**. Phase 15 → `APPROVED`; current phase → 16 (`PLANNED`, not started). The approval covers the report, not publishing. Approval commit "Phase 15: …" (docs only; not `AGENTS.md`) and annotated tag `phase-15-approved`; not pushed.

#### 2026-10-29 — start and baseline

- **Read:** `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF.md` (Phase 14 → 15), this file (header, Phase 14 log, "Known risks"), `docs/ROADMAP.md`, `phases/15-public-release-research.md`, `docs/RELEASE_NOTES.md`, `docs/research/CARPLAY.md` (§ 1, § 4, § 9, § 10), `docs/ARCHITECTURE.md` (Phase 07 lyrics and LRCLIB, Phase 09 privacy, crash reporting and diagnostics, Phase 14, concurrency, networking, storage, invariants).
- **State (about 21:40 UTC):** `git status`: only `AGENTS.md` untracked. HEAD `d96d169` = `phase-14-approved`; tags `phase-01-approved` … `phase-14-approved`. `xcodebuild -version`: Xcode 27.1 (27A9275). **No difference from `docs/HANDOFF.md`.**
- **Tests:** none run, and none are needed. This phase is docs only (no code, project, Info.plist, privacy manifest, entitlement or signing change). The Phase 13 results in `docs/HANDOFF.md` § 4 still describe the code.

#### 2026-10-29 — research, code reading, the user's answers

- **Sources (all read 2026-10-29):**
  - Apple: the Developer Program pages (price "99 USD per membership year"), Developer Account Help (account overview, enrollment, App ID, app group), the **App Review Guidelines** ("Last Updated: October 16, 2026", downloaded and searched), App Store Connect Help (platform version info, app info, age ratings, TestFlight, EU DSA trader, agreements, export compliance), Upcoming requirements, Subscriptions, Small Business Program, App privacy details, the required-reason API pages (codes paired from the structured JSON), `ITSAppUsesNonExemptEncryption`, encryption export, `NSLocalNetworkUsageDescription`, TN3179;
  - LRCLIB's API docs (`docs.md`, Last-Modified 2026-10-29 03:17 UTC: new optional app registration and stricter limits for unregistered clients); its terms and privacy pages need JavaScript and show no text;
  - Jellyfin's branding guidelines and repository licenses;
  - five comparable App Store listings (Finamp, Swiftfin, Manet Music, Infuse, Plexamp).
  - Downloads went to the session scratchpad only. Nothing was signed in to, and Apple, LRCLIB, the Jellyfin project and others weren't contacted. Nothing was sent to the Jellyfin server.
- **Code and configuration read, not changed:** both `PrivacyInfo.xcprivacy` files, `Config/FinMusic-Info.plist`, `Config/Shared.xcconfig`, both entitlements files, `Package.swift`, the `AppIcon` set, build settings in `project.pbxproj` (with `grep`; team ID redacted in the output), and searches of the Swift sources (required-reason APIs, outbound hosts, crypto, StoreKit, Bonjour, user-visible "Jellyfin" and LRCLIB strings, links). `Config/Local.xcconfig`, `.env*` and signing files were not read.
- **Main findings** (details and labels in the report):
  - The privacy manifest's disk-space reason **E174.1 doesn't match the code**: free space is only displayed ("Available on iPhone"), which is **85F4.1**. CA92.1 and C617.1 match. Not changed (docs-only phase); listed as O7.
  - No app icon image; no in-app privacy, Terms or support links; developer wording in Settings when the LRCLIB contact is empty (`SettingsView.swift:206`); no StoreKit; `ITSAppUsesNonExemptEncryption` not set; the undocumented `AVURLAssetHTTPHeaderFieldsKey` is a 2.5.1 risk.
  - Jellyfin's branding page discourages "Jelly[word]" and "[word]fin" names and forbids using the logo. LRCLIB lyrics have no readable content license, so showing them publicly is a 5.2.1/5.2.2 risk.
  - With in-app subscriptions, the user would likely be an EU "trader". For an individual, Apple then shows an address or P.O. box, a phone number and an email on EU product pages.
- **The user's answers (asked with options, 2026-10-29):**
  - distribution goal **"Free app store app with in-app subscriptions"** (typed);
  - enrollment **"Individual"**;
  - LRCLIB contact **"Decide later"**;
  - app name **"Keep FinMusic"**;
  - subscription unlocks **"Future CarPlay support"**, plus a request: "Help me decide what is a reasonable feature to include in the paid tier that wont anger or annoy customers that it isnt just included for free." The report's § 6.3 answers with options A/B/C and recommends C; the choice stays the user's (O2);
  - reviewer server **"Separate small server"**.

#### 2026-10-29 — files changed and result → `AWAITING_USER_VALIDATION`

| File | Change |
|---|---|
| `docs/research/PUBLIC_RELEASE.md` | New: the cited report. It has 38 sources with read dates and document dates, statements labeled verified / inferred / open / could not verify, the user's answers, a paid-tier analysis, 10 open questions, a "Could not verify" list (15 items) and an ordered "if you decide to publish" checklist (21 steps, each marked as the user's or Claude's) |
| `docs/RELEASE_NOTES.md` | "Before any public distribution" links to the report and summarizes the main items |
| `docs/ARCHITECTURE.md` | New section "Phase 15 … research only — nothing changed" with the code findings |
| `docs/PROGRESS.md` | This entry and the header |

- **Checks:** `git diff --stat` and `git status` show only `docs/` changes (plus the user's untracked `AGENTS.md`, not touched). No build or test was run, and none is needed.
- **Manual validation (the user):**
  1. Read `docs/research/PUBLIC_RELEASE.md`, especially § 2 (summary), § 3 (your answers), § 6.3 (paid tier), § 7.2 (manifest finding), § 10 (open questions), § 11 (could not verify) and § 12 (checklist).
  2. Check that § 3 matches your answers and that nothing reads as done, decided or authorized.
  3. Answer the open questions O1–O10 when you're ready. They can be answered later; they don't block approval of the report.
  4. Reply **"APPROVE PHASE 15"** if the report is acceptable, or send corrections. Approval means the report is acceptable, **not** that publishing, enrolling or purchasing is authorized.
- **User approval:** NOT GIVEN.

### Phase 14 — `APPROVED` (2026-10-29)

- **User, 2026-10-29 (after the `AWAITING_USER_VALIDATION` report):** **"APPROVE PHASE 14"**. Phase 14 → `APPROVED`; current phase → 15 (`PLANNED`, not started). The approval covers the report, not a CarPlay implementation. Approval commit "Phase 14: …" (docs only; not `AGENTS.md`) and annotated tag `phase-14-approved`; not pushed.

#### 2026-10-29 — start and baseline

- **Read:** `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF.md` (Phase 13 → 14), this file (header, Phase 13 log, "Known risks"), `docs/ROADMAP.md`, `phases/14-carplay-research.md`, `docs/PRODUCT_REQUIREMENTS.md`, `docs/ARCHITECTURE.md` (layers, Phase 04 coordinator and app integration, Phase 08, Phase 13, concurrency, networking, storage).
- **State (21:23 UTC):** `git status`: only `AGENTS.md` untracked. HEAD `a7e97f9` = `phase-13-approved`; tags `phase-01-approved` … `phase-13-approved`. `xcodebuild -version`: Xcode 27.1 (27A9275). **No difference from `docs/HANDOFF.md`.**
- **Tests:** none run. This phase is docs only (no code, project, Info.plist or entitlement change), so the Phase 13 results in `docs/HANDOFF.md` § 4 still describe the code.

#### 2026-10-29 — research, code reading, the user's answers

- **Sources:** the CarPlay Developer Guide **October 2026** edition (PDF dated 2026-10-13), Apple's CarPlay framework documentation, Developer Account Help (capability requests, managed capabilities, supported capabilities, membership comparison), the HIG for CarPlay (last change May 2, 2023), two Apple Developer Forums threads, and the installed Xcode 27.1 iOS SDK's CarPlay headers.
  - All were read 2026-10-29. Most documentation pages were read through their public JSON; the PDF and its template table were read locally.
  - Downloads went to the session scratchpad only, never the repository.
  - Not signed in to any Apple account. Apple was not contacted, nothing was requested, and nothing was uploaded or sent to the Jellyfin server.
- **Code read, not changed:** `FinMusicApp.swift`, `RootView.swift`, `PlaybackSystem.swift`, `ArtworkViews.swift`, `Config/FinMusic-Info.plist`, `Config/Shared.xcconfig`, the app target's build settings (`INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES`), `FinMusic.entitlements`, and in the package `LibraryModel`, `AccountsModel`, `PlaybackCoordinator` (activation), `PersonalModel`, `DownloadsModel`, `SecretStore`, `LibraryLocation`, `DownloadLocation`, `Storage/Artwork.swift`.
- **Main findings** (details and labels in the report):
  - `com.apple.developer.carplay-audio` is a managed capability. The request needs the Account Holder in Certificates, Identifiers & Profiles, which a free account doesn't have. So a paid membership is needed (**inferred**; the request form itself needs sign-in, so it wasn't checked).
  - The Simulator can't show a CarPlay app without the entitlement. The Xcode 27 CarPlay Simulator (Device Hub, present in the installed Xcode) needs an iPhone on USB.
  - Audio apps: at most 4 tabs, depth 5, no lyrics, 12-item lists in some cars, never ask the driver to use the iPhone.
  - Everything the proposal needs exists on iOS 18.0. `showsDisclosureIndicator` is deprecated since iOS 14 (use `accessoryType`). Search for audio apps is iOS 27+ only.
  - FinMusic gap: start-up runs from `RootView`, so a CarPlay-only launch would skip the connection, library and queue restore.
- **The user's answers (asked with options, 2026-10-29):**
  - tabs **"Recents·Playlists·Albums·Downloads"**;
  - offline lists **"Show all, grey out"**;
  - Now Playing extras **"Up Next list", "Shuffle + Repeat", "Favorite (heart)"** ("Go to album" not chosen);
  - long lists **"Most relevant first"**.

#### 2026-10-29 — files changed and result → `AWAITING_USER_VALIDATION`

| File | Change |
|---|---|
| `docs/research/CARPLAY.md` | New: the cited report and design note. It has 27 sources with read dates and document dates, every statement labeled verified / inferred / could not verify, an explicit "Could not verify" list (11 items), the user's answers, and a proposed phased plan marked as not approved |
| `docs/ARCHITECTURE.md` | New section "Phase 14 … research only — nothing implemented" linking the report |
| `docs/PROGRESS.md` | This entry and the header |

- **Checks:** `git diff --stat` and `git status` show only `docs/` changes (plus the user's untracked `AGENTS.md`, not touched). No build or test was run, and none is needed: no code, project, Info.plist, entitlement or signing change.
- **Manual validation (the user):**
  1. Read `docs/research/CARPLAY.md`, especially § 2 (summary), § 4 (account), § 8 (your answers) and § 9 (could not verify).
  2. Check that § 8 matches your answers and that nothing in it reads as implemented or approved.
  3. Reply **"APPROVE PHASE 14"** if the report is acceptable, or send corrections. Approval means the report is acceptable, **not** that CarPlay is approved for implementation.
- **User approval:** NOT GIVEN.

### Phase 13 — `APPROVED` (2026-10-29)

- **User, 2026-10-29 (after the `AWAITING_USER_VALIDATION` report):** **"APPROVE PHASE 13"**. Phase 13 → `APPROVED`; current phase → 14 (`PLANNED`, not started). Approval commit "Phase 13: …" (all Phase 13 work and docs; not `AGENTS.md`) and annotated tag `phase-13-approved`; not pushed.


#### 2026-10-28 — start and baseline

- **Read:** `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF.md`, this file (header, Phase 12 and 11 logs, "Known risks"), `docs/ROADMAP.md`, `phases/13-engineering-followups.md`, `docs/ARCHITECTURE.md` (Phase 04 gapless, Phase 05 downloads, Phase 06 personal sync, Phase 10–12), `docs/DEVICE_TEST_GUIDE.md`.
- **State (03:33 UTC):** `git status`: only `AGENTS.md` untracked. HEAD `df7a015` = `phase-12-approved`; tags `phase-01-approved` … `phase-12-approved`. Xcode 27.1 (27A9275). `devicectl`: iPhone 15 Pro "Crazynuget" **connected**; simulators shut down. The installed build's profile expires 2026-11-02 15:38 UTC (still valid, no reinstall needed).

| Command (baseline) | Result |
|---|---|
| `scripts/test.sh` (simulators shut down), 03:33–03:51 UTC | **PASS**, exit 0. Package **503 / 68** (T1 passed this run); app `Result: Passed total=54 passed=46 failed=0 skipped=8`. Same as `docs/HANDOFF.md` § 3 |
| `scripts/build.sh`, 03:51 UTC | **PASS**, exit 0, 0 errors, 0 warnings (`xcresulttool get build-results`). Built with the T1 fix already in the tree (see below) |

#### 2026-10-28 — T1 and T4: root cause and fix

- **Reproduction** (`swift test --package-path Packages/JellyfinMusicCore --skip-build --filter …`, repeated; a run "fails" if the test reports an issue):

  | Code | Runs | T1 failures | T4 failures | Conditions |
  |---|---|---|---|---|
  | old | T1 alone ×20 | 0 | – | Simulator test run in parallel |
  | old | T1 + T4 ×40 | **9** | 0 | same, with timeout diagnostics |
  | old | T1 alone ×30 | **5** | – | same, with reload timing |
  | old | T1 + T4 ×50 | **7** | 0 | idle Mac |
  | old | T4 alone ×150 | – | 0 | idle Mac, diagnostics |
  | old | full package suite ×15 | 0 | 0 | idle Mac (each run also failed the then-unfinished P11-1 test, by design) |
  | **fixed** | T1 + T4 ×150 | **0** | **0** | Simulator gapless run in parallel |

- **Failure output (all 21 T1 failures the same):** the wait `'failed'` (song 6) timed out. The database had song 5's file and song 6's failed job, but the model's snapshot was **empty**.
- **Cause (product race in `DownloadsModel.reload()`, not test timing):**
  - Reloads overlap (manager events, commands, opening) and each applied what it read, in the order they finished.
  - The first reload after opening read the still-empty store, then waited for the free-space query (measured 22–27 ms; the other reloads took 30–100 µs).
  - In that time the whole test ran (queue, transfer, commit, failure), and that reload then put back its empty snapshot. No event came after it, so the model stayed stale.
  - When the slow reload was the one inside the event loop, it also held up every later event.
  - In the app: a download finishing while the free-space query runs (at most once every 15 s) could show as not downloaded until the next change.
- **T4:** not reproduced (0 in 150 alone, 0 in 15 full runs). Its first model waits for a download right after opening, which is exactly the pattern above; attributed to the same cause by code reading, and covered by the new test.
- **Fix (`Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Downloads/DownloadsModel.swift`):**
  - `reload()` shows a snapshot right after reading it, and only if no newer reload's snapshot is shown already (a ticket per reload).
  - `measureStorage()` reads the artwork cache size and the free space in its own task, so it neither delays the snapshot nor the next event (its own ticket for the artwork size).
  - A `freeSpace` init parameter (default: the real query) lets a test hold the query open.
  - No wait was lengthened.
- **Test:** `DownloadsModelTests/aSlowerOlderReloadDoesNotPutBackAnEarlierState` holds the first free-space query, finishes a download, then lets the query end, and checks the download is still shown. **Before the fix: FAILED** (the "done" wait timed out because the held reload blocked the events). After: **30 of 30** passes.
- **Mutation check:** without the "newer read wins" ticket the new test still passes 20 of 20. It covers the moved measurement (the 25 ms window). The ticket guards against reads finishing out of order for priority reasons and is not covered by a deterministic test.

#### 2026-10-28 — P11-1: failing test, the user's choice, fix

- **Reproduced** (`PlaylistListFollowTests`, library and personal models on one store as in the app, fake server without latency), with the list's old data path (`LibraryModel.playlists()` on `LibraryModel.revision`):
  - create: listed after 0.21 s; requests: create, then the read-back (`playlist`, 3 GETs on the real server);
  - add online: listed after 0.25 s, but only after `playlist` (plan, 3 GETs), the POST, and `playlist` again (read-back, 3 GETs), so about 7 requests one after another on the real server;
  - add offline: **never listed** (3 s limit): **FAILED**. The playlist screen shows the edit at once; the list showed the server's `track_count` until the edit was sent.
  - The code-read guess in Phase 11 was partly wrong: `storePlaylist` does signal library changes. The lag is the server round trips, and offline edits never reach the list.
- **User decision (asked with options, 2026-10-28):** **"Show edits at once (Recommended)"**: the list counts and names playlists as this iPhone shows them inside the playlist, online or offline; a new playlist still appears once the server has created it.
- **Fix:**
  - `PersonalModel.playlists()` returns each stored playlist with this device's unconfirmed edits applied (name, song count), with the same `applying` helper `contents(of:)` now uses.
  - `PlaylistListView` (`FinMusic/Views/Playlists/PlaylistViews.swift`) loads it in `.task(id: [library.revision, personal.revision])`.
  - `editablePlaylists()` (the Add to Playlist sheet) uses it too, so it shows the same names.
- **Test after the fix:** `aNewPlaylistAndItsEditsShowInTheListOnlineAndOffline` **PASS**: create 0.20 s, add online 0.05 s (before the server's read-back), add offline 0.15 s, offline remove and rename at once, and the same list after the server caught up. **Mutation** (`playlists()` ignoring unsent edits): **FAILED** as intended (offline add never listed). Source restored.

#### 2026-10-28 — T2, MP3 gapless, battery tools (session paused at the usage limit; status stays `IN_PROGRESS`)

- **T2:** `xcodebuild test … -derivedDataPath build/T2DD -collect-test-diagnostics never -only-testing:FinMusicUITests/FinMusicUITests/testCrashReportConsentAndDiagnosticsExport -test-iterations 20` (Simulator iPhone 18 Pro, iOS 27.0), 04:34–04:47 UTC: **20 of 20 PASS**. Not reproduced, so unchanged. Unproven hypothesis: `reveal()` can leave the toggle near the bottom edge, so the new "Saved Reports" row is off-screen and not in the accessibility tree. Still to do: watch it in the final full runs.
- **Package after the T1 and P11-1 fixes:** `swift test --package-path Packages/JellyfinMusicCore --skip-build`, **10 of 10 full runs PASS** (511 tests / 70 suites).
- **MP3 gapless (measurement code is Debug-only):**
  - New: `MP3GaplessInfo` (LAME/Xing/VBRI/`iTunSMPB` reader), `GaplessMeter` `exactSeconds` and `endAtExactLength` (a trial of a fix using `forwardPlaybackEndTime`), and `describeFile`.
  - Fixtures `tone-{cbr,vbr,notag}-{0,1,2}.mp3`: LAME 4.0, a 441 Hz tone cut into 2 s parts. They're in the package tests (declared in `Package.swift`) and in `FinMusicTests/Fixtures`.
  - Tests: `MP3GaplessInfoTests` (checked against Core Audio's packet table), opt-in `GaplessMeasurementTests/lameMP3`, `LivePlaybackProbeTests/mp3GaplessTags`, and `GaplessDeviceTests`, now split into 4 tests with timed lines. `scripts/gapless.sh` accepts `GAPLESS_TEST`.
  - **Apple's documentation:** `AudioFilePacketTableInfo` and QuickTime appendix G document priming/remainder trimming, for AAC as the example. Nothing Apple publishes covers MP3 LAME/Xing delay or padding, so this is NOT VERIFIED from documentation and was measured instead.
  - **Synthetic LAME files, second boundary, gap against the true end:**

    | Where | Normal playback | Trial: end at the exact length | No tag |
    |---|---|---|---|
    | macOS 27 | +24.5 ms | ±0.0 ms | +37.6 ms |
    | Simulator iOS 27.0 | +24.5 ms | (not run) | +37.6 ms |
    | **iPhone iOS 18.5** | **+24.5 ms** | **−0.0 ms** | +37.6 ms |

    So AVPlayer trims the 576-sample start delay but plays the 1,080-sample end padding. Core Audio, `AVURLAsset.duration` (plain and precise) and `AVAudioFile` all give the exact 2.0000 s; only `AVPlayerItem.duration` is 2.0376 s.
  - **The library's 18 MP3s** (live probe, read-only ranged GETs):
    - 6 have no encoder tag: one album, which includes the Phase 04 "+354 ms" pair (167 s, 182 s). They can't be trimmed exactly.
    - 7 are `Lavf56.4` with delay 576 and padding 0. Core Audio shows no packet table for them.
    - 3 are `Lavc58.13` and 1 is `Lavc62.11`, with padding 576–1600.
    - 1 is LAME 3.98r.
    - There are 10 consecutive MP3 pairs.
  - **iPhone, real `Lavf56.4` pair (298 s → 330 s), one boundary each:**
    - streamed: −83.1 ms (−70.0 ms against the exact length);
    - trial: −94.3 ms (−81.2 ms);
    - downloaded: −86.0 ms (−72.9 ms);
    - the AAC 256 m4a transcodes, downloaded: −127.9 ms.
    - Single-boundary numbers include the start-up offset; not conclusive yet.
  - **Still to do:** the untagged pair (`GAPLESS_TEST='realMP3WithoutGaplessTags()'`); a Lavc/LAME-tagged pair (Core Audio reads those tags); then present fix options to the user. Candidate: end an item at its `AVURLAsset` duration when that is shorter than the `AVPlayerItem`'s; no extra request. Also a listening check.
- **Battery/network tools (free team, iPhone iOS 18.5):**
  - `xctrace` Power Profiler: "requires iOS 26.0", so not available.
  - Activity Monitor: records on the device (per-process CPU time, idle wakeups, disk; system network bytes). It ended with "Device got disconnected", probably at screen lock: check whether it records with the screen locked.
  - Network template with `--all-processes`: hung; try `--attach`.
  - **User's scenario choice:** "Three 30/30/10 min parts" (30 min streaming on Wi-Fi with the screen locked; 30 min downloaded playback in Airplane Mode with the screen locked; a Smart Cache fill of about 10 min).
  - Steps still to be written.
- **Uncommitted changes:** see `git status`. `build/phase13/` holds logs only. Not yet run after these changes: `scripts/test.sh`, `scripts/build.sh`, the iPhone build and install (P11-1 needs the iPhone re-check), and `docs/HANDOFF.md`, RELEASE_NOTES and the DEVICE_TEST_GUIDE updates.

#### 2026-10-28 — session 2: re-validation and the remaining MP3 measurements

- **Re-validated:** `git status` = the files in `docs/HANDOFF.md` § 2 plus untracked `AGENTS.md`; HEAD `df7a015` = `phase-12-approved`; Xcode 27.1 (27A9275); `devicectl`: "Crazynuget" available (paired). `swift test --package-path Packages/JellyfinMusicCore`: **511 tests / 70 suites passed, exit 0**. No difference from the handoff.
- **Test changes (`FinMusicTests/GaplessDeviceTests.swift`, Debug test code only):**
  - `streamedDurations`: logs a streamed song's plain `AVURLAsset`, precise `AVURLAsset` and `AVPlayerItem` durations.
  - New `realMP3WithEncoderPadding()`: MP3s whose tags give exact lengths with end padding. It prefers three in a row (the second boundary is free of the start-up offset), then two. The library has none in a row, so it falls back to the 3 shortest from anywhere ("timing only").
  - `stream`/`local` timeouts cover every song before the last; `local` takes `trial:` and `from:`.
  - `xcodebuild build-for-testing … -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -quiet`: exit 0, no errors or warnings.
- **Runs** (`GAPLESS_TEST='<test>()' scripts/gapless.sh --device 00008130-0010488810EB8D3A`, iPhone 15 Pro, iOS 18.5 (22F76), muted, read-only; logs `build/phase13/s2-*.log`, `s2b-*.log`):

  | Songs | Delivery | Run 1 | Run 2 |
  |---|---|---|---|
  | Untagged pair (167 s → 182 s, the Phase 04 "+354 ms" pair), one boundary | streamed | did not finish (song 2 not seen within 30 s, no failure) | **−52.8 ms** |
  | same | downloaded | **−54.7 ms** | **+354.4 ms** |
  | 3 padded songs, **not consecutive** (LAME 3.98r 44.1 kHz pad 1728 → Lavc62.11 48 kHz pad 1532 → Lavc58.13 44.1 kHz pad 1600; first song from 8 s before its end) | streamed | – | +340.1, +188.2 ms (against the exact length +392.3, +188.2) |
  | same | streamed, trial (end at the exact length) | – | +84.1, +145.6 ms (+136.3, +145.6) |
  | same | downloaded | – | +361.4, +336.3 ms (+413.7, +380.3) |
  | same | downloaded, trial | – | did not finish (song 3 not seen within 30 s, no failure) |

- **Lengths AVFoundation reports:**
  - Untagged pair, streamed: plain asset = precise asset = player item (167.0269 s, 182.4392 s); downloaded: the same, with no Core Audio packet table.
  - **Padded songs, streamed: plain asset = player item = the untrimmed length** (118.5959, 162.0960, 169.9265 s). Only the **precise** asset gives the exact length (118.5437, 162.0521, 169.8772 s). Downloaded: the precise asset, `AVAudioFile` and Core Audio's packet table (priming 576, remainder 1728/1532/1600) give the exact length.
- **Reading (measured, not proven):**
  - The candidate fix from session 1 (end at the **plain** asset duration) would do nothing for streams: the two lengths are equal. A fix would need the **precise** duration.
  - The untagged album has nothing to trim: every length agrees.
  - The same downloaded untagged pair measured −54.7 ms in one run and +354.4 ms in the next, about 409 ms apart. The meter can't tell a real gap from a timing artefact here, so the Phase 04 "+354 ms" stays **NOT VERIFIED: listening check needed**.
  - The padded songs switch between 44.1 and 48 kHz at each boundary, which may itself cost time. Their +188 to +414 ms say nothing about album transitions. The trial lowered the streamed numbers (+340 → +84 ms; +188 → +146 ms) far more than the 35 ms of padding, so they're also not conclusive.
  - **No two padded MP3s follow each other in this library**, so trimming would change no album transition in it today. The synthetic LAME files (session 1, +24.5 ms → −0.0 ms) remain the clean evidence for trimming.
  - "Did not finish" happened in 2 of 9 measurements: the next song wasn't seen starting within 30 s, and no failure was reported. Not seen in app use (Phases 10–12); to watch during the listening check.

#### 2026-10-28 — MP3 decision and fix: "Trim downloads only"

- **User decision (asked with options, 2026-10-28):** **"Trim downloads only"**. The other options offered were "Document only (Recommended)" and "Trim downloads and streams" (needs the precise length of every stream, with an unmeasured cost). Streams stay as they are.
- **Fix (`Playback/AVQueuePlayerEngine.swift`):**
  - `downloadedMP3End(_:)`: for a `.local` source with an `.mp3` file, read Core Audio's packet table (from the LAME/Lavc tag) and the sample rate. If the untrimmed length (valid + priming + remainder frames) exceeds the valid length by more than 0.5 ms and at most `maximumMP3Trim` (0.1 s), return the valid length. `trimmedEnd(fileLength:itemDuration:)` is the pure rule.
  - `makeEntry` sets it as `forwardPlaybackEndTime` **before the player gets the item**.
  - No packet table (untagged files, Lavf files, ffmpeg-muxed files on macOS) means no trim.
- **First version rejected (found by a temporary start-to-start probe, deleted afterwards):** setting the end asynchronously after `readyToPlay` made the *current* song take **4.0 s instead of 2.0 s in 3 of 12 runs** (macOS 27). With the end set at creation: **24 of 24 boundaries at 2000.0 ms**. With no trim: 24 of 24 at 2024.5 ms (the padding).
- **Tests** (`AVQueuePlayerEngineTests`):
  - `theTrimRuleAcceptsOnlyASmallExcess`;
  - `aDownloadedMP3EndsAtItsExactLengthAndTheNextOneFollows`: the end is set at once after `setItems`; the next song follows; no failure;
  - `streamedMP3sAndOtherFormatsAreNotTrimmed`: loopback-HTTP MP3, untagged local MP3, CAF.
  - **Before the engine change:** the downloaded-MP3 test FAILED (no end set); the others passed. **After:** 11/11.
- **Runs after the fix:**

  | Command | Result |
  |---|---|
  | `swift test --package-path Packages/JellyfinMusicCore --filter AVQueuePlayerEngineTests` | exit 0, 11/11 |
  | `swift test --package-path Packages/JellyfinMusicCore` | **exit 0, 514 tests / 70 suites** |
  | `FINMUSIC_GAPLESS=1 swift test … --filter GaplessMeasurementTests/lameMP3` ×4 (macOS 27) | Tagged LAME, local, against the true 2 s: **+24.5 → ±0.0 ms**. Loopback HTTP: +24.5 ms (unchanged, streams). Untagged: +37.5 ms (unchanged). The "against AVFoundation duration" lines sometimes show +1962.4 ms on the first boundary: that was the async version's double-length song; not seen in the start-to-start probe after the change |
  | `GAPLESS_TEST='localFormatsAndLAMEFixtures()' scripts/gapless.sh --device 00008130-0010488810EB8D3A` (iPhone, iOS 18.5) | Normal playback of the tagged LAME files (CBR and VBR), second boundary against the exact length: **+24.5 → −0.0 ms**. First boundary −28.8 ms (the start-up offset). Untagged: +37.5 ms (unchanged). WAV/ALAC/AAC/FLAC as in Phase 04 |

- **Cost of `downloadedMP3End`** (macOS, 5-min 320 kbps file with a 75 KB cover, generated and deleted in `build/phase13/`): the first call in a process took 3.6–28 ms; later calls 0.07–0.3 ms. It runs on the main actor when an item is created (at most 3 items per window change).
- **Limits:**
  - On the LAME-encoded 5-min test file, Core Audio's valid length was one frame (26 ms) longer than the tag's, so it ends a little late: it errs toward padding, never cutting audio. The real iPhone downloads matched their tags.
  - The 5 padded MP3s in the library don't follow each other, so no album transition in it changes today.

#### 2026-10-28 — battery/network tool trial (with the user; installed build = Phase 12 code)

- **Activity Monitor through the screen lock:** `xcrun xctrace record --template 'Activity Monitor' --device 00008130-0010488810EB8D3A --all-processes --time-limit 60s --output build/phase13/trial-am.trace`. The user streamed a song on Wi-Fi and locked the iPhone about 10 s in. Result: **exit 0, 60.7 s, "Time limit reached"**: it records with the screen locked, over the cable. Session 1's "Device got disconnected" did not recur.
  - FinMusic only (the table was filtered by process; the trace and the export were deleted after reading, since they list other apps):
    - CPU time 1.23 → 1.73 s (0.50 s in 60 s, about 0.8 %; 1.5 % while unlocked);
    - **idle wakeups 419 → 732 (313 in 60 s, about 5.2 per second)**;
    - physical footprint about 38.5 MiB, steady; disk written +24 KiB.
  - The widget extension appears as its own process (`FinMusicWidgetExtension`).
- **Network template:**
  - `--attach FinMusic`: "Cannot find process matching name"; `--attach <pid>` (the PID from `devicectl device info processes`): "Cannot find process for provided pid", both locked and unlocked.
  - `--all-processes --time-limit 20s`: it waits at **"Recording HTTP Traffic may expose sensitive and personal information … authentication tokens … Press 'Enter' to 'Record Anyway'"**. That prompt was session 1's "hang". The watchdog's Ctrl-C ended the prompt, but xctrace then saved a trace. **The trace was deleted unread.**
  - **Decision: the Network template is not used in this project**: it captures tokens and server addresses into the trace and the iPhone's system log. Network numbers come from Activity Monitor's system-wide bytes and from FinMusic's `PlaybackLog.txt` request counts.
  - The iPhone's system log may hold that ~20 s of HTTP traffic, including FinMusic's token in request headers. It stays on the iPhone unless a sysdiagnose is shared. The user was told.
- **User decisions (asked with options, 2026-10-28):**
  - Token: **"Sign out and in (Recommended)"**. The user does it in FinMusic, which ends that session on the server; Claude sends nothing.
  - Battery scenario: **"Cable only (Recommended)"**: Activity Monitor over the cable for each part, `PlaybackLog.txt` request counts, and the user's Settings › Battery figures. No battery % drain (the iPhone charges on the cable).
- **Smart Cache fill for Part 3:** Smart Cache caches only songs played often, so a fill is started by lowering Smart Cache Size to 1 GB (the least useful cached copies are deleted, on the iPhone only) and setting it back to 2 GB. Steps in "Phase 13 iPhone checklist" Part D.

#### 2026-10-28 — final automated runs and the iPhone install

| Command | Result |
|---|---|
| `scripts/test.sh` (simulators shut down; package `swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination <iPhone 18 Pro, iOS 27.0> -resultBundlePath build/Tests.xcresult -quiet`), ended 15:06 local | **PASS**, exit 0. Package **514 tests / 70 suites**. App `Result: Passed total=58 passed=46 failed=0 skipped=12`. The 4 more skipped are the opt-in `GaplessDeviceTests` (now 5 instead of 1). **T1, T2 and T4 passed** |
| `scripts/build.sh` | **PASS**, exit 0; `xcresulttool get build-results`: 0 errors, 0 warnings |
| `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -derivedDataPath build/DeviceDD -allowProvisioningUpdates -resultBundlePath build/DeviceBuild.xcresult -quiet` | **PASS**, exit 0, 0 errors, 0 warnings |
| `xcrun devicectl device install app --device 00008130-0010488810EB8D3A build/DeviceDD/Build/Products/Debug-iphoneos/FinMusic.app` | **Installed**, exit 0. The iPhone now runs the Phase 13 code (T1/T4, P11-1, MP3 download trim). Profile: not read (signing files are off-limits); the earlier one expires 2026-11-02 15:38 UTC |

#### 2026-10-28 — iPhone results, round 1 (user report)

- **Part A (P11-1): PASS. Part B (downloads after the T1 fix): PASS.**
- **Part C: not run as written.** The user didn't know which album the "untagged MP3 album" was (the checklist gave only song lengths). They reported: **"an album i think is mp3 still had about a up to 1 second pause after playing a song to the next"**.
  - **P13-1:** a pause of up to about 1 s between songs. That is far more than the 25–40 ms of MP3 padding, and more than any boundary measured in this phase. The user named the album (the `Lavf56.4` MP3 album; name only in the chat and the gitignored `build/` logs), played for Part 1, streamed.
  - **Cause: silence inside the files, not the player.** New opt-in read-only probe `LivePlaybackProbeTests/albumEdgeSilence`: `FINMUSIC_SILENCE_ALBUM='<part of the album title>' LIVE_FILTER='LivePlaybackProbeTests/albumEdgeSilence' scripts/test-live.sh`, exit 0. It GETs the 6 original files into a temporary folder (deleted afterwards) and decodes them with `AVAudioFile`. All 6 are `Lavf56.4` MP3s (padding 0). Silence below −60 dBFS:

    | Change | End of the song before | Start of the next | Total in the files |
    |---|---|---|---|
    | 1 → 2 | 3.11 s | 0.47 s | 3.6 s |
    | 2 → 3 | 2.20 s | 1.37 s | 3.6 s |
    | 3 → 4 | 3.35 s | 0.63 s | 4.0 s |
    | 4 → 5 | 3.32 s | 0.57 s | 3.9 s |
    | 5 → 6 | 3.30 s | 0.38 s | 3.7 s |

  - The player adds nothing: songs 3 → 4 (298 s → 330 s) measured −70.0 ms on the iPhone in session 1, so the next song starts where the file says. The audible pause depends on each song's fade and room tone above −60 dB. **Not a FinMusic defect**; no change.
  - This album is the `Lavf56.4` one.
- **The untagged MP3 album** was identified for the user by the opt-in switch `FINMUSIC_SHOW_UNTAGGED_ALBUMS=1` of `mp3GaplessTags` (album names go only to the gitignored `build/` log and the chat, never into these docs): all 6 untagged MP3s are one album. Its silence probe (`FINMUSIC_SILENCE_ALBUM=<title>`, exit 0), below −60 dBFS, at each change: **3.5, 6.3, 4.9, 7.2, 5.5 s** in the files. The Phase 04 "+354 ms" pair (167 s → 182 s, songs 5 → 6) has 5.1 s + 0.4 s of silence in the files.
  - **Conclusion:** neither MP3 album in the library has songs that run into each other, so an MP3 gap of 25–400 ms can't be heard there; the silence is in the recordings. Part C steps 8–10 are dropped as unneeded (told to the user). Step 11 (a downloaded padded MP3 isn't cut short) stays.
- **Part C step 11: PASS** (user: "tested the last mp3 downloads and it seems like theyre not cut short").

#### 2026-10-28/29 — Part D (battery and network): partial, then stopped by the user

- **Instruments problems found:**
  - **"Timed out waiting for device to boot"** (iPhone wired, booted, unlocked):
    - the first time, a stale `xctrace record --template Time Profiler` on the Simulator from an earlier session (running 5 days 15 h) and its `DTServiceHub` held the service; the user agreed to stop it, and recording worked again;
    - the second time (after hours idle), a `xcrun devicectl device info processes` call first woke the developer services.
  - **"Device got disconnected"** after 6 s when a recording started while the iPhone was probably locked: a recording must start unlocked; locking afterwards is fine.
  - **Saving takes longer than recording:**
    - 30 min recorded → 32 min to save (first Part 1);
    - 30 min → still "Saving output file…" at 100 % CPU after 80 min (stopped, user's choice);
    - 10 min → still saving after 34 min (stopped, user's choice);
    - 1 min → 5.5 min (sample 1).
  - The user then chose **"1-minute samples (Recommended)"** (two per part). Earlier options offered: "Wait for this save", "No more Instruments".
- **Results (FinMusic's own processes only; traces and exports deleted after reading):**

  | Run | FinMusic CPU | Idle wakeups | Footprint | Network, whole iPhone |
  |---|---|---|---|---|
  | 60 s trial, Phase 12 build, streaming, locked after ~10 s | 0.8 % | 5.2 /s | 38 MiB | – |
  | Part 1 first run, 30 min, Phase 13 build, streaming; **the user's step 11 (a download and screen use) fell in this window** | 1.43 % | 5.8 /s | 77–102 MiB | in 69.6 MiB, out 6.7 MiB |
  | Part 1 sample 1, 1 min, Phase 13 build, streaming the same album again, locked after ~15 s | **6.5 %** | **83 /s** | 110 MiB | in **7.7 MiB/min** (the album streams at 56 kbps, ≈ 0.4 MiB/min) |

  - Widget extension: ≤ 0.1 % CPU, ≈ 0 wakeups.
- **P13-2 (open, NOT VERIFIED):** sample 1 used about 8× the CPU and 16× the wakeups of the earlier runs. **Hypothesis:** Smart Cache was caching the album at 256 kbps (the album had just been played several times for Part 1; Smart Cache keeps songs played twice in 14 days), which would explain the network bytes. Not confirmed: sample 2 and a look at Downloads › Smart Cache were still to come.
- **Stopped by the user (2026-10-29):** **"cancel the testing for now and we will continue it in the future."** Part D parts 1 (sample 2), 2 and 3, the Settings › Battery figures and the `PlaybackLog.txt` request counts were **not done: NOT VERIFIED**. Nothing is left running or saved on the Mac.
- **Sampling tools for the next session** (gitignored): `build/phase13/tools/record_parts.sh <label> <count> <minutes>` (wakes the device services, records Activity Monitor, keeps only FinMusic's summary in `build/phase13/<label>-summary.txt`, deletes the trace and exports) and `build/phase13/tools/am_summary.py`.
- **User decision (2026-10-29):** **"Hand off, finish later"**: Phase 13 stays `IN_PROGRESS`, and a session handoff was written. The other option offered was "Awaiting validation now".
- **Not re-run after the last test-only edits** (`albumEdgeSilence`, the `FINMUSIC_SHOW_UNTAGGED_ALBUMS` switch in `LivePlaybackProbeTests`): `scripts/test.sh`. They compiled and ran through `scripts/test-live.sh` (exit 0). `swift test --package-path Packages/JellyfinMusicCore` afterwards: **exit 0, 515 tests / 70 suites** (the opt-in probe counts as a skipped test). App code is unchanged since the final `scripts/test.sh`, `scripts/build.sh`, the iPhone build and the install.

#### 2026-10-29 — session 3: re-validation, battery decision, T2 fix, final runs

- **Re-validated (about 05:45 UTC):** `git status` = the files in `docs/HANDOFF.md` § 2 plus untracked `AGENTS.md`; HEAD `df7a015` = `phase-12-approved`; Xcode 27.1 (27A9275); `devicectl`: "Crazynuget" available (paired); no `xctrace` processes.
- **Package tests, one difference from the handoff:** the first `swift test --package-path Packages/JellyfinMusicCore` (with build) ended **515 tests / 70 suites, failed with 1 issue, exit 1**. Only its last lines were printed, so **the failing test is not known**. The next 20 runs (`swift test … --skip-build`, logs `build/phase13/s3-pkg-*.log`) and the package step of both `scripts/test.sh` runs below **all passed**: 1 failure in 23 package runs, unidentified. Recorded as **T5** (not reproduced; keep the full output of the next full runs).
- **Battery and network (Part D), user decision (asked with options, 2026-10-29):** **"Skip, record limits"**. The other options offered were "Resume now" and "Only P13-2". So Part D Part 1 sample 2, Parts 2 and 3, the Settings › Battery figures and the `PlaybackLog.txt` request counts are **NOT VERIFIED**, and **P13-2 stays open (NOT VERIFIED)**. The measured samples and the tool limits are recorded above and in `docs/ARCHITECTURE.md` › "Phase 13" (the phase acceptance allows "the tool limits that prevented a measurement are documented"). No waste was confirmed, so no code changed for it. No Instruments recording was made this session.
- **T2 recurred:** the first `scripts/test.sh` (05:51–06:17 UTC) was **exit 65**: package 515/70 passed; app `Result: Failed total=58 passed=45 failed=1 skipped=12`. `FinMusicUITests/testCrashReportConsentAndDiagnosticsExport()` **failed at `FinMusicUITests.swift:909`**: the "Saved Reports" row (`crashReportCount`) didn't appear within 10 s after the toggle turned on.
  - **Cause (confirmed from the failure's UI hierarchy attachment, deleted after reading):** the toggle had value 1 (the app worked), but its frame was `{{16, 855.7}, {370, 52}}` in an 874 pt window, behind the tab bar (from y 791). The test helper `reveal()` checked only the top edge (`minY > 120`) and `isHittable`, so it stopped there. The next row was off-screen, and the lazy list kept it out of the accessibility tree. This confirms the session-1 hypothesis. **A test defect, not an app defect.**
  - **Fix (`FinMusicUITests/FinMusicUITests.swift`, test code only):** `reveal()` also requires the element to end above the tab bar (or the window's bottom when there is none). Its other caller, `testAppearanceAccentAndMotionSettingsAreKeptAfterARelaunch`, only gets stricter.
  - **After the fix:** `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=3C3D13CF-24BE-4218-95A6-ED96976D2277' -derivedDataPath build/T2DD -collect-test-diagnostics never -parallel-testing-enabled NO -only-testing:FinMusicUITests/FinMusicUITests/testCrashReportConsentAndDiagnosticsExport -test-iterations 20 -resultBundlePath build/phase13/s3-T2.xcresult -quiet`: exit 0, **20 of 20 repetitions passed**. The same command with `testAppearanceAccentAndMotionSettingsAreKeptAfterARelaunch -test-iterations 5`: exit 0, **5 of 5** (06:19–06:37 UTC for both).
  - Not done: a "before" reproduction with the old helper. The failure depends on where a swipe stops, which can't be forced deterministically; the hierarchy above is the evidence.
- **Final runs (after the T2 fix):**

  | Command | Result |
  |---|---|
  | `scripts/test.sh` (package `swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination <iPhone 18 Pro, iOS 27.0> -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), 06:37–06:53 UTC | **PASS**, exit 0. Package **515 tests / 70 suites**. App `Result: Passed total=58 passed=46 failed=0 skipped=12` (T1, T2, T4 passed) |
  | `scripts/build.sh` | **PASS**, exit 0; `xcresulttool get build-results`: 0 errors, 0 warnings |
  | iPhone build and install | **Not repeated:** app and package code are unchanged since the session-2 build and install; only `FinMusicUITests` changed, which isn't part of the installed app |

- **Docs:** `docs/ARCHITECTURE.md` › "Phase 13" (the T2 helper rule, the battery results and the skipped scenario), `docs/RELEASE_NOTES.md` (battery not measured; the untagged-album note settled by the silence probe), `docs/DEVICE_TEST_GUIDE.md` § 5 (battery row).
- **Status → `AWAITING_USER_VALIDATION`** (2026-10-29 07:00 UTC). Open: P13-2 and Part D (NOT VERIFIED, the user's choice), T5 (1 unidentified package failure in 23 runs), P12-3 unscheduled. Waiting for the user's explicit "APPROVE PHASE 13".

### Phase 12 — `APPROVED` (2026-10-28)

#### 2026-10-28 — approval → `APPROVED`

- **User, 2026-10-28 (after the `AWAITING_USER_VALIDATION` report):** **"APPROVE PHASE 12"**. The optional check of a newly scanned song's lyrics on the iPhone wasn't reported.
- Commit "Phase 12: …" (all Phase 12 work and docs; not `AGENTS.md`) and annotated tag `phase-12-approved`. Not pushed.
- **Next:** Phase 13 (`phases/13-engineering-followups.md`), `PLANNED`. Handoff and prompt in `docs/HANDOFF.md`. Phase 13 was not started.


#### 2026-10-27 — start and baseline

- **Read:** `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF.md`, this file (header, Phase 10/11 logs, "Known risks", "Phase 07 manual validation steps" with round 6, "Phase 09 manual validation steps"), `docs/ROADMAP.md`, `phases/12-device-checks-visuals.md`, `docs/ARCHITECTURE.md` (Phase 07, 09), `docs/DEVICE_TEST_GUIDE.md`, `docs/RELEASE_NOTES.md`.
- **State (about 23:30 UTC):** `git status`: only `AGENTS.md` untracked. HEAD `df28d08` = `phase-11-approved`; tags `phase-01-approved` … `phase-11-approved`. Xcode 27.1 (27A9275). `devicectl`: iPhone 15 Pro "Crazynuget" **available (paired)**; simulators shut down. The installed build's profile expires 2026-11-02 15:38 UTC (no reinstall from Xcode needed). `git diff --stat b8e52fd HEAD`: docs only, so the installed build has today's code.
- **UI text re-read** (2026-10-27) for the checklist:
  - **Marquee:** waits **5 s** (Phase 09 round 3; the Phase 07 round-6 text said 2.5 s), scrolls at 34 pt/s, 40 pt gap; scrolls with Reduce Motion on.
  - **Launch:** "Loading Library…" / "Loading Your Library…", then "Updating library…" / "Updated …"; Settings "Connecting to <server>…". The wrong states are "No Server", "Signed Out", "Couldn't Load Library".
  - **Appearance:** Appearance Automatic / Light / Dark; Accent Color: 11 swatches (VoiceOver: "FinMusic Purple", "Red" … "Pink"); Album Grid Size Small / Medium / Large (100 / 150 / 220 pt minimum tile; Albums, Recently Added, genres); "Now Playing Uses Cover Colors"; Reduce Motion.
  - **Lyrics:** the Lyrics button (quote bubble) is the **first** icon of Now Playing's bottom row; following pauses 3 s after a hand scroll; tap seeks; VoiceOver per line: the text, value "Now" on the current line, hint "Plays from m:ss".
  - **VoiceOver labels:** mini-player buttons "Play"/"Pause", "Next"; actions "Open Now Playing", "Next Song", "Previous Song". Now Playing: "Close", "Favorite"/"Unfavorite", "More", "Position", "Previous", "Play"/"Pause", "Next", "Lyrics" (Shown/Hidden), "Shuffle" (On/Off), iOS's AirPlay button, "Repeat" (Off/All/One), "Up Next" (Shown/Hidden). The Phase 09 step 11 text said "Next Song" for the button; the button says "Next", the swipe action "Next Song".
  - **Diagnostics:** header "FinMusic diagnostics … Addresses, IDs, names, file paths and tokens are replaced by <url>, <ip>, <host>, <id>, <name>, <path> and REDACTED.", sections "== Playback log ==", "== Crash and hang reports (N) ==" ("(none saved)"), "== Recent app log (this run, N lines) ==". On screen: "This file stays on your iPhone unless you share it. …"; share preview "FinMusic Diagnostics".
  - **F09-1:** the waiting note is exactly "Offline · not downloaded" (mini-player subtitle and Now Playing).

| Command (before installing) | Result |
|---|---|
| `scripts/test.sh` (simulators shut down), 23:33 UTC (about a minute) | **FAILED**, exit 1, in the package: `swift test` 503 tests / 68 suites, **1 issue**: `DownloadsModelTests/offlineTheSavedDownloadsStillOpen` (`OfflinePlaybackTests.swift:193`, the 5 s `eventually` wait). The app tests didn't run (the script stops after a package failure). No code changed since `phase-10-approved` |
| `swift test --package-path Packages/JellyfinMusicCore --skip-build --filter 'DownloadsModelTests/offlineTheSavedDownloadsStillOpen'`, 20 times | **PASS 20 of 20**. Read as a timing flake under full-suite load, like T1/T3; recorded as **T4** |
| `scripts/test.sh` rerun (simulators shut down), 23:34–23:50 UTC | **PASS**, exit 0. Package **503 / 68**; app `Result: Passed total=51 passed=43 failed=0 skipped=8`. Same as `docs/HANDOFF.md` § 3 |
| `scripts/build.sh`, 23:50 UTC | **PASS**, exit 0, 0 errors, 0 warnings (`xcresulttool get build-results`) |
| iPhone build (`xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -derivedDataPath build/DeviceDD -allowProvisioningUpdates -quiet`), 23:51 UTC | **PASS**, exit 0, no warnings printed; `codesign --verify --deep --strict` OK; embedded profile expires 2026-11-02 15:38 UTC (unchanged) |
| `xcrun devicectl device install app --device 00008130-0010488810EB8D3A build/DeviceDD/Build/Products/Debug-iphoneos/FinMusic.app` | **Installed** (HEAD `df28d08`; same code as `b8e52fd`) |

- The consolidated checklist is below, under "Phase 12 consolidated iPhone checklist". Waiting for the user's results.

#### 2026-10-27 — iPhone results, round 1 (user report)

**User report, as given:** "i downloaded an album and noticed that one of the songs is 13:13 and the rest are in single digit minutes but the double digit minute one has a missaligned downloaded icon compared to the others. Also i did the local network test and it passed. part 1 pass. part 2 pass. part 3 the lyrics do pass but i wanted the letters to highlight as the words are sung in the song like how apple music and youtube music does it so I can visually see them like karaoke. part 4 pass. part 5 pass. part 6 skip. part 7 the colored progress bar in the mini player is a bit hard to view and isnt flush with the edges of the mini player. part 8 skip."

| ID | Result (2026-10-27, iPhone 15 Pro, iOS 18.5) |
|---|---|
| Part 1: LF1, M1c, D1 | **PASS** |
| Part 2: Phase 07 steps 5, 6, 7 | **PASS** |
| Part 3: Phase 07 step 9 (synced lyrics) | **PASS**, with a request → **P12-3** |
| Part 4: F09-1 final text | **PASS** |
| Part 5: Phase 09 step 10 (Diagnostics export; read on the iPhone, saved to Files) | **PASS** (no leak reported) |
| Part 6: Phase 09 steps 11 (VoiceOver), 12 (largest text) | **SKIPPED** (user) → stay NOT VERIFIED |
| Part 7: Phase 07 step 16 (comfort) | Remark → **P12-2** |
| Part 7: Phase 07 step 17 (server plugins) | Not reported separately (asked) |
| Part 8: Phase 09 step 1 (fresh install) | **SKIPPED** (user) → stays NOT VERIFIED |
| "the local network test" | The user's words: "it passed" (recorded as given; the checklist has no step of that name) |

- **P12-1 (new, user): in a downloaded album, the download mark of a 13:13 song sits left of the others' (single-digit minutes).** Cause (code read): `TrackRow`'s trailing marks (heart, now-playing speaker, `SongDownloadMark`) sit left of the duration, and the duration `Text` has no fixed width (`.fixedSize()`), so "13:13" is one digit wider than "4:12" and pushes the marks left.
- **P12-2 (step 16, user): the mini-player's colored progress bar is hard to see and isn't flush with the mini-player's edges.** Code: a 2 pt `.tint` capsule, inset 14 pt on both sides, drawn on the bottom edge of the material bar, with no track behind the fill.
- **P12-3 (step 9 request, user): letters lighting up as the words are sung, like Apple Music and YouTube Music (karaoke).** Today: lyrics with word timings (enhanced LRC or server `Cues`) already sweep word by word; line-timed lyrics light up a whole line, by the user's decision in Phase 07 round 2 ("Real timings only"). The sampled lyrics on the user's server had no word timings (0 of 40, 2026-10-23).

**User decisions (asked with options, 2026-10-27):**

| Question | Choice |
|---|---|
| P12-1: how rows line up | **"Fixed duration width"**: every duration takes the width of "00:00", right-aligned |
| P12-2: the bar | The user's words: "i want it to be thicker, and extend all the way through the mini player with no gap between the colored bar and the edges"; then **"3 pt, faint track"** |
| P12-3: karaoke lyrics | **"Record it for later"**: added to `docs/ROADMAP.md` as unscheduled; no change in Phase 12 |
| Step 17 | **"Set up; run the probe"** (LrcLib Lyrics installed and ticked, "Download missing lyrics" run) |

- **Step 17 probe (read-only), 2026-10-28 01:53 UTC:** `LIVE_FILTER=LiveVisualsProbeTests scripts/test-live.sh` (`swift test --package-path Packages/JellyfinMusicCore --no-parallel --filter LiveVisualsProbeTests`; test account: sign-in, GET requests only, sign-out; output filtered to its `LIVE:` lines). **PASS**, exit 0, 2 tests / 1 suite, 5.4 s. Results:
  - `/Libraries/AvailableOptions`: **lyric fetchers=[]** (still none). Album image fetchers "Apple Music", "Cover Art Archive", "TheAudioDB"; artist "Apple Music", "TheAudioDB".
  - Songs 917, `HasLyrics` 174 (**unchanged** since 2026-10-23). Sample of 40: all 200, 27 synced, 13 plain, `withCues=0`.
  - App path: lyrics of 60 songs found 35 (all synced); artwork 12/12 loaded, second pass from cache.
  - So the server still offers no lyric downloader to the music library, although the user reports LrcLib set up. Step 17 → **not complete on the server side** (see the reply to the user); no client change.
- **P12-1 fix (`FinMusic/Views/LibraryView.swift`):** new `DurationLabel`: the duration over a hidden "00:00" (`.hidden()`, `accessibilityHidden`), right-aligned, `monospacedDigit`, `fixedSize`. `TrackRow` uses it, so the heart, now-playing and download marks line up for any song under 100 min.
- **P12-2 fix (`FinMusic/Views/Player/PlayerViews.swift`):** new `MiniPlayerProgressBar` (3 pt; the played part in `.tint` from the left edge, on a `Palette.secondaryText` 25 % track to the right edge). The mini-player overlays it at its bottom, clipped by the same 14 pt continuous rounded rectangle as its background, so it reaches both edges and follows the corners. Not hit-testable and hidden from VoiceOver (decorative; Now Playing has the "Position" control).
- **Tests (`FinMusicTests`):** `durationsUnder100MinutesTakeTheSameWidth` (0:05, 4:12, 13:13, 99:59 hosted in `UIHostingController`: one width); `theMiniPlayerProgressRunsEdgeToEdge(fraction:)` (0, 0.5, 1: `ImageRenderer` at 300 × 3 pt, fill from x 0 to the fraction, track to the last column). **Mutation check:** without the hidden "00:00" the first fails (widths 32 vs 41.3 pt); with the old 14 pt inset added to the bar the second fails (`kind(atX: 0) → "none"`). Source restored from copies (checked).
- **Simulator look** (`testScreenshotTour`, iPhone 18 Pro, iOS 27.0, "4 Mini player", zoomed): the gray track runs along the mini-player's whole bottom edge and follows both rounded corners; the fill starts at the left corner.

| Command (after the P12-1/P12-2 fixes) | Result |
|---|---|
| `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=3C3D13CF-24BE-4218-95A6-ED96976D2277' -parallel-testing-enabled NO -collect-test-diagnostics never -only-testing:FinMusicTests/FinMusicTests -resultBundlePath build/P12Unit.xcresult -quiet` | **PASS**, 10/10, no warnings (the first try didn't compile: `Track.duration` is a `Duration`, fixed) |
| The same with the two mutations | **FAILED** as intended: 8/10, the two new tests |
| `xcodebuild test … -only-testing:FinMusicUITests/FinMusicUITests/testScreenshotTour` | **PASS**; screenshots reviewed (above) |
| `scripts/test.sh` (simulators shut down), 2026-10-28 01:59–02:15 UTC | **PASS**, exit 0. Package **503 / 68**; app `Result: Passed total=53 passed=45 failed=0 skipped=8` (51 → 53: the two new tests) |
| `scripts/build.sh`, 02:15 UTC | **PASS**, exit 0, 0 errors, 0 warnings |
| iPhone build (the same command, plus `-resultBundlePath build/DeviceBuild.xcresult`), 02:15 UTC | **PASS**, exit 0, **0 errors, 0 warnings** (`xcresulttool get build-results`); `codesign --verify --deep --strict` OK; profile expires 2026-11-02 15:38 UTC; the binary contains `MiniPlayerProgressBar` and `DurationLabel` |
| `xcrun devicectl device install app --device 00008130-… …/FinMusic.app` | **Installed** (working tree with the P12-1/P12-2 fixes, on HEAD `df28d08`) |

### Phase 12 round-1 re-checks (given 2026-10-28; the fixed build is installed)

- **R1 (P12-1, download marks):** open the downloaded album with the 13:13 song (and Downloads, a playlist, Songs). Expected: the download icons (and hearts, and the speaker on the playing song) form one straight column; the durations are right-aligned, so "4:12" sits under the right part of "13:13". *Failure:* any icon out of the column (screenshot).
- **R2 (P12-2, mini-player bar):** play a song. Expected: a 3 pt bar along the mini-player's whole bottom edge, with no gap at the left or right; it follows the rounded corners; the played part is in your accent color and the rest is a faint gray track; easy to see in light and dark appearance. *Failure:* a gap at either end, a bar that's hard to see, or one that covers the artist line.
- **Optional, VoiceOver/largest text (Phase 09 steps 11, 12):** skipped in round 1; they stay NOT VERIFIED unless you run them.

#### 2026-10-28 — session handed off (Phase 12 stays `IN_PROGRESS`)

- **User, as given:** "ive installed it onto the jellyfin server. give me the handoff for a new session to continue on." Read as: LrcLib Lyrics is now installed on the server (after the 01:53 UTC probe found no lyric fetcher). Not yet re-probed.
- **User, then:** "i have it as LrcLib Lyrics 5.0.0.0".
- **Step 17 re-probe (read-only), 2026-10-28 02:22 UTC:** `LIVE_FILTER=LiveVisualsProbeTests scripts/test-live.sh`, **PASS** (2 tests, 4.7 s). Now **`lyric fetchers=["LrcLib Lyrics"]`** (was `[]` at 01:53). Album image fetchers "Apple Music", "Cover Art Archive", "TheAudioDB". `HasLyrics` still **174 of 917**; sample of 40: 27 synced, 13 plain, `withCues=0`; app path 35 of 60 found. So the plugin is offered, but lyrics haven't been downloaded yet. Next: the user ticks LrcLib under the music library's Lyric downloaders (if not yet) and runs Scheduled Tasks › "Download missing lyrics"; then one more probe to see whether `HasLyrics` grows.
- **Not reported yet:** R1 (P12-1) and R2 (P12-2) on the iPhone.
- **Uncommitted work in the tree (by design: commit only at approval):** `FinMusic/Views/LibraryView.swift` (`DurationLabel`), `FinMusic/Views/Player/PlayerViews.swift` (`MiniPlayerProgressBar`), `FinMusicTests/FinMusicTests.swift` (two tests, `import SwiftUI`), `docs/PROGRESS.md`, `docs/ROADMAP.md` (P12-3), `docs/HANDOFF.md`. The installed iPhone build has the fixes.
- **Next steps:** (1) re-run the step 17 probe once the user says "Download missing lyrics" has run; (2) record R1/R2; fix any reported defect with tests; (3) update `docs/RELEASE_NOTES.md` and `docs/DEVICE_TEST_GUIDE.md`, the deferred lists, `docs/ARCHITECTURE.md` (Phase 12 section); (4) mark `AWAITING_USER_VALIDATION` and wait for "APPROVE PHASE 12".

#### 2026-10-28 — new session: baseline, R1/R2, P12-4, T4

- **Read:** `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF.md`, this file (header, Phase 12 log, the Phase 12 checklist and re-checks, "Known risks"), `phases/12-device-checks-visuals.md`, `phases/13-engineering-followups.md`, `docs/ROADMAP.md`, `docs/ARCHITECTURE.md` (Phase 10, 11), `docs/DEVICE_TEST_GUIDE.md`, `docs/RELEASE_NOTES.md`.
- **State (02:24 UTC):** same as `docs/HANDOFF.md` § 2. HEAD `df28d08`, tags to `phase-11-approved`, six modified files plus untracked `AGENTS.md`. Xcode 27.1 (27A9275). iPhone "Crazynuget" connected; simulators shut down. The installed profile expires 2026-11-02 15:38 UTC (still valid).
- **User answers (asked with options, 2026-10-28):**

  | Question | Answer, as given |
  |---|---|
  | Step 17: LrcLib ticked, "Download missing lyrics" run? | **"Ticked, task not run yet"** |
  | R1 (P12-1, download marks) | **"Pass"** |
  | R2 (P12-2, mini-player bar) | **"pass but i think we could make the miniplayer less rounded to make it look a little better. unless you have a better idea or suggestion for the design for it"** → **R2 PASS**, request **P12-4** |
  | Optional Phase 09 steps 11, 12, 1 | **"None, leave them"** → stay NOT VERIFIED |
  | P12-4: corner radius (10 pt recommended / 8 / 6 / keep 14) | **"10 pt (Recommended)"** |
  | T4 into Phase 13? | **"Add T4 to Phase 13"** |

- **P12-4 (user request):** the mini-player was a 14 pt continuous rounded rectangle around a 6 pt cover inset 4 pt top and bottom, so the corners didn't follow the cover's. The 14 pt corner also cut the 3 pt bar's ends into slivers over the last 5–7 pt.
  - **Fix:** new `CornerRadius.miniPlayer` = `artworkSmall + Spacing.xSmall` = **10 pt** (`FinMusic/DesignSystem/Theme.swift`). `MiniPlayerView.shape` (`FinMusic/Views/Player/PlayerViews.swift`) is used for the background, the bar's clip and the tap area (the tap area was a plain 14 pt rounded rectangle).
  - **Measured** (`ImageRenderer`, macOS, 300 × 52 pt, scale 1): the bar's top row starts at column 3 at 10 pt and column 6 at 14 pt (1 at 6 pt, 2 at 8 pt).
  - **Test** (`FinMusicTests`): `theMiniPlayerCornersFollowTheCover` checks the concentric rule, and that the first and last opaque columns of the bar's top row are ≤ 4 pt from the edges. The pixel reading moved into a shared `rgbaPixels(of:)` helper, also used by `theMiniPlayerProgressRunsEdgeToEdge`.
  - **Mutation checks:** constant set to 14 → fails (`14.0` vs `10.0`); shape alone set to 14 → fails (`first opaque column 6`). Source restored from copies (checked with `grep`).
- **T4:** added to `phases/13-engineering-followups.md` (scope and acceptance) and to the Phase 13 line in `docs/ROADMAP.md`, at the user's choice.

| Command | Result |
|---|---|
| `scripts/test.sh` (simulators shut down), 02:24 UTC | Package **PASS**, 503 / 68. The app tests started about 02:25, while the P12-4 edits were being made (02:29). Stopped, so the result isn't counted |
| `xcodebuild test … -only-testing:FinMusicTests/FinMusicTests -collect-test-diagnostics never -resultBundlePath build/P12Unit.xcresult -quiet` | **PASS**, 11/11 |
| The same, `-only-testing:…/theMiniPlayerCornersFollowTheCover()`, with each mutation | **FAILED** as intended, both times |
| `scripts/test.sh`, 02:33 UTC | **FAILED**, exit 1, in the package: 503 / 68, 1 issue: **T1** `aSingleSongShowsItsDownloadUntilItIsDone` (`OfflinePlaybackTests.swift:193`). App tests not run (the script stops) |
| `swift test --package-path Packages/JellyfinMusicCore --skip-build --filter aSingleSongShowsItsDownloadUntilItIsDone`, 10 times | **8 pass, 2 fail.** T1 is flaky alone too (recorded 4 in 23). No package file has changed since `phase-11-approved` (`git status Packages/` clean) |
| `scripts/test.sh`, 02:34 UTC | **FAILED**, exit 1, the same T1 issue |
| `scripts/test.sh`, 02:35–02:51 UTC | **PASS**, exit 0. Package **503 / 68**; app `Result: Passed total=54 passed=46 failed=0 skipped=8` (53 → 54: the new test) |
| `scripts/build.sh`, 02:51 UTC | **PASS**, exit 0, 0 errors, 0 warnings (`xcresulttool get build-results`) |
| iPhone build (`xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -derivedDataPath build/DeviceDD -allowProvisioningUpdates -resultBundlePath build/DeviceBuild.xcresult -quiet`), 02:51 UTC | **PASS**, exit 0, **0 errors, 0 warnings**; `codesign --verify --deep --strict` OK; profile expires 2026-11-02 15:38 UTC (unchanged) |
| `xcrun devicectl device install app --device 00008130-… …/FinMusic.app`, 02:51 UTC | **Installed** (working tree with P12-1, P12-2, P12-4, on HEAD `df28d08`); `devicectl device info apps` lists FinMusic 1.0 (1) |

### Phase 12 round-2 re-check (given 2026-10-28; the build with P12-4 is installed)

- **R3 (P12-4, mini-player corners):** play a song and look at the mini-player in light and dark appearance. Expected: noticeably less round corners (10 pt instead of 14 pt), in step with the cover's corners. The 3 pt bar still runs flush to both edges, with fuller ends. Tapping anywhere on the bar still opens Now Playing; swipes still skip. *Failure:* the corners look wrong, the bar has a gap or a pointy end, or a tap near a corner doesn't open Now Playing.

#### 2026-10-28 — R3, step 17, deferred lists → `AWAITING_USER_VALIDATION`

- **R3 (P12-4), user answer:** **"Pass"**.
- **Step 17, user answers:** "Download missing lyrics" **"Finished, probe now"**. After the first probe, the user's words: **"i scanned all libraries and connected back to the tailnet as i noticed my macbook cant connect to the local server. Lets retry the probe."** (The 03:06 probe had reached the server: every request returned HTTP 200.)
- **Step 17 probes (read-only):** `LIVE_FILTER=LiveVisualsProbeTests scripts/test-live.sh` (`swift test --package-path Packages/JellyfinMusicCore --no-parallel --filter LiveVisualsProbeTests`). Test account: sign-in, GET requests only, sign-out. Output filtered to `LIVE:` lines, with addresses masked.

  | When (UTC) | After | Result | Lyric fetchers | `HasLyrics` | Sample of 40 | App path (60 songs) |
  |---|---|---|---|---|---|---|
  | 03:06 | "Download missing lyrics" finished | PASS, 2 tests, 5.5 s | `["LrcLib Lyrics"]` | **174** / 917 (unchanged) | 27 synced, 13 plain, `withCues=0` | 35 found, all synced |
  | 03:17 | "Scan All Libraries" | PASS, 2 tests, 6.1 s | `["LrcLib Lyrics"]` | **306** / 917 (+132) | 26 synced, 14 plain, `withCues=0` | **41** found, all synced |

  Album image fetchers: "Apple Music", "Cover Art Archive", "TheAudioDB" (both runs). **Step 17 → done:** the plugin is installed, ticked and working; the new lyrics appeared after a library scan. Still no word timings (`withCues=0`), so P12-3 stays as recorded. No client change. The app's LRCLIB lookup stays off.
- **No code changed after the 02:35–02:51 runs** (only docs since), so those are the final runs: `scripts/test.sh` PASS (package 503 / 68; app 54 / 46 passed / 0 failed / 8 skipped), `scripts/build.sh` PASS with 0 warnings, the iPhone build PASS with 0 warnings, installed.
- **Docs updated:**
  - `docs/ARCHITECTURE.md`: new "Phase 12" section;
  - `docs/DEVICE_TEST_GUIDE.md` § 5 matrix;
  - `docs/RELEASE_NOTES.md`: checked in Phase 12; "Not verified on the iPhone" now names VoiceOver, largest text and the fresh install; T1/T4;
  - `phases/13-engineering-followups.md` and `docs/ROADMAP.md`: T4.
- **Changed files (Phase 12, uncommitted until approval):**
  - code: `FinMusic/Views/LibraryView.swift`, `FinMusic/Views/Player/PlayerViews.swift`, `FinMusic/DesignSystem/Theme.swift`;
  - tests: `FinMusicTests/FinMusicTests.swift`;
  - docs: `docs/PROGRESS.md`, `docs/HANDOFF.md`, `docs/ROADMAP.md`, `docs/ARCHITECTURE.md`, `docs/DEVICE_TEST_GUIDE.md`, `docs/RELEASE_NOTES.md`, `phases/13-engineering-followups.md`.
- **Deferred lists after Phase 12.** Off the NOT VERIFIED lists: Phase 07 round-6 M1c, LF1, D1; steps 5–7, 9, 16, 17; Phase 09 step 10; the final F09-1 text. **Still NOT VERIFIED:**
  - Phase 05: step 4 (Ogg), A3, A6 part 3, step 17;
  - Phase 09: steps 1 (fresh install), 11 (VoiceOver), 12 (largest text), all skipped by the user in Phase 12;
  - MP3 gapless on iOS 18.5, battery/network use, T1/T2/T4 (Phase 13); P11-1 (Phase 13); P08-B1 (monitored);
  - any live write by an automated test (no authorized test account).
- **Open requests:** P12-3 (karaoke lyrics), unscheduled in `docs/ROADMAP.md`.
- **Status → `AWAITING_USER_VALIDATION`** (2026-10-28 03:20 UTC). Waiting for the user's explicit "APPROVE PHASE 12".

### Phase 11 — `APPROVED` (2026-10-27)

#### 2026-10-27 — approval → `APPROVED`

- The user replied **"APPROVE PHASE 11"** after the results above were recorded and the phase was `AWAITING_USER_VALIDATION`. Phase 11 → `APPROVED`; current phase → 12 (`PLANNED`, not started). Commit + annotated tag `phase-11-approved`; not pushed.
- Open after Phase 11: P11-1 (Phase 13), T1/T2 (Phase 13), P08-B1 (monitored), and the Phase 05/07/09 items listed in the deferred lists below.


#### 2026-10-27 — start and baseline

- Started in the same Claude Code session right after the Phase 10 approval (the user pasted the Phase 11 prompt after a CLI restart).
- **Read:** `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF.md`, this file (header, Phase 10 log, "Known risks", "Phase 06 manual validation steps", Phase 07 round-4/6 F06-4/F06-4b), `docs/ROADMAP.md`, `phases/11-device-checks-personal.md`, `docs/ARCHITECTURE.md` (Phase 06, 10), `docs/DEVICE_TEST_GUIDE.md`.
- **State (22:21 UTC):** `git status`: only `AGENTS.md` untracked. HEAD `b8e52fd` = `phase-10-approved`. Xcode 27.1 (27A9275). `devicectl`: iPhone 15 Pro "Crazynuget" **`connected`**. The installed build's profile expires 2026-11-02 15:38 UTC (no reinstall from Xcode needed).
- **UI text re-read** (2026-10-27) for the checklist:
  - **Moved since Phase 06:** the shuffle button is now the **second** icon of Now Playing's bottom row (Lyrics, Shuffle, AirPlay, Repeat, Up Next), not bottom left. The Up Next header is "Up Next" with "Shuffled" beside it.
  - **Playlist screens:** the pending note is the footer under the songs, "N changes saved on this iPhone. They're sent when you're back online." (`icloud.slash`), and unsent rows have `icloud.and.arrow.up`. Conflicts show above the songs, with Try Again / Discard My Changes. Delete Playlist is disabled offline.
  - **Smart Playlists:** Most Played ≥ 2 listens; On Repeat ≥ 3 in 14 days; Heavy Rotation ≥ 3 in 30 days.
  - **Smart Cache:** favorites come from the app's own favorites (unsent hearts included), so a favorite with one meaningful listen is cached.

| Command (before installing) | Result |
|---|---|
| `scripts/test.sh` (simulators shut down), 22:21–22:36 UTC | **PASS**, exit 0. Package **503 / 68**; app `Result: Passed total=51 passed=43 failed=0 skipped=8`. Same as `docs/HANDOFF.md` § 4 |
| `scripts/build.sh`, 22:36 UTC | **PASS**, exit 0, 0 warnings |
| iPhone build (`xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -derivedDataPath build/DeviceDD -allowProvisioningUpdates -quiet`), 22:37 UTC | **PASS**, exit 0, 0 warnings; `codesign --verify --deep --strict` OK; profile expires 2026-11-02 15:38 UTC; **installed** (HEAD `b8e52fd`, the same code as the Phase 10 build) |

#### 2026-10-27 — iPhone results (user report) → `AWAITING_USER_VALIDATION`

**User report, as given:** "step 1 pass, step 2 pass, step 3 creating a new playlist takes a while to show up and also takes a little while for the playlist's songs to show in the ui in the playlists tab but step 3 passes, step 4 pass, step 5 pass, step 6 pass, step 7 pass, step 8 pass, step 9 pass, step 10 pass, step 11 pass, step 12 pass, step 13 pass, step 14 pass, step 15 pass"

| ID | Result (2026-10-27, iPhone 15 Pro, iOS 18.5) |
|---|---|
| Phase 06 step 1 (`…` menu, Go to Album/Artist) | **PASS** |
| Step 2 (favorite ⇄ Jellyfin, Favorite Songs) | **PASS** |
| Step 3 (create playlist, add, duplicate prompt) | **PASS**, with the user's remark → **P11-1** below |
| Step 4 (reorder, delete, rename) | **PASS** |
| Step 5 = **R5** (duplicates) | **PASS** |
| Step 6 (offline edits reconciled) and **F06-4b** (offline note) | **PASS** (the user reported step 6, which included F06-4b's note in this checklist) |
| Step 7 (conflict, Discard My Changes) | **PASS** |
| Step 8 (delete playlist) | **PASS** |
| Steps 9–11 (Smart Shuffle, queue restore, repeat round) | **PASS** |
| Step 12 (shuffle from iOS controls, optional) | **PASS** |
| Step 13 (history, Home, Smart Playlists) | **PASS** |
| Step 14 (play reports, offline listen counted once) | **PASS** |
| Step 15 (Smart Cache, favorite with one listen) | **PASS** |

- **Server writes:** all made by the user by hand in the app (favorites, the test playlist "FinMusic Test"/"FinMusic Test 2", deleted in step 8; play counts). Claude sent no request to the server; no live test was run.
- **P11-1 (user remark on step 3): a new playlist, and the song counts after adding songs, show up in Library › Playlists only after a while.**
  - **Likely cause** (code read, not proven by a test): the Playlists list loads in `.task(id: library.revision)`. `LibraryModel.revision` changes only on a library reload (after a sync or refresh). `PersonalSync.createPlaylist`/`storePlaylist` write into the same store, and `PersonalModel.onPlaylistsChanged` only tells the downloads model. So the list shows the old state until the next reload, or until the screen appears again.
  - **User decision** (asked with options: fix now / record for later / leave it): **"Record it for later"**. Added to `phases/13-engineering-followups.md` (with T2) and to `docs/ROADMAP.md`. Not fixed in Phase 11.
- **No code changed in Phase 11.** The automated runs before installing (above) are the final runs. Since then only docs changed: `docs/PROGRESS.md`, `phases/13-engineering-followups.md`, `docs/ROADMAP.md`.
- **Deferred lists after Phase 11:** Phase 06 R5 and steps 1–15, and F06-4b, are off the NOT VERIFIED lists. Still NOT VERIFIED:
  - Phase 05: step 4, A3, A6 part 3, step 17;
  - Phase 07: round-6 M1c, LF1, D1; steps 5–7, 9, 16, 17 (Phase 12);
  - Phase 09: steps 1, 10, 11, 12; the final F09-1 text (Phase 12).

### Phase 10 — `APPROVED` (2026-10-27)

#### 2026-10-27 — start and baseline

- **Read:** `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF.md`, this file (header, roadmap-2 planning, Phase 04/05 manual steps), `docs/ROADMAP.md`, `phases/10-device-checks-playback.md`, `docs/DEVICE_TEST_GUIDE.md`.
- **`git status`:** the user's untracked `AGENTS.md`, **plus the roadmap-2 planning files, not committed:** modified `docs/HANDOFF.md`, `docs/PRODUCT_REQUIREMENTS.md`, `docs/PROGRESS.md`, `docs/ROADMAP.md`; untracked `phases/10-…` to `phases/16-…`. They come from the planning session (no code). HEAD `679eecf` = `phase-09-approved`; tags `phase-01-approved` … `phase-09-approved`.
- **Toolchain:** `xcodebuild -version`: Xcode 27.1 (27A9275). `xcrun devicectl list devices` (18:48 UTC): iPhone 15 Pro "Crazynuget" `00008130-0010488810EB8D3A` **`unavailable`** (not reachable at that moment); simulators iPhone 17e, 18 Pro, 18 Pro Max, iPhone Duo, all shut down. Free-team profiles expire 2026-11-02 (today is 2026-10-27, so no reinstall from Xcode needed yet).
- **UI text re-read for the checklist** (2026-10-27): the waiting note is "Offline · not downloaded" (F09-1); a network change reopens a waiting or never-started stream (F09-7); stall watch 20 s; a meaningful listen (half the song or 4 min) is recorded when the song ends or you move on; quality labels "Data Saver (AAC 128 kbps)" etc. and "Converted to AAC … kbps by your server" unchanged; banner "Connected via Tailscale / your local network"; Settings › Connected Via; `CornerRadius.nowPlayingSheet` 40.

- **User decisions (asked with options):** the uncommitted roadmap-2 planning files → **"Commit now, separately"**: commit `b6cd8fe` "Roadmap 2: plan phases 10–16 (docs only)" (not `AGENTS.md`). The iPhone was then connected and unlocked by the user (`available (paired)`).

| Command (before installing) | Result |
|---|---|
| `scripts/test.sh` (simulators shut down; `swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=3C3D13CF-…' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), 18:48–19:04 UTC | **PASS**, exit 0. Package **503 tests / 68 suites**; app `Result: Passed total=48 passed=40 failed=0 skipped=8`. Same as `docs/HANDOFF.md` § 4; T1 didn't fail |
| `scripts/build.sh` (iPhone 18 Pro, iOS 27.0), 19:05 UTC | **PASS**, exit 0, 0 warnings |
| `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -derivedDataPath build/DeviceDD -allowProvisioningUpdates -quiet`, 19:05 UTC | **PASS**, exit 0, 0 warnings; `codesign --verify --deep --strict` OK; embedded profile expires 2026-11-02 15:38 UTC |
| `xcrun devicectl device install app --device 00008130-0010488810EB8D3A build/DeviceDD/Build/Products/Debug-iphoneos/FinMusic.app` | **Installed** (Debug build of HEAD `b6cd8fe`, code identical to `phase-09-approved`) |

#### 2026-10-27 — iPhone round 1 (user report) and fixes

**User report, as given:** "a4 pass, a1 pass skipping ogg file, p1 pass, p2 the volume bar should be empty when the volume is 0 but it still shows a small tick in it when the volume is 0, p3 pass, a2 pass, step 9 pass, a3 skip, step 12 pass, i have noticed that in the playing now section when a song is skipped then the next song doesnt show the artist until after a few seconds then it scrolls in when playing songs from the filtered song section, a6 pass for 1 and 2 skip 3 for now, a7 did not have any song restarting issues"

| ID | Result (2026-10-27) |
|---|---|
| A4 (F3) | **PASS** (opened from the Home Screen; no hang) |
| A1 (F2) | **PASS** |
| 4 (Ogg) | **SKIPPED** (user: "skipping ogg file") |
| P1 | **PASS** |
| P2 | **FAIL** → fixed (F10-1 below; second fix after R1 part 4, see the next entry), re-check pending |
| P3 | **PASS** (corners and header kept as they are) |
| A2 (F1) | **PASS** |
| 9 | **PASS** |
| A3 (F1) | **SKIPPED** (user) |
| 12 | **PASS** |
| A5 (R1) | **PASS** (asked with options; the user chose "Passed") |
| A6 (R2) | parts 1 and 2 **PASS**; part 3 (Wi-Fi back on) **SKIPPED for now** (user) |
| 16 (cellular quality) | **PASS** (item 14 combined it with A6 part 2; asked whether "pass for 1 and 2" includes it, the user chose "Yes, 16 passed") |
| A7 (F4 / P08-B1) | **Not seen** this session (no restarts) |

- **F10-1 (P2): volume bar not empty at 0.** Cause: UIKit draws a slider's filled track from its edge to the *center* of the knob. The knob was a clear 28 pt image, so at 0 a 14 pt stub stayed visible, and the fill was never proportional to the volume. **Fix (`PlayerViews.swift`):** `SystemVolumeBar` draws the capsule itself, filled to exactly `AVAudioSession.outputVolume` (observed with key-value observation, the documented way; `SystemVolume`). `MPVolumeView` stays on top with a clear knob and clear tracks, only for dragging and VoiceOver. It is half a knob wider than the bar on each side, so the knob center under the finger is where the fill ends. Tests (`FinMusicTests`): `theVolumeBarIsEmptyAtZeroAndFullAtOne`, `theSlidersKnobLinesUpWithTheEndOfTheFill` (a real `UISlider` at 0, 0.25, 0.5, 1; within 2 pt). **Device-only:** the drawing and dragging (`MPVolumeView` draws nothing on the Simulator); whether `outputVolume` follows the buttons while paused before playback started this launch (the audio session is activated at play).
- **F10-2 (new, user): after Next from Library › Songs, the new artist line in Now Playing stayed blank for a few seconds, then slid in.** Reproduced on the Simulator: UI test `testTheArtistLineShowsAtOnceAfterASkipDuringItsScroll` (plays "Contour Lines" from Songs, skips 2 s into the scroll of "Velvet Cartography — Maps Without Borders"; checks the first 100 pt of the new line for drawn pixels, plain background). **Before the fix:** screenshots showed "The Copper Lanterns — …" starting far right and sliding in, and the test **failed** (`0.0 is not greater than 0.02 - check 1`). Cause: `MarqueeText` reused its scrolling view for the new text, and the old text's running `.linear` scroll animation kept running over the reset to 0 (SwiftUI adds an unfinished animation on top of a later non-animated change). It shows in Songs because consecutive songs there have different artists; within an album the line doesn't change. **Fix (`MarqueeText.swift`):** the scrolling copy is a separate `MarqueeScroller` with its own offset, given a new identity (`.id`) per text and width, so a new text always starts at rest. **After the fix:** the test passes, with `testMiniPlayerSwipesChangeTheSong`. `PlayerViews.swift` gained the identifier `nowPlayingArtist` for the test.
- Test runs used `-collect-test-diagnostics never` for single tests after a failed run hung for 25 min in `simctl diagnose` (stopped by me; my own process).

| Command (after the F10-1/F10-2 fixes) | Result |
|---|---|
| `xcodebuild test … -collect-test-diagnostics never -only-testing:FinMusicUITests/FinMusicUITests/testTheArtistLineShowsAtOnceAfterASkipDuringItsScroll` **before** the `MarqueeText` fix | **FAILED** as expected (exit 65): `XCTAssertGreaterThan failed: ("0.0") is not greater than ("0.02") - check 1: the new artist line is drawn` |
| the same, plus `testMiniPlayerSwipesChangeTheSong`, after the fix | **PASS**, 2/2 |
| `xcodebuild test … -only-testing:FinMusicTests/FinMusicTests` | **PASS**, 8/8 (incl. the two new volume tests), 0 warnings |
| `scripts/test.sh` (simulators shut down), 20:01–20:18 UTC | **PASS**, exit 0. Package **503 / 68**; app `Result: Passed total=51 passed=43 failed=0 skipped=8` (48 → 51: the three new tests) |
| `scripts/build.sh`, 20:18 UTC | **PASS**, exit 0, 0 warnings |
| Screenshot tour, "5 Now Playing" (Simulator) | The volume bar is now drawn by SwiftUI on the Simulator too: a capsule like the scrubber's between the two speaker icons, half filled |
| iPhone build (`xcodebuild build … -destination 'platform=iOS,id=00008130-…' -derivedDataPath build/DeviceDD -allowProvisioningUpdates -quiet`), 20:19 UTC | **Not run: the iPhone was `unavailable`** (the user had changed location); exit 70, nothing installed. Waiting for the iPhone |
| The same iPhone build after the user connected the iPhone by cable, 21:02 UTC | **PASS**, exit 0, 0 warnings; `codesign --verify --deep --strict` OK; profile expires 2026-11-02 15:38 UTC; `devicectl device install app` **installed**; the binary contains `SystemVolumeBar` and `MarqueeScroller` |

#### 2026-10-27 — R1b (user report), approval → `APPROVED`

- **User report and approval, as given:** "r1b pass. APPROVE PHASE 10 give me the handoff for a new session". R1b (the second volume fix: empty at 0, rounded ends, dragging, **buttons while paused before playing**) **PASS**. The automated checks and every device result were recorded before that (final runs above, 21:50–22:07 UTC), so the phase was ready for validation (`AWAITING_USER_VALIDATION`). The same message gave the explicit approval → `APPROVED`. Commit + annotated tag `phase-10-approved`; not pushed.
- **Final results of the Phase 10 items (all 2026-10-27, iPhone 15 Pro, iOS 18.5):**

  | ID | Result |
  |---|---|
  | Phase 04 P1 (scrubber drop) | PASS |
  | Phase 04 P2 (volume bar) | FAIL in round 1 → F10-1 fixed twice → R1 parts 1–3 PASS, R1b PASS |
  | Phase 04 P3 (header, corners) | PASS (kept as they are) |
  | Phase 05 step 4 (Ogg → AAC download) | SKIPPED (user) |
  | Phase 05 step 9 (Airplane Mode off after offline play) | PASS |
  | Phase 05 step 12 (Smart Cache after two listens) | PASS |
  | Phase 05 step 16 (cellular "Converted to AAC 128 kbps") | PASS |
  | A1 (F2, single-song progress ring) | PASS (Ogg part skipped) |
  | A2 (F1, offline wait and automatic start) | PASS |
  | A3 (F1, network lost mid-song; pause while waiting) | SKIPPED (user) |
  | A4 (F3, first long-press / album download from the Home Screen) | PASS, no hang. F3 closed |
  | A5 (R1, long-press removal in Downloads) | PASS |
  | A6 (R2, address switching and banner) | parts 1–2 PASS (LAN shown; "Connected via Tailscale" on cellular); part 3 (back to Wi-Fi) SKIPPED (user, twice) |
  | A7 (F4 / P08-B1, restart mid-song) | Not seen this session; P08-B1 stays monitored by `PlaybackEventLog` |
  | F10-2 (new: artist line after Next) | Fixed; R2 PASS |

- **Changed files (Phase 10):** `FinMusic/DesignSystem/MarqueeText.swift` (`MarqueeScroller` per text), `FinMusic/Views/Player/PlayerViews.swift` (`MaskedVolumeView`, `nowPlayingArtist` identifier), `FinMusicTests/FinMusicTests.swift` (two volume tests), `FinMusicUITests/FinMusicUITests.swift` (`testTheArtistLineShowsAtOnceAfterASkipDuringItsScroll` + `inkFraction`), `Packages/JellyfinMusicCore/Tests/JellyfinMusicCoreTests/PlaybackCoordinatorTests.swift` (T3), docs (`PROGRESS`, `HANDOFF`, `ARCHITECTURE`, `DEVICE_TEST_GUIDE`). The roadmap-2 planning files were committed separately before any change (`b6cd8fe`).
- **Open after Phase 10:** T1 (flaky Phase 05 download test, Phase 13); T2 (`testCrashReportConsentAndDiagnosticsExport` failed once in a full run at line 909, then 3/3 alone; not changed; Phase 13 if it recurs); P08-B1/F4 (not reproduced; monitored); the skipped items above.

#### 2026-10-27 — re-checks R1/R2 (user report) and the second volume fix

**User report, as given:** "r1 parts 1-3 pass but 4 fails. the volume slider is not moving at all but the volume is infact changing on the iphone. r2 passes. skip a6 part 3 still"

| ID | Result (2026-10-27) |
|---|---|
| R1 (P2 / F10-1) parts 1–3 (empty at 0, grows with the buttons, follows a drag) | **PASS** |
| R1 part 4 (volume buttons while paused, before anything played this launch) | **FAIL** → fixed again (below), re-check pending |
| R2 (F10-2, artist line after Next) | **PASS** |
| A6 part 3 | **SKIPPED** (user, again) |

- **Cause of R1 part 4:** the first fix drew the bar from `AVAudioSession.outputVolume` (key-value observation). Before FinMusic plays anything after a launch, its audio session isn't active, and the bar got no changes, while the hidden `MPVolumeView` (kept current by the system) did. This was the risk noted with the first fix.
- **Second fix (`PlayerViews.swift`):** back to the system slider drawing the bar (`MPVolumeView` with the capsule track images, as in Phase 04), so it always follows the system volume. `SystemVolumeBar` and `SystemVolume` were removed. The stub at 0 is now hidden geometrically: the slider is half a knob (14 pt) wider than the bar on each side (negative padding). A new `MaskedVolumeView` (an `MPVolumeView` subclass) masks its layer to a 7 pt capsule from the knob's center at 0 to its center at full volume. UIKit fills the track from its edge to the knob's center, so at 0 the fill lies entirely in the hidden end, and in between it ends under the finger. A layer mask doesn't block touches, so the full width still drags. The mask's height follows the slider's track (`UISlider.trackRect`) when iOS puts a slider in the view, and the view's middle otherwise. Public API only; on the Simulator `MPVolumeView` has no slider (checked with a temporary probe test, deleted).
- **Tests (`FinMusicTests`), replacing the first fix's two:** `theVolumeBarShowsOnlyTheTrackBetweenTheKnobsEnds` (a real `UISlider` with the 28 pt knob at 0, 0.25, 0.5, 1: the fill ends at `visible.minX + visible.width × volume`, within 0.5 pt) and `theVolumeViewMasksItsEnds` (the mask on a real `MaskedVolumeView` is x 14, width 300, height 7, centered). Run alone: 8/8 PASS, 0 warnings.

| Command (second volume fix) | Result |
|---|---|
| `scripts/test.sh` (simulators shut down), 21:13–21:40 UTC | **FAILED**, exit 65: package 503 / 68 passed; app `total=51 passed=42 failed=1 skipped=8`. `FinMusicUITests/testCrashReportConsentAndDiagnosticsExport` failed at line 909: the "Saved Reports" row (`crashReportCount`) didn't appear within 10 s after turning on Save Crash Reports. The code under test (Settings › Privacy & Diagnostics) wasn't changed this phase; the run was slow (27 min) |
| `scripts/build.sh`, 21:40 UTC | PASS, 0 warnings |
| `xcodebuild test … -collect-test-diagnostics never -only-testing:FinMusicUITests/FinMusicUITests/testCrashReportConsentAndDiagnosticsExport -test-iterations 3` | **PASS**, 3 of 3. Read as a one-off timing failure (new flaky case, **T2**); not changed |
| `scripts/test.sh` rerun, 21:45 UTC | **FAILED**, exit 1, in the package: `aSongThatPlayedIsNotReopenedWhenTheNetworkChanges` (`PlaybackCoordinatorTests.swift:457`, `h.engine.items.first?.id == opened`). No package code was changed this phase. Run alone: **3 of 20 failed** |

- **T3 (flaky Phase 09 package test), cause:** the harness's stall timeout is 30 ms, and this test waits 30 ms after reporting `.waiting`. When the stall watch fired first, it treated the song as stalled and cleared the engine's items. That reads as a reopen, but it's not one caused by the network change. A test-only race: in the app the stall timeout is 20 s. **User decision (asked with options):** **"Fix the test now"**. **Fix (test only):** this test uses a harness with a 10 s stall timeout. **Evidence:** 50 of 50 runs pass. Mutation check: with `!playedSinceLoad` removed from `networkBecameAvailable()`, the test fails on both expectations (requests and items); the source was then restored with `git checkout` (`git diff` clean).

| Command (final code: second volume fix + T3 test fix) | Result |
|---|---|
| `scripts/test.sh` (simulators shut down), 21:50–22:07 UTC | **PASS**, exit 0. Package **503 / 68**; app `Result: Passed total=51 passed=43 failed=0 skipped=8` |
| `scripts/build.sh`, 22:07 UTC | **PASS**, exit 0, 0 warnings |
| iPhone build (same command as above), 22:07 UTC | **PASS**, exit 0, 0 warnings; `codesign --verify --deep --strict` OK; the binary contains `MaskedVolumeView` and no `SystemVolumeBar`; **installed** with `devicectl device install app` |

### Phase 10 re-check R1b (given 2026-10-27; the second volume fix is installed)

- **R1b (P2 / F10-1, second fix).** Repeat R1 parts 1–4. Part 4 matters most: force-quit, reopen (saved song paused), open Now Playing, press the volume buttons **without playing** → the bar follows. Also: at 0 the bar is completely empty; the bar has rounded ends and is as wide as the progress bar; dragging still works across its whole width.
  - *Failure:* a stub at 0, the bar clipped (top/bottom cut off, or not vertically centered), square ends, or no movement while paused.


### Planning session — roadmap 2 (2026-10-27)

- **Baseline (read-only):** `git status`: only the user's untracked `AGENTS.md`. HEAD `679eecf` = `phase-09-approved`. `xcodebuild -version`: Xcode 27.1 (27A9275). `xcrun devicectl list devices`: iPhone 15 Pro "Crazynuget" `00008130-0010488810EB8D3A` available (paired); simulators iOS 27.0/27.1 shut down (and a watchOS 27.0 runtime). Free-team profiles expire 2026-11-02.
- `scripts/test.sh` (simulators shut down), 17:59–18:14 UTC: **PASS**, exit 0. Package **503 tests / 68 suites**; app `Result: Passed total=48 passed=40 failed=0 skipped=8`. Same as `docs/HANDOFF.md` § 4; T1 didn't fail. PosterBoard reports: 53 (none new).
- **CarPlay first check** (Apple pages read 2026-10-27; full research is Phase 14): the audio entitlement is `com.apple.developer.carplay-audio` (iOS 14+). It is requested at developer.apple.com/carplay, under the CarPlay Entitlement Addendum, and granted as a managed capability on the App ID (Certificates, Identifiers & Profiles; Account Holder). Apple says those portal features need a paid Developer Program membership, and that the CarPlay Simulator can't show the app without the entitlement. So CarPlay can't be built or tested on the free team. **Not verified:** whether the request form accepts a free account. Sources: developer.apple.com/documentation/carplay/requesting-carplay-entitlements, /documentation/carplay/using-the-carplay-simulator, the CarPlay Developer Guide PDF (October 2026, dated 2026-10-13), /help/account/reference/provisioning-with-managed-capabilities, /support/compare-memberships.
- **User decisions (asked with options):**

  | Question | Choice |
  |---|---|
  | Non-feature items | Device verification, engineering follow-ups, CarPlay research, public-release research (all four) |
  | New features | **Advanced search** only (not Watch app, EQ/crossfade) |
  | Order | **Verify first:** device checks → follow-ups → research → features |
  | Device-check size | **Split by area** (three phases) |
  | Proposed 10–16 list | **"Approve as listed"** |
  | Advanced search contents | Typo-tolerant matching, search lyrics/more fields, search-history upgrades (**not** filters) |

- **Roadmap 2:** 10 device checks A (playback, offline, downloads), 11 device checks B (personal data, playlists), 12 device checks C (visuals, lyrics, accessibility, diagnostics, optional fresh install), 13 engineering follow-ups, 14 CarPlay research, 15 public-release research, 16 advanced search. F3 (= Phase 05 A4) and F4 (= A7) go to Phase 10, and F06-4b goes to Phase 11.
- **Files:** `phases/10-…` to `phases/16-…` (new), `docs/ROADMAP.md`, `docs/PRODUCT_REQUIREMENTS.md` (the advanced search decision; the CarPlay note), this file, `docs/HANDOFF.md`. No code, project or configuration change.


## Phase 13 iPhone checklist (given 2026-10-28; the final Phase 13 build must be installed first)

Report each part as PASS or FAIL, with what you saw. Nothing here changes the server, except your own playlist edits in Part A, on a playlist you make for testing.

### Part A — P11-1: Library › Playlists follows your edits (test playlist only)
1. On Wi-Fi, in FinMusic, create a playlist named **"P13 test"** (Library › Playlists › New Playlist, or a song's `…` › Add to Playlist › New Playlist). **Expected:** it appears in Library › Playlists after the server has created it (about a second).
2. Add 3 songs to it from their `…` menus. After each add, go back to Library › Playlists. **Expected:** the count under "P13 test" is already right (1, 2, 3) within about ¼ s, without a pull to refresh.
3. Open "P13 test", remove 1 song, rename the playlist to "P13 test 2", and go back to the list. **Expected:** the new name and count 2 show at once.
4. Turn on Airplane Mode. Add 1 song and rename the playlist to "P13 test 3". **Expected:** Library › Playlists shows "P13 test 3" with 3 songs at once, while offline.
5. Turn Airplane Mode off and wait about 30 s. **Expected:** the list stays "P13 test 3" with 3 songs (the server caught up). In Jellyfin's web page the playlist has the same name and songs. You may delete the playlist afterwards, in Jellyfin or in FinMusic.

### Part B — Downloads still behave normally (after the T1 fix)
6. On Wi-Fi, download one album you haven't downloaded yet. **Expected:** the Downloads tab shows it queued, then in progress, then done. Every song gets its downloaded mark, and none goes back to "not downloaded".
7. Remove that download. **Expected:** it disappears from Downloads, and the storage numbers go down.

### Part C — MP3 listening check (headphones help)
8. The untagged MP3 album: its songs of **2:47 and 3:02** follow each other (the Phase 04 "+354 ms" pair). Streamed, play the last ~15 s of the 2:47 song into the 3:02 song. **Expected:** no audible pause or click at the change, or describe what you hear.
9. The same transition after downloading that album (Airplane Mode is fine). **Expected:** the same; tell me if it differs from step 8.
10. Another MP3 album: songs of **4:58 then 5:30**, streamed. **Expected:** no audible pause.
11. A downloaded MP3 with an encoder tag: songs of **1:59, 2:42 or 2:50** (Songs › sort by Length helps; any one is enough). Download it, play its last 10 s. **Expected:** the music isn't cut short, and the next song starts normally.
- Throughout: tell me if a song ever **doesn't start** after the previous one ends (seen twice in the automated measurements, never in normal use).

### Part D — Battery and network scenario (your choice "three 30/30/10 min parts", on the cable)
**Result:** partial. One 1-min streaming sample (P13-2, NOT VERIFIED), then the user stopped (2026-10-29); in session 3 the user chose **"Skip, record limits"**, so steps 12–19 are NOT VERIFIED.
The iPhone stays on the cable, so it charges, and battery % isn't measured. Claude records Activity Monitor over the cable (it works with the screen locked) and reads only FinMusic's rows, then deletes the trace.
- **Before:** iPhone unlocked and on the cable, Low Power Mode off, Smart Cache on (2 GB, Wi-Fi only). Tell Claude "ready for part 1".
- **Part 1 — 30 min streaming on Wi-Fi, screen locked:**
  12. Start an album or playlist of over 30 min that is **not downloaded**. Reply "part 1 playing".
  13. When Claude says "recording", lock the iPhone and leave it for 30 min. Claude says when it's done.
- **Part 2 — 30 min downloaded playback in Airplane Mode, screen locked:**
  14. Turn on Airplane Mode (Wi-Fi off too). Play over 30 min of **downloaded** songs (Downloads tab). Reply "part 2 playing".
  15. When Claude says "recording", lock the iPhone and leave it for 30 min.
- **Part 3 — Smart Cache fill, about 10 min:**
  16. Turn Airplane Mode off (Wi-Fi on). Pause the music. In Downloads › Storage, read **"Smart Cache X of 2 GB"** and tell Claude X. If X is over 1 GB: Settings › Smart Cache Size › **1 GB**. This removes cached copies of your least-played songs **on the iPhone only**, never your downloads. Reply "part 3 ready". If X is 1 GB or less, tell Claude, and you'll pick another way together.
  17. When Claude says "recording", set Smart Cache Size back to **2 GB**, lock the iPhone, and leave it for 10 min.
- **After:**
  18. Settings › Battery › Last 24 Hours › FinMusic: tell Claude its % and its "Screen Active" and "Background" minutes.
  19. Claude copies `PlaybackLog.txt` over the cable for the request counts (`docs/DEVICE_TEST_GUIDE.md` § 2), reads only counts, and deletes the copy.

## Phase 12 consolidated iPhone checklist (given 2026-10-27)

**Setup.**
- Claude installs today's build on the iPhone over the cable (an update: your library, downloads, history and queue stay).
- Open FinMusic **from the Home Screen** (not from Xcode), on home Wi-Fi, signed in. Keep at least one album downloaded.
- iOS's Reduce Motion is on for you: leave it as it is unless a step says otherwise.
- Leave Settings › Lyrics › "Find Missing Lyrics on LRCLIB" **off** (no LRCLIB lookups in this phase).
- Nothing here writes to Jellyfin. Screenshots: crop out server addresses.
- Report by ID, e.g. "LF1 pass, M1c fail: …". "Expected" is what should happen; *Failure* lists what to report.

**Part 1 — Launch and song names**
1. **LF1 (launch states):** force-quit FinMusic, open it from the Home Screen on Wi-Fi.
   - Expected: "Loading Library…" for a moment (or your music at once), then your music, with "Updating library…" under the Library list until it says "Updated …". Settings › your server says "Connecting to …" until it's connected.
   - Then turn on Airplane Mode, force-quit, open again: your saved music shows, with no error screen. Airplane Mode off.
   - *Failure:* "No Server", "Signed Out" or "Couldn't Load Library" at any point, even briefly. Say which and for about how long (a screen recording helps).
2. **M1c (scrolling names):** play a song with a long title or many artists.
   - Expected, in the mini-player: a title or artist line that doesn't fit stays still for about **5 s**, then scrolls slowly left until its start comes round again, pauses and repeats. In Now Playing the same happens to the title and the "artist — album" line. Short lines don't move. It scrolls even with iOS's Reduce Motion on.
   - *Failure:* nothing moves (screenshot of the line), jerky movement, or text running over the heart, `…`, play/pause or Next buttons.
3. **D1 (song rows):** in Downloads, an album, a playlist and Library › Songs.
   - Expected: titles use the row's width (no "Tidepool R…" beside an empty gap); durations line up at the right edge.
   - *Failure:* a title cut short with free space beside it (screenshot).

**Part 2 — Appearance**
4. **Step 5 (appearance and accent):** Settings › Appearance › Appearance: try **Light**, **Dark**, **Automatic**.
   - Expected: each applies at once everywhere: Settings itself, Home, Library, menus (`…`), and the Add to Playlist sheet.
   - Pick an accent color other than the first (purple) one: tabs, buttons and switches take it. Force-quit, reopen: the appearance and accent are kept. Then set them back to what you like.
   - *Failure:* a screen, sheet or menu that keeps the old appearance or color, or a setting lost after reopening.
5. **Step 6 (Album Grid Size):** Settings › Appearance › Album Grid Size: Small, Medium, Large.
   - Expected: Library › Albums (also Recently Added and a genre) shows more covers per row with Small and fewer with Large.
   - *Failure:* no change, or covers cut off or overlapping.
6. **Step 7 (cover colors off):** turn off "Now Playing Uses Cover Colors", open Now Playing.
   - Expected: the plain light or dark background (following the appearance) instead of the cover's colors; all text readable. Turn it back on: the cover's colors return.
   - *Failure:* colors stay, or text that's hard to read on the plain background.

**Part 3 — Lyrics**
7. **Step 9 (synced lyrics):** play a song with synced lyrics; in Now Playing tap **Lyrics** (the quote bubble, first icon of the bottom row).
   - Expected: the current line is bright and bold and moves with the singing. Tap a later line: the song jumps there (and keeps playing, or stays paused if paused). Scroll the lyrics by hand: following stops, and resumes about 3 s after you let go.
   - *Failure:* the highlight more than about half a second off, a tap that doesn't seek, or following that never resumes.

**Part 4 — Offline note**
8. **F09-1 (final text):** turn on Airplane Mode, tap a song that **isn't downloaded**.
   - Expected: the mini-player's second line and Now Playing say exactly **"Offline · not downloaded"** (no second sentence); nothing is skipped. Turn Airplane Mode off: the song starts by itself within a few seconds.
   - *Failure:* other or longer text, a skip, or no start after Airplane Mode is off.

**Part 5 — Diagnostics (stays on the iPhone)**
9. **Phase 09 step 10 (Diagnostics export):** after playing something (steps 2, 7, 8), Settings › Privacy & Diagnostics › **Diagnostics**.
   - Expected: the text starts with "FinMusic diagnostics", then "== Playback log ==" (lines like `open …`, `player …`, `network …`), "== Crash and hang reports (N) ==" ("(none saved)" if saving is off), "== Recent app log (this run, N lines) ==".
   - Read it: no server address or IP, no server name, no user name, no long hex IDs. You'll see `<url>`, `<ip>`, `<host>`, `<id>`, `<name>`, `<path>` or REDACTED instead.
   - Then tap Share › **Save to Files** only. Don't send it to anyone or to Claude.
   - *Failure:* any address, name or ID in the text. Tell me which kind and in which section (and roughly the line's shape, e.g. "`network … <the LAN IP>`"), without the private part itself.

**Part 6 — Accessibility**
10. **Phase 09 step 11 (VoiceOver):** turn on VoiceOver (iOS Settings › Accessibility › VoiceOver). Swipe through Home, an album, the mini-player and Now Playing.
    - Expected labels: mini-player: the song, "Play"/"Pause", "Next"; its actions (swipe up/down) "Open Now Playing", "Next Song", "Previous Song". Album: "Play", "Shuffle", and the download button ("Download", or "Downloaded"). Now Playing: "Close", "Favorite" (or "Unfavorite"), "More", "Position", "Previous", "Play"/"Pause", "Next", "Lyrics", "Shuffle", AirPlay (iOS's own button), "Repeat", "Up Next". Settings: the switch reads "Save Crash Reports"; accent swatches say their color.
    - Turn VoiceOver off afterwards.
    - *Failure:* a button read as just "button", an icon name (e.g. "forward fill"), or the wrong name.
11. **Phase 09 step 12 (largest text):** iOS Settings › Accessibility › Display & Text Size › Larger Text: on, slider at the far right.
    - Expected: Home, Library, an album, Settings and Diagnostics stay usable; names wrap over several lines instead of being cut to a few letters; Play and Shuffle stack. The mini-player and Now Playing stop growing at a size that still fits (by design).
    - Set your usual size back.
    - *Failure:* text cut to a few letters, overlapping text, or a button you can't reach.

**Part 7 — Comfort and server**
12. **Step 16 (comfort on the iPhone 15 Pro):** tell me anything cramped, too small to tap, or hard to read, especially Now Playing's colored background and lyrics scrolling. *Optional:* to judge the zoom into Now Playing and the slowly drifting background, turn iOS's Reduce Motion off for a minute, then back on (with it on, Now Playing opens as a plain sheet and the background stays still, by design).
13. **Step 17 (server plugins):** in Jellyfin's web Dashboard (you, not Claude): Plugins: is **LrcLib Lyrics** installed? Libraries › your music library: is LrcLib ticked under lyric downloaders, and Cover Art Archive under album image fetchers? Has Scheduled Tasks › "Download missing lyrics" run? Tell me what you find. If it's all set, I can re-run the probe (`LiveVisualsProbeTests`): it signs in with the test account, sends only GET requests (lyrics count, image fetchers, covers) and signs out. I'll ask before running it.

**Part 8 — Optional, last: fresh install (Phase 09 step 1).** Only if you say so: it deletes FinMusic's downloads, listening history on this iPhone, saved queue and settings.
14. Long-press FinMusic › Remove App › Delete App. Tell me "deleted", and I'll install the build again (or Xcode › Product › Run). Open it from the Home Screen.
    - Expected: "No Server" with Open Settings (correct now: there's no server yet). Settings › Add Server: your LAN address with "Allow unencrypted connection" on; allow the Local Network prompt; sign in. Then the library loads ("Loading Your Library…", then your music) with no "Signed Out" or error screen on the way. Then add the Tailscale HTTPS address with Add Address.
    - *Failure:* any error screen after signing in, or a sign-in that asks twice.

## Phase 11 consolidated iPhone checklist (given 2026-10-27)

About 30–40 minutes. The original IDs are kept: Phase 06 steps **1–15** (**R5 = step 5**) and **F06-4b** (Phase 07 rounds 4/6, part of step 6 here). For each item, reply **PASS**, **FAIL** (with what you saw) or **SKIP**. "Expected" is today's behavior (UI text re-read from the code on 2026-10-27); *Failure* says what to report.

**⚠ = this step changes your Jellyfin data.** You make those changes yourself, by hand in FinMusic. Claude sends nothing to your server. Use only the test playlist you create in step 3. Everything can be undone (unfavorite, delete the test playlist); play counts can't be undone, but they are normal listening.

**Before you start**
- The new build is installed. Open FinMusic **from the Home Screen**, at home on Wi-Fi, signed in.
- Open **Jellyfin's web UI** on a computer, signed in as the **same user**, to compare.
- Note: just listening to a song past its halfway point reports it as played to Jellyfin (play count). That happens in normal use too. It's what steps 13–14 check.

### Part 1 — Favorites and the `…` menu

1. **Step 1.** Play any album song and open Now Playing. Next to the round `…` button is a heart. Tap `…`: **Go to Album, Go to Artist, Add to Playlist…, Favorite**. Tap **Go to Album**: Now Playing closes and the album opens. Open Now Playing again › `…` › **Go to Artist**: the artist's page.
   - *Failure:* nothing opens, the wrong album or artist, or Go to Artist greyed out for an artist that's in Library › Artists.
2. **Step 2 ⚠ (favorite on one song, then removed).** Tap the heart: it fills at once.
   - Expected: within a few seconds the song shows as a favorite in Jellyfin's web UI (its heart). In FinMusic, the song's row shows a small heart; Home shows **Favorite Songs**; Library › Playlists › Smart Playlists › **Favorite Songs** lists it.
   - Tap the heart again: it's no longer a favorite in Jellyfin either.
   - *Optional:* favorite a song on the web, then pull down to refresh in FinMusic: it shows as a favorite. Unfavorite it afterwards.
   - *Failure:* the web doesn't change within about 10 s, or FinMusic and the web disagree.

### Part 2 — Playlist editing (only on the test playlist)

3. **Step 3 ⚠ (creates the playlist "FinMusic Test" and adds 3 songs).** Library › Playlists › **+** (New Playlist) › name it **FinMusic Test** › Create. Long-press three songs from different albums › **Add to Playlist…** › FinMusic Test. Then add one of them again.
   - Expected: adding a song that is already there asks **"Already in "FinMusic Test"?"** ("This song is already in the playlist.") with **Add Again** / Cancel. Tap **Cancel** for now.
   - Jellyfin's web UI shows the same 3 songs in the same order.
4. **Step 4 ⚠ (reorders, removes one song, renames).** Open FinMusic Test › **Edit**. Drag the last song by its handle (≡) to the top. Swipe one song left › **Delete**. Tap Done. Then the ⋯ button (Playlist Actions) › **Rename…** › "FinMusic Test 2" › Rename.
   - Expected: refresh the web UI: the same order, the song gone, the new name.
   - *Failure:* a different order on the web, a song coming back, or another song removed.
5. **Step 5 = R5 ⚠ (duplicates: adds two copies of one song, moves one, deletes one).** Add one song that's already in the playlist a second and a third time (**Add Again**). **Edit**: drag the **last** copy to the top, then swipe the **middle** copy left › Delete › Done.
   - Expected: exactly that copy moves or goes, at once, with no error. After a few seconds, and after leaving and reopening the playlist, the list is the same. The web UI shows the same order and the same number of copies.
   - Behind the scenes, Jellyfin 12.1 gives every copy the same ID, so FinMusic removes all copies of that song and adds the others back in their places.
   - *Failure:* a copy missing or extra, a different order on the web, or "Some changes couldn't be made".
6. **Step 6 + F06-4b ⚠ (offline edits sent later: adds, removes and moves a song).** Turn on **Airplane Mode** (Wi-Fi off). In FinMusic Test 2: add a song (long-press › Add to Playlist…), then **Edit**: remove one song, move one song, **Done**.
   - Expected **F06-4b:** the changes show at once. **Under the songs:** "**3 changes saved on this iPhone. They're sent when you're back online.**" (with a crossed-out cloud). The added song has a small cloud-with-arrow mark ("Not saved to the server yet").
   - Expected **step 6:** turn Airplane Mode **off**. Within a few seconds "Saving changes to your server…" may show briefly, then the note and the marks go away. The web UI shows the same playlist.
   - *Failure:* no note in Airplane Mode, "Saving…" that stays, changes lost, applied twice, or applied to the wrong song.
7. **Step 7 ⚠ (conflict: you change the playlist on the web too).** Airplane Mode **on**. In FinMusic, remove song X from FinMusic Test 2. Then **on the web**, remove the same song X and add it back twice (the web playlist now has two copies of X).
   - Expected: Airplane Mode **off**. Above the songs, FinMusic shows **"Some changes couldn't be made"** with a reason (for example "The playlist changed on another device, so a change made here no longer fits."), "Nothing was changed on the server. The list shows the server's version.", and **Try Again** / **Discard My Changes**. The web playlist is unchanged by FinMusic.
   - Tap **Discard My Changes**: the list shows the server's version (both copies of X).
   - *Failure:* FinMusic changes the web playlist anyway, no message, or a list that doesn't match the web after Discard.
8. **Step 8 ⚠ (deletes the test playlist).** ⋯ › **Delete Playlist…** › "Delete "FinMusic Test 2"?" › **Delete Playlist**. It needs a connection: in Airplane Mode the item is greyed out.
   - Expected: it disappears in FinMusic and on the web.
   - *Optional:* if you have a public playlist that belongs to **another user**: open it. No Edit button; Rename and Delete are greyed out; the footer says "This playlist belongs to someone else; you can play it but not change it."

### Part 3 — Smart Shuffle and the saved queue (no server changes)

9. **Step 9.** Library › Songs › **Shuffle All** (shuffle icon, top right). Open Now Playing › Up Next: the header reads "Up Next" with "**Shuffled**". No two songs in a row by the same artist (unless one artist dominates your library), and albums are mixed. Do it two or three more times: a different order each time, still spread out.
10. **Step 10.** Open an album, tap a song, open Now Playing, and tap the **shuffle** button. *Changed since Phase 06:* it's the **second icon** in the bottom row, between Lyrics and AirPlay.
    - Expected: the song keeps playing, Up Next is shuffled, and the button is highlighted. Long-press a song elsewhere › **Play Next**: it's next, before the shuffled songs. Tap shuffle again: the album continues in order from the current song.
11. **Step 11.** Open a playlist › **Shuffle** (top of the list). Skip a few songs, pause, then **force-quit** FinMusic and reopen it.
    - Expected: the same song, paused, the same shuffled Up Next, and shuffle still on. Then set repeat to **All** on a small playlist and skip past its end: the next round is shuffled again, and doesn't start with the songs that just ended.
12. **Step 12 (optional).** Where iOS offers a shuffle control for the playing app (some car or accessory controls), it turns Smart Shuffle on and off. SKIP if you have none.

### Part 4 — History, Home, play reports, Smart Cache

13. **Step 13 ⚠ (play counts).** Listen to three or more songs of **one album**, each to at least half (or 4 minutes). Skip another song after a few seconds.
    - Expected on **Home:** **Recently Played** shows that album. **Heavy Rotation** shows it once 3 listens of its songs are counted. **Smart Playlists** (cards marked "Smart Playlist · On this iPhone") shows Recently Played, **Most Played** after 2 listens of one song, and **On Repeat** after 3 listens of one song within 14 days. The early-skipped song isn't in Recently Played. **Recommended for You** shows other albums by the artists you listened to.
    - A listen counts when the song ends or you move on.
14. **Step 14 ⚠ (play counts).** After a song was heard at least halfway, Jellyfin's web UI shows it as played (play count +1, last played now, where the web UI shows those). A song skipped early is **not** counted.
    - **Offline:** download one song first (long-press › Download). In Airplane Mode, listen to it past half and move on. Go online: Jellyfin counts it **once**, with the time you listened.
    - *Failure:* counted twice, a skip counted, or the offline listen never arriving.
15. **Step 15 ⚠ (one favorite, removed again at the end).** Smart Cache uses the same history. Phase 05 step 12 (two listens) already passed in Phase 10. Here, the favorite rule: **favorite** a song that isn't downloaded, listen to it **once** past half on Wi-Fi, and move on.
    - Expected: within a few seconds it appears in Downloads › Smart Cache. Unfavorite it afterwards; the cached copy may stay.
    - *Failure:* it isn't cached within a minute.

**Clean-up:** the test playlist is deleted in step 8. Unfavorite anything you favorited. If something fails, note the step number and what you saw. Screenshots help; crop any server address out first.

## Phase 10 consolidated iPhone checklist (given 2026-10-27)

About 25–30 minutes. Original IDs are kept: **P1–P3** (Phase 04 polish), **4, 9, 12, 16** (Phase 05 steps), **A1–A7** (Phase 05 round 2; **A4 = F3**, **A7 = F4**). For each item, reply **PASS**, **FAIL** (with what you saw), or **SKIP**. "Expected" is today's behavior (re-read from the code on 2026-10-27); *Failure* says what to report. Downloads only write to the iPhone; nothing in this list changes your server.

**Before you start**
- The new build is installed. **Don't open FinMusic from Xcode**: open it from the Home Screen.
- Be at home on Wi-Fi, with Tailscale installed and able to connect (needed for 16 and A6). Have an album that is **not** downloaded, a song in **Ogg** format if you have one, and a small playlist.
- Optional but useful for A4: Settings › Privacy & Diagnostics › turn on **Save Crash Reports** first (iOS reports hangs over about 250 ms; they arrive at a later launch).

### Part 1 — First launch from the Home Screen (F3)

1. **A4 (F3).** Right after opening FinMusic from the Home Screen, go to Library › Albums › an album that isn't downloaded. **Long-press a song** (the first long-press since launch). Then close the menu and tap the album's download button (arrow in a circle, top right).
   - Expected: the menu appears within about half a second; the download button changes to "Downloading n of m" at once; scrolling and tapping keep working.
   - *Failure:* the app freezes. Tell me which action (long-press or download), roughly how long (1 s? 5 s? until you closed the app?), and whether it recovered.
   - *Changed from Phase 05:* the comparison run from Xcode is now only needed **if** it hangs from the Home Screen.

### Part 2 — Downloads (on Wi-Fi)

2. **A1 (F2).** Long-press another song that isn't downloaded › **Download**. Watch its row.
   - Expected: a pulsing dotted arrow (waiting), then a small ring that fills, then a small filled arrow.
   - *Failure:* no mark until it's done, or a ring that stays empty or spins forever.
3. **4 + A1 (Ogg).** Do the same with an **Ogg** song (or download an album/playlist that contains one). The server converts it to AAC 256 kbps, and the iPhone stores it as an M4A file.
   - Expected: its ring fills too (the size is estimated), and it ends with the filled arrow. Later, played from the download, Now Playing shows **no** "Converted to AAC…" line (it plays from the iPhone).
   - *Failure:* stuck at "Downloading", an orange warning mark, or a failed entry in Downloads › Downloading (tell me the message under it).
   - SKIP if your library has no Ogg song.
4. Wait until the album from step 1 shows **"Downloaded"** (filled arrow). Also download your small **playlist** (Library › Playlists › the playlist › download button). You need both for steps 9 and 10.

### Part 3 — Now Playing polish (online, while a song plays)

5. **P1.** Open Now Playing (tap the mini-player). Drag the progress bar and let go somewhere else.
   - Expected: the bar thickens while you drag; after you let go it stays where you dropped it (no jump back and forth); the time labels match. A **tap** without dragging doesn't seek.
   - *Failure:* the bar jumps back and then forward, or a tap moves the position.
6. **P2.** Look at the volume row under the play buttons.
   - Expected: a thin bar with no visible knob, as wide as the progress bar, between a small and a large speaker icon. Dragging it changes the volume, and the iPhone's volume buttons move it.
   - *Failure:* a bar that's longer or shorter than the progress bar, a visible knob, or one that doesn't drag.
7. **P3.** Look at the top of the sheet.
   - Expected: the grabber; under it, a quiet two-line label: small gray capitals ("PLAYING FROM ALBUM", or PLAYLIST / LIBRARY / SEARCH / DOWNLOADS) over the name; a down-chevron on the left. The sheet's top corners are clearly rounder than a normal sheet (40 pt).
   - Tell me: corners **OK**, **rounder**, or **less round**? Header **OK**, or what feels off?

### Part 4 — Offline (Airplane Mode)

8. **A2 (F1).** Turn on **Airplane Mode** and make sure **Wi-Fi is off** too. Tap a song that is **not** downloaded.
   - Expected: at once, the mini-player (and Now Playing, under the title) shows **"Offline · not downloaded"**; there's no "Reconnecting… (1 of 5)"; the song stays (it is never skipped). Leave it like that and turn **Airplane Mode off** (Wi-Fi back on): **within a few seconds** the song starts by itself, from the beginning.
   - *Changed from Phase 05:* the message used to be a long sentence; it was shortened in Phase 09 (F09-1). Since Phase 09 round 3 (F09-7), the restart should take seconds, not 20 s or more.
   - *Failure:* "Reconnecting…" counting up, a message that stays after the network is back, or no start within about 15 s.
9. **9 (Airplane Mode off after offline play).** Turn **Airplane Mode on** again (Wi-Fi off). In Downloads, play the downloaded album from step 4: it plays at once, with its cover. Use Next and seek once. After about 30 s, turn **Airplane Mode off** while it plays.
   - Expected: the downloaded song keeps playing with no pause, restart, "Loading…" or message. When the network is back, a non-downloaded song you tap streams normally. Downloads still lists everything.
   - *Failure:* a hiccup, a restart, an error, or downloads that disappear or show warnings.
10. **A3 (F1, losing the network mid-song).** On Wi-Fi, play a **long** song that **isn't** downloaded. Within its first 10 seconds, turn **Airplane Mode on** (Wi-Fi off).
    - Expected: it keeps playing what's already loaded. That can last a while for a big FLAC file, because iOS loads ahead. When the loaded part runs out, the sound stops, and within about 20 s it shows **"Offline · not downloaded"** (no counting "Reconnecting…"). Turn **Airplane Mode off**: within a few seconds it continues **near where it stopped**, not from 0:00.
    - Second part: do it again, but when "Offline · not downloaded" shows, **pause**. Turn Airplane Mode off: it must **stay paused**.
    - *Failure:* it skips to another song, starts from 0:00, starts by itself after a pause, or never continues.
    - If it played to the end without the network running out, tell me (that's a SKIP, not a failure).

### Part 5 — Removing (back on Wi-Fi)

11. **A5 (R1).** Downloads › **long-press** the downloaded album › Remove Download. A confirmation "Remove Download?" appears with "The songs stay in your library, but they'll need a connection to play…". Confirm. Do the same with the playlist.
    - Expected: each leaves Downloads; the song marks go away; Storage shrinks. A song that's in both the playlist and another download (or downloaded on its own) **stays** downloaded.
    - *Failure:* no long-press menu, it doesn't leave Downloads, or a song held by another download loses its mark.

### Part 6 — Smart Cache (on Wi-Fi)

12. **12 (Smart Cache after two listens).** Settings › Downloads: **Smart Cache** on, **Smart Cache Size** 2 GB, **Smart Cache on Wi-Fi Only** on. On Wi-Fi, pick a **short** song that isn't downloaded. Play it to the end, or past its halfway point and then tap Next. Do that **twice**.
    - Expected: within a few seconds after the second listen ends (when the song finishes or you move on), it appears in Downloads › **Smart Cache**, and its row gets the filled arrow. The section footer says "…kept automatically at 256 kbps, up to 2 GB, over Wi-Fi only…".
    - *Note:* a listen counts once you've heard half the song (or 4 minutes), and it's counted when the song ends or you move on. Seeking forward doesn't count as listening. Stopping halfway through and closing the app doesn't count.
    - *Failure:* after two full listens it isn't in Smart Cache within a minute.

### Part 7 — Away from home Wi-Fi (cellular, Tailscale)

13. **A6 (R2), part 1.** Settings › tap your server: check that **Addresses** lists both the home (LAN) address and the Tailscale address. If one is missing, add it with **Add Address…** (that changes only this iPhone). Back on the Settings main screen, at home on Wi-Fi, **Connected Via** shows **Local network**.
14. **16 (cellular quality).** Settings › Audio Quality: **Cellular Streaming** is "Data Saver (AAC 128 kbps)". Make sure Tailscale is connected on the iPhone. Turn **Wi-Fi off** (cellular on).
    - **A6, part 2:** within a few seconds a banner **"Connected via Tailscale"** appears at the top for about 3 s, and Settings › **Connected Via** says Tailscale. A song that was streaming keeps playing (possibly after a short "Reconnecting…" if the stream broke), and downloads continue.
    - **16:** now **start** a non-downloaded **FLAC** song (the quality applies from the next song you start). Expected: it plays; Now Playing shows **"Converted to AAC 128 kbps by your server"** under the title.
    - *Failure:* no banner; a banner on every small change while the address stays the same; the library starting to update; or the FLAC song playing without the 128 kbps line, or not playing at all.
15. **A6, part 3.** Turn **Wi-Fi back on**. Expected: a banner "Connected via **your local network**", and Connected Via shows Local network again. A FLAC song you start now plays with **no** "Converted…" line (Wi-Fi Streaming is "Original").

### Part 8 — Song restarting mid-song (F4) — watch for it throughout

16. **A7 (F4, also P08-B1).** If a song ever **restarts while the time keeps counting** (as "Cherry Wine" did at 0:55), note:
    - the time it happened, the song, and Wi-Fi or cellular;
    - whether "Converted to AAC…" was shown;
    - whether "Reconnecting…" or "Loading…" flashed.

    Then open **Settings › Privacy & Diagnostics › Diagnostics** and look at the playback log around that time, or tell me to copy `PlaybackLog.txt` from the iPhone over the cable (it stays on this Mac, and the file has no addresses or tokens). Don't share the file anywhere else.
    - If it doesn't happen during this session: reply "A7 not seen". Optional: stream "Cherry Wine" (or any long song) on Wi-Fi past 1:30 once.

**If something goes wrong:** note the step number and what you saw. Screenshots help; crop any server address out first.

### Phase 10 round-1 re-checks (given 2026-10-27; the fixed build is installed)

- **R1 (P2 / F10-1).** Open Now Playing with a song playing.
  - Turn the volume all the way down (buttons or Control Center): the bar is **completely empty**.
  - Turn it up step by step: the fill grows from the left edge, and at full it reaches the end.
  - Drag the bar: the end of the fill stays under your finger, and the volume changes.
  - Force-quit FinMusic, open it again (the saved song is paused), open Now Playing, and press the volume buttons **without playing**: the bar follows.
  - *Failure:* any stub at 0, a fill that lags or jumps away from your finger, or a bar that doesn't move with the buttons while paused (tell me which).
- **R2 (F10-2).** Library › Songs: tap a song whose "Artist — Album" line is too long to fit, open Now Playing, and wait until that line starts scrolling (about 5 s). Tap **Next** while it scrolls. Expected: the new song's artist line shows **at once**, starting at its usual place on the left; if it's long, it waits about 5 s and then scrolls. Also try swiping the mini-player to skip.
  - *Failure:* a blank line for a moment, or text sliding in from the right.
- **Optional, A6 part 3:** away from home on cellular, then Wi-Fi back on: the banner "Connected via your local network", and Connected Via shows Local network.

