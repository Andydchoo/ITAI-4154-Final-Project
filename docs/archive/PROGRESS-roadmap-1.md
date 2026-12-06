# Archived progress log — roadmap 1: the work logs and manual validation steps of phases 01–09, word for word from `docs/PROGRESS.md`
- Moved on 2026-11-10 in Phase 24 (docs archive). Nothing after line 3 was changed. The index is in `docs/PROGRESS.md` › "Archived phase logs".
- Cut from commit `cbd8b4f392d2c84b0bd7a0a112298a7c9b58bacd`: lines 2073–2337 and 2615–4410 of `docs/PROGRESS.md` there, in that order.
### Phase 09 — `APPROVED` (2026-10-27)

#### 2026-10-26 — start and baseline

- `git status`: clean except the user's untracked `AGENTS.md`. HEAD `89cff5e` = `phase-08-approved`. Xcode not running. `xcodebuild -version`: Xcode 27.1 (27A9275). Simulators all shut down (iOS 27.0/27.1). `xcrun devicectl list devices`: iPhone 15 Pro "Crazynuget" `00008130-0010488810EB8D3A` connected.
- `scripts/test.sh` (simulators shut down), 17:17–17:30: **PASS**, exit 0. Package **477 tests / 65 suites**; app `Result: Passed total=45 passed=37 failed=0 skipped=8`. Same as the handoff. T1 didn't fail this run.
- PosterBoard reports in `~/Library/Logs/DiagnosticReports`: 53 (none new).

#### 2026-10-26 — decisions (asked with options; the user's choices)

| Question | Choice |
|---|---|
| Crash reporting | **MetricKit, opt-in, local.** Off by default. Reports are saved on the iPhone and leave it only when the user exports diagnostics. No third-party SDK, account or upload |
| Consent turned off | **Delete saved reports at once** |
| Reports produced before consent | **Only after consent**: a payload is kept only if it ends after the moment saving was turned on |
| Export contents | **Playback event log, crash/hang reports, recent app log lines** (OSLogStore, scrubbed). Not chosen: the app/device summary |
| T1 (flaky Phase 05 test) | **Leave it, keep recording** |
| P08-B1 | **Not recurred: keep `PlaybackEventLog`, close as "not reproduced, monitored"**; R7 stays in the device guide |
| Device/server matrix | **Smoke + key gaps**: Phase 09 smoke checklist, ATS matrix on the iPhone (LAN http, Tailscale https on cellular), Airplane Mode offline playback, network switching, VoiceOver and largest text. Other deferred lists stay NOT VERIFIED |
| Sign Out | **Keep local data, but say so**: Sign Out keeps the library, downloads, history and caches; the confirmation and Settings say what stays and that Remove Server deletes it |

- Evidence for MetricKit consent: Apple DTS (developer.apple.com/forums/thread/784399, iOS 18.3.1, development build run from the Home Screen) received crash diagnostics on the next launch even with both "Share With App Developers" and "Share iPhone Analytics" off. So iOS's analytics switches don't gate MetricKit; FinMusic's own setting is the consent.

#### 2026-10-27 — further decisions (asked with options)

| Question | Choice |
|---|---|
| Light-mode contrast (accessibility audit: secondary text ~3.1:1, accent ~4.1:1 on the L1 gray background) | **Darker text, keep the background**: secondary text and the standard accent darker in light mode only |
| A way to check crash-report delivery on the iPhone | **Debug-only launch argument** `-FinMusicCrashForTesting` (compiled out of Release) |

#### 2026-10-26/27 — implementation (details in `docs/ARCHITECTURE.md` › "Phase 09")

1. **Log privacy (audit fix):**
   - New `Redactor.scrub(_:personal:)` and `Redactor.describe(_:)`. They remove secrets, URLs, `.ts.net`/`.local` hosts, IPv4/IPv6, emails, 32-hex IDs, container/home paths, and personal strings (whole words).
   - The 38 `os.Logger` lines that put `String(describing: error)` in public text now use `Redactor.describe`, in both the package and the app.
   - So do the error texts kept in the database (pending playlist changes), shown in the UI (`LibraryModel` `.unavailable`) or wrapped (`LibrarySyncError.storage`).
2. **Crash reports and diagnostics:**
   - Package `Privacy/`: `CrashReportStore`, `DiagnosticsModel`, `DiagnosticsExport`, `AppLogReader`.
   - App: `FinMusic/Privacy/DiagnosticsFactory.swift` (`CrashReportSubscriber`, MetricKit, the Debug crash trigger) and `FinMusic/Views/DiagnosticsViews.swift` (Settings › Privacy & Diagnostics: Save Crash Reports, Saved Reports, Diagnostics screen with Share).
3. **Sign-out wording:**
   - The Sign Out and Remove Server confirmations say what stays and what's deleted.
   - New footer on the server screen.
4. **Backups:** the saved queue folder, the widget folder (App Group) and crash reports are excluded from backups.
5. **Privacy manifests:** `FinMusic/PrivacyInfo.xcprivacy` and `FinMusicWidget/PrivacyInfo.xcprivacy`. No tracking or collected data. The app declares UserDefaults CA92.1, file timestamps C617.1 and disk space E174.1. Both pass `plutil -lint`.
6. **Accessibility:**
   - New UI test `testAccessibilityAuditOfTheMainScreens`. The first run found 81 findings.
   - Fixed: light-mode contrast (`Palette.secondaryText` replaces `.secondary` in 44 places; deeper standard accent) and the mini-player play/pause hit area (`contentShape`).
   - The rest are triaged in ARCHITECTURE.
   - A first contrast attempt, root `.foregroundStyle(primary, secondary, tertiary)`, turned button tints black. Seen in the audit screenshots and replaced before any run was recorded.
7. **Docs:** `docs/RELEASE_NOTES.md` (draft), `docs/DEVICE_TEST_GUIDE.md`, ARCHITECTURE "Phase 09".

**New tests:**
- `DiagnosticScrubTests` (5), `DiagnosticsTests` (6), `BackupExclusionTests` (4).
- UI: `testCrashReportConsentAndDiagnosticsExport`, `testAccessibilityAuditOfTheMainScreens`.

#### 2026-10-27 — audits not needing code changes, and open items

- **P08-B1:** not recurred (user, 2026-10-26). Closed as "not reproduced, monitored". `PlaybackEventLog` stays and is now part of the diagnostics export. R7 is described in `docs/DEVICE_TEST_GUIDE.md` § 4.
- **T1:** left as is (user's choice). It didn't fail in this phase's two full runs. Still open: `aSingleSongShowsItsDownloadUntilItIsDone` can fail intermittently.
- **Performance (large library):**
  - `CANDIDATES=app scripts/benchmark.sh` (simulator iPhone 18 Pro, iOS 27.0, Release, 50,000 songs):
    - full sync 3139 ms; launch sync 13.1 ms; refresh 392 ms;
    - search p50 0.8 ms, p95 24.5 ms; page at offset 25,000: 1.7 ms;
    - longest main-actor stall 6.4 ms; memory 66 → 65 MB.
  - Phase 03 on the same simulator: 3.1 s / 14 ms / 348 ms / 6.5 ms / 2.0 ms. **No regression.**
  - On the iPhone not re-run; Phase 03: 2.3 s full sync.
  - **Found and fixed:** the benchmark's Release build had failed since Phase 04. `FinMusicTests/GaplessDeviceTests.swift` uses the Debug-only `GaplessMeter`, and is now wrapped in `#if DEBUG`.
  - Memory pressure, artwork eviction and download recovery: covered by the existing package tests (artwork LRU and limits, Smart Cache eviction, download reconciliation and retry), all passing.
  - Battery and network use: NOT measured (an Instruments Energy Log on the iPhone; optional).
- **Code signing** (iPhone build, 2026-10-27):
  - `codesign --verify --deep --strict`: OK.
  - App and widget entitlements: only `application-identifier`, `team-identifier`, `get-task-allow` (Debug) and `com.apple.security.application-groups = [group.com.AC.FinMusic]`.
  - Free-team profiles: created 2026-10-26, **expire 2026-11-02** (7 days), 1 device. After that, run from Xcode again.
  - Both bundles contain `PrivacyInfo.xcprivacy`.
  - Certificate and team names weren't printed.
- **Git note:** the new source folders are named `Privacy/` (package and app), because `.gitignore`'s `diagnostics/` rule also ignored a `Diagnostics/` source folder (case-insensitive). Found in `git status` before the final runs, renamed, and the runs repeated. The rule is unchanged.

#### 2026-10-27 — final runs → `AWAITING_USER_VALIDATION`

| Command | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --filter "DiagnosticsTests\|DiagnosticScrubTests\|BackupExclusionTests"` | PASS (15 tests) |
| `xcodebuild test … -only-testing:FinMusicUITests/FinMusicUITests/testAccessibilityAuditOfTheMainScreens -only-testing:…/testCrashReportConsentAndDiagnosticsExport` | PASS, 2/2. Audit: 0 structural issues; contrast, Dynamic Type and clipped-text findings attached and triaged (ARCHITECTURE) |
| `CANDIDATES=app scripts/benchmark.sh` (simulator, Release) | PASS (numbers above) |
| `scripts/test-live.sh` (read-only: GETs plus the sign-in/sign-out round trip; output filtered for URLs, IPs and `.ts.net` names) | **PASS**, `Test run with 15 tests in 6 suites passed`, exit 0. The server answered from the Mac this time: 12.1.0, 917 songs, second alias same `ServerId`, auth-form matrix unchanged, lyrics/artwork probes. `gaplessOnRealStreams` skipped (opt-in) |
| `scripts/test.sh` (simulators shut down; `swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=3C3D13CF-…' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), 01:50–02:05 | **PASS**, exit 0. Package **492 tests / 68 suites**; app `Result: Passed total=47 passed=39 failed=0 skipped=8` |
| `scripts/build.sh` | **PASS**, exit 0, 0 errors, 0 warnings |
| `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -allowProvisioningUpdates -resultBundlePath build/Device.xcresult -quiet` | **PASS**, 0 errors, 0 warnings. `codesign --verify` OK. Installed with `xcrun devicectl device install app` ("App installed") |

- PosterBoard reports: 53 (none new).
- Temporary diagnostics: none added. `grep` for `TEMP-DIAG`, `TempDiag` and `print(` in the sources: 0.
- **NOT VERIFIED (needs the iPhone, steps below):**
  - MetricKit delivery for this build type;
  - the ATS matrix on iOS 18.5;
  - light-mode contrast, VoiceOver and the largest text on iOS 18.5;
  - the diagnostics file on a real library;
  - widgets after the changes.
- **No Xcode GUI step was needed in Phase 09.** The privacy manifests and new files sit in synchronized folders, and `project.pbxproj` is unchanged.

#### 2026-10-27 — round 1 on the iPhone → `IN_PROGRESS` (change requests)

User's report, per step (their words in quotes):

| Step | Result |
|---|---|
| 1 Fresh install | **Skipped** ("skip 1") |
| 2 Streaming, interruption, network switch | **PASS** |
| 3 ATS on the iPhone | **Not reported** (NOT VERIFIED) |
| 4 Shuffle restore | **PASS** |
| 5 Playlists (server writes on a test playlist, done by the user in the app) | **PASS** |
| 6 Offline | **PASS**, with F09-1 and F09-2 below |
| 7 Light mode | **PASS** |
| 8 Server screen | **PASS** |
| 9 Crash reports | Started: the user said "ready for the crash test". Claude ran `xcrun devicectl device process launch --device 00008130-0010488810EB8D3A --terminate-existing com.AC.FinMusic -- -FinMusicCrashForTesting` at about 15:44 UTC ("Launched application"). The first try without `--` failed in devicectl ("Missing value for '-t <seconds>'"), and nothing launched; the guide is fixed. Right after, `devicectl device info processes` showed no FinMusic process (it crashed as intended). **The result (Saved Reports = 1 after reopening, then turning it off deletes it) is not reported yet: NOT VERIFIED** |
| 10 Diagnostics export | **Not reported** (NOT VERIFIED) |
| 11 VoiceOver | **Skipped** |
| 12 Largest text | **Skipped** |
| 13 Widgets | Works, with change requests F09-4 and F09-5 |

Change requests (not yet asked about or implemented; the next session asks the user with options first):

- **F09-1 (offline message too long):** the Now Playing "No connection. This song isn't downloaded, so it plays when you're back online." (`FinMusic/Views/Player/PlayerViews.swift:31`, `.waitingForNetwork`) is "a bit long". The user suggested: shorten it, or scroll it like the title/album/artist.
- **F09-2 (marquee speed):** title/album/artist scrolling "is a bit slow"; speed it up "just a little bit to be at a casual reading speed". Now `MarqueeText.speed = 28` points/s and `pause = 2.5 s` (`FinMusic/DesignSystem/MarqueeText.swift:16–17`).
- **F09-3 (sort Songs; new feature):** sort Library › Songs by Artist, Title, Album, and Length ("unless that would just be bloat"), ascending or descending.
- **F09-4 (widget skip buttons; new feature):** "there is no skip or previous buttons on the widgets".
- **F09-5 (widget playing-from row):** "i would still like the playlist icon to be with the playlist name" (the list icon was removed in Phase 08 round 1, W2, to give the name room). Also "maybe we can implement scrolling with the playlist/song title in the same manner for the widgets if theyre too long unless that would be bloated".

#### 2026-10-27 — round 2 (new session): baseline and the user's answers

- **State matched `docs/HANDOFF.md`:** HEAD `89cff5e` = `phase-08-approved`; Phase 09 uncommitted; the user's untracked `AGENTS.md`. Xcode 27.1 (27A9275), not running. Simulators all shut down. iPhone "Crazynuget" `00008130-0010488810EB8D3A` connected. PosterBoard reports: 53.
- `scripts/test.sh` (simulators shut down), 15:51–16:05 UTC: **PASS**, exit 0. Package **492 tests / 68 suites**; app `Result: Passed total=47 passed=39 failed=0 skipped=8`. Same as the handoff; T1 didn't fail.
- **Round-1 results the user reported now** (asked with options):

  | Step | Result |
  |---|---|
  | 9 Crash reports | **PASS**: "Saved Reports" showed 1 after reopening, and turning saving off deleted it. So MetricKit delivered a crash report for this Debug build run from the Home Screen (iOS 18.5). New request **F09-6**: "i dont like the all capitals for the delete warning as it feels stressful and scary" |
  | 3 ATS on the iPhone | **PASS** |
  | 10 Diagnostics export | **Not run** (NOT VERIFIED) |

- **Decisions (asked with options, 2026-10-27):**

  | Request | Choice |
  |---|---|
  | F09-1 offline note | **"Offline · not downloaded"**: Now Playing "Offline · not downloaded. Plays when you're back online.", mini-player "Offline · not downloaded" |
  | F09-2 marquee speed | **34 pt/s, 2 s pause** (was 28 pt/s, 2.5 s) |
  | F09-6 confirmation | **Calm, sentence case**: "Turn off crash reports?", "The 1 saved report on this iPhone will be deleted.", red "Turn off" |
  | F09-3 sort fields | **Title, Artist, Album, Length, Date Added** (the last option bundled Length and Date Added; both built), each ascending or descending |
  | F09-3 control | **Toolbar menu next to Shuffle All, remembered** across launches |
  | F09-4 which widgets | **Medium Home only**, in the user's words "lets model it after apple music's decisions that they made for their designs". Read as: small and Lock Screen keep play/pause only; the medium controls look like iOS's own media controls (plain previous / play-pause / next glyphs) |
  | F09-4/F09-5 medium layout | **Source replaces status**: the top line is the list icon + playlist name (album icon + title for an album) instead of NOW PLAYING / PAUSED; title keeps 2 lines; bottom row previous, play/pause, next, heart |
  | F09-5 long text | **"…" without shrinking**. Apple's "Animating data updates in widgets and Live Activities" (developer.apple.com, read 2026-10-27 via its JSON): widgets animate on data updates only, and "Animations in widgets and Live Activities have a maximum duration of two seconds", so no marquee |

#### 2026-10-27 — round 2: implementation (details in `docs/ARCHITECTURE.md` › "Phase 09 round 2")

- **F09-1:** `FinMusic/Views/Player/PlayerViews.swift`: shorter `note`, new `shortNote` for the mini-player.
- **F09-2:** `FinMusic/DesignSystem/MarqueeText.swift`: `speed` 34, `pause` 2 s.
- **F09-6:** `FinMusic/Views/DiagnosticsViews.swift`: the confirmation's new wording; the plural is right for 1 and more.
- **F09-3:**
  - Package: `SongOrder` and `AppPreferences.songOrder` (`Preferences.swift`), `LibraryReader.songs(offset:limit:order:)` with `orderClause`, `LibraryModel.songs(offset:limit:order:)`.
  - App: `FinMusic/Views/LibraryView.swift`: `SongListView` reads the order from `PreferencesModel` and makes a new `PagedList` for a new order; `SongSortMenu`.
  - No schema change: 50,000-song sqlite3 measurement ≈ 40 ms per deep page, off the main actor.
- **F09-4:**
  - `FinMusic/Intents/TogglePlaybackIntent.swift`: `NextSongIntent`, `PreviousSongIntent`, a shared `WidgetPlaybackHandler`.
  - `FinMusic/FinMusicApp.swift`: `WidgetFactory.connectPlaybackButtons`.
  - Package: `WidgetCommand` and `PlaybackCoordinator.perform(_:scope:)` (`Widgets/WidgetSnapshotPublisher.swift`).
  - No GUI step: the intents file was already a member of both targets, and `project.pbxproj` is unchanged.
- **F09-4/F09-5:** `FinMusicWidget/NowPlayingWidget.swift`: medium layout (source line with icon, previous/play-pause/next, heart). `minimumScaleFactor` removed. Small and Lock Screen are unchanged.
  - Checked by rendering, not guessing: a temporary hosted test (`FinMusicTests/TEMPWidgetRenderTests.swift`, generated from the real widget source by a scratchpad script, **deleted**). It rendered the medium view at 306 × 126 pt, large through AX1, with short/long names, playing, paused, last played and no source. Everything stays inside; long text ends in "…"; a long title gets 1 line instead of 2 when there isn't room (as in Phase 08). `grep TEMP-DIAG`: 0.
- **New tests:**
  - Package (+7): `songsSortByEachFieldInBothDirections`, `pagingInAnotherOrderCoversEverySongOnce` (`LibraryStoreTests`), `songOrderIsRememberedAndFallsBackToTitle` (`PreferencesTests`), `nextAndPreviousFromAWidgetActOnTheRestoredQueue`, `previousFromAWidgetRestartsASongThatIsUnderway`, `nextAtTheEndOfTheQueueDoesNothing`, `aCommandWithoutAnAccountDoesNothing` (`WidgetActivationTests`).
  - UI (+1): `testSongsSortByLengthAndTheOrderIsRemembered`.
- Docs: `docs/ARCHITECTURE.md`, `docs/RELEASE_NOTES.md`, `docs/DEVICE_TEST_GUIDE.md`.

#### 2026-10-27 — round 2: runs → `AWAITING_USER_VALIDATION`

| Command | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --quiet --filter "songsSortByEachField\|pagingInAnotherOrder\|songOrderIsRemembered\|pagingCoversEvery"`, then `--filter WidgetActivationTests` | PASS (4, then 5 tests) |
| `xcodebuild test … -only-testing:FinMusicTests/TEMPWidgetRenderTests` (temporary, deleted) | Render check above |
| `xcodebuild test … -only-testing:…/testSongsSortByLengthAndTheOrderIsRemembered -only-testing:…/testAccessibilityAuditOfTheMainScreens` | 1st try: stalled after 10 min with the simulator on its home screen (the known runner stall; the simulator was left booted by the render run), stopped. After `xcrun simctl shutdown all`: audit **PASS**; sort test **FAIL** at `XCTAssertEqual(sort.value, "Length, ascending")`: a SwiftUI `Menu`'s `accessibilityValue` isn't exposed to XCUITest (value ""). The order itself was right. Removed the value and its asserts; the menu's checkmarks mark the choice. Re-run: **PASS** (1/1) |
| `scripts/test.sh` (simulators shut down; `swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=3C3D13CF-…' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), 16:29–16:44 UTC | **PASS**, exit 0. Package **499 tests / 68 suites** (+7); app `Result: Passed total=48 passed=40 failed=0 skipped=8` (+1). T1 didn't fail |
| `scripts/build.sh` | **PASS**, exit 0; `xcresulttool get build-results`: succeeded, 0 errors, 0 warnings |
| `scripts/test-live.sh` (read-only, own account, from `.env.test`; output filtered for URLs, IPs and `.ts.net` names), 16:44–16:45 UTC | **PASS**, exit 0, `Test run with 15 tests in 6 suites passed` (the server answered from the Mac) |
| `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -allowProvisioningUpdates -resultBundlePath build/Device.xcresult -quiet` | **PASS**: succeeded, 0 errors, 0 warnings. `codesign --verify --deep --strict` OK. Installed with `xcrun devicectl device install app --device 00008130-0010488810EB8D3A <DerivedData>/Debug-iphoneos/FinMusic.app` ("App installed") |

- PosterBoard reports: 53 (none new).
- Temporary diagnostics: none left (`grep` for `TEMP-DIAG`, `TempDiag`, `TEMPWidget` and `print(` in the sources: 0). `project.pbxproj` unchanged; **no Xcode GUI step**. No new untracked file this round.
- **NOT VERIFIED (needs the iPhone, round-2 re-checks below):** the widget's previous/next running in the app's process on iOS 18.5 (play/pause, the same mechanism, passed in Phase 08), the medium widget's look on iOS 18.5, the sort menu and the new texts on the device.

### Round-2 re-checks (given 2026-10-27; the build is already installed on the iPhone)

Open FinMusic from the Home Screen once first, so the widgets pick up the new build (they may say "Open FinMusic to update" until then).

- **R2-1 (F09-1):** Airplane Mode on, open FinMusic, tap a song that isn't downloaded. Mini-player: "Offline · not downloaded"; Now Playing under the title: "Offline · not downloaded. Plays when you're back online." Nothing is skipped. Airplane Mode off.
- **R2-2 (F09-2):** play a song with a long title. The title scrolls a little faster than before and waits about 2 s between scrolls. *Failure:* too fast to read, or still too slow (say which).
- **R2-3 (F09-3):** Library › Songs › the ↑↓ button next to Shuffle: pick **Artist**. Songs are grouped by artist, each artist's songs in album and track order. ↑↓ › **Descending**: artists Z–A. Try **Length** (shortest first) and **Date Added** (newest first). Force-quit, reopen, Library › Songs: still in your last order. Tap a song: it plays, and Next follows the sorted list. Set it back to what you like.
- **R2-4 (F09-4):** with music playing, the **medium** widget has ⏮ ⏯ ⏭ at the bottom and the heart on the right.
  - ⏭ goes to the next song, ⏮ goes back (or restarts the song after its first 3 s), from the Home Screen, with the app in the background.
  - Force-quit FinMusic, then tap ⏭ on the widget: the next song of your saved queue becomes current (paused, as it was).
  - The small and Lock Screen widgets are unchanged (play/pause only).
  - *Failure:* a button that does nothing, opens the app, or skips two songs.
- **R2-5 (F09-5):** play from a **playlist**: the medium widget's top line is the list icon + the playlist name (tapping it opens the playlist). From an **album**: an album icon + the album title. From Songs or Search: NOW PLAYING / PAUSED as before. A long name ends with "…" and isn't smaller than other text.
- **R2-6 (F09-6):** Settings › Privacy & Diagnostics: turn Save Crash Reports on. With 0 reports, turning it off doesn't ask. (To see the dialog you need a saved report, i.e. the crash test with Claude: then it reads "Turn off crash reports?" / "The 1 saved report on this iPhone will be deleted." / a red "Turn off".)

#### 2026-10-27 — round 2 on the iPhone (user report) → round 3

The user's words: **"f09-1 pass but when playing a song from airplane mode, then reconnecting the song takes a long time to go through its Reconecting... cycle then starts playing. f09-2 lets make it pause for around 5 seconds then it will pass. f09-3 pass, f09-4 the widget is working but when the app is force closed and i skip in the widget it will go to the next song but wont play it, f09-5 pass, fo9-6 i dont know how to get a saved report but save crash reports is on, 7 skip"**

| Re-check | Result |
|---|---|
| R2-1 F09-1 | **PASS**, with the new F09-7: after Airplane Mode off, a song stays in "Reconnecting…" for a long time before it plays |
| R2-2 F09-2 | Change: pause about **5 s**, then PASS |
| R2-3 F09-3 | **PASS** |
| R2-4 F09-4 | Works, but after a force-quit a widget skip moves to the next song **without playing it** |
| R2-5 F09-5 | **PASS** |
| R2-6 F09-6 | Not seen (needs a saved report, i.e. the crash test); Save Crash Reports is on |
| 7 (open Phase 09 steps 10–12) | **Skipped** |

- **Asked with options (2026-10-27):** widget skips → **"Always start playing"** (the in-app buttons unchanged); the crash test for F09-6 → **with the round-3 check** (Claude says when).
- **F09-7 evidence:** `xcrun devicectl device copy from --device 00008130-0010488810EB8D3A --domain-type appDataContainer --domain-identifier com.AC.FinMusic --source Library/Caches/JellyfinMusic/PlaybackLog.txt --destination <scratchpad>` (167 lines; `grep` for URLs, tokens, `ts.net` and IP:port: 0). `PlaybackLog.1.txt` doesn't exist yet (error 7000). Timeline (UTC):
  - 16:55:27 network down; 16:55:31 `load at 0.0` (waiting).
  - 16:55:42 network up, `quality aac128` (cellular first), `load at 0.0, reverify`; 16:55:45 `open … transcode … quality aac128`, `player waiting`.
  - 16:55:46 `server address changed`, `quality original`, four `network changed, status buffering`: ignored.
  - 16:56:05 `failure network … decision retry(attempt: 1, … forceTranscode: true)`; 16:56:26 attempt 2; 16:56:49 attempt 3. Each forced transcode waited 20 s.
  - 16:57:02 `player playing`: **80 s** after the network returned.
- **Round 3 changes:**
  - **F09-7** (package): `PlaybackCoordinator.networkBecameAvailable()` reopens a streamed song that was opened but never played (`playedSinceLoad`); `RecoveryPolicy` retries with `forceTranscode: false`, and the coordinator keeps only a format-forced transcode. Details: `docs/ARCHITECTURE.md` › "Phase 09 round 3".
  - **F09-4:** `PlaybackCoordinator.perform` (`Widgets/WidgetSnapshotPublisher.swift`): next/previous from a widget call `play()` when paused; next at the end of the queue still does nothing.
  - **F09-2:** `MarqueeText.pause` 5 s.
  - Tests: +4 coordinator tests and a changed policy test (F09-7; two of them checked to fail with the old code); `WidgetActivationTests` updated to expect playing.

#### 2026-10-27 — round 3: runs → `AWAITING_USER_VALIDATION`

| Command | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --quiet --filter "WidgetActivationTests\|PlaybackCoordinatorTests\|PlaybackCoreTests\|OfflinePlayback"` | PASS, 99 tests / 9 suites |
| The same filter for the two new F09-7 tests with each fix reverted by `sed` (files restored from a copy afterwards) | Both **FAIL** as expected (`aSongThatNeverStarted…`: no new client request; `aRetryFollowsTheCurrentQuality…`: still a transcode) |
| `scripts/test.sh` (simulators shut down), 17:09–17:26 UTC | **PASS**, exit 0. Package **503 tests / 68 suites** (+4); app `Result: Passed total=48 passed=40 failed=0 skipped=8`. T1 didn't fail |
| `scripts/build.sh` | **PASS**, 0 errors, 0 warnings |
| `scripts/test-live.sh` (read-only; output filtered), 17:26 UTC | **PASS**, `Test run with 15 tests in 6 suites passed` |
| `xcodebuild build … -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -allowProvisioningUpdates -resultBundlePath build/Device.xcresult -quiet` | **PASS**, 0 errors, 0 warnings; `codesign --verify --deep --strict` OK; installed with `xcrun devicectl device install app` ("App installed") |

- PosterBoard: 53. `grep TEMP-DIAG/TempDiag`: 0. `project.pbxproj` unchanged; no GUI step.
- **NOT VERIFIED (iPhone):** F09-7 reconnect time on the device; the widget skip playing after a force-quit; the 5 s pause; F09-6 dialog (needs the crash test).

### Round-3 re-checks (given 2026-10-27; the build is already installed)

- **R3-1 (F09-7):** Airplane Mode on, open FinMusic, tap a song that isn't downloaded ("Offline · not downloaded"). Turn Airplane Mode off. Expected: the song starts within a few seconds of Wi-Fi coming back, maybe after a short "Loading…"/"Reconnecting… (1 of 5)"; not a long cycle. *Failure:* more than ~15 s: note the time and keep Wi-Fi on; Claude reads `PlaybackLog.txt`.
- **R3-2 (F09-2):** a long title waits about 5 s, then scrolls.
- **R3-3 (F09-4):** force-quit FinMusic, then tap ⏭ on the medium widget: the next song **plays**. Pause in the app, then tap ⏮ on the widget: the previous song (or the same one from the start) plays.
- **R3-4 (F09-6, crash test with Claude):** Save Crash Reports is on. Leave the iPhone unlocked on Wi-Fi with FinMusic in the background and say "ready for the crash test". Claude runs `xcrun devicectl device process launch --device 00008130-0010488810EB8D3A --terminate-existing com.AC.FinMusic -- -FinMusicCrashForTesting`; FinMusic opens and closes ~3 s later. Open it from the Home Screen and wait a minute: Saved Reports = 1 (if 0, force-quit and reopen once). Turn Save Crash Reports off: "Turn off crash reports?" / "The 1 saved report on this iPhone will be deleted." / red "Turn off". Confirm: Saved Reports disappears.

#### 2026-10-27 — round 3 on the iPhone, last fix, approval → `APPROVED`

- **User report:** **"f09-7 you made the text alert for when its offline too long again but this passes, f09-2 pass, f09-4 pass, ready for the crash test"**, then (about the text) **"Offline. not fownloaded. Playswhen you're back online... is too long"**.
  - R3-1 F09-7 (reconnect after Airplane Mode): **PASS**. R3-2 F09-2 (5 s pause): **PASS**. R3-3 F09-4 (widget skip plays after a force-quit): **PASS**.
  - F09-1 again: the Now Playing note "Offline · not downloaded. Plays when you're back online." was still too long. **Fix:** `PlaybackCoordinator.Status.note` is "Offline · not downloaded" in both places; `shortNote` removed (`FinMusic/Views/Player/PlayerViews.swift`).
- **R3-4 F09-6 crash test:** `xcrun devicectl device process launch --device 00008130-0010488810EB8D3A --terminate-existing com.AC.FinMusic -- -FinMusicCrashForTesting` at 17:34:32 UTC ("Launched application"); afterwards `devicectl device info processes` showed no FinMusic process. User: **"1 was exactly as expected to happen so it passes"**: Saved Reports = 1, the calm dialog, the report deleted. **PASS.**
- **Runs after the text fix:**
  - `scripts/build.sh`: **PASS**, 0 errors, 0 warnings.
  - iPhone: the first `xcodebuild build … -destination 'platform=iOS,id=00008130-…' -allowProvisioningUpdates` failed before building (exit 70, "Timed out waiting for all destinations…": the iPhone was locked, `devicectl` showed "available (paired)"). Not retried until the user said "unlocked". Then **PASS** (0 errors, 0 warnings), `codesign --verify --deep --strict` OK, installed with `xcrun devicectl device install app` ("App installed"). `strings` of the built binary: the only "back online" text is the playlist sync message.
  - `scripts/test.sh` (simulators shut down), from 17:38 UTC: package **503 tests / 68 suites PASS**; app `Result: Passed total=48 passed=40 failed=0 skipped=8`; exit 0, 17:38–17:54 UTC. PosterBoard: 53
- **Approval (user, 2026-10-27):** **"APPROVE PHASE 09. give the handoff for a new session"**. The final F09-1 text on the iPhone wasn't separately reported before the approval.
- Approval commit "Phase 09: …" (all Phase 09 work and docs; not `AGENTS.md`) and annotated tag `phase-09-approved`. Not pushed. Phase 09 was the last phase: `docs/HANDOFF.md` holds the final completion report and an optional future-roadmap prompt instead of a next phase.

## Phase 09 manual validation steps (final smoke checklist + key gaps; given 2026-10-27)

**Setup.**
- The Phase 09 build is already installed on the iPhone (2026-10-27, `devicectl device install app`).
- Open FinMusic **from the Home Screen** on home Wi-Fi, signed in to your server.
- Steps 5 and 9 change Jellyfin data or need Claude in the session; they say so.
- "Expected" is what should happen; *Failure* lists what to report.
- Screenshots: crop out server addresses.

**Install and sign-in**
1. **Fresh install** *(optional: it deletes the downloads, history and saved queue on this iPhone; skip it and say "skip 1" if you'd rather keep them)*:
   1. Long-press FinMusic › Remove App › Delete App.
   2. Ask Claude to install again, or in Xcode do Product › Run, then open FinMusic from the Home Screen.
   3. Settings › Add Server: your LAN address. Allow the Local Network prompt. Sign in.

   Expected: the library loads ("Loading Library…", then your music), with no "No Server", "Signed Out" or error screen on the way. Add the Tailscale HTTPS address with Add Address. *Failure:* any error screen, or a sign-in that asks twice.

**Streaming, interruptions, network**

2. Play a song that **isn't downloaded**, lock the iPhone, and listen for about a minute. Then:
   - **Interruption:** start a timer or ask Siri something. Expected: the music pauses and comes back (or offers Play) afterwards.
   - **Network switch:** turn Wi-Fi off (cellular on, Tailscale connected). Expected: the music continues, maybe after a short "Reconnecting…", near the same spot. When you unlock, a banner says "Connected via Tailscale". It never skips to another song. Turn Wi-Fi back on: "Connected via your local network".

   *Failure:* a skip, silence that doesn't recover, or the song restarting while the time runs on (that's P08-B1: note the time, keep Wi-Fi on, tell Claude).
3. **ATS on the iPhone (key gap).** Settings › your server shows "Connected Via":
   - "Local network" at home on Wi-Fi;
   - "Tailscale" on cellular with the HTTPS address.

   *Optional:* Add Address › `http://<the server's 100.x Tailscale IP>:8096` with "Allow unencrypted connection" on.
   - Expected: it's refused with "iOS blocked this unencrypted connection". This matches the simulator measurement; Tailscale needs HTTPS.
   - Remove that address afterwards.
   - *Failure:* it connects (tell Claude: then the iOS 18.5 matrix differs from the simulator's).

**Queue, playlists, offline**

4. **Shuffle restore:** open a playlist › Shuffle, skip two songs, pause, force-quit FinMusic, open it again. Expected: the same song, paused, at the same spot; Now Playing › Up Next says "Shuffled" with the same order.
5. **Playlists** *(changes Jellyfin data: use a test playlist)*:
   1. Library › Playlists › **+** › "FinMusic Test".
   2. Add three songs (long-press › Add to Playlist…).
   3. Edit: move one, delete one, Done.
   4. ⋯ › Rename. Check Jellyfin's web UI: same songs, order and name.
   5. Then ⋯ › Delete Playlist.

   *Failure:* a different order on the web, or a song back or missing.
6. **Offline:** keep one album downloaded. Turn on Airplane Mode (Wi-Fi off), force-quit, open FinMusic.
   - Expected: the downloaded album plays with its cover, also on the Lock Screen; Next and seeking work.
   - Tap a song that isn't downloaded: "No connection. This song isn't downloaded…", and nothing is skipped.
   - Airplane Mode off afterwards.

**Settings, look, accessibility**

7. **Light mode** (Settings › Appearance › Light): artist names, "Updated …" and notes are a darker gray than before. The purple (Play/Shuffle, artist links, the Settings and download buttons) is a little deeper. Everything is easy to read. Switch back to your usual appearance. *Failure:* anything hard to read, or a button that lost its color.
8. **Server screen:** Settings › your server. The footer under Sign Out / Remove Server says what Sign Out keeps. Tap **Sign Out**: the message says the library, downloads and history stay on this iPhone. Tap **Cancel**. (Remove Server's message lists what it deletes; don't confirm it.)
9. **Crash reports** *(needs Claude in the session)*:
   1. Settings › **Privacy & Diagnostics**: "Save Crash Reports" is **off**. Read the note under it. Turn it on: "Saved Reports 0" appears.
   2. Tell Claude "ready for the crash test" and leave the iPhone unlocked on Wi-Fi. Claude starts FinMusic with the Debug-only crash argument, and it closes about 3 s later.
   3. Open FinMusic from the Home Screen and wait a minute. Settings › Saved Reports = **1**. If it's still 0, force-quit and open it once more.
   4. Turn Save Crash Reports off: it asks "Turn Off and Delete 1 Reports". Confirm: Saved Reports disappears.

   *Failure:* still 0 after two launches (then MetricKit doesn't deliver for this build type: tell Claude), or a report left after turning it off.
10. **Export diagnostics:** Settings › Privacy & Diagnostics › **Diagnostics**.
    - Expected: a file with "== Playback log ==" (lines from step 2: `open …`, `player …`, `network …`), "== Crash and hang reports ==" (the step 9 report, if you ran 10 before turning saving off), and "== Recent app log ==".
    - Read it: no server address or IP, no server name, no user name, no long hex IDs. You see `<url>`, `<ip>`, `<name>`, `<id>` instead.
    - Tap Share › Save to Files (don't send it to anyone).
    - *Failure:* any address, name or ID in the text (screenshot it and crop the private part).
11. **VoiceOver** (Settings › Accessibility › VoiceOver, or triple-click the side button if set up):
    - Swipe through Home, an album, the mini-player and Now Playing. Every button says what it does: Play, Shuffle, Next Song, Pause, More, Lyrics, Repeat, Up Next.
    - The mini-player offers the actions "Next Song" and "Previous Song" (swipe up/down).
    - The Settings switch reads "Save Crash Reports".
    - *Failure:* an unlabeled button ("button", or an icon name).
12. **Largest text** (Accessibility › Display & Text Size › Larger Text, slider at the far right):
    - Home, Library, an album, Settings and Diagnostics stay usable. Names wrap instead of being cut to a few letters.
    - The mini-player and Now Playing stop growing at a size that still fits (by design).
    - Set your usual size back.
13. **Widgets:** with a song playing, the Home Screen and Lock Screen widgets show it. The widget's play/pause button pauses and plays. Swipe FinMusic away in the app switcher: within a minute or two the widget says PAUSED.

**Still deferred from earlier phases** (NOT VERIFIED; report by number if you run any):
- Phase 07: round-6 M1c, LF1, F06-4b, D1, steps 5–7, 9, 16, 17.
- Phase 06: R5 and steps 1–15.
- Phase 05: A1–A7 and steps 4, 9, 12, 16.
- Phase 04: P1–P3.
- F3/F4 (waiting for details).

## Phase 08 work log (`APPROVED` 2026-10-26)

#### 2026-10-26 — R6 and approval → `APPROVED`

- **R6 PASS:** the user streamed a song for 20+ seconds ("no jump recorded").
  - Claude copied the log: `xcrun devicectl device copy from --device 00008130-0010488810EB8D3A --domain-type appDataContainer --domain-identifier com.AC.FinMusic --source Library/Caches/JellyfinMusic/PlaybackLog.txt --destination <scratchpad>`.
  - 6 lines, 393 bytes: `load at 0.0`, `open C349DE57 direct at 0.0 quality original`, `player waiting/playing`, and two `access entry` lines (requests 1, 3.2 MB / 29.6 MB).
  - `grep` for `http`, `token`, `authorization`, `mediabrowser`, `ts.net`, IPv4 addresses and 32-hex IDs: 0 matches.
  - Timestamps are **UTC** without a zone suffix (21:13 = 17:13 EDT).
- **Approval (user, 2026-10-26):** **"r6 song streamed for 20+ seconds. no jump recorded. APPROVE PHASE 08 and handoff to new session"**.
- **Open at approval (carried into Phase 09):**
  - **P08-B1:** a streamed (transcoded) song restarted its audio mid-song while the time ran on. Not reproduced in four device tests; the cause is unknown. Diagnose from `PlaybackLog.txt` when it recurs (R7).
  - **T1:** `aSingleSongShowsItsDownloadUntilItIsDone` (Phase 05) fails intermittently, 4 of 23 isolated runs.
  - `scripts/test-live.sh`: NOT VERIFIED in Phase 08 (server unreachable from the Mac).
  - Steps NOT VERIFIED from earlier phases: the deferred lists below.
- Commit "Phase 08: …" (all Phase 08 work and docs; not `AGENTS.md`) and annotated tag `phase-08-approved`. Not pushed.

### Phase 08 history (implementation and rounds 1–2)

The user's instruction for this phase (2026-10-26): decide clarification questions without asking, record each one below (question, options, decision, reason), and list them in the final reply for feedback. Hard rules stay: Xcode GUI steps are the user's; the iOS 18 Control Center control needs approval (not built); live tests are read-only.

#### 2026-10-26 — iPhone validation, round 1 (user report) → back to `IN_PROGRESS`, session handed off

The user's words: **"when you have questions, you can ask me from now on. the automatic decision making was just a temporary thing. 1 pass, 2 pass, 3 pass, 4 pass, 5 pass, 6 pass, 7 pass, 8 pass, 9 pass, 10 it did not update to "Last Played" but stayed as Now Playing until i reopened the app and then it changed to PAUSED for the medium widget and small widget, 12 pass, 13 and 14 skip, also for 11 the ui doesnt update for the widgets when force closing it seems until the app is reopened, 15 pass, 16 the text is a bit small. give me the handoff prompt for a new session for this."**

- **The "decide without the user" mode is over.** From now on, ask the user questions (memory saved). Q1–Q20 stand as implemented. The user gave no feedback on them, nor on the open Q17 (Control Center control) and Q19 (widget iPad destination).
- **PASS (iPhone 15 Pro, iOS 18.5):**
  - Steps 1–9: widgets added, following playback, play/pause from Home and the locked Lock Screen, and **resume after a force-quit**. So `AudioPlaybackIntent` works on iOS 18.5.
  - Steps 12 (before first unlock) and 15 (Reset Media Services).
- **SKIPPED (NOT VERIFIED):** 13 (Airplane Mode) and 14 (calls/Siri/Bluetooth/AirPlay re-check).
- **Step 10 (sign out): result unclear.** The text under "10" describes step 11's behavior. **Ask the user** whether signing out cleared the widgets.
- **W1 (steps 11 and the user's "11" remark): after a force-quit while playing, the widgets keep "NOW PLAYING" until the app is reopened.**
  - They never switched to "LAST PLAYED"; after reopening they showed "PAUSED" (correct: the app restores paused).
  - Expected by the current design (Q9): "LAST PLAYED" at the song's end + 60 s, from the timeline's second entry.
  - The user expects the widgets to reflect the stop right away.
  - Facts:
    - The app has no termination handling. `FinMusicApp` only flushes the queue on `scenePhase != .active`, and nothing writes a stopped/paused snapshot when the app is killed.
    - A force-quit stops audio. The snapshot still says playing, with `updatedAt`, `elapsed` and `duration`.
  - To investigate:
    - (a) Ask how long they waited and the song's length.
    - (b) Check on the device whether the stale entry renders. Read `WidgetSnapshot.json` from the app container (`xcrun devicectl device copy from … --domain-type appGroupDataContainer`, if available) and use Console.app with the widget's process.
    - (c) Whether `UIApplication.willTerminateNotification` arrives when a background-playing app is swiped away (Apple documents it for apps not suspended). If it does, synchronously write a paused snapshot and reload. Verify on the iPhone; don't assume.
    - (d) Ask the user what the widget should show after a force-quit ("Paused" right away vs "Last Played").
- **W2 (step 16): "the text is a bit small".** Ask which widget(s) and which text (title, artist, status label, "Playing from"). Then enlarge within WidgetKit's guidance (e.g. small: title `.headline`; medium: title `.title3`, artist `.subheadline`), and check that small/medium still fit at the default and larger text sizes.

#### 2026-10-26 — round-1 fixes (new session): baseline and the user's answers

- **State matched `docs/HANDOFF.md`:**
  - HEAD `749ffb5` = `phase-07-approved`; Phase 08 uncommitted; the user's untracked `AGENTS.md`.
  - Xcode 27.1 (27A9275), not running.
  - Simulator iPhone 18 Pro `3C3D13CF-…` was booted, so the run below started with `xcrun simctl shutdown all`.
  - iPhone "Crazynuget" `connected`.
  - PosterBoard reports: 53 (none new).
- `scripts/test.sh` (simulators shut down), started 15:02: package **472 tests / 64 suites PASS** (13.8 s). App: see the next entry.
- **Device finding: devicectl can't read the snapshot where it was.** `xcrun devicectl device copy from --device 00008130-0010488810EB8D3A --domain-type appGroupDataContainer --domain-identifier group.com.AC.FinMusic --source Widget/WidgetSnapshot.json --destination <scratchpad>` failed:
  - Error 7000: "Access restricted: '…/Shared/AppGroup/<UUID>/Widget/WidgetSnapshot.json' is outside the allowed container directories (Library, Documents, tmp)".
  - `devicectl device info files` on that domain lists only `Library` and `Library/Caches`.
- **The user's answers (asked with options, 2026-10-26):**

  | Question | Answer | Consequence |
  |---|---|---|
  | Step 10: did signing out clear the widgets? | "Didn't test it" | Step 10 stays in the re-checks, NOT VERIFIED |
  | W1: how long did you wait after the force-quit? | **"Shorter than that"**: reopened before the song's end + 60 s | So "LAST PLAYED" was not yet due. The timeline's stale entry wasn't shown to be broken; it was never reached |
  | W1: what should the widgets show right after a force-quit while playing? | **"'Paused' at once"** | Write a paused snapshot when iOS reports termination. "Last Played" after the song's end stays as the fallback when no notification comes (crash, jetsam) |
  | W2: which text is too small? | **Small widget: title/artist; medium widget: title/artist; status / "Playing from"**; and in their own words, "artist name small" | Enlarge all of these. Lock Screen text unchanged (not named) |
  | Q17: iOS 18 Control Center control? | **"No, skip it"** | Not built |
  | Q19: remove iPad from the widget target (GUI)? | **"Yes, give me the steps"** | GUI steps for the user (below) |
  | Move the snapshot to `<group>/Library/Application Support/Widget/` so devicectl can read it? | **"Yes, move it"** | The old `<group>/Widget/` is deleted by the app |

- `scripts/test.sh` baseline, 15:02–15:16: **PASS**, exit 0. Package 472 / 64; app `Result: Passed total=45 passed=37 failed=0 skipped=8`. Same as the handoff. PosterBoard: still 53.

#### 2026-10-26 — round-1 fixes: W1 (force-quit) and W2 (text size)

- **W1 code:**
  - `WidgetSnapshotStore`: the folder is now `<container>/Library/Application Support/Widget` (`containerPath`), and `removeOldFolder(in:)` deletes the old `<container>/Widget`. `WidgetFactory` calls it at launch.
  - `WidgetSnapshotPublisher.appWillTerminate(_:)`: synchronously writes the current song as paused at the current position, using only a thumbnail already on disk (nothing fetched), then reloads. It sets `isTerminating`, so a write already queued or arriving later is dropped.
  - `PlaybackSystem.observeTermination()`: `UIApplication.willTerminateNotification` (main queue) → `appWillTerminate(coordinator.widgetState)`.
  - Known small race, accepted: a background write already past its check when the notification arrives could land after the paused one. The process ends within moments, and the fallback is "Last Played".
  - The reopened app restores the position saved last (every 10 s while playing), so it can be up to 10 s before the widget's paused position. The app rewrites the snapshot on reopen.
- **W1 tests** (`WidgetTests.swift`, +3):
  - `theFolderIsInTheContainersLibraryAndTheOldOneIsRemoved`
  - `terminationWritesThePausedSongAtOnceAndNothingAfter`: the write happens before the call returns, keeps the thumbnail, gives a paused (not stale) widget content an hour later, and no write follows. Checked that it **fails** with the `isTerminating` guard removed: 2 issues; guard restored.
  - `terminationWhilePausedOrWithoutACoverOnDisk`
  - `swift test --package-path Packages/JellyfinMusicCore --quiet --filter "Widget|Deep links"`: PASS, 26 tests / 5 suites.
- **W1 on the iPhone** (build installed with `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -allowProvisioningUpdates -resultBundlePath build/Device.xcresult -quiet` (exit 0), then `xcrun devicectl device install app --device 00008130-0010488810EB8D3A <DerivedData>/Debug-iphoneos/FinMusic.app`):
  - What the user did: played a song (4:23), went to the Home Screen, swiped FinMusic away about 10 s in.
  - What the user saw: within ~10 s the widgets still said **NOW PLAYING**; a minute or two later (FinMusic not reopened) they said **PAUSED**.
  - **Read from the device:** `xcrun devicectl device copy from --device 00008130-0010488810EB8D3A --domain-type appGroupDataContainer --domain-identifier group.com.AC.FinMusic --source "Library/Application Support/Widget/WidgetSnapshot.json" --destination <scratchpad>`. It returned `updatedAt 2026-10-26T19:23:40Z`, `isPlaying false`, `elapsed 11.5`, `duration 263.2`, with a thumbnail. `devicectl device info files`: `Library/Application Support/Widget/` holds the snapshot and one `Artwork-…jpg`; the old `Widget/` folder is gone.
  - **Conclusions:**
    - `willTerminateNotification` **does arrive** when a background-playing app is swiped away (iOS 18.5), and the paused snapshot was written at the swipe.
    - The widget's re-read came a minute or two later. That was still before the timeline's stale entry (end + 60 s ≈ 19:28:50), so it came from the app's reload request, honored late by WidgetKit. The app is no longer the Now Playing app at that point, so the reload is budgeted. There's no API to force it, so it is documented, not worked around.
    - Round 1's "never turned LAST PLAYED": the user reopened the app before the song's end + 60 s, so the stale entry wasn't due. Not a rendering bug.
- **W2** (`FinMusicWidget/NowPlayingWidget.swift`):
  - Text: status `.caption2` → `.caption`; artist `.caption` → `.subheadline`; small title `.subheadline` → `.headline`; medium title `.headline` → `.title3` semibold.
  - Small: cover 56 → 48 pt. Medium: cover 120 → 104 pt, column spacing 6 → 2.
  - The user's follow-up on the first device build: "The text looks good but the playlist container is a bit too large so it barely has space to show text … it shows the icon, then 0.1 fl…". Fix: the "Playing from" label drops its list icon. The name (`.footnote`, may shrink to 85 %) gets all the room between the play button and the heart, whose frame went 32 → 28 pt wide.
  - Dynamic Type capped at `.xxLarge` (`widgetTextSizes`) on both sizes and the message views.
  - **Checked by rendering, not guessing:**
    - A temporary hosted test (`FinMusicTests/TEMPWidgetRenderTests.swift`, generated from the real widget sources by a scratchpad script, **deleted**) rendered small and medium with `ImageRenderer` at iPhone 15 Pro sizes (158 × 158 / 338 × 158 pt, 16 pt margins). It covered short/long titles, playing/paused, and large, xLarge, xxLarge, xxxLarge and accessibility1.
    - Before: the small widget's text already ran out of the content area at xxxLarge/accessibility1.
    - After: everything stays inside at every size. At the default size the medium widget shows "0.1 flaws and all." in full.
    - `grep TEMP-DIAG`: 0.
- **Q17:** not built (user). **Q19:** GUI steps below, for the user.

#### 2026-10-26 — round-1 fixes: runs → `AWAITING_USER_VALIDATION`

| Command | Result |
|---|---|
| `scripts/test.sh` (simulators shut down first), 15:28–15:42 | **PASS**, exit 0: package **475 tests / 64 suites** (+3); app `Result: Passed total=45 passed=37 failed=0 skipped=8`. PosterBoard: still 53 |
| `scripts/build.sh` | **PASS**, exit 0, 0 warnings, 0 errors |
| `scripts/test-live.sh` (read-only, own account, from `.env.test`), 15:43–15:47 | **FAIL (environment): the server didn't answer from the Mac.** 14 issues in 6 suites / 15 tests, all `ConnectionError.offline` or `.timedOut`, including the unauthenticated public-info test. No request got an answer, so nothing was read or written. Not retried (user rule). Live tests don't touch Phase 08 code. **NOT VERIFIED this phase** |
| `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -allowProvisioningUpdates -resultBundlePath build/Device.xcresult -quiet` | **PASS**: `xcresulttool get build-results` says `succeeded`, 0 errors, 0 warnings. Installed with `xcrun devicectl device install app` ("App installed") |

No temporary diagnostics remain (`grep TEMP-DIAG`: 0; the render test file is deleted).

#### Xcode GUI step for Q19 (user) — GIVEN 2026-10-26, waiting for "done"

The widget target has `TARGETED_DEVICE_FAMILY = 1,2`, `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = YES` and `SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD = YES`. The app has `1`, `NO`, `NO` (`-showBuildSettings`).

1. Open `FinMusic.xcodeproj` in Xcode.
2. Project navigator › blue **FinMusic** project › TARGETS › **FinMusicWidgetExtension** › **General**.
3. **Supported Destinations**: select **iPad** › **−**. Same for **Mac (Designed for iPad)** and **Apple Vision (Designed for iPad)** if listed. Only **iPhone** stays.
4. Product › Build (⌘B) with "Crazynuget" selected; copy any red error word for word.
5. Quit Xcode, reply "done". Claude then checks `-showBuildSettings` (expect `TARGETED_DEVICE_FAMILY = 1`) and rebuilds.

**Result:** the user did it; they didn't say "done", but R5 passed. `xcodebuild -project FinMusic.xcodeproj -target FinMusicWidgetExtension -showBuildSettings` now gives `TARGETED_DEVICE_FAMILY = 1`, `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO`, `SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD = NO`, the same as the app. **Q19 DONE.**

#### 2026-10-26 — iPhone validation, round 2 (user report) and P08-B1

The user's words: **"r1 pass, r2 pass, r3 pass, r4 pass, r5 pass. Also there was a bug where i was listening to a song for 50 seconds, then it started playing from the start again but was still playing from the 50 second mark, after another 50 seconds it did it again at around the 1:40 mark"**.

- **PASS:** R1 (force-quit → PAUSED), R2 (text), R3 (step 10, sign out), R4 (steps 13 and 14), R5 (widgets after the Q19 change).
- **P08-B1 (new): a streamed song's audio restarted from 0:00 at ~0:50 and ~1:40 while the shown time ran on.**
  - User's answers (asked with options):
    - Yes, the audio went back while the time kept counting from 0:50.
    - Streaming; they ticked both "Wi-Fi" and "cellular".
    - Nothing visible on screen; app in the background/locked.
    - They were **moving / switching** networks.
    - "Fix it in Phase 08".
  - **Code analysis:** only a transcode (`.transcode(startSeconds:)`; cellular streams default to AAC 128) shows `startOffset + player time`. A direct or local item shows the player's own time. So a transcode was restarted mid-song with audio from 0:00. Candidates:
    - (a) the app's recovery reopened it (`load(at:)` after a failure or stall);
    - (b) AVFoundation silently re-requested the same URL (progressive ADTS, no byte ranges). Phase 04 measured that this server serves a repeated transcode session from 0:00.
    - Phase 08's own playback changes (activation wait, media-services reset) can't run periodically: reviewed diff.
  - **Device investigation, temporary diagnostics (removed):**
    - Logged loads, opens, engine states, seeks, failures, network/quality/address changes, AVFoundation access/error log entries, and the position every 10 s. Numbers only, written to the log and to `Library/Caches/FinMusicDiag.log`.
    - Live console via `DEVICECTL_CHILD_OS_ACTIVITY_DT_MODE=YES xcrun devicectl device process launch --console --terminate-existing com.AC.FinMusic`, filtered. This mirrors private log values (URLs), so only `DIAG` lines were read and hosts were stripped. The capture drops when the iPhone's Wi-Fi goes off (CoreDevice error 3, "connection was invalidated"), so the file was then copied with `devicectl device copy from --domain-type appDataContainer`.

    | Test | Delivery | Result |
    |---|---|---|
    | 1: Wi-Fi, locked, ~3 min | direct (original); the whole file (14–22 MB) buffered in the first seconds | No jump. The one go-back to 0 at 2:48 was the user's own action (confirmed) |
    | 2: cellular, ~3 min | not captured (the console dropped with Wi-Fi) | No jump |
    | 3: Wi-Fi start, then Wi-Fi off/on ×2 | direct; fully buffered, so the switches (quality aac128 ↔ original, "server address changed") didn't touch it | No jump; position continuous 0 → 150 s |
    | 4: cellular start, then Wi-Fi on/off/on | **`transcode(startSeconds: 0.0)` quality aac128** | No jump. Position continuous 0 → 180 s through 3 switches; no access-log entry mid-song (no reconnect), no failure, no reopen |

  - **Not reproduced, cause unknown.** Ruled out: clean Wi-Fi ↔ cellular switches. Not testable here: a weak, lossy Wi-Fi edge while walking away.
  - The user chose (asked with options): **"Record it, keep a log"**.
- **Permanent `PlaybackEventLog`** (package `Playback/PlaybackEventLog.swift`):
  - `<Caches>/JellyfinMusic/PlaybackLog.txt` plus `PlaybackLog.1.txt`, ≤ 100 KB each; numbers and enum values only.
  - Records opens, loads, next song, player states, seeks, failures with decisions, network/quality/address changes, and AVFoundation access/error entries and stalls with the player time.
  - Wired for the real library only (`PlaybackFactory`). Details in `docs/ARCHITECTURE.md` › "Playback event log".
  - Tests: `PlaybackEventLogTests`, 2. Covers append, timestamp and rotation (two files, both ≤ the limit), and a coordinator run (play, network failure at 50 s → recovery reopen, seek, network down, quality) whose log has those events and none of `Token`, `Authorization`, `http`, the host, `/Audio/`, server/user ID, track ID or title. PASS.
  - **If P08-B1 happens again:** note the time, keep Wi-Fi on, and ask Claude to copy `Library/Caches/JellyfinMusic/PlaybackLog.txt` (+ `.1.txt`) with devicectl. (a) shows `failure`/`load at`/`open … transcode(startSeconds: …)`; (b) shows a mid-song `access entry` without a `load`.
- The temporary diagnostics (`TempDiag.swift`, the `TEMP-DIAG` lines in `PlaybackCoordinator`/`AVQueuePlayerEngine`) are **removed**; `grep -rn "TEMP-DIAG\|TempDiag"` over the sources: 0.

#### 2026-10-26 — round-2 runs → `AWAITING_USER_VALIDATION`

| Command | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --filter PlaybackEventLogTests` | PASS, 2 tests |
| `scripts/test.sh` (simulators shut down), 16:54 | **FAIL, exit 1, package stage:** 477 tests / 65 suites, 1 issue: `aSingleSongShowsItsDownloadUntilItIsDone` (`OfflinePlaybackTests.swift:193`, "timed out: failed"). The app stage didn't run (the script stops after the package) |
| The same test alone, 23 runs (`swift test … --filter aSingleSongShowsItsDownloadUntilItIsDone`) | **Intermittent: 4 of 23 failed** (each after ~6.5 s), all at the wait for the 404 download to become `.failed`. Neither `Sources/JellyfinMusicCore/Downloads/` nor that test file changed in Phase 08 (`git diff --stat`: empty). Recorded as **T1 (Phase 05 test, flaky)**. Not fixed: outside Phase 08 without the user's approval. Plausible but unconfirmed: the attempt is handled as transient and retried after 2 s/10 s (`DownloadManager.retryDelays`), longer than the test's 5 s wait |
| `scripts/test.sh` again, 16:56–17:09 | **PASS**, exit 0: package **477 tests / 65 suites**; app `Result: Passed total=45 passed=37 failed=0 skipped=8`. PosterBoard: still 53 |
| `scripts/build.sh` | **PASS**, exit 0, 0 warnings, 0 errors |
| `xcodebuild build … -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -allowProvisioningUpdates -resultBundlePath build/Device.xcresult -quiet` | **PASS**: `succeeded`, 0 errors, 0 warnings; installed with `devicectl device install app` ("App installed") |
| `scripts/test-live.sh` | Not re-run after the event-log change: the 15:43 run failed for the environment (server unreachable from the Mac). Live tests remain **NOT VERIFIED** this phase |

#### 2026-10-26 — start and baseline

- State matched `docs/HANDOFF.md`: HEAD `749ffb5` = tag `phase-07-approved`, tree clean except the user's untracked `AGENTS.md`; Xcode 27.1 (27A9275), not running; simulators iOS 27.0/27.1 (iPhone 18 Pro `3C3D13CF-…` shut down); iPhone 15 Pro "Crazynuget" `available (paired)`; PosterBoard reports: 44 (none new).
- `scripts/test.sh` (simulators shut down first), 02:30–02:45: **PASS**, exit 0. Package **447 tests / 59 suites** (13.7 s); app `Result: Passed total=44 passed=36 failed=0 skipped=8`. No difference from the handoff.

#### 2026-10-26 — can the free personal team do this? (evidence)

- **App Groups: supported.** Apple's "Supported capabilities (iOS)" (`developer.apple.com/help/account/reference/supported-capabilities-ios`, fetched 2026-10-26, check marks read from the page's HTML): `App groups` is checked for **ADP, ADEP and "Apple Developer"**. The page defines "Apple Developer" as "Apple Account holders who have agreed to the Apple Developer Agreement … No cost is associated with this agreement and developers can't distribute apps" (the free personal team). For comparison, `Siri`, `Push notifications` and `Time Sensitive Notifications` are not checked for it. `Keychain sharing` is (not used).
- **App Intents need no capability.** Widget buttons (`Button(intent:)`) and `AudioPlaybackIntent` are App Intents, not SiriKit, so the missing Siri capability doesn't matter. The app's built `Metadata.appintents` lists `TogglePlaybackIntent` (system protocol `AudioStarting`).
- **Extension App ID:** automatic signing registers one more explicit App ID for the widget (`com.AC.FinMusic.FinMusicWidget`). Free teams have a limit on new App IDs per 7 days (community-reported, not in Apple's docs). One more is needed. Xcode's own result when the user adds the target and capability is the final evidence (pending).
- Result: **not BLOCKED.** If Xcode refuses (e.g. the group name is taken), the options are recorded under "Known risks".

#### 2026-10-26 — what Apple documents about widgets (developer.apple.com, 2026-10-26)

- "Adding interactivity to widgets and Live Activities": "By default, the system runs the app intent in the same process as the widget extension. However, if the app intent's `openAppWhenRun` property is `true`, or if the intent conforms to `AudioPlaybackIntent`, `ForegroundContinuableIntent`, `LiveActivityIntent`, or `PushToTalkTransmissionIntent`, the system performs the app intent in the app's process. When you return from the `perform()` function, the system reloads the widget's timeline." `AudioPlaybackIntent` is iOS 17+ (iOS 27.1 SDK interface), so it is available on iOS 18.
- "Keeping a widget up to date": "For a widget the user frequently views, a daily budget typically includes from 40 to 70 refreshes. This rate roughly translates to widget reloads every 15 to 60 minutes." Reloads **don't count** against the budget when "the widget's containing app is in the foreground", "has an active audio … session", "is the current Now Playing app, as reported by `MPNowPlayingInfoCenter`", or "the widget performs an app intent". So the app's reloads on every song change and play/pause are free while it's the Now Playing app. Once another app takes over Now Playing (or after a long pause), a reload can be delayed. **No real-time refresh is promised.**

#### 2026-10-26 — implementation (package and app; no GUI step needed)

- **Package, new library target `JellyfinMusicShared`** (product of the same name; no dependencies; Core depends on it and re-exports it with `@_exported import`). It is the only code the widget links: no database, networking or Keychain code.
  - `AppGroup.swift`: the group is `group.<app bundle ID>`, derived from the bundle ID (an extension drops its last component), so the widget target needs no Info.plist key; `containerURL` is nil without the entitlement.
  - `DeepLink.swift`: `finmusic://now-playing`, `//playlists`, `//favorites?scope=`, `//playlist/<id>?scope=`, `//album/<id>?scope=`. Strict parsing (only these forms, IDs of hex and dashes ≤ 64, a 32-hex scope, no user/port/fragment/extra query). `WidgetScopeID` = first 16 bytes of SHA-256 over the normalized server and user IDs. `resolve(signedIn:)` → open / other account / signed out. Links only navigate.
  - `WidgetSnapshot.swift`: schema version 1, `updatedAt`, scope ID, now playing (title, artist, album, play state, position at `updatedAt`, length, thumbnail name, "Playing from" name + link). `differsMeaningfully(from:)`: written time and normal progress don't count; a seek (> 2 s), song, play/pause, artwork or account change do.
  - `WidgetSnapshotStore.swift`: `<App Group>/Widget/WidgetSnapshot.json` + `Artwork-<16 hex>.jpg`; atomic writes with `completeUntilFirstUserAuthentication`; thumbnail first, snapshot next, old thumbnails removed last; reads give snapshot / missing / unreadable / incompatible(version), and a different schema version is recognized from the version field alone.
  - `WidgetContent.swift`: what a widget shows at a date (`notSetUp`, `locked`, `needsUpdate`, `nothingPlaying`, track playing/paused/last played) and its timeline (now + the moment the song turns stale; policy `.never`).
- **Package, Core:** `Widgets/WidgetSnapshotPublisher.swift` (`@MainActor`): mapping from the coordinator (`WidgetPlaybackState`, `WidgetSnapshot.init(_:artwork:at:)`), the 300 px JPEG thumbnail (`WidgetArtwork`, re-encoded so no file metadata is kept, made once per cover, a failed cover retried on a new connection), change-only writes coalesced and done `@concurrent`, then the reload closure; `flush()`.
  - `PlaybackCoordinator.activate(scope:)`: a second call for the same account now waits for the saved queue (`restoring` task). The widget's button can launch the app while the UI activates too; before, the second caller found an empty queue and play did nothing.
  - `PlaybackCoordinator.mediaServicesWereReset()` + `PlayerEngine.rebuild()` (`AVQueuePlayerEngine` makes a new `AVQueuePlayer`): see the re-check below.
- **App:**
  - `FinMusic/Intents/TogglePlaybackIntent.swift` (new): `AudioPlaybackIntent`, `isDiscoverable = false`, `authenticationPolicy = .alwaysAllowed`. Its `perform()` calls a handler the app sets at launch. It needs widget target membership (GUI step).
  - `FinMusicApp.swift`: `WidgetFactory` (publisher on the App Group store, reloads `WidgetKinds.all` with `WidgetCenter.shared.reloadTimelines(ofKind:)`); the intent handler activates the library's scope (waits for the saved queue), toggles, and waits for the snapshot write before returning.
  - `Playback/PlaybackSystem.swift`: publishes on every Now Playing change (song, play state, seek, account), not on time updates; media-services reset → `coordinator.mediaServicesWereReset()`.
  - `DesignSystem/ArtworkViews.swift`: `ArtworkStore.data(for:size:)` (pinned → disk cache → server; 360 px source).
  - `Views/RootView.swift`: `onOpenURL` → `DeepLink`, scope checked against the signed-in account (alert "From Another Server" / "Not Signed In"); Now Playing waits for the saved queue at a cold launch; playlists/favorites/playlist/album open on the Library tab. `Views/LibraryView.swift` + `Views/Playlists/PlaylistViews.swift`: `PlaylistRoute` (find by ID in the saved library, or "Playlist Not Found").
  - `Config/FinMusic-Info.plist`: `CFBundleURLTypes` with scheme `finmusic` (checked in the built Info.plist).
- **Widget extension sources** (drafted, waiting for the target): `FinMusicWidgetBundle.swift`, `SnapshotProvider.swift` (`nonisolated` `TimelineProvider`, reads only the App Group folder), `NowPlayingWidget.swift` (small, medium), `LockScreenWidget.swift` (circular play/pause, rectangular, inline). Type-checked with `swiftc -typecheck` for `arm64-apple-ios18.0-simulator`, Swift 6, default isolation MainActor and nonisolated, against `JellyfinMusicShared` built with `xcodebuild -scheme JellyfinMusicShared -destination 'generic/platform=iOS Simulator'`: 0 errors, 0 warnings.
- **Tests** (package): `WidgetTests.swift`, 5 suites / 23 tests: store (round trip, schema mismatch incl. a different shape, damaged file, no temp files and old thumbnails left, hashed names only, App Group IDs), deep links (round trips, 19 refused forms, scope resolution, opaque scope ID), timeline (playing → stale after the end + 60 s, unknown length 15 min, paused for a day, placeholders), publisher (mapping, meaningful changes, writes and reloads only on changes, bursts coalesced, thumbnail JPEG 300 px < 50 KB made once and found after a relaunch, failed cover retried on a new connection, **no token, `Authorization`, server address, `http(s):`, raw server/user ID in the snapshot written from a real coordinator whose stream source carries `Authorization: MediaBrowser Token=…`**, server removal clears it), activation race (fails without the fix: checked). Plus `aMediaServicesResetPausesOnTheSameSongAndOpensItOnANewPlayer` (coordinator) and `aRebuiltEnginePlaysOnANewPlayer` (real `AVQueuePlayer`, muted).

#### 2026-10-26 — runs before the GUI step

| Command | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --filter "aMediaServicesReset\|aRebuiltEngine\|Widget\|Deep links"` | PASS, 25 tests / 7 suites |
| Same activation test with the fix commented out | FAIL (2 issues), as expected; fix restored |
| `scripts/build.sh` | PASS, exit 0, 0 errors, 0 warnings. Built `Info.plist` has `CFBundleURLTypes` `finmusic`; `Metadata.appintents` lists `TogglePlaybackIntent` (`AudioStarting`, not discoverable) |
| `scripts/test.sh` (simulators shut down first), 02:47–03:00 | **PASS**, exit 0: package **472 tests / 64 suites**; app `Result: Passed total=44 passed=36 failed=0 skipped=8`. The new UI test `testWidgetLinksOpenTheirPlaceForTheirAccountOnly` was written after this run started, so it isn't included yet. PosterBoard reports: still 44 |

#### 2026-10-26 — re-check: interruptions, Bluetooth/headset, AirPlay, remote commands, lifecycle

Reviewed `PlaybackSystem.swift`, `PlaybackCoordinator` and `AVQueuePlayerEngine` against Apple's audio-session guidance:

| Area | Finding |
|---|---|
| Interruptions (call, Siri, alarm) | OK: pause on `.began` only if playing; resume on `.ended` only with `.shouldResume` and if it was playing. A stale `.began` after a suspension (`.appWasSuspended`) finds nothing playing, so it's harmless |
| Headphones / Bluetooth / AirPlay lost | OK: `oldDeviceUnavailable` pauses; a new route never auto-plays. AirPlay is an audio route (`allowsExternalPlayback = false`), the receiver never gets a URL or token |
| Remote commands | OK: play, pause, toggle, next, previous, scrub, repeat, shuffle; skip intervals, seeking, like/dislike/bookmark disabled; next/previous follow the queue. Handlers are `@Sendable` and hop to the main actor |
| **Media services reset** | **Defect fixed.** The handler reconfigured the session and paused, but kept the orphaned `AVQueuePlayer` and items (Apple: after a reset, dispose of audio objects and create new ones), so the next Play could do nothing. Now: pause with queue and position kept, tear down the window, new player; the next Play opens the song on it with a fresh stream client |
| Lifecycle | Queue saved on backgrounding (unchanged). The widget's play button can launch the app in the background: the intent handler restores the saved queue first (activation race fixed, above), and the snapshot is written before `perform()` returns |
| Widget reloads | Only on meaningful changes (not on the 0.5 s time updates) |

#### 2026-10-26 — after the GUI step: widget code in place, builds and runs

| Command | Result |
|---|---|
| `scripts/build.sh` (iPhone 18 Pro simulator, iOS 27.0), first build with the widget | **PASS**, exit 0, 0 warnings, 0 errors. `FinMusic.app/PlugIns/FinMusicWidgetExtension.appex`: `CFBundleIdentifier com.AC.FinMusic.FinMusicWidget`, `MinimumOSVersion 18.0`, its `Metadata.appintents` lists `TogglePlaybackIntent`; both `-Simulated.xcent` files have `group.com.AC.FinMusic` |
| `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=00008130-0010488810EB8D3A' -quiet` | Not run: the iPhone was `unavailable` to `devicectl` at that moment (not connected). Instead: |
| `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'generic/platform=iOS' -resultBundlePath build/Device.xcresult -quiet` | **PASS**, exit 0, 0 warnings, 0 errors. `codesign -dv` on the appex: `Identifier=com.AC.FinMusic.FinMusicWidget`, the personal team; `codesign -d --entitlements -` on the app and the appex: `com.apple.security.application-groups = [group.com.AC.FinMusic]`. No template code left (no `ConfigurationAppIntent` string) |
| `otool -L` / `nm -u` on the device `FinMusicWidgetExtension.debug.dylib` | Links only Apple frameworks (AppIntents, CryptoKit, DeveloperToolsSupport, Foundation, SwiftUI, Symbols, UIKit, WidgetKit); **0** `SecItem*`, `URLSession` or `sqlite3` symbols |
| `grep` for `Keychain`, `SecItem`, `URLSession`, `sqlite`, `JellyfinMusicCore`, `http` in `FinMusicWidget/`, `FinMusic/Intents/`, `JellyfinMusicShared` | No match |
| `scripts/test.sh` (simulators shut down), 12:29–12:53 | Package **PASS 472 / 64**. App **FAIL** `total=45 passed=36 failed=1 skipped=8`: the new `testWidgetLinksOpenTheirPlaceForTheirAccountOnly` at line 552. **Cause (test, not app):** the activity log shows "Launch com.AC.FinMusic" for every `app.open(URL)`: XCTest relaunches the app with the link. Each link rebuilt the whole navigation, so the earlier steps passed even after relaunches; after the refused link the fresh app was on Home (screenshot, temporary attachment). **Fix:** one cold-launch link via `app.open`, the rest via `XCUIDevice.shared.system.open` (Q20). Run alone: **PASS** in 76 s, the log shows "Opening default application for URL" without a launch for those. The temporary screenshot/tree attachment was removed |
| **PosterBoard** | 9 new reports during these runs (44 → 53), 12:55–13:08, all from the test simulator iPhone 18 Pro `3C3D13CF-…` (`coalitionName`), the same stack as the earlier 44 (`-[PRPosterDescriptor _initWithPath:]` in `PBFAmbientRoleCoordinator`, StandBy posters; no FinMusic frame). As the user instructed: `xcrun simctl erase 3C3D13CF-24BE-4218-95A6-ED96976D2277` (only that simulator) |
| `scripts/test.sh` (after the erase, simulators shut down), 13:11–13:25 | **PASS**, exit 0: package **472 tests / 64 suites**; app `Result: Passed total=45 passed=37 failed=0 skipped=8`. PosterBoard: still 53 (none new) |
| `scripts/build.sh` | **PASS**, exit 0, 0 warnings, 0 errors |
| `scripts/test-live.sh` (read-only, own account, from `.env.test`), 13:25–13:28 | **FAIL (environment): the server didn't answer.** All 14 issues are `.timedOut`, including the unauthenticated public-info test, in 6 suites / 15 tests; 0 passed. No request got an answer, so nothing was read or written. Not retried (user rule). The script stopped after the package tests. Live tests don't touch Phase 08 code; **NOT VERIFIED this phase**: re-run `scripts/test-live.sh` when the server is reachable from the Mac |

No temporary diagnostics remain (`grep TEMP-DIAG`: 0).

**WidgetKit refresh limits (Apple, recorded above):** 40–70 reloads a day for a frequently viewed widget (about every 15–60 minutes); reloads don't count while FinMusic is in the foreground, has an active audio session, is the Now Playing app, or after a widget intent. FinMusic reloads only after a meaningful snapshot change. When another app takes over Now Playing or FinMusic is suspended, a widget can stay behind until the next allowed reload; the stale rules then show "Last Played".

#### Questions decided without the user (Phase 08)

| # | Question | Options considered | Decision | Reason |
|---|---|---|---|---|
| Q1 | Where does code shared with the widget live? | Link all of `JellyfinMusicCore` into the widget; duplicate files in both targets; a new small package library | New library `JellyfinMusicShared`; Core re-exports it | The widget must not contain database, network or Keychain code, and stays small (widget memory limits). The architecture allows a split when justified (recorded here and in ARCHITECTURE) |
| Q2 | How do app and widget agree on the App Group name? | Build setting + Info.plist key per target; hard-coded string; derived from the bundle ID | `group.<app bundle ID>` derived in code (`group.com.AC.FinMusic`) | No extra Info.plist or build-setting GUI work for the widget target; tested |
| Q3 | Which widgets and sizes? | Small/medium/large Home; Lock Screen families; configurable widget | Home **small and medium**; Lock Screen **circular, rectangular, inline**; not configurable | Covers "current/recent track" and deep links. Large adds nothing, and a configuration picker would need library data in the widget |
| Q4 | Register a `finmusic://` URL scheme? | No scheme (widget URLs only); a URL scheme | Register `finmusic` | Reliable delivery of widget links to `onOpenURL`. Since any app can open it, links only navigate (never play, change or delete) and are parsed strictly |
| Q5 | Which deep-link targets? | Now Playing only; + favorites, playlists, a chosen playlist | Tap anywhere → Now Playing; medium: "Playing from" album/playlist and Favorite Songs; "Nothing Playing" medium: Favorite Songs; the parser also knows the Playlists list | Matches the phase's "favorites, playlists or Now Playing" without a configuration picker |
| Q6 | A link from another server/account? | Switch accounts; open anyway; ignore silently; refuse with a message | Refuse with an alert ("From Another Server" / "Not Signed In") | Never cross the account scope; a message explains why nothing opened. The widget updates at the next playback change |
| Q7 | Which scope ID goes into the snapshot? | Raw server and user IDs; a hash | First 16 bytes of SHA-256, hex | Enough to compare; the raw IDs never leave the app (tested) |
| Q8 | What goes into the snapshot? | Everything Now Playing shows; a minimum | Title, artist, album, play state, position + length (for a self-moving progress bar), "Playing from" for albums and playlists only, the favorites link; **no search text**, no Downloads/Songs source names; nothing when signed out | Home Screen privacy, and only what the widgets show (under 4 KB, tested) |
| Q9 | When is the widget stale? | Never; fixed age; based on the song | "Playing" is trusted until the song's end + 60 s (unknown length: 15 min), then "Last Played"; anything older than 24 h: "Last Played" | The app writes at every song change while it plays (also in the background), so a missing write means it stopped (force-quit or crash). This is the honest state without polling |
| Q10 | Locked iPhone? | Hide everything when locked; show; follow iOS | Files readable after the first unlock (`completeUntilFirstUserAuthentication`); before it "Unlock your iPhone to show your music"; song text `privacySensitive()` | iOS then hides titles when the user turned off Lock Screen widget data; by default it shows them like the system's own Now Playing |
| Q11 | Offline placeholder? | A special "Offline" state; none | None needed: the widget never uses the network; the thumbnail is local, a missing cover shows a note on a gray square | Phase rule "widget never uses the network" makes it offline-safe by design |
| Q12 | Interactive play/pause? | None (tap opens the app); `AudioPlaybackIntent` buttons | `AudioPlaybackIntent` on Home small/medium and the Lock Screen circular widget; hidden from Shortcuts; allowed while locked | Apple documents it runs in the app's process (no token in the widget) and is iOS 17+. **iOS 18 behavior is NOT VERIFIED until the iPhone check**; if it fails there, the buttons go and taps open the app |
| Q13 | Where does the intent live? | In the package; in the widget folder; in the app folder with widget membership | `FinMusic/Intents/TogglePlaybackIntent.swift`, also a member of the widget target (GUI) | Apple's documented setup (both targets); App Intents metadata is extracted per target, which is reliable for target sources |
| Q14 | Thumbnail size? | Original; 144/360/720 cache sizes; a dedicated size | 300 px JPEG, quality 0.8 (under 50 KB in the test; real covers measured on the device later) | Covers the medium widget's 120 pt at 3× closely enough; small file |
| Q15 | Reloads | `reloadAllTimelines()`; per kind; timeline polling | `reloadTimelines(ofKind:)` for both kinds after each meaningful write; timelines `.never` | As the phase specifies; free while FinMusic is the Now Playing app (Apple) |
| Q16 | The media-services reset defect found in the re-check: fix now? | Record only; fix | Fixed (small, tested) | The phase asks to re-check lifecycle safety; an orphaned player after a reset could make Play do nothing |
| Q17 | iOS 18 Control Center control | Build; don't | **Not built: open question for the user** | The user's rule: it needs approval |
| Q18 | Keep the shared scheme `FinMusicWidgetExtension.xcscheme` Xcode created? | Delete it; keep it in `xcshareddata` | Keep (committed with the phase) | Like the existing shared `FinMusic` scheme; lets Xcode and `xcodebuild` build or debug the widget alone. Harmless |
| Q19 | The widget target says iPhone and iPad (`TARGETED_DEVICE_FAMILY = 1,2`) while the app is iPhone only (`1`) | Leave; ask for a GUI change to iPhone only | Leave for now; optional GUI fix listed at the end | It builds, signs and installs; the app (which hosts the widget) only runs on iPhone. Changing it is a `project.pbxproj` edit, which is the user's |
| Q20 | How to test links while the app runs, after finding that XCTest's `app.open(URL)` relaunches the app | Only cold launches; `XCUIDevice.shared.system.open` | Both: one link by cold launch (`app.open`), the rest through `system.open` into the running app | A widget tap can do either; the first test version failed because it assumed `app.open` reached the running app |

#### Xcode GUI steps (user) — DONE (given and done 2026-10-26)

Claude never edits `project.pbxproj`. Steps as given to the user:

1. Open `FinMusic.xcodeproj` in Xcode. Select the iPhone "Crazynuget" as the run destination (so signing registers what's needed).
2. File › New › Target… › iOS › **Widget Extension** › Next.
3. Product Name `FinMusicWidget`; Team: your personal team; **untick** Include Live Activity, Include Control and Include Configuration App Intent (whichever appear); Project FinMusic; Embed in Application FinMusic › Finish.
4. "Activate 'FinMusicWidgetExtension' scheme?" › **Don't Activate** (the FinMusic scheme stays selected).
5. Target **FinMusicWidgetExtension** › General: Minimum Deployments › iOS **18.0**; Frameworks and Libraries › **+** › **JellyfinMusicShared** (under the JellyfinMusicCore package) › Add.
6. Same target › Build Settings › search "Swift Language Version" › **Swift 6**.
7. Target **FinMusic** › Signing & Capabilities › **+ Capability** › **App Groups** › in its box **+** › `group.com.AC.FinMusic` › OK (ticked).
8. Target **FinMusicWidgetExtension** › Signing & Capabilities: Automatically manage signing on, Team = your personal team › **+ Capability** › **App Groups** › tick `group.com.AC.FinMusic` (if it isn't listed: **+** and type it).
9. Project navigator › `FinMusic/Intents/TogglePlaybackIntent.swift` › File inspector (⌥⌘1) › Target Membership › add/tick **FinMusicWidgetExtension** (FinMusic stays ticked).
10. Leave the generated files in `FinMusicWidget/` alone (Claude replaces the Swift files).
11. Product › Build (⌘B) for the iPhone. Copy any red signing error word for word (e.g. about App Groups or the App ID).
12. Quit Xcode and reply "done".

**Result (user, 2026-10-26):** at step 4 the user activated the widget scheme by accident (harmless; it only changes the selected scheme; switched back). They built and ran the app on the iPhone ("the app looks fine"; no signing error reported) and replied "done".

**Checked by Claude after "done"** (read-only; `project.pbxproj` not edited by Claude):

- `git diff --stat FinMusic.xcodeproj/project.pbxproj`: 203 lines added (new target `FinMusicWidgetExtension`, "Embed Foundation Extensions", `JellyfinMusicShared` product dependency, `REGISTER_APP_GROUPS`, two `CODE_SIGN_ENTITLEMENTS`, a synchronized-folder exception adding `Intents/TogglePlaybackIntent.swift` to the widget target). New by Xcode: `FinMusic/FinMusic.entitlements` and `FinMusicWidgetExtension.entitlements` (both only `com.apple.security.application-groups = [group.com.AC.FinMusic]`), the shared scheme `FinMusicWidgetExtension.xcscheme`, `FinMusicWidget/Info.plist` (only `NSExtensionPointIdentifier = com.apple.widgetkit-extension`) and its asset catalog.
- `xcodebuild -project FinMusic.xcodeproj -target FinMusicWidgetExtension -showBuildSettings`: `PRODUCT_BUNDLE_IDENTIFIER = com.AC.FinMusic.FinMusicWidget` (so `AppGroup.current` derives `group.com.AC.FinMusic`), `IPHONEOS_DEPLOYMENT_TARGET = 18.0`, `SWIFT_VERSION = 6.0`, `CODE_SIGN_STYLE = Automatic`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`, `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES` (no default MainActor isolation; the widget sources were type-checked for both).
- **Signing evidence for the free team:** the user's Xcode device build signed both targets with App Groups: `Debug-iphoneos/*.xcent` of the app and the extension contain `group.com.AC.FinMusic`, and the user ran the app on the iPhone. So App Groups and the extra extension App ID work on the free personal team: **not BLOCKED**.
- The template had also generated `AppIntent.swift` (configuration intent) and `FinMusicWidgetControl.swift` (a Control Center control); the options were ticked or didn't appear. Claude replaced the template Swift files (`AppIntent.swift`, `FinMusicWidget.swift`, `FinMusicWidgetControl.swift`, `FinMusicWidgetBundle.swift`; backups in the session scratchpad) with the four drafted files. **No Control Center control is built** (Q17). Info.plist and assets kept.

#### Phase 08 summary: changed files, NOT VERIFIED, open questions

- **Changed files:** package `Package.swift`; new `Sources/JellyfinMusicShared/` (`AppGroup`, `DeepLink`, `WidgetSnapshot`, `WidgetSnapshotStore`, `WidgetContent`); new `Sources/JellyfinMusicCore/Widgets/WidgetSnapshotPublisher.swift`; `Playback/PlaybackCoordinator.swift`, `PlayerEngine.swift`, `AVQueuePlayerEngine.swift`; tests `WidgetTests.swift` (new), `PlaybackCoordinatorTests.swift`, `AVQueuePlayerEngineTests.swift`. App: `FinMusic/Intents/TogglePlaybackIntent.swift` (new), `FinMusicApp.swift`, `Playback/PlaybackSystem.swift`, `DesignSystem/ArtworkViews.swift`, `Views/RootView.swift`, `Views/LibraryView.swift`, `Views/Playlists/PlaylistViews.swift`, `Config/FinMusic-Info.plist`; `FinMusicUITests/FinMusicUITests.swift`. Widget (new): `FinMusicWidget/` (`FinMusicWidgetBundle`, `SnapshotProvider`, `NowPlayingWidget`, `LockScreenWidget`, Xcode's `Info.plist` and assets). By the user's GUI step (Xcode): `project.pbxproj`, `FinMusic/FinMusic.entitlements`, `FinMusicWidgetExtension.entitlements`, `xcshareddata/xcschemes/FinMusicWidgetExtension.xcscheme`. Docs: `docs/ARCHITECTURE.md`, this file.
- **NOT VERIFIED:** everything on the iPhone (steps below), above all that the `AudioPlaybackIntent` button plays/pauses on iOS 18.5, also from a force-quit app and on the locked iPhone; real thumbnail sizes; widget reload timing on the device; `scripts/test-live.sh` (the server didn't answer from the Mac).
- **Open questions for the user:** (1) the iOS 18 Control Center play/pause control (Q17), not built; (2) optional GUI fix for Q19 (widget target › General › Supported Destinations: remove iPad).

## Phase 08 manual validation steps (given 2026-10-26; round 1: 1–9, 12, 15 PASS; 10 unclear; 11 FAIL (W1); 13, 14 skipped; 16 text too small (W2))

**Setup.** Connect the iPhone, open `FinMusic.xcodeproj`, select the **FinMusic** scheme and "Crazynuget", Product › Run, signed in to your server on home Wi-Fi. Then quit Xcode if you like (the app stays installed for 7 days). Nothing here writes to the server. *Failure* says what to report.

**Adding the widgets**
1. Home Screen: touch and hold an empty spot › Edit › Add Widget › search "FinMusic" › **Now Playing**: add the small and the medium size. Before anything was played since the update they say "Nothing Playing" or "Open FinMusic to show your music here". *Failure:* FinMusic missing from the gallery, or a widget that stays blank/gray.
2. Lock Screen: touch and hold the Lock Screen › Customize › Lock Screen › tap the widget area › **FinMusic**: add the rectangular and the round (circular) widget; tap the date above the clock › FinMusic for the inline one.

**Following playback**
3. Play an album song in FinMusic, go to the Home Screen: within a few seconds both widgets show the cover, title, artist and "NOW PLAYING"; the medium one's progress bar moves by itself and shows "Playing from <album>". The Lock Screen widgets show the song. *Failure:* a missing or wrong cover, the previous song, or more than ~10 s delay.
4. Pause, skip and seek in the app (or Control Center): the widgets follow ("PAUSED", bar stops; the next song; the bar jumps after a seek).
5. Play a playlist: the medium widget says "Playing from <playlist>".

**Play/pause from the widget (the iOS 18 check)**
6. App in the background, playing: tap the widget's pause button (small, then medium): music pauses within about a second and the icon becomes play; tap again: it resumes. FinMusic does **not** open.
7. Lock the iPhone while playing; on the Lock Screen tap the round widget: pauses; tap again: plays, without unlocking.
8. Force-quit FinMusic (swipe it away in the app switcher), then tap play on the Home Screen widget: the last song resumes where it was, within a few seconds, without FinMusic opening. *Failure for 6–8:* nothing happens, the app opens instead, or a different song plays.

**Taps open the right place**
9. Tap the widget anywhere except the buttons: FinMusic opens on Now Playing. Medium: tap "Playing from …": that album or playlist opens; tap the heart: Favorite Songs opens. Repeat once with FinMusic force-quit first.
10. Sign out (Settings › your server › Sign Out): within a few seconds the widgets drop the song ("Nothing Playing"). Sign in again.

**Stale, locked and offline**
11. While a song plays, force-quit FinMusic. About a minute after that song would have ended, the widget says "LAST PLAYED" (not "NOW PLAYING").
12. Restart the iPhone and look at the Lock Screen **before** unlocking: the widgets say "Unlock …" (or show the iOS placeholder). After unlocking: the last song shows.
13. Airplane Mode with a downloaded album playing: the widgets keep showing the song and cover; play/pause from the widget works.

**Audio robustness re-check**
14. While playing: a phone call or Siri pauses and then resumes; disconnecting Bluetooth headphones (or unplugging) pauses and reconnecting does **not** auto-play; AirPlay to a speaker works; Lock Screen and Control Center controls work.
15. iOS Settings › Developer › **Reset Media Services** while playing: FinMusic pauses on the same song; Play in the app (or the widget) plays it again. *Failure:* Play does nothing until a force-quit.

**Look**
16. Comfort: covers look sharp in the medium widget, text fits in light and dark mode and with a tinted Home Screen. Tell me anything cut off or hard to read.

**Still deferred from earlier phases (NOT VERIFIED; by number):** Phase 07 round-6 items M1c, LF1, F06-4b, D1, step 16; step 17 (server plugins); steps 5–7 and 9. Phase 06 R5 and steps 1–15. Phase 05 A1–A7 and steps 4, 9, 12, 16. Phase 04 P1–P3. F3/F4 (waiting for details).

### Round-1 re-checks (given 2026-10-26; the build is already installed on the iPhone)

- **R1 (W1, force-quit).** Play a song with a few minutes left, go to the Home Screen, swipe FinMusic away. Within about 2 minutes, without reopening, both Home widgets and the Lock Screen widgets say **PAUSED** with the play icon (not NOW PLAYING, not LAST PLAYED). WidgetKit decides the exact moment: during the session it took "a minute or two". Then reopen FinMusic: the same song, paused. *Failure:* still NOW PLAYING after 5 minutes, or a different song.
- **R2 (W2, text).** Small and medium Home widgets: the title, artist, status and the album/playlist name are easy to read; the medium widget shows more of the album/playlist name, with no list icon (e.g. "0.1 flaws and all." in full). Also try Settings › Accessibility › Display & Text Size › Larger Text at a big size: nothing is cut off (text stops growing at a certain size by design).
- **R3 (step 10, never tested).** Sign out: within a few seconds the widgets say "Nothing Playing". Sign in again.
- **R4 (skipped steps).** Step 13 (Airplane Mode) and step 14 (calls/Siri/Bluetooth/AirPlay), as written above.
- **R5 (Q19, after the GUI step).** The widgets still appear in the gallery and work after the rebuild.

**Round 2 (2026-10-26): R1–R5 PASS (user).** New re-checks (the clean build is installed):

- **R6 (playback event log).** Play any streamed song for ~20 s, keep Wi-Fi on, and tell Claude. Claude copies `Library/Caches/JellyfinMusic/PlaybackLog.txt` with devicectl. *Expected:* lines like `load at 0.0`, `open … direct at 0.0 quality original`, `player playing at …`, and no song title, address or token.
- **R7 (P08-B1, whenever it happens).** If a streamed song's audio jumps back to 0:00 while the time runs on, note the time and the network situation, keep FinMusic as it is, and tell Claude. *Optional now:* stream on cellular and walk out of / into Wi-Fi range.

## Phase 07 work log (`APPROVED` 2026-10-26)

#### 2026-10-26 — approval → `APPROVED`

- The user's words: **"APPROVE PHASE 07. Lets continue. I want you to handoff the next steps to a new session and if it asks questions/clarification, have it just figure it out itself for just the next step and to make sure that it mentions what its questions/clarification was and what its answer/decision was and to get my feedback at the end."**
- Then: **"wait i meant for you to finish what you were doing and then to APPROVE Phase 07"**.
- When the first message arrived, the round-6 work was finished: code, tests, the final `scripts/test.sh`/`build.sh`/`test-live.sh` runs, and docs (below). Nothing had been committed. So the approval was applied after that.
- **NOT VERIFIED on the iPhone (deferred, approved without them):**
  - Round-6 re-checks M1c (scrolling with Reduce Motion), LF1 (launch states), F06-4b, D1, step 16.
  - Step 17: LrcLib isn't offered as a lyric fetcher yet (server-side, user action).
  - Phase 07 steps 5–7 and 9 (no per-step result recorded) and L3 (replaced by R2-e, not reported).
  - Earlier deferred lists: Phase 06 R5 and steps 1–15, Phase 05 A1–A7 and steps 4, 9, 12, 16, Phase 04 P1–P3. F3/F4 still wait for details.
- Approval commit and annotated tag `phase-07-approved`; nothing pushed. The user's untracked `AGENTS.md` was left out.

### Phase 07 history (implementation and rounds 1–6)

#### 2026-10-23 — start and baseline

- State matched `docs/HANDOFF.md`: HEAD `9359abd` = tag `phase-06-approved`, tree clean except the user's untracked `AGENTS.md`; Xcode 27.1 (27A9275), not running; simulators iOS 27.0 (iPhone 18 Pro, 18 Pro Max, 17, 17e, Air, iPads) and 27.1 (iPhone Duo), no iOS 18 runtime; iPhone 15 Pro "Crazynuget" `available (paired)`.
- `scripts/test.sh` (simulator shut down first): package **384 tests / 50 suites passed** (3.8 s); app `Result: Passed  total=39 passed=31 failed=0 skipped=8`, exit 0. No difference from the handoff.

#### 2026-10-23 — what the server supplies (SDK `Paths`, v12.1 source, read-only live probe)

Sources: `jellyfin-sdk-swift` 3.3.0 (8ce10a1, "Generate 12.1") `Sources/Paths` + `Sources/Entities`; Jellyfin server tag `v12.1` (ee91c75), read only (`LyricsController`, `LyricManager`, `LrcLyricParser`, `TxtLyricParser`, `DtoService`, `LibraryController`); new probe `LiveVisualsProbeTests` (`LIVE_FILTER=LiveVisualsProbeTests scripts/test-live.sh`, **GET only**, own account), PASS in 3.2 s.

| What | Request (SDK `Paths`) | Server behavior (source; live 2026-10-23) |
|---|---|---|
| Lyrics | `GET /Audio/{id}/Lyrics` (`GetLyrics`, any signed-in user) → `LyricDto { Lyrics: [{ Text, Start (ticks), Cues }], Metadata }` | Reads the song's lyric stream (an `.lrc`/`.elrc`/`.txt` file next to it or embedded) and parses it: LRC → lines with `Start`; text → lines without `Start`. An `.lrc` that fails LRC parsing falls through to the text parser (timestamps would stay in the text). **No lyrics → 404** (live: 404 for a song without, 404 for an unknown ID). `Metadata` is only filled for remote search results (live: empty on 40/40) |
| Has lyrics? | `HasLyrics` on every song DTO (`DtoService`: any lyric media stream), no `Fields` needed | Live: present on 917/917 songs, **true on 174** |
| Lyrics content | | Live sample of 40 with lyrics: 200 ×40; **27 synced, 13 plain text**; 0 with word cues; 0 with timestamps left in text; 20–129 lines (median 45) |
| Image infos | `GET /Items/{id}/Images` (`GetItemImageInfos`) → `[ImageInfo { ImageType, Width, Height, Size, BlurHash, … }]` | Live, stored primary images (shorter side): albums 226–1400 px (median 700, JPEG, ~96 KB); album artists 700 px (JPEG); playlists and genres 600 px (PNG, server-generated collages) |
| Image types | `ImageTags`, `BackdropImageTags`, `ImageBlurHashes` in listings | Live: albums **47/52 Primary** (5 without art); album artists 152/312 Primary, 101 Backdrop, 97 Logo; artists 144/358 Primary; playlists 4/4 Primary; genres 39/44 Primary. Every image has a BlurHash |
| Resized image | `GET /Items/{id}/Images/Primary?tag&maxWidth&maxHeight&quality=90` (`GetItemImage`) | Live: `image/jpeg` with or without `format=Jpg`; the server doesn't upscale (an image smaller than the size comes back at its own size) |
| Installed fetchers | `GET /Libraries/AvailableOptions?libraryContentType=music` (`GetLibraryOptionsInfo`, any signed-in user; the per-library choice needs an admin) | Live: **lyric fetchers: none**; album/artist image fetchers: TheAudioDB; metadata fetchers: MusicBrainz, TheAudioDB; song images: Image Extractor (embedded covers) |

Official plugin catalog (`https://repo.jellyfin.org/files/plugin/manifest.json`, 36 plugins, 2026-10-23): **"LrcLib Lyrics"** 5.0.0.0 (Music, owner jellyfin, targetAbi 12.0.0.0, "Download lyrics from https://lrclib.net/") and **"Cover Art Archive"** 10.0.0.0 (Music, owner jellyfin, targetAbi 12.0.0.0, "MusicBrainz Cover Art Archive"). Server-side, the scheduled task "Download missing lyrics" (every 24 h, `LyricScheduledTask`) fills lyrics with the enabled lyric fetchers.

#### 2026-10-23 — decisions asked and given

- Server: I recommended the official plugins **LrcLib Lyrics** and **Cover Art Archive** (no client privacy surface). The user answered **"I'll install both (Recommended)"**; they change the server themselves. Not yet re-probed (live fetchers still `[]` at the last probe).
- Client providers, after I showed the terms found (below): **"LRCLIB only (Recommended)"**: no client-side MusicBrainz/Cover Art Archive.
- LRCLIB's required User-Agent contact: **"My email"**. It is kept out of the repository: build setting `FINMUSIC_PROVIDER_CONTACT` in the gitignored `Config/Local.xcconfig` (user GUI-free text step, see the validation steps). Until it's set, the app offers no provider ("Not Set Up").
- Terms found 2026-10-23: **LRCLIB** (lrclib.net API docs + API Terms of Use): no key; `User-Agent` with app, version and homepage or email required; ~90 requests/min per IP for an identified client; must honor `Retry-After` (with jitter) on 429; sequential requests with 200–500 ms between; `/api/get` matches within ±2 s of `duration`; "Lyrics may be protected by third-party copyright. You are responsible for obtaining any rights…"; no warranty. **MusicBrainz** (ws/2 docs): ~1 request/s per IP, 503 beyond; `App/version ( contact )` User-Agent required; core data CC0, commercial use needs a MetaBrainz plan. **Cover Art Archive**: "All images are copyrighted by their respective copyright owners"; no rate limit stated; 307 to archive.org; 250/500/1200 px.

#### 2026-10-23 — implementation

- **Package** (new): `Artwork/ArtworkDiskCache.swift` (500 MB LRU in Caches), `Artwork/ArtworkPipeline.swift` (pinned → disk → server, coalesced; `ArtworkItem`, `Size.fitting`), `Artwork/ArtworkPalette.swift` (palette, contrast, `ArtworkDecoder`), `Lyrics/Lyrics.swift` (`LRCParser`, `ServerLyrics`, `LyricsTimeline`), `Lyrics/LRCLIBClient.swift` (`LyricsQuery`, `LRCLIBClient`, `ProviderThrottle`), `Lyrics/LyricsModel.swift` (`LyricsCache`, `LyricsModel`), `Preferences.swift` (`AppPreferences`, `PreferencesModel`).
- **Package** (changed): `Playback/StreamSource.swift` (`StreamClient.artwork(_:)`, `lyrics(for:)`; `GET /Audio/{id}/Lyrics`), `Playback/PlaybackCoordinator.swift` (`fetchArtwork`, `fetchLyrics`), `Mock/SampleStreamClient.swift` (any item's artwork; fixture lyrics), `Downloads/DownloadsModel.swift` (`localArtwork(itemID:in:)`).
- **App:** new `DesignSystem/ArtworkViews.swift` (`ArtworkStore` replaces the in-memory one from `PlaybackSystem.swift`; `ArtworkImage`, `TrackArtwork`), new `Views/Player/LyricsViews.swift` (lyrics panel, synced/plain views, `NowPlayingBackground`); changed `FinMusicApp.swift` (preferences, lyrics, artwork factories, `-FinMusicResetPreferences`/`-FinMusicPreferencesJSON`), `RootView.swift` (appearance/accent on windows, Reduce Motion, lyrics follow the song, zoom transition), `PlayerViews.swift` (mini-player swipes, Now Playing panels/background/tint, on/off icons), `SettingsView.swift` (Appearance, Lyrics, Artwork sections), `Theme.swift`, `LibraryView.swift`, `SearchView.swift`, `HomeView.swift`, `Downloads/DownloadsView.swift`, `Playlists/PlaylistViews.swift` (real artwork, Dynamic Type layouts).
- **Config** (not `project.pbxproj`): `Config/Shared.xcconfig` (`FINMUSIC_PROVIDER_CONTACT =`), `Config/Local.xcconfig.example`, `Config/FinMusic-Info.plist` (`FinMusicProviderContact`). No target, capability or package change; no GUI step needed.
- **Tests:** package `ArtworkPipelineTests` (17), `LyricsTests` (3 suites, 22), `PreferencesTests` (4), `LiveVisualsProbeTests` (2, live, GET only); `FakeJellyfin` lyrics route; `ScriptedTransport` headers. App: `LiveArtworkTests` (new store + disk cache). UI: `testSyncedLyricsFollowThePlaybackAndATapSeeks`, `testAppearanceAccentAndMotionSettingsAreKeptAfterARelaunch`, `testMiniPlayerSwipesChangeTheSong`, `testScreenshotTour`.
- `scripts/test-live.sh`: `LiveVisualsProbeTests` added to the default filter (read-only).
- (Explained and fixed 2026-10-26, see round 5: a second flush pass in the test harness.) Observed once: the Phase 06 test `aPlayThatReachedTheServerBeforeTheConnectionDroppedIsNotReportedAgain` failed in 1 of 4 full package runs (`pending().map(\.state) == [.sent]`), passing 5/5 alone and in 3 more full runs. Its code wasn't changed in this phase; it looks like a timing race in the test under load. Recorded, not fixed (Phase 06 code); watch for it.

**Screenshot review** (`testScreenshotTour`, booted simulator with `xcrun simctl ui … appearance/content_size`, attachments exported with `xcresulttool`):

| Run | Device | Settings | Found → fixed |
|---|---|---|---|
| ProMaxDark | iPhone 18 Pro Max (iOS 27.0) | dark, default text | Up Next rows drew opaque dark backgrounds over the artwork colors → clear rows; accent-colored "Clear" low contrast on the colors → white tint over artwork; secondary text on the palette too dim → palette darkened to 7:1 white / 4.5:1 for 55 % white (tested) |
| SmallLightAX | iPhone 17e (iOS 27.0) | light, AX5 (largest) | album titles cut to a few letters, song titles broken mid-word, "P lay"/"huff le" → 3-line wrapping, one-column grid, stacked track rows and Play/Shuffle; Now Playing too large to fit → capped at AX1, mini-player at xxxLarge |
| ProLightPlain | iPhone 18 Pro (iOS 27.0) | light, Reduce Motion, no artwork colors, teal, small tiles | OK (3-column grid, plain Now Playing, teal accent) |
| (first runs) | iPhone 18 Pro | dark | lyrics panel identifier hid the synced view's; Settings opened from a pushed screen (no Settings button there) → test fixes |

#### 2026-10-23 — runs → `AWAITING_USER_VALIDATION`

| Command (underlying) | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore` (filtered runs during work) | PASS: artwork 17, lyrics 22 (3 suites), preferences 4; whole package 428/56 ×3 (one earlier run: the Phase 06 flake above) |
| `xcodebuild test … -parallel-testing-enabled NO -only-testing:` the 4 new UI tests (iPhone 18 Pro, iOS 27.0) | PASS after the test fixes listed above |
| `testScreenshotTour` on iPhone 18 Pro Max (dark), iPhone 17e (light, AX5), iPhone 18 Pro (light, Reduce Motion, no artwork colors, teal, small tiles) | PASS; screenshots reviewed (table above) |
| `LIVE_FILTER=LiveVisualsProbeTests scripts/test-live.sh` (GET only, own account) | PASS 2/2: server probe as in the table above; the app's own paths: lyrics found for 35 of the first 60 songs (all synced), artwork 12/12 albums + artists, second pass 0 server requests (disk cache 430,712 B) |
| `scripts/test.sh` (`swift test … --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=<iPhone 18 Pro, iOS 27.0>' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), simulator shut down first, final code | **PASS**, exit 0, 722 s. Package **429 tests / 56 suites**; app `Result: Passed total=43 passed=35 failed=0 skipped=8` (+4 UI tests) |
| `scripts/build.sh` (`xcodebuild build … -quiet`), final code | **PASS**, exit 0, 0 warnings |
| `LIVE_APP=1 scripts/test-live.sh` (package live, default filter now incl. `LiveVisualsProbeTests`, then the hosted app live tests on the simulator), final code, read-only | **PASS**, exit 0, 103 s: package **15 tests / 6 suites**; app `playerArtworkLoads` Passed (4/4 albums at 144 and 720 px through the new `ArtworkStore`, disk cache 488,298 B), `backgroundSessionDownloadPlaysOffline` Passed |

**Verified automatically:** every Phase 07 acceptance item with mocks: LRC/timestamp parsing (precisions, repeated tags, offsets, word timings, invalid tags, server `LyricDto` incl. timestamps left in text), the timeline and seeking (binary search = linear scan on random data; a tapped line's time reaches the engine), preference persistence (defaults, save, relaunch, tolerant decoding; UI relaunch test), artwork cache size and LRU eviction (budget changes, relaunch order, zero budget, purged files, server removal, pinned and other files never touched), pinned-first and offline artwork, request coalescing, provider fallback and off-by-default (never asked when off, offline or not on screen; asked once per song; misses cached; throttling with `Retry-After` + jitter, sequential and spaced), synced/plain/missing/offline lyric states (UI test with fixture lyrics), mini-player swipes. Live, read-only: lyrics endpoint, image types/sizes, installed fetchers, and the app's own lyrics and artwork paths.

**NOT VERIFIED:**
- Everything on the iPhone (steps below), in particular the iOS 18 APIs used for the first time: `MeshGradient` background, zoom transition from the mini-player, `onScrollPhaseChange` (lyrics following) on iOS 18.5. The simulator has iOS 27 only.
- LRCLIB against the real service: no request was sent from this Mac (the contact isn't configured in this build; the user adds it). The client's wire format and throttling are unit-tested.
- The server plugins (LrcLib Lyrics, Cover Art Archive): the user installs them; not yet re-probed.
- The deferred Phase 06/05/04 iPhone checks and any live write (unchanged).

## Phase 06 work log (`APPROVED` 2026-10-23)

#### 2026-10-23 — approval → `APPROVED`

- The user replied **"APPROVE PHASE 06. I have not tested yet but we will push it into the future. Give me the handoff for the next session"**, after the round-1 fixes were reported with automated evidence (below). This is the explicit approval phrase; the user said plainly that nothing was tested on the iPhone.
- **Deferred by the user, NOT VERIFIED on the iPhone:** the round-1 re-checks R1a, R1b, R2–R5 and Phase 06 steps 1–15 (see "Phase 06 manual validation steps"), plus the earlier deferred Phase 05 A1–A7 and steps 4, 9, 12, 16, and Phase 04 P1–P3. Any live write (favorites, play reports, playlist edits including the copy rebuild) is NOT VERIFIED against the real server. If the user reports a problem with any of these, fix it as a small follow-up of that phase without reopening it.
- Approval commit and annotated tag `phase-06-approved`; nothing pushed. The untracked `AGENTS.md` (a Codex copy of the project instructions, not created in Phase 06) was left out of the commit.

### Phase 06 history (implementation and round 1)

#### 2026-10-22 — start and baseline

- Matched `docs/HANDOFF.md`: clean tree at `phase-05-approved` (1730224); Xcode 27.1 (27A9275), not running; simulators iOS 27.0 (iPhone 18 Pro, 18 Pro Max, …) and 27.1 (iPhone Duo); iPhone 15 Pro "Crazynuget" `available (paired)`; `xcbeautify` not installed.
- `scripts/test.sh` (simulator shut down first): **PASS**, exit 0, about 16 min (10 min of it the known "Failure collecting diagnostics … Timed out after 600.0 seconds"). Package **299 tests / 39 suites**; app `total=34 passed=26 failed=0 skipped=8`. No difference from the handoff.

#### 2026-10-22 — endpoint check (SDK `Paths`, server source, read-only live probe)

Sources: `jellyfin-sdk-swift` 3.3.0 (8ce10a1, "Generate 12.1") generated `Paths`; Jellyfin server source at tag `v12.1` (ee91c75), read only; `LIVE_FILTER=LivePersonalizationProbeTests scripts/test-live.sh` (**GET requests only**, test account), PASS in 1.4 s.

| Operation | Request (SDK `Paths`) | Server behavior (v12.1 source; live where noted) |
|---|---|---|
| Favorite / unfavorite | `POST` / `DELETE /UserFavoriteItems/{itemId}` | Sets the state (idempotent), returns `UserItemDataDto` with `IsFavorite` |
| Favorites listing | `GET /Items?…&Filters=IsFavorite` | Live: 0 favorite songs, albums, artists, playlists on the test account |
| Play report | `POST /UserPlayedItems/{itemId}?datePlayed=` | `BaseItem.MarkPlayed`: with a date, `PlayCount += 1` and `LastPlayedDate = datePlayed`. The date binder takes `yyyyMMddHHmmss` (UTC) |
| Session reports | `POST /Sessions/Playing`, `…/Progress`, `…/Stopped` | `OnPlaybackStart` does `PlayCount++` and `LastPlayedDate = now` at **start** (so a skip counts as a play); stop applies the server's own resume/played thresholds. Not used (see decisions) |
| User data | `GET /UserItems/{itemId}/UserData` | Live: 200, keys `IsFavorite, ItemId, Key, PlayCount, PlaybackPositionTicks, Played` (+ `LastPlayedDate` once played) |
| Create playlist | `POST /Playlists` (body `CreatePlaylistDto`: `Name, Ids, UserId, MediaType, IsPublic`) | Returns `PlaylistCreationResult { Id }` |
| Rename | `POST /Playlists/{id}` (body `UpdatePlaylistDto`) | Owner or a share with `CanEdit`, else 403. `Ids` in the body **replaces every entry** (not used) |
| Add | `POST /Playlists/{id}/Items?ids=&position=` | Owner/`CanEdit`; duplicates allowed; items that can't be added are skipped silently |
| Remove | `DELETE /Playlists/{id}/Items?entryIds=` | Owner/`CanEdit`; **unknown entry IDs are ignored with 204** |
| Move | `POST /Playlists/{id}/Items/{playlistItemId}/Move/{newIndex}` | Owner/`CanEdit`; `newIndex` is the final index among the entries the user can see; **an unknown entry ID is ignored with 204** |
| Delete playlist | `DELETE /Items/{id}` | `Playlist.CanDelete(user)` = administrator or owner, else **401** "Unauthorized access". Deletes the item's files (for a song: the audio file), so it is only ever sent after `GET /Playlists/{id}` answered 200 |
| Permissions | `GET /Playlists/{id}` → `{OpenAccess, Shares[{UserId, CanEdit}], ItemIds}`; `GET /Playlists/{id}/Users` | `/Users` is owner-only: live 200 for the 2 playlists the test account owns, **403** for the 2 public ones it doesn't. `GET /Playlists/{songId}` → live **404** |

Live findings that change the design:
- **`PlaylistItemId` equals the song's own item ID on 12.1** (live: 35/35 entries of the one non-empty playlist; source: `LinkedChild.Create` sets `ItemId = item.Id`, and `GetPlaylistItems` returns `PlaylistItemId = LinkedChild.ItemId`). Two copies of a song therefore share one entry ID: a remove takes out **every** copy, a move moves the **first**. Entry IDs were stable across two requests. The app still sends `PlaylistItemId` (the API's parameter), re-resolves it against a fresh listing before every request, and refuses (with an explanation) to target one copy of a song whose copies share an ID.
- The listing's `CanDelete` field is **not** the check `DELETE /Items/{id}` uses: live it was `true` for all 4 playlists, including the 2 the account doesn't own (the DTO uses `BaseItem.CanDelete(user, folders)`, which skips `Playlist.CanDelete`). Ownership comes from `GET /Playlists/{id}/Users` (200) instead; `Policy.IsAdministrator` was false on the test account.
- 166 songs have server play data (`Filters=IsPlayed`); `EnableUserData=true` adds 223 B per song to the listing (1,146 → 1,369 B). Server play counts aren't imported (decision below).

#### 2026-10-22 — Smart Shuffle (package)

- `Playback/SmartShuffle.swift`: `SeededGenerator` (SplitMix64) and `SmartShuffle.order`: deduplicates by song, dithers each artist evenly over the order and alternates its albums, then a greedy pass keeps neighbors apart by artist (and album when possible), taking the most frequent artist when skipping it would force a repeat later; songs heard recently go last. Each step is close to O(1): a 40k-song library shuffles in well under 1 s (debug build).
- `PlaybackQueue`: `ShuffleState` (seed, original song order, cycle, cycle start) and `manualEntryIDs` (Play Next / Add to Queue), both saved with the queue (custom `Codable`, older snapshots load). `replaceShuffled`, `setShuffle(_:seed:recent:)`; with repeat all, reaching the last song appends the next cycle (new seed, last songs heard placed last) and drops the cycle before.
- Tests (`SmartShuffleTests.swift`, 28 with the queue suites): seed determinism, permutation and dedup, small/large/degenerate libraries (one song, one artist with alternating albums, a 70 % artist at the unavoidable minimum, 300 random small mixes at the minimum), 40k-song speed, recent songs last, shuffle on/off with hand-queued songs, repeat-all cycles without repeats inside a cycle, save/load (including a pre-Phase-06 snapshot).
- `PlaybackCoordinator`: `playShuffled(_:from:)`, `setShuffle(_:)`/`toggleShuffle()` (the playing item stays buffered), `recentTrackIDs` (from the history) and `makeShuffleSeed` (tests). Tests: shuffle keeps the current item and refills the look-ahead; a shuffled queue survives a relaunch.

#### 2026-10-22 — history, play reports, favorites, playlist editing, insights (package)

- **Schema v4** (appended): `favorite(item_id, added_at)`, `pending_change` (the outbox: `favorite` / `played` / `playlist`, state `pending|sent|conflict`, `attempt` JSON), `playlist_access`. `listen_event` (v3) is the one history; retention 400 days (`ListeningHistory.retention`); Smart Cache still reads 90 days.
- `Personal/PersonalClient.swift`: `PersonalClient` protocol + `JellyfinPersonalClient` (endpoints in the table above), created by `ServerAccounts.personalClient(for:)` with the same alias/session checks as the other clients; `AccountsModel: PersonalClientProvider` (current connection only, other accounts refused). `JellyfinAPI.send` for POST/DELETE.
- `Personal/PlaylistEditing.swift` (pure): `EntryRef` (song + copy + copies), `PlaylistEdit` (add, remove, removeAll, move after, rename), planning against a fresh listing, the "is it applied?" check, the local overlay, conflicts.
- `Personal/PersonalStore.swift`: writer/reader extensions (`LibraryWriter.connection` became internal for them), `PendingChange`, effective favorites (server list + newest unsent change).
- `Personal/PersonalSync.swift` (actor, one per account): records listens (+ a play report for meaningful ones, one transaction), favorites, edits; flushes oldest first; `sent` → checked before resending; playlist edits read back after each request; conflicts block later edits of that playlist; create/delete online only.
- `Personal/ListeningInsights.swift` (pure): Smart Playlists (On Repeat, Most Played, Recently Played, Forgotten Favorites, Favorite Songs) and Home shelves (Recently Played, Heavy Rotation, Recommended).
- `Personal/PersonalModel.swift` (`@MainActor @Observable`): favorites, recent songs for shuffle, playlist contents with unsent edits applied, edit commands (row → `EntryRef` mapping, hidden songs counted), Home, Smart Playlists.
- **Smart Cache feed:** `DownloadManager` no longer writes or prunes `listen_event`, and reads favorites from the store (`favorite` + unsent changes) instead of fetching them hourly; `listened(_:)` / `favoritesChanged()` re-plan. `DownloadSource.favoriteTrackIDs` was removed. Phase 05 test `listeningHistoryOlderThanNinetyDaysIsPruned` became `…IsIgnoredButKept` (intended change: the history is kept 400 days).
- `swift test --package-path Packages/JellyfinMusicCore`: **370 tests / 49 suites passed** (3.6 s), no warnings.

#### 2026-10-22 — app wiring and UI

- `FinMusicApp`: `PersonalFactory` (accounts, or the fixture source's in-memory `SamplePersonalServer` with `-FinMusicMockLibrary`); the library store, sync completion and reloads drive `PersonalModel`; the player's listens go to it (then to Smart Cache); `coordinator.recentTrackIDs` comes from it.
- `RootView`: one `NavigationPath` per tab and the `LibraryNavigator` environment value (Go to Album/Artist from Now Playing); connection and address changes reach `PersonalModel`.
- `PlayerViews`: heart, `…` (Go to Album, Go to Artist, Add to Playlist…, Favorite), shuffle button, "Shuffled" in Up Next; song context menus: Add to Playlist…, Favorite; rows show a heart.
- New `Views/Playlists/PlaylistViews.swift` (moved out of `LibraryView.swift`): playlists list with Smart Playlists ("On this iPhone") apart from "On Your Server", New Playlist, playlist detail (Play/Shuffle, Edit, Rename, Delete, sync/conflict status), Smart Playlist screen, Add to Playlist sheet. Album detail: Play/Shuffle; Songs: Shuffle All.
- `HomeView`: Recently Played, Heavy Rotation, Recently Added, Favorite Songs, Recommended for You, Smart Playlists (sections hidden while empty, with a hint before any listening).
- `PlaybackSystem`: the system shuffle command toggles Smart Shuffle.
- UI tests added: `testFavoriteShuffleAndPlaylistEditing` (heart → Favorite Songs, shuffle on with the song kept, swipe-delete in a playlist read back after leaving), `testNowPlayingMenuGoesToTheAlbum`. Screenshots checked from the `.xcresult` (Now Playing with heart and shuffle; playlist with Play/Shuffle/Edit).
- Live (read-only) test of the app's own client added to `LivePersonalizationProbeTests` and to the default `scripts/test-live.sh` filter.

#### 2026-10-22 — runs → `AWAITING_USER_VALIDATION`

| Command (underlying) | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore` (filtered runs during work) | PASS; shuffle/queue 28, coordinator 40, personal sync 18 (+1 retention, +1 schema), client/editing 17, insights 9, model 8 |
| `xcodebuild test … -only-testing:` the 2 new UI tests + playlist browsing + Now Playing + Home | PASS, 5/5 |
| `LIVE_FILTER=LivePersonalizationProbeTests scripts/test-live.sh` | PASS, 2/2 (GET only): the app's client reads all 4 playlists completely (equal to the sync listing), access: owned 2 → edit+delete, public 2 → neither; favorites 0 |
| `scripts/test.sh` (`swift test … --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=<iPhone 18 Pro, iOS 27.0>' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), simulator shut down first, final code | **PASS**, exit 0, 1,029 s (≈10 min the known diagnostics timeout). Package **371 tests / 49 suites**; app `total=36 passed=28 failed=0 skipped=8` (+2 new UI tests) |
| `scripts/build.sh` (`xcodebuild build … -quiet`), final code | **PASS**, exit 0, 0 warnings |
| `LIVE_APP=1 scripts/test-live.sh`, final code | Package live suites all passed (server, library probe, playback probe, download engine, personalization probe); app on the Simulator: `playerArtworkLoads` Passed, `backgroundSessionDownloadPlaysOffline` Passed, 102 s. (The exit code of this run was lost in my output filter, so it was re-run without `LIVE_APP`.) |
| `scripts/test-live.sh` (package live, default filter), final code | **PASS**, exit 0, **13 tests / 5 suites**, 56 s |

**Verified automatically:** every Phase 06 acceptance item with mocks — shuffle variety on small/large/degenerate libraries, queue restore (queue, coordinator relaunch, pre-Phase-06 snapshots), plays vs skips, no duplicate report after a dropped connection (play and playlist edit), smart-list derivation, playlist conflicts (changed on server, shared entry IDs, not permitted, gone, renamed, not applied), entry IDs re-resolved for offline edits, multi-account separation (sync refuses another account's client; stores separate; model switches) — plus the client's wire format and the read paths against the real server.

**NOT VERIFIED:**
- **Any live write** (favorite, play report, playlist create/rename/add/remove/move/delete): no dedicated test account was authorized in this session, so live tests stayed read-only on the configured account. The wire format is unit-tested and the server behavior comes from the v12.1 source. The iPhone steps (2–8, 14) are the first real writes; use a test playlist.
- Everything on the iPhone (steps above), including Smart Shuffle feel, Home with real history, and Go to Album/Artist on iOS 18.5.
- The deferred Phase 05 A1–A7, steps 4, 9, 12, 16, and Phase 04 P1–P3.

**Decisions:** see `docs/ARCHITECTURE.md` › Verified in Phase 06 (play reports via `MarkPlayed` with the listen's time, not session reports; local-only Smart Playlists; history kept 400 days; Shuffle All capped at 5,000 songs; create/delete online only).


#### 2026-10-22 — iPhone validation, round 1 (user report) → back to `IN_PROGRESS`

**User report, as given:** "hangs when i first played a song and also took a long time to initially start up, hung when first pressing the ..., hung for a bit when pressing the heart, hung when pressing + to create playlist, there should be a hitbox throughout the entire length of the box containing the playlist's title, icon, and songs. dragging and dropping the songs looks a bit buggy as after i drop then the song disappears for a bit then reappears rather than being more responsive. id also like for the songs that i drag and drop to be confined within the (container) theyre in for cohesion rather than being able to slide the picked up songs side to side. i did get the errors for deleting copys and moving them but i would like it if it just deletes whichever one i delete and allows me to move either copy." The user asked for a new session to make these changes. Nothing was approved; no other step results were reported.

- **R1 Hangs:** slow first launch; a hang at the first song played, the first `…`, the first heart tap, and `+` (New Playlist). Not measured yet. Candidates to check, not conclusions: first-use costs under the debugger (keyboard for the name alert, haptics from `.sensoryFeedback` on the heart, the first `Menu`), audio-session activation at first play (`PlaybackSystem`, Phase 04; compare F3), and main-actor work added in Phase 06 (`PersonalModel.contents` counts copies per row, which is quadratic; every personal write reloads `LibraryModel`, which re-queries Home and other screens).
- **R2 Tap area:** a playlist row (icon, name, song count) must be tappable over its whole width. Likely the Add to Playlist sheet, where the `Button` label `PlaylistRow` only spans its content. Check every custom-button row.
- **R3 Drag and drop:** after a drop the song disappears briefly, then reappears. Likely cause: `PlaylistContents.Row.id` is the position in the playlist, so ids change on reload, and the screen reloads twice (the view's own reload, plus `LibraryModel.revision` 250 ms later).
- **R4 Drag stays in its column:** the picked-up song shouldn't slide sideways out of the list's container.
- **R5 Copies:** remove exactly the copy the user deletes, and allow moving any copy, instead of the "Remove All Copies" / "first copy only" messages. Jellyfin 12.1 can't do this directly (shared `PlaylistItemId`), so it needs combined server requests (see the handoff prompt).

**Uncommitted state:** all Phase 06 work above is in the working tree, uncommitted, at HEAD `phase-05-approved`. Don't discard it.

#### 2026-10-23 — round-1 fixes (new session) → `AWAITING_USER_VALIDATION`

**Baseline (before editing):** state matched the handoff: Phase 06 files modified/untracked at HEAD `phase-05-approved`; Xcode 27.1 (27A9275), not running; simulators iOS 27.0/27.1; iPhone "Crazynuget" `available (paired)`. `scripts/test.sh` (simulator shut down): PASS, exit 0, 1,032 s; package **371 tests / 49 suites**, app `total=36 passed=28 failed=0 skipped=8`. No difference.

**R1 — hangs: measurements.** Signposts were added first (Points of Interest, `Signposts.poi`, see ARCHITECTURE › Responsiveness). Then on the simulator (iPhone 18 Pro, iOS 27.0, Debug build, **no debugger**): `xcrun xctrace record --template 'Time Profiler' --device <sim> --launch -- FinMusic.app -FinMusicInMemoryAccounts -FinMusicMockLibrary sample -FinMusicResetPlayback`, with the new UI test `testFirstUseStepsRespond` attached to that app (`TEST_RUNNER_FINMUSIC_ATTACH=1 xcodebuild test-without-building … -parallel-testing-enabled NO`), and the trace's `os-signpost`, `potential-hangs` and `time-profile` tables exported with `xctrace export`.

| Step | Main thread (simulator) | Cause | In our code? |
|---|---|---|---|
| Launch | `App init` 381–538 ms (Accounts 95–111, Playback 262–412 of which `setCategory` 87–132, Downloads 5–10); first frame (`Root appeared`) 1.8 s after process start | `App init` is mostly **blocked** on system services (audio-session category XPC, `MPRemoteCommandCenter`, URL session setup: 19 ms of CPU samples in the 262 ms Playback interval); after it, SwiftUI's first render and scene setup (222 ms CPU in 1.45 s) | Partly: the category must be set before playback, so it stays. Nothing heavy of ours |
| First song | 82 ms of main-thread work, no hang; audio 590 ms after the tap (`Play` → `Playing`) | iOS logged `AVAudioSession_iOS.mm:978 This method can lead to UI unresponsiveness if called on the main thread` for our `setActive(true)` (34 ms here) | **Yes → fixed:** activation runs off the main thread |
| Open Now Playing | 448 ms microhang | sheet transition + first SwiftUI render; ours inside it: `MPVolumeView` 9 ms, route picker 5 ms, `…` menu view 10 ms | No (small) |
| First `…` | 399 ms microhang | `UIContextMenuInteraction … presentationForPresentingViewController` (UIKit's first context menu): 142 of 186 ms; our menu builder 13 ms | **No: iOS first-use** |
| First heart | 74 ms, no hang | but it caused 2 `Library reload`s + 3 `Personal reload`s: the local save and the server's answer each signalled a library change, so every visible library screen re-queried twice | **Yes → fixed:** personal changes have their own signal (`personalChanges`, `PersonalModel.revision`) |
| First New Playlist | 678 + 282 ms hang | `UIAlertController` presentation + first keyboard (`UIKeyboardSceneDelegate`, `UIInputWindowController`) | **No: iOS first-use (keyboard)** |
| (test harness) | 2.48 s + 0.74 s + 0.71 s hangs | XCUITest attaching: UIKit loads its accessibility bundles (`_accessibilityInit` → `dlopen`), then accessibility snapshots on the main thread | Not app behavior |

- Wall-clock times of the same steps in the UI test (tap → result on screen, including ~1.4–1.7 s of XCUITest query overhead): launch 7.2–9.2 s, first song 1.5–1.6 s, Now Playing 1.5–1.7 s, `…` 1.7–2.8 s, heart 1.5 s, New Playlist 2.3–2.4 s.
- `PersonalModel.contents` counted copies per row (quadratic). Now linear (`playlistContentsAreLinearInTheirLength`: 8,000 entries well under the 2 s limit). It wasn't a measurable cost with the sample library.
- The heart re-renders every visible row that shows a favorite mark (they read `favorites`). On screen that's ~10–15 rows; the 74 ms total includes it. Left as is.
- **On the iPhone: NOT MEASURED.** I asked to run the same recording on the iPhone (real launch with no taps, plus the UI test with the sample library); the user answered **"Not now"**. The device-only costs couldn't be measured: the first haptic of `.sensoryFeedback` on the heart (CoreHaptics loads on first use; the simulator has no haptics), audio hardware at the first play, iOS 18.5, and the debugger. **Plainly:** the first context menu, the first keyboard (New Playlist), the first haptic and framework loading at launch are iOS/debugger first-use costs that the app can't remove. Under Xcode's debugger they are much slower than from the Home Screen (re-check R1a/R1b). What was in our code (session activation on the main thread, the reload cascade, the quadratic count) is fixed.

**R2 — tap area.** `AddToPlaylistView`: the plain-style `Button`'s label (`PlaylistRow`) was only as wide as its content, so `contentShape` covered just the icon and text. It now spans the row (`frame(maxWidth: .infinity)` + `contentShape`). Every other plain-style link was checked: album tiles (Library grids, Home shelves) and Smart Playlist tiles got the same full-frame shape; track rows, queue rows and the mini player already spanned their width. UI test `testAddToPlaylistRowAndRemovingOneCopy` taps the empty right end (92 % across) of a row: the song is added.

**R3 — drag and drop.** Cause: `PlaylistContents.Row.id` was the position in the playlist, so after a reload every shifted row had a new identity and was redrawn as removed and inserted; the screen also reloaded twice (its own reload, then `LibraryModel.revision`). Now:
- Rows are identified by song + copy number.
- A drop or delete shows the package-computed result at once (`PlaylistContents.moving/removing`, the same rules a reload applies).
- Edits are saved in order (chained).
- One store-driven reload yields the same rows.
- The read-back that completes an edit is stored in the same transaction that deletes the edit (no moment with an add shown twice).
- Tests: `rowsKeepTheirIdentityFromTheDropUntilTheServerConfirmsIt` (the drop result = the offline reload = the confirmed list, same row IDs), `quickEditsAreSavedInTheOrderTheyWereMade`.

**R4 — drag stays in its column.** Two causes:
- `.onMove` was set outside edit mode, where iOS makes a long press start a free (2-D) drag.
- **A bug:** the edit mode was applied to the `List` inside `.toolbar`, so the toolbar's Edit button toggled a different edit mode and the list never showed its handles (found from a simulator screenshot: Edit in its "Done" state, no handles).

Now `onMove` is active only in edit mode, the edit mode is applied outside the toolbar, and songs move by their handles. There UIKit moves the row only up and down. Up Next follows the same rule. This is supported SwiftUI API, so no custom drag was needed. UI test `testPlaylistReorderingUsesTheEditHandles`: a long press opens the song's menu; in Edit, a handle dragged two rows up **and 220 pt to the left** lands where dropped (screenshots checked). Verified on iOS 27 only; iOS 18.5 is re-check R4.

**R5 — copies.** Designed from the v12.1 source (read-only) and SDK 3.3.0 `Paths` (`AddItemToPlaylist(ids, position, userId)`, `GetPlaylist` → `ItemIds`):
- A `PlaylistRebuild` removes every copy, then adds back each copy that stays at an explicit `position` counted over **all** entries (`ItemIds`, which includes entries this user can't see).
- The rebuild is saved in `pending_change.attempt` and resumed after interruptions. Each request is read back; a list that is no step of the rebuild becomes a conflict, and a new conflict `interrupted` says copies may be missing.
- Single requests remain where they're exact (own entry IDs; songs present once; safe 12.1 moves). A missed single Move is redone as a rebuild: the source showed that 12.1's `MoveItemAsync` misplaces entries next to a later copy, or next to hidden or deleted-song entries.
- `POST /Playlists/{id}` with `Ids` is not used, so no question to the user was needed.
- `FakePersonalServer` now has the 12.1 semantics: visibility, deleted-song entries, positioned adds over all entries, removal dropping unresolved entries, and the server's own move arithmetic.
- Tests: every copy removed and moved to every position on 4 playlists (copies, hidden, deleted-song entries; hidden entries kept), interruption before / after / at the read-back of each step followed by a relaunch (state `sent` with the rebuild, the target shown meanwhile, the final list exact, copies removed once), concurrent edit halfway → `interrupted` with nothing more sent, a copy the server didn't take back → `interrupted`, then Try Again finishes it, entries with own IDs → single requests, Move fallback next to a deleted song, the wire format of `position`, `ItemIds` with dashed GUIDs. Two deliberate mutations (positions without hidden entries; always a single Move) each made the exhaustive test fail.
- **Live, read-only (own account, GET only):** `ItemIds` present on all 4 playlists; for the 35-entry one, `ItemIds` = listing (35, 0 hidden), and every entry ID = its song ID. **Live writes NOT VERIFIED** (no dedicated test account authorized).

**Changed files (this session):**
- Package: `Personal/PlaylistEditing.swift`, `Personal/PersonalSync.swift`, `Personal/PersonalStore.swift`, `Personal/PersonalClient.swift`, `Personal/PersonalModel.swift`, `Storage/LibraryWriter.swift`, `LibraryModel.swift`, `Playback/PlaybackCoordinator.swift` (signposts), `Mock/SamplePersonalClient.swift`, new `Signposts.swift`.
- Tests: `PersonalClientTests`, `PersonalSyncTests` (+ suite "copies with shared entry IDs"), `PersonalModelTests`, `Support/FakePersonalServer`, `LivePersonalizationProbeTests`.
- App: `FinMusicApp.swift`, `Playback/PlaybackSystem.swift`, `Views/RootView.swift`, `Views/Playlists/PlaylistViews.swift`, `Views/Player/PlayerViews.swift`, `Views/LibraryView.swift`, `Views/HomeView.swift`.
- UI tests: `FinMusicUITests.swift` (+3 tests).
- No `project.pbxproj` change.

**Runs (2026-10-23, final code):**

| Command (underlying) | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore` (filtered runs during work) | PASS; personal suites 47 tests, then the whole package |
| `xcodebuild test-without-building … -parallel-testing-enabled NO -only-testing:` the 5 Phase 06 UI tests (simulator, iOS 27.0) | PASS 5/5 (after fixing the tests' own taps hidden by the mini player) |
| `LIVE_FILTER=LivePersonalizationProbeTests scripts/test-live.sh` | PASS, 2/2, GET only |
| `scripts/test.sh` (`swift test … --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=<iPhone 18 Pro, iOS 27.0>' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), simulator shut down first | **PASS**, exit 0, 532 s. Package **384 tests / 50 suites**; app `total=39 passed=31 failed=0 skipped=8` (+3 UI tests) |
| `scripts/build.sh` (`xcodebuild build … -quiet`) | **PASS**, exit 0, 0 warnings |
| `scripts/test-live.sh` (package live, default filter, read-only) | **PASS**, exit 0, **13 tests / 5 suites**, 60 s |

**NOT VERIFIED:** everything on the iPhone (R1–R5 re-checks above, including iOS 18.5 drag behavior and the device first-use costs); any live write (favorite, play report, playlist create/rename/add/remove/move/delete, the copy rebuild); the deferred Phase 05 A1–A7, steps 4, 9, 12, 16 and Phase 04 P1–P3.

#### 2026-10-25 — iPhone validation, round 1 (user report) and fixes (status stays `AWAITING_USER_VALIDATION`)

**User report, as given:** "1 passed, 2 is working as intended, although the app hangs for a while after first playing a song. 3 passes, 4 passes, 5 the light theme is extremely white. id like it to be less of a "flashbang", 6 i dont understand, 7 i dont understand, 8 pass, 9 the lyrics are changing correctly but it would be nice to have each word progressively highlight like how apple music does it or how karaoke videos do it. actually when i tap one a line and it seeks the lyrics get out of sync with the song and seem to move ahead from what they should be and it made the play icon turn into a pause icon in the playing now screen. unable to test 11 since i havent dont the setup for lrclib, 13 and 14 pass, 15 unchecked. Also i need the steps to setup lrclib"

Passed per the user: 1, 2, 3, 4, 8, 13, 14. Not tested: 10, 11, 12 (no LRCLIB setup), 15, 16, 17.

- **L1 — light theme too white (step 5): fixed.** Light mode now uses soft grays instead of pure white: `Palette.background` (#E5E5EA) behind every screen and `Palette.card` (#F0F0F3) for grouped rows (`themedBackground()` / `themedRows()` in `Theme.swift`, applied to every list, grid, form and sheet, and to Now Playing without cover colors). Dark mode keeps the system colors. Screenshots reviewed (light: Home, Album, Now Playing, Settings).
- **L2 — settings 6 and 7 unclear: fixed by renaming and explaining.** "Album Artwork Size" → **"Album Grid Size"**, "Artwork Colors in Now Playing" → **"Now Playing Uses Cover Colors"**; the Appearance footer now says what each does.
- **L3 — word-by-word lyrics (step 9 request): added.** The current line lights up word by word with a soft sweep (iOS 18 `TextRenderer`; time carried forward between the player's half-second updates; 30 fps, only while playing). Word timings come from the lyrics when they have them: enhanced LRC `<mm:ss.xx>` tags (previously discarded) and the server's `LyricDto` `Cues` (UTF-16 `Position`/`EndPosition`, ticks; verified in v12.1 `LrcLyricParser`/`LyricLineCue` and SDK `LyricLineCue`). Otherwise each line's time is spread over its words by length (about 0.07 s per character, at least 0.6 s, never past the next line), which is an estimate. Reduce Motion lights whole words without the sweep. New setting Settings › Lyrics › "Highlight Words as They're Sung" (on by default). **Crash found and fixed during testing:** the first version's renderer was main-actor code (the app target's default) and SwiftUI drew the text off the main thread: `EXC_BREAKPOINT` in `swift_task_checkIsolated` from `WordSweep.draw` (simulator crash report 2026-10-25 21:50). `WordSweep` and `WordIndex` are now `nonisolated`; no crash in 4 further UI-test runs and the full suite. Saved lyrics from before this change still load (no `words` field). How many of the user's lyrics carry word timings is NOT VERIFIED (the live probe couldn't sign in, below).
- **L4 — after tapping a line, lyrics run ahead and the play/pause icon changed (step 9): investigated, not reproduced, needs the user's details.**
  - App logic: `seek(to:)` never changes `wantsToPlay` (which alone drives the play/pause icon), and nothing else is hit by a lyric tap. New UI-test step: paused, a tap moves to the line, keeps "Play", and the lyrics follow from the tapped line after pressing play (simulator, mock library).
  - AVFoundation: a new opt-in probe (`LiveSeekProbeTests`, `FINMUSIC_SEEK_PROBE=1`) captures the decoded audio with an `MTAudioProcessingTap` and finds it in a reference decode by cross-correlation. On macOS 27, over loopback HTTP and from disk, FLAC (libFLAC with and without seek table, ffmpeg, 96 kHz/24-bit, with a 1.4 MB embedded cover) and MP3 (VBR, with cover) seeks land within 0.01 s of the clock 8 s after the seek (−0.005 s typical; VBR MP3 −0.2 s without `AVURLAssetPreferPreciseDurationAndTimingKey`). So no drift reproduced with generated files.
  - The probe against the user's real files is BLOCKED: on 2026-10-25 the server answered **403 to every sign-in of the test account** (also the standard `LiveServerTests`, which passed on 2026-10-23); public info and the second alias still answer. Live sign-ins were stopped to avoid a lockout.
  - A first UI-test failure seen while testing this was the test's timing (the line was current for 2 s; the first check came 1.8 s after the tap), not drift: the snapshot times show the lines advancing at exactly 1×.
- **L5 — hang after the first song played (step 2 remark): not reproduced; same symptom as Phase 06 R1** (measured then on the simulator without a debugger: 82 ms main-thread work, and `setActive` moved off the main thread). Needs: does it happen when FinMusic is opened from the Home Screen rather than run from Xcode (the debugger loads symbols at first audio use)?
- **LRCLIB setup steps** given in the reply (unchanged mechanism: `FINMUSIC_PROVIDER_CONTACT` in `Config/Local.xcconfig`).
- Also: Album screen's header row no longer draws a separator line under the year.

| Command (underlying), 2026-10-25 | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --filter Lyrics` / `Preferences` | PASS: new suite "Lyrics word timing" (6 tests: enhanced LRC, server cues incl. UTF-16, progress, estimates, old cache files, fixture), preferences 4 |
| `FINMUSIC_SEEK_PROBE=1 FINMUSIC_SEEK_FILES=<generated files> swift test … --filter seekInFilesServedOverHTTP` | PASS, 357 s + 267 s; results in L4 above |
| `FINMUSIC_SEEK_PROBE=1 LIVE_FILTER=LiveSeekProbeTests scripts/test-live.sh`; `LIVE_FILTER=LiveServerTests scripts/test-live.sh` | **FAIL: 403 (`accessDenied`) on every sign-in** of the test account; `publicInfoAndSupportedVersion`, `unknownUserIsRejected`, `secondAliasHasSameServerID` passed. Stopped after 4 sign-in attempts. BLOCKED until the user checks the account |
| `xcodebuild test … -only-testing:` lyrics, appearance and swipe UI tests | First run: lyrics test FAILED (test timing, see L4); after the pause-first rewrite one run **crashed** (renderer isolation, see L3); after the fix 4/4 runs PASS, no new crash report |
| `testScreenshotTour` light (soft colors, cover colors off) and dark (word sweep) on iPhone 18 Pro | PASS; screenshots reviewed |
| `scripts/test.sh`, simulator shut down first | **PASS**, exit 0, 686 s. Package **437 tests / 58 suites**; app `Result: Passed total=43 passed=35 failed=0 skipped=8` |
| `scripts/build.sh` | **PASS**, exit 0, 0 warnings |

#### 2026-10-25 — iPhone validation, round 2 (user report) → back to `IN_PROGRESS`, session handed off

**User report, as given:** "I am constantly getting htte PosterBoard quit unexpectedly notification so i want you to do something about that. the lyrics tracking does not seem to be accurately following the song. it just runs the highlight through the line at the same speed rather than following the pace of the song. l2 passes, l3 was explained earlier about the lyrics in this prompt. l4 it seems like something else was causing the playing button to be a pause button and just stay on the ui even when changing songs but tapping a line is now synced properly, l5 seems to pass. Lets move this into a new chat session so give me the prompt to handoff"

- Passed per the user: **L2**, **L5** (no hang when opened from the Home Screen), **L4 lyric tap** (seek now in sync). L1 not reported.
- **PosterBoard crashes: handled (Mac-side, not FinMusic).** "PosterBoard quit unexpectedly" is the iOS Simulator's wallpaper process. 44 reports in `~/Library/Logs/DiagnosticReports` since 2026-10-22, all the same: `EXC_BREAKPOINT` in `-[PRPosterDescriptor _initWithPath:]` while PosterBoard loads its saved poster data at boot (the test scripts boot the simulator often). Erased the test simulator iPhone 18 Pro (iOS 27.0, `3C3D13CF-…`) with `xcrun simctl erase`; then two boots and an appearance change produced **no new report** (44 → 44). If it recurs, erase the other simulators the screenshot tours used (iPhone 18 Pro Max, iPhone 17e): test data only.
- **R2-1 (open) — word highlight doesn't follow the singing.** As designed in round 1, lines without word timings get an even, length-weighted sweep; the user finds that this doesn't follow the song's pace. Real pace needs word timings (enhanced LRC / server `Cues`), and how many of the user's lyrics have them is unknown (live probe blocked, below). Next session: present the options and let the user choose (e.g. word sweep only when the lyrics have word timings, line highlight otherwise; or keep an estimate). No unlicensed or paywalled word-timing source.
- **R2-2 (open) — play/pause icon stuck on "pause".** The user saw the Now Playing button show Pause and stay that way across song changes, "something else" than the lyric tap. Not reproduced or investigated yet. The icon is driven only by `PlaybackCoordinator.wantsToPlay`; candidates to check (not conclusions): states where audio stops while `wantsToPlay` stays true (`.buffering`/`.waiting` without the engine reporting `.paused`, recovery, interruption, route change, the end of the queue), and the mini-player vs Now Playing showing different state. Ask the user when it happens (after a pause from the Lock Screen/AirPods, after a call, at the end of an album, offline…).
- **Still blocked:** the server answers 403 to the test account's sign-in since 2026-10-25 (user not yet asked/answered beyond the round-1 reply). Live tests can't run until the user checks the account (Dashboard › Users).

#### 2026-10-25 — round-2 fixes (new session) → `AWAITING_USER_VALIDATION`

**Baseline.** State matched `docs/HANDOFF.md`: HEAD `9359abd` = `phase-06-approved`, the Phase 07 files uncommitted, untracked `AGENTS.md` untouched. Xcode 27.1 (27A9275), not running. Simulators iOS 27.0/27.1, all shut down; iPhone 15 Pro "Crazynuget" connected. `scripts/test.sh`: package **437 tests / 58 suites** passed; app `Result: Passed total=43 passed=35 failed=0 skipped=8`; exit 0. No difference from the handoff. PosterBoard reports: still 44, the last one from before the erase (22:16), none new during this session.

**Questions asked and answers given (2026-10-25):**
- Test account fixed? **"Not yet, skip live"**: no sign-in was attempted in this session.
- R2-2, when it happens: **"Not sure / random"**. While it showed the wrong icon: **"Music was playing"**. The follow-up answer, as given: *"It was on the triangle while music was still playing, then i tapped again and it was still the triangle but music stopped, then i tap again and then it turns into the 2 bars and plays music"*.
- R2-1, after I showed three options (real timings only / sweep over the whole line / keep the current sweep): **"Real timings only (Recommended)"**. Measuring from the iPhone's lyrics cache (read-only `devicectl` copy): **"No, skip it"**.

**R2-2: play/pause icon showed Play (triangle) while music played. Reproduced and fixed.**
- The mini-player and Now Playing use the same `PlayPauseButton`, which reads only `PlaybackCoordinator.wantsToPlay`, and there is one coordinator. So the two can't disagree; the defect was `wantsToPlay` itself.
- Fake-engine tests can't show it, because the fake reports only what a test tells it to. New suite `PlayPauseStateTests` pairs the coordinator with the **real `AVQueuePlayerEngine`** (muted, generated tones). After every step it compares `wantsToPlay`/`status` with the AVPlayer's `timeControlStatus`.
- Before the fix (4 tests, 16 issues):
  - "jump to Up Next" → `wantsToPlay=false status=paused player=playing`, still so after a seek and two Previous: **the user's symptom**.
  - "next while playing" → `status=loading player=playing`.
  - A system pause right after Next was ignored (`wantsToPlay=true`, player paused).
  - A seek in a transcode paused the song.
- Cause, from a temporary trace of the engine's KVO handler (removed again):
  - `timeControlStatus` KVO arrives synchronously on the main thread.
  - The engine's own `pause()`, `removeAllItems()` and `insert` while replacing items fire `.paused`. Then, while the new item opens, the player passes through **`.paused` at rate 1.0**.
  - The engine took both for system pauses. The coordinator (by then `.buffering`) set `wantsToPlay = false`, then ignored `.playing` because it believed the user had paused.
  - The user's exact tap sequence wasn't replayed step for step: in the reproduced state, one tap shows Pause and the music keeps playing. The state itself (Play icon over playing music, lasting across songs) is the one reported.
- Side effects of the same cause, now fixed too:
  - A failing current item reported a pause before `.failed`, so the retry task found `wantsToPlay == false` and never retried.
  - After a skip onto the buffered song, the status stayed "Loading…" (Lock Screen rate 0, lyrics animation paused).
- Fix:
  - `AVQueuePlayerEngine`: a pause is reported only at rate 0 and outside the engine's own item changes (`isChangingItems` around `setItems`/`removeAll`).
  - `PlaybackCoordinator`: `moveToCurrent` keeps `.playing`/`.buffering` for the buffered next song, and a system pause is accepted while `.loading` too.
  - After the fix, `PlayPauseStateTests` passes 4/4: play, next, jump, seek, previous ×2, pause, next while paused, play, toggle ×2, system pause, system pause right after Next, natural advance ×2, transcode seek playing and paused.
  - New fake-engine tests: `skippingToTheBufferedSongKeepsShowingPlaying`, `theSystemPausingWhileTheSongOpensShowsPlay` (both fail on the old code).

**R2-1: word highlight now follows real word timings only (user's choice).**
- `LyricsTimeline.words(of:in:)` returns words only for lines that carry their own timings (enhanced LRC `<mm:ss.xx>`, server `Cues`). Lines timed as a whole light up whole, as in round 1. The length-based estimate (`secondsPerCharacter`, `minimumLineSeconds`) is removed.
- Settings › Lyrics footer: "When synced lyrics have word timings, each word lights up as it's sung. Lyrics timed by line light up a whole line at a time."
- Test `linesTimedOnlyAsAWholeHaveNoWords` replaces the estimate test.
- Share of word-timed lyrics on the server: **NOT VERIFIED** (sign-in blocked; the user declined the iPhone-cache count). The 2026-10-23 sample had 0 of 40.

**Changed files (this session):**
- `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Playback/AVQueuePlayerEngine.swift` (unchanged before in Phase 07)
- `…/Playback/PlaybackCoordinator.swift`
- `…/Lyrics/Lyrics.swift`
- `Tests/…/PlayPauseStateTests.swift` (new), `PlaybackCoordinatorTests.swift`, `LyricsTests.swift`
- `FinMusic/Views/SettingsView.swift`
- `docs/ARCHITECTURE.md`, this file

No `project.pbxproj`, target, capability or package change; no GUI step.

| Command (underlying), 2026-10-25 | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --filter PlayPauseStateTests` before the fix | FAIL 4 tests / 16 issues (above); with the engine fix only: 3 failing (coordinator part) |
| `swift test --package-path Packages/JellyfinMusicCore` after the fixes | PASS, 441 tests / 59 suites, 13.8 s |
| `swift test … --filter 'Lyrics|PlaybackCoordinator'` after R2-1 | PASS, 71 tests / 6 suites |
| `scripts/test.sh` (`swift test … --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=3C3D13CF-…' (iPhone 18 Pro, iOS 27.0) -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), simulators shut down first | **PASS**, exit 0. Package **443 tests / 59 suites** (13.8 s); app `Result: Passed total=43 passed=35 failed=0 skipped=8` |
| `scripts/build.sh` (`xcodebuild build … -quiet`) | **PASS**, exit 0, 0 errors, 0 warnings (`xcresulttool get build-results`) |
| `scripts/test-live.sh` | **NOT RUN / BLOCKED**: the user's test account still returns 403 ("Not yet, skip live"); no sign-in attempted |

**NOT VERIFIED:** the R2 fixes on the iPhone (iOS 18.5 KVO timing may differ from macOS 27; the real-engine tests run on macOS), the round-2 re-checks below, and everything listed earlier as NOT VERIFIED.

#### 2026-10-25 — iPhone validation, round 3 (user report) and Phase 06 follow-ups (status stays `AWAITING_USER_VALIDATION`)

**User report, as given:** "r2a pass, r2b pass, r2c pass, r2d pass, r2e pass but i want it to sweep across the words eventually and to be timed to the music,l1 pass, step 10 pass, step 11 pass, step 12 pass, step 15 pass, step 17 i have lrclib but im not sure if i have the cover art archive plugin enabled, r1a pass, r1b pass because its just debugging that causes the hangs, r1c pass, r2 pass, for r3 i noticed that in my Playlists section that the bottom of the page is covered by the currently playing miniplayer also when editting allows me to still move the tile left and right when i want it to be always aligned horizontally with the list for consistency also when i drop the song into a different spot the whole ui shifts except for the song that was moved and then everything shifts back into place after a second, r4 the playlist song menu functions properly but the dragging side to side makes the song move side to side still"

- **Phase 07, passed per the user:** R2-a, R2-b, R2-c, R2-d, R2-e, L1, steps 10, 11, 12, 15 (and earlier 1–4, 8, 9 via L4, 13, 14, L2, L5).
- **Phase 07, not reported:** step 16 (comfort). **Step 17:** the LrcLib plugin is installed; whether Cover Art Archive is enabled is unknown, and the read-only re-probe needs a working sign-in (still 403).
- **Future request (recorded, not built):** a word-by-word sweep timed to the music. That needs word timings: enhanced LRC / `.elrc` files next to the songs (the server's `Cues`, already shown exactly), or a future on-device alignment of lyrics to audio (research; not part of Phase 07's approved scope, and no paywalled or unlicensed source).
- **Phase 06 (deferred checks), passed per the user:** R1a, R1b (the hangs come from the debugger), R1c, R2. The R4 long-press menu works.
- **Phase 06 R3/R4: three defects, all reproduced on the simulator and fixed as Phase 06 follow-ups.** A temporary UI test, removed afterwards, ran with xxxLarge text in light mode while a shell loop took `simctl io screenshot` frames every ~0.4 s.
  1. **Mini-player covered the last rows.** Playlists ("Sunday Morning") and Night Drive's last song stayed under the mini-player and couldn't scroll further. The stack's `safeAreaInset` didn't reach the lists' content. Fix: `RootView` measures the mini-player (`onGeometryChange`) and sets `contentMargins(.bottom, height, for: .scrollContent)` on each tab's stack. After the fix: Playlists, a playlist, an album and Library's root end above the mini-player, with no doubled gap. New UI test `testTheLastRowsScrollAboveTheMiniPlayer` (Songs scrolled to the end). With the margin removed it fails ("771.0 is greater than 736.0"); with it, it passes.
  2. **Sideways drag in Edit (R4).** Frames during a 5 s hold show the lifted row 200 pt to the left: SwiftUI's `List` (a collection view) lets it follow the finger even from the edit handle. The round-1 test only checked where it landed. Fix: in edit mode, the playlist and Up Next use the new `ReorderableRows` (UIKit table reordering in a representable, SwiftUI rows in hosted cells). Frames during the same hold: the row stays in its column, also in Up Next. Artwork and text show in the cells (environment passed in); Up Next's rows are white on the cover colors.
  3. **The list moved down and back up after a drop (R3).** The frame just after the drop shows a "Saving changes to your server…" section inserted above Play/Shuffle, pushing everything else down; it disappeared a second later. Fix: pending edits are shown in the songs section's footer; only conflicts stay above the songs. After the fix the frames after the drop are unchanged. The UI test `testPlaylistReorderingUsesTheEditHandles` now also checks that Play/Shuffle doesn't move after the edit; its drag is measured from the handles, because a table cell is taller than its row content.
- Also: Now Playing's Edit button has the identifier `upNextEdit`.

| Command (underlying), 2026-10-25/26 | Result |
|---|---|
| Temporary diagnostic UI test + `xcrun simctl io <iPhone 18 Pro> screenshot` loop (xxxLarge text, light) | Before: the 3 defects above; after: none (frames reviewed). Test removed; text size reset to default |
| `xcodebuild test … -only-testing:` `testTheLastRowsScrollAboveTheMiniPlayer`, `testPlaylistReorderingUsesTheEditHandles`, `testNowPlayingTransportRepeatAndUpNext` | First run: reorder test FAILED (drag distance measured from the row content, see 3. above); after the test fix PASS. Mini-player test with the margin removed: FAILED as intended; restored: PASS |
| `scripts/test.sh`, simulators shut down first | **PASS**, exit 0, 740 s. Package **443 tests / 59 suites**; app `Result: Passed total=44 passed=36 failed=0 skipped=8` (+1 UI test) |
| `scripts/build.sh` | **PASS**, exit 0, 0 errors, 0 warnings |
| `scripts/test-live.sh` | **NOT RUN / BLOCKED**: the test account's sign-in still returns 403 |

PosterBoard reports: still 44 (none new).

#### 2026-10-26 — iPhone validation, round 4 (user report) and fixes (status stays `AWAITING_USER_VALIDATION`)

**User report, as given:** "f06-1 i can see the bottom row but id like it to look better since its completely flush against the mini player. f06-2 passes. f06-3 passes, f06-4 it just says saving changes to your server... and doesnt change ever until i reconnect then it goes away and saves the change. step 16 the artist name and song title are pretty small in the mini player, id also like for if the song title or artist name is too long to display, then for the text to start scrolling after a little to the end then looping to the start and pausing then scrolling through slowly again. the downloads section the bottom text is covered by the mini player and has inconsistent spacing/padding from the rest of the app. I just installed the Apple Music plugin for my jellyfin server so if that will be useful to us then we can use it. Also installed the Cover Art Archive."

- **Passed per the user:** F06-2, F06-3.
- **F06-1 (spacing above the mini-player):** the bottom margin is now the mini-player's height **+ 20 pt** (`Spacing.large`) when it shows. Simulator screenshots: the last rows of Playlists, Downloads (storage note) and Home end with a gap above it.
- **F06-4 (offline note never showed): cause found and fixed.**
  - The note follows `PersonalModel.isConnected`, which followed only the account's connection state. That state changes at the next connection check, not when the iPhone loses its network, so in Airplane Mode the edits failed to send while the screen said "Saving…".
  - Now `PersonalModel.setNetworkAvailable(_:)` comes from the same `NWPathMonitor` as downloads (`PlaybackSystem.onNetworkChange`). Without a path there's no client, and the edits wait as offline changes ("N changes saved on this iPhone…"). When the path returns, the client comes back and the edits are sent.
  - Package test `withoutANetworkPathEditsWaitAsOfflineChanges`: nothing sent without a path, then sent and confirmed when it returns.
- **Step 16, mini-player text:**
  - Larger: title `.body` semibold (was `.subheadline`), artist `.subheadline` (was `.caption`), artwork 44 pt (was 40).
  - New `MarqueeText` (app `DesignSystem/MarqueeText.swift`) for both lines. When the text doesn't fit, it waits 2.5 s, then scrolls left at 28 pt/s until a second copy (40 pt behind) is back at the start, waits again and repeats. The right edge fades, and the left edge only while moving. Text that fits stays still; with Reduce Motion it stays still with "…". VoiceOver and UI tests see one static text (`accessibilityRepresentation`).
  - Checked with simulator frames at xxxLarge text ("Aurora Field, Mira Solano"). The first version drew past its box over the play/pause and next buttons (a mask alone didn't clip it); the text is now clipped to its line.
- **Downloads "inconsistent spacing/padding":** the screenshots showed song titles cut short beside an empty gap ("Tidepool R…", "Harbor Ligh…"; also "Signal L…" in playlists). `TrackRow` had a `Spacer` in its trailing group, so the title and the trailing marks shared the free width. Without it, titles use the free width and the marks and duration stay at the right edge (all song lists). Anything else the user meant is NOT VERIFIED: a screenshot was requested.
- **Server plugins:** "Apple Music" (lyarenei/jellyfin-plugin-applemusic, GPL-3.0, a fork of the iTunes plugin) is an album/artist **image and metadata** provider that scrapes Apple Music pages; it has no lyrics. Its images reach FinMusic through the normal Jellyfin image endpoint, so no client change is needed. Its terms/licensing are the server owner's concern, and the client doesn't call Apple. Cover Art Archive: installed. Step 17's read-only re-probe still needs a working sign-in (the test account returned 403; not retried).

**Changed files (this round):**
- package `Personal/PersonalModel.swift`, `Tests/…/PersonalModelTests.swift`
- app `FinMusicApp.swift`, `Views/RootView.swift`, `Views/Player/PlayerViews.swift`, `Views/LibraryView.swift` (`TrackRow`), `DesignSystem/MarqueeText.swift` (new, synchronized folder)
- `docs/ARCHITECTURE.md`, this file

A temporary diagnostic UI test was used and removed.

| Command (underlying), 2026-10-26 | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --filter PersonalModelTests` | PASS, 12 tests (incl. the new one) |
| Temporary diagnostic UI test + `simctl io` frame loop, default text and xxxLarge | Reviewed: spacing above the mini-player, Downloads/Playlists/Home ends, row titles, marquee timing and clipping (after the clipping fix) |
| `scripts/test.sh`, first run | **FAIL**, exit 1 after the package step: `PersonalSyncTests.anInterruptedRebuildResumesAfterARelaunch(.after)` failed once (`h.pending().first` was nil). It drives `PersonalSync` directly (not changed in Phase 07). Then: 6/6 runs alone and 3/3 full package runs PASS (444 / 59). Recorded as a second timing-sensitive Phase 06 test (like the one noted at the Phase 07 start); not changed |
| `scripts/test.sh`, rerun, simulators shut down first | **PASS**, exit 0, 727 s. Package **444 tests / 59 suites**; app `Result: Passed total=44 passed=36 failed=0 skipped=8` |
| `scripts/build.sh` | **PASS**, exit 0, 0 errors, 0 warnings |
| `scripts/test-live.sh` | **NOT RUN / BLOCKED**: test account sign-in (403 on 2026-10-25), not retried |

PosterBoard reports: still 44.

#### 2026-10-26 — iPhone validation, round 5 (user report) and fixes (status stays `AWAITING_USER_VALIDATION`)

**User report, as given:** "f06-1b i noticed there is a big gap in the library from the tiles and the grey text under it like "updated x seconds ago" same with the text for downloads at the bottom "Audio and artwork are counted seperately." has a large amount of blank space and it is still hidden behind the mini player. In playlists though there is a gap between the bottom playlist and the mini player as i wanted. when opening a long playlist, it has the same issue where the bottom grey text is far under the tiles and is hidden behind the mini player. M1 the mini player text is larger but i dont think i like how the title looks in that bolded font. i also dont see the title/artist/album scrolling in the playing now section or mini player which i would like for both."

- **F06-1b: works for lists ending in a row (Playlists), fails for lists ending in a footer** (Library's "Updated …", Downloads' storage note, a long playlist's note).
  - On iOS 18.5, the stack's `contentMargins(.bottom, …, for: .scrollContent)` added the room between the last rows and the footer, and the footer stayed under the mini-player. On the iOS 27 simulator the same code placed footers correctly, so the difference is iOS 18 behavior.
  - Fix: the room is now each screen's own bottom safe area (`clearsMiniPlayer()`, a clear `safeAreaInset`, on every tab root and every pushed library screen). The stack margin is removed.
  - Simulator (iOS 27): Library's "Updated 2 seconds ago" right under its rows; Downloads' storage note and the end of Songs above the mini-player with a gap.
- **iOS 18 simulator:** the user allowed installing one (2026-10-26). `xcodebuild -downloadPlatform iOS -buildVersion 18.5` and `-buildVersion 22F77` answered "not available for download" (exit 70) with Xcode 27.1. Nothing was installed. iOS 18 layout stays verified on the iPhone only.
- **M1:**
  - The mini-player title is regular weight now (the user disliked the bold).
  - Scrolling is added to Now Playing's title and artist — album line. Simulator: "Aurora Field, Mira Solano — Low Tide Signals" scrolls in Now Playing.
  - In the mini-player, the sample titles fit at the default text size, so they don't move; a line scrolls only when it's too long. Not seeing it there can mean the user's titles fit, or that Reduce Motion (the app's switch or iOS's) is on: with it, nothing scrolls. Asked in the re-check.

- **Flaky Phase 06 sync tests: cause found and fixed (test harness only).**
  - The first `scripts/test.sh` run of this round failed again in `anInterruptedRebuildResumesAfterARelaunch` (case `.readBack`; `.after` in round 4). Under 8 busy CPU loops, `anEditThatLandedBeforeTheConnectionDroppedIsNotRepeated` failed too (1 of 10 runs).
  - Cause: `PersonalSync.setClient` and every change (`record`, `edit`, `setFavorite` …) already start a flush. The tests then called `flush()`, which, once that flush had begun, asked for a **second pass**. The second pass retried the interruption the test had made on purpose, after the fake server stopped failing, so the "stopped" state the test checks was already gone. This happens only when the first flush starts before the `flush()` call (load). It is the same cause as the one-off failure noted at the Phase 07 start (`aPlayThatReachedTheServer…`).
  - App behavior is unchanged and correct: a flush asked for during a flush runs again.
  - Fix: a package-internal `PersonalSync.flushFinished()` waits for the running flush without asking for another. The harness's `connect()` and the three tests that inject an interruption use it.
  - After the fix: 5/5 full package runs, and 12/12 runs of `PersonalSyncTests` under 8 busy CPU loops, pass.
- **Another one-off, not explained:**
  - The next `scripts/test.sh` run failed once in the Phase 05 test `OfflinePlaybackTests.aSingleSongShowsItsDownloadUntilItIsDone` ("timed out: failed": a song answered with 404 didn't show as failed within ~5 s).
  - A 404 is `notFound`, which isn't retried, so slowness alone doesn't explain it. It passed 15/15 runs alone under 8 busy CPU loops and in every other full run this phase. No download code changed in Phase 07.
  - Recorded, not fixed; watch for it.

| Command (underlying), 2026-10-26 | Result |
|---|---|
| Temporary diagnostic UI test + `simctl io` frames (default text) | Reviewed: Library footer under its rows, Downloads footer and Songs end above the mini-player with a gap, Now Playing line scrolling, regular-weight mini-player title |
| `xcodebuild -downloadPlatform iOS -buildVersion 18.5` / `22F77` | exit 70, "not available for download"; nothing installed |
| `scripts/test.sh` runs 1 and 2 | FAIL (exit 1, package step): the two one-offs above |
| `scripts/test.sh`, run 3, simulators shut down first | **PASS**, exit 0, 840 s. Package **444 tests / 59 suites**; app `Result: Passed total=44 passed=36 failed=0 skipped=8` |
| `scripts/build.sh` | **PASS**, exit 0, 0 errors, 0 warnings |
| `scripts/test-live.sh` | **NOT RUN / BLOCKED**: test account sign-in (403), not retried |

PosterBoard reports: still 44.

#### 2026-10-26 — iPhone validation, round 6 (user report) → back to `IN_PROGRESS`, session handed off

**User report, as given:** "fo6-1c looks good. m1b the title looks good in the mini player, but there is no scrolling for long titles or artists or albums. I want it to scroll for both the mini player and playing now. Give me the prompt to hand this off to the next session"

- **Passed per the user:** F06-1c (room above the mini-player, footers included), M1b's regular-weight mini-player title.
- **Open, M1c: `MarqueeText` doesn't scroll on the iPhone (iOS 18.5)**, neither in the mini-player nor in Now Playing (title, artist — album), for long names. On the iOS 27 simulator it scrolls (frames at xxxLarge in the mini-player, and Now Playing at the default size, round 5). Not investigated on the device yet. Candidates to check, none confirmed:
  1. Reduce Motion on (FinMusic's Settings › Appearance switch or iOS's): `MarqueeText` stays still by design. Ask first.
  2. iOS 18 measuring: `onGeometryChange` on the line and on the hidden `fixedSize()` copy in `.background` may report equal widths, so `textWidth > boxWidth + 1` is never true. A frame inside the background, or an iOS 18 difference in how a `background` view is proposed, could cause this. Log both widths on the iPhone (os_log, private-free numbers only) or show them in a debug overlay.
  3. `.task(id:)` restarting or cancelled before the 2.5 s pause ends (e.g. the 0.5 s `elapsed` updates re-rendering the mini-player change the `Run` id).
  The iOS 18 simulator runtime can't be downloaded with Xcode 27.1, so the check runs on the iPhone (Product › Run, Console/os_log, or a temporary debug overlay).
- **Not reported this round:** F06-4b (offline note), D1 (row titles), the deferred Phase 06/05/04 lists, step 17 (needs sign-in).
- **Changed files (this round):** `FinMusic/Views/RootView.swift` (`miniPlayerClearance`, `clearsMiniPlayer()`), package `Personal/PersonalSync.swift` (`flushFinished()`), `Tests/…/PersonalSyncTests.swift`, `FinMusic/Views/LibraryView.swift` (`libraryDestinations()`), `FinMusic/Views/Player/PlayerViews.swift`, `docs/ARCHITECTURE.md`, this file. A temporary diagnostic UI test was used and removed.

#### 2026-10-26 — round 6 fixes (new session): M1c and launch states → `AWAITING_USER_VALIDATION`

- **Startup check:** HEAD `phase-06-approved` (9359abd) plus the 50 uncommitted Phase 07 entries; Xcode 27.1 (27A9275) not running; simulators iOS 27.0/27.1, all shut down; iPhone 15 Pro "Crazynuget" connected. Baseline `scripts/test.sh`: **PASS**, exit 0, package 444 tests / 59 suites, app `total=44 passed=36 failed=0 skipped=8`, as expected. PosterBoard reports: 44, no new ones.
- **Asked and answered:**
  - Reduce Motion: **"iOS's is on"**.
  - How names should behave with it: **"Always scroll"**.
  - Test account: **"Test account works"** (the 403 is fixed).
  - The user also reported: "the signin seems to need a few seconds after opening the app to relog back in. it shows me not connected to internet, then logged out, then it logs me in and starts pullingmy data". Asked whether to fix it now: **"Yes, fix it now"**.
- **M1c: cause found, no iOS 18 bug.**
  - `MarqueeText` stayed still by design whenever Reduce Motion was on (the app's switch OR iOS's, `RootView.reduceMotion`), and the user has iOS's on.
  - So no device diagnostics (os_log or overlay) were needed, and none were added.
  - Fix (user decision): `MarqueeText` no longer reads `reducesMotion`; long names always scroll, everything else still follows Reduce Motion. The Settings › Appearance footer now adds "Long song, artist and album names still scroll slowly so you can read them."
  - Simulator check (iPhone 18 Pro, iOS 27.0), temporary UI test with `-FinMusicPreferencesJSON '{"reduceMotion":true}'` (the same environment value iOS's switch sets): in Now Playing, "Aurora Field — Low Tide Signals" sits at its start at 1 s and has scrolled, with the second copy coming in, at 5 s; "Harbor Lights" (fits) stays still. The temporary test was removed.
- **Launch states: cause found in code, reproduced in package tests.**
  - At launch the library screens passed through "No Server" (Settings: "Not connected"), then "Signed Out", then, offline or while the connection check runs, "Couldn't Load Library / Couldn't reach the server.". Only then did the saved library show and the sync start.
  - Causes:
    - `AccountsModel` started empty until `start()` had awaited the registry.
    - `LibraryModel` said `.noLibrary` until its activation task ran.
    - `open()` set `.ready` before the counts were read.
  - Fix: details in `docs/ARCHITECTURE.md` › "Launch states". Now: "Loading Library…", then the saved library at once, then "Updating library…" once connected. Settings shows "Connecting to …" from the first frame. The Downloads tab shows a spinner instead of "Sign in to a server…" while the library opens.
  - Not changed: the connection check itself (alias probing, a few seconds); the saved library is usable meanwhile.
  - On the iPhone: NOT VERIFIED (re-check LF1).
- **Tests added:** `AccountsModelTests.relaunchKnowsTheSavedAccountBeforeStarting`, `LibraryModelTests.aSignedInAccountsLibraryIsLoadingBeforeItOpens`, `LibraryModelTests.anOfflineLaunchNeverShowsAFailureBeforeTheSavedLibrary`. The two library tests fail with the two `presentation` guards removed (checked, then restored). `deletingARemovedServersDataClosesAndDeletesIt` now clears the source's scope before deleting, as `AccountsModel.remove` does (registry refreshed before `onServerRemoved`).
- **Changed files (this session):** `FinMusic/DesignSystem/MarqueeText.swift`, `FinMusic/Views/SettingsView.swift` (footer), `FinMusic/Views/Downloads/DownloadsView.swift`, package `Accounts/ServerAccounts.swift` (`savedRegistry`), `Accounts/AccountsModel.swift` (launch status), `LibraryModel.swift` (`hasReadCounts`, presentation), `Tests/…/AccountsModelTests.swift`, `Tests/…/LibraryModelTests.swift`, `docs/ARCHITECTURE.md`, this file. No `project.pbxproj` change, no GUI step.

- **Live (read-only, test account, one run, suites serial):**
  - Sign-in works again.
  - Library unchanged: 917 songs, 52 albums, 312 album artists, 5 playlists.
  - Step 17, server-side metadata:
    - `/Libraries/AvailableOptions` now lists album image fetchers "Apple Music", "Cover Art Archive", "TheAudioDB" (artist: "Apple Music", "TheAudioDB").
    - It still lists **no lyric fetcher** (`lyric fetchers=[]`), and `HasLyrics` is still 174 of 917, as on 2026-10-23. So LrcLib Lyrics isn't installed, or isn't offered for the music library yet.
  - Lyrics sample: 40 of 40 answered, 27 synced, 13 plain, `withCues=0` (no word timings).
  - App-level probe: lyrics of 60 songs found 35 (all synced); artwork for 12 items loaded, second pass entirely from cache.
  - Artwork: 8/8 albums decode at 720 px.
  - Auth forms unchanged: `Authorization: MediaBrowser` and the `ApiKey` query give 200; the legacy forms give 401.

| Command (underlying), 2026-10-26 | Result |
|---|---|
| Baseline `scripts/test.sh` (simulators shut down) | **PASS**, exit 0: package 444 tests / 59 suites; app `total=44 passed=36 failed=0 skipped=8` |
| `swift test --package-path Packages/JellyfinMusicCore --quiet --filter 'LibraryModelTests\|AccountsModelTests'` | PASS, 28 tests / 2 suites. With the two `presentation` guards removed: 2 of the new tests fail (as intended), restored |
| `xcodebuild test … -parallel-testing-enabled NO -only-testing:FinMusicUITests/FinMusicUITests/testTemporaryMarqueeWithReduceMotion -quiet` (temporary, iPhone 18 Pro iOS 27.0) | PASS; frames reviewed (above); test removed, its result bundle deleted |
| `scripts/test.sh` (final, simulators shut down; `swift test … --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=3C3D13CF-24BE-4218-95A6-ED96976D2277' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`) | **PASS**, exit 0, 779 s. Package **447 tests / 59 suites**; app `Result: Passed total=44 passed=36 failed=0 skipped=8` |
| `scripts/build.sh` (`xcodebuild build … -resultBundlePath build/Build.xcresult -quiet`) | **PASS**, exit 0, 0 errors, 0 warnings |
| `scripts/test-live.sh` (`swift test --package-path Packages/JellyfinMusicCore --no-parallel --filter 'LiveServerTests\|LiveLibraryProbeTests\|LivePlaybackProbeTests\|LiveDownloadEngineTests\|LivePersonalizationProbeTests\|LiveVisualsProbeTests'`) | **PASS**, exit 0, 79 s, 15 tests / 6 suites. No library, favorite, playlist or play-state writes |

PosterBoard reports: still 44. No temporary diagnostics remain (the marquee UI test was removed before the final runs). On the iPhone, M1c and LF1 are NOT VERIFIED.

**Changed files (this round):** `FinMusic/DesignSystem/ReorderableRows.swift` (new), `FinMusic/Views/RootView.swift`, `FinMusic/Views/Playlists/PlaylistViews.swift`, `FinMusic/Views/Player/PlayerViews.swift`, `FinMusicUITests/FinMusicUITests.swift`, `docs/ARCHITECTURE.md`, this file. The new file is in the synchronized `DesignSystem` folder: no `project.pbxproj` change, no GUI step.

## Phase 07 manual validation steps (approved 2026-10-26; round-6 re-checks and other unreported steps deferred, NOT VERIFIED)

**Setup.** Optional, for steps 11–12 (LRCLIB): open `Config/Local.xcconfig` in a text editor and add the line `FINMUSIC_PROVIDER_CONTACT = <your email>` (no quotes). Then select the iPhone in Xcode and do Product › Run, signed in to your server, on home Wi-Fi. Nothing in this phase writes to the server. "Expected" is what should happen; *Failure* lists what to report.

**Artwork and navigation**
1. Library › Albums: real covers fill the grid as you scroll, within about a second each on Wi-Fi, with no stutter while scrolling fast. Also check Songs and Search (covers in the rows), Artists (round photos where the server has one, otherwise a colored circle) and Downloads. *Failure:* placeholders that stay, a wrong cover, or a cover that looks blurry.
2. Your 5 albums without a cover show a colored square with a note icon, in lists and in Now Playing (which then gets a neutral gray background).
3. Play an album song. Tap the mini-player: Now Playing grows out of its cover (zoom). The background takes the cover's colors and drifts very slowly; all text is white and easy to read. Drag down to close. On the mini-player: swipe left → next song, swipe right → previous song, swipe up → opens Now Playing. *Failure:* a swipe that does nothing, or opens instead of skipping.
4. Now Playing's bottom row: Lyrics, Shuffle, AirPlay, Repeat, Up Next. Tapping Shuffle or Repeat shows a soft highlight behind the icon when on. Up Next lists sit on the colored background (no dark boxes).

**Appearance**
5. Settings › Appearance › Appearance: Light, Dark, Automatic. Each applies at once everywhere, including Settings itself, menus and the Add to Playlist sheet. Pick an accent color: tabs, buttons and toggles take it. Force-quit and reopen: both are kept.
6. Settings › Appearance › **Album Grid Size** (renamed in round 1): Small, Medium, Large change how big the covers are in Library › Albums, so more or fewer fit in each row.
7. Turn off **"Now Playing Uses Cover Colors"** (renamed in round 1): Now Playing uses the plain light or dark background instead of the cover's colors. Turn it back on.
8. **Reduce Motion**: first the app's own switch (Settings › Appearance), then iOS Settings › Accessibility › Motion › Reduce Motion with the app's switch off. Either way: Now Playing opens as a plain sheet (no zoom), the background doesn't drift, the cover doesn't shrink on pause, and lyrics jump to the current line instead of gliding. Turn both off afterwards.

**Lyrics**
9. Play a song that has synced lyrics (a `.lrc` file on the server; most of your songs with lyrics are synced) and tap **Lyrics** (the quote bubble, bottom left). The current line is bright and bold and moves with the singing. Tap a later line: the song jumps there. Scroll the lyrics by hand: following pauses, then resumes about 3 s after you let go. *Failure:* the highlight lagging by more than about half a second, or a tap that doesn't seek.
10. A song with plain (`.txt`) lyrics: the text scrolls freely, with "These lyrics aren't synced to the song." under it. A song or album without lyrics: "No Lyrics". The Lyrics panel stays open as songs change.
11. *(Only with the setup line)* Settings › Lyrics: "Find Missing Lyrics on LRCLIB" is **off**. Read the note under it (what is sent, to whom). Turn it on, then open the lyrics of a song your server has none for: "Looking on LRCLIB…", then lyrics with "Lyrics from LRCLIB (lrclib.net)" under them, or "No Lyrics". Turn it off: those lyrics disappear again.
12. *(Only with the setup line)* Airplane Mode, lyrics of a song not looked up before: "Couldn't Reach LRCLIB" with Try Again, and playback of downloaded songs continues.

**Offline artwork**
13. Browse a few albums online, keep one album downloaded. Then Airplane Mode, force-quit and reopen: covers show in the lists you visited, the downloaded album, Now Playing and the Lock Screen. Lyrics of songs you opened online still show; others say "Lyrics Unavailable Offline".
14. Settings › Artwork: "Used" has grown. Tap **Clear Artwork Cache**: Used goes to about 0 KB. In Airplane Mode the downloaded album's cover still shows (it's kept with the download).

**Accessibility and comfort**
15. iOS Settings › Accessibility › Display & Text Size › Larger Text, at the largest size: lists wrap names over several lines instead of cutting them to a few letters, Play and Shuffle stack, Now Playing stays usable. With VoiceOver: a lyrics line reads its text and "Plays from 0:12"; the mini-player offers the actions "Next Song" and "Previous Song"; accent swatches say their color.
16. Comfort on your iPhone 15 Pro (iOS 18.5): tell me anything cramped, too small to tap, or hard to read, especially the colored Now Playing background, the zoom, and lyrics scrolling (these use iOS 18 features I could only test on iOS 27 simulators).
17. Server plugins: once LrcLib Lyrics and Cover Art Archive are installed and enabled (Dashboard › Libraries › your music library: LrcLib under lyric downloaders, Cover Art Archive under album image fetchers) and "Download missing lyrics" has run, tell me and I'll re-run the read-only probe (lyrics count, covers).

**Round-1 re-checks (2026-10-25)**
- **L1** Settings › Appearance › Light: every screen (Home, Library, an album, Search, Downloads, Settings, Now Playing with cover colors off) is a soft gray with slightly lighter rows, no bright white. Dark is unchanged.
- **L2** Settings › Appearance: "Album Grid Size" and "Now Playing Uses Cover Colors" are explained under the section (steps 6 and 7 above).
- **L3** Synced lyrics: the current line lights up word by word as it's sung. Most of your lyrics are timed by line only, so the words are spread over the line and can be a little early or late; lyrics with word timings (enhanced LRC) follow each word exactly. Settings › Lyrics › "Highlight Words as They're Sung" off: whole lines again. With Reduce Motion: words light up whole, without the sweep.
- **L4** While playing, tap a later lyric line: the song jumps there and keeps playing (Pause icon stays). Pause, tap a line: it moves there and stays paused (Play icon stays). After a tap, do the lines stay with the singing for the rest of the song? If not, tell me roughly how far ahead (half a second? several seconds?), whether it was home Wi-Fi or away, what you listen on (iPhone speaker, AirPods/Bluetooth, AirPlay), and whether Now Playing showed "Converted to AAC … by your server".
- **L5** The hang after the first song: force-quit FinMusic, open it from the Home Screen (not from Xcode), play a song. Does it still hang, and for how long?
- (L3 is replaced by R2-1 below: lines without word timings no longer sweep.)

**Round-2 re-checks (2026-10-25, second session).** Install the new build first (select the iPhone in Xcode, Product › Run), then open FinMusic from the Home Screen.
- **R2-a (button after a jump):** play an album. While it plays, open Now Playing › Up Next and tap a song several places down. Expected: the song changes, the music keeps playing, and the button shows **Pause (two bars)** in Now Playing and the mini-player. Repeat 4–5 times, mixed with Next, Previous and mini-player swipes. *Failure:* the triangle while music plays, or a tap on the button that doesn't do what its icon says.
- **R2-b (Lock Screen after a skip):** while playing, tap Next, then lock the iPhone. Expected: the Lock Screen shows Pause and its time moves; under the song title the mini-player shows the artist, not "Loading…".
- **R2-c (system pause):** while playing, take out your AirPods or turn off the Bluetooth speaker, also within a second of tapping Next. Expected: the music stops and the button turns into the triangle at once; one tap plays again.
- **R2-d (seek in a converted song):** on cellular (Wi-Fi off), play a song that Now Playing shows as "Converted to AAC … by your server". Drag the scrubber, or tap a lyric line. Expected: it jumps and keeps playing; before, it paused.
- (Round 3, 2026-10-25: R2-a … R2-e, L1, steps 10, 11, 12, 15 passed; see the work log.)

**Round-3 re-checks (2026-10-25, Phase 06 follow-ups).** Install the new build first (Product › Run), then open FinMusic from the Home Screen with a song playing.
- **F06-1 (mini-player):** Library › Playlists, scroll to the end: the last playlist sits fully above the mini-player. The same at the end of a long playlist, an album, Songs, and Search results.
- **F06-2 (Edit, sideways):** a playlist › Edit: drag a song by its handle (≡) up and down and also far to the left and right. Expected: the row moves only up and down and stays aligned with the list; it lands where you drop it. The same in Now Playing › Up Next › Edit.
- **F06-3 (no jump after a drop):** in Edit, drop a song in a new place and watch for 2 seconds. Expected: nothing above or below moves after the drop. When you tap Done, a "Saving changes…" line may show briefly *under* the songs, not above them.
- **F06-4 (offline note):** Airplane Mode, edit the test playlist (move, delete), tap Done: "N changes saved on this iPhone…" shows under the songs. Airplane Mode off: it goes away and Jellyfin's web UI shows the same order.
- (Round 4, 2026-10-26: F06-2 and F06-3 passed; F06-1, F06-4 and step 16 led to the fixes below.)

**Round-4 re-checks (2026-10-26).** Install the new build (Product › Run), open FinMusic from the Home Screen, with a song playing.
- **F06-1b:** at the end of Playlists, a long playlist, an album, Songs, Downloads and Home there's a clear gap between the last row (or note) and the mini-player.
- **F06-4b:** Airplane Mode on, edit the test playlist, tap Done: under the songs, "N changes saved on this iPhone. They're sent when you're back online." Airplane Mode off: within a few seconds the note goes away; Jellyfin's web UI shows the change.
- **M1 (mini-player text):** the title and artist are larger. Play a song with a long title or many artists (or set a large text size): after about 2.5 s the long line scrolls slowly left, the start comes round again, it pauses, and scrolls again. It never runs over the play/pause or next buttons. Short lines don't move. With Reduce Motion on, nothing scrolls and long text ends in "…".
- **D1 (song rows):** in Downloads, albums, playlists and Songs, titles use the row's width (no "Tidepool R…" beside an empty gap); the duration lines up at the right. If Downloads still looks off to you, a screenshot with what bothers you helps.
**Round-5 re-checks (2026-10-26).** Install the new build, open FinMusic from the Home Screen, with a song playing.
- **F06-1c:** Library: "Updated … ago" sits right under the category rows. Downloads: "Audio and artwork are counted separately…" right under the Storage rows and fully above the mini-player. A long playlist: its last song and any gray note under it end above the mini-player. Playlists, Songs and albums: the same gap as before.
- **M1b:** the mini-player title is no longer bold. In Now Playing, a long title or "artist — album" line scrolls after a pause and loops. The same in the mini-player for a title or artist that doesn't fit there. If nothing scrolls, check that Settings › Appearance › Reduce Motion (FinMusic's) and iOS's Reduce Motion are off.
- (F06-4b, D1 and the round-4 checks weren't reported in round 5.)
- **R2-e (lyrics):** synced lyrics: the current line turns bright and bold as a whole when it starts. There's no sweep across the words, since your server's lyrics have no word timings. Settings › Lyrics: the note under "Highlight Words as They're Sung" says it applies to lyrics with word timings.

**Round-6 re-checks (2026-10-26, new session).** Select the iPhone in Xcode, Product › Run, then force-quit FinMusic and open it from the Home Screen. Leave iOS's Reduce Motion on.
1. **M1c (scrolling names):** play a song with a long title, or many artists. In the mini-player, a title or artist that doesn't fit waits about 2.5 s, scrolls slowly left until its start comes round again, pauses and repeats. In Now Playing the same happens for the title and the "artist — album" line. Short lines don't move. The text never runs over the heart, `…`, play/pause or next buttons. *Failure:* nothing moves (screenshot of the line, please), jerky movement, or text over a button.
2. **LF1 (launch):** force-quit FinMusic, open it from the Home Screen on Wi-Fi. Expected: "Loading Library…" for a moment (or straight away your music), then your music with "Updating library…" under the Library list until it says "Updated …". No "No Server", "Signed Out" or "Couldn't Load Library" at any point. Settings › Server shows "Connecting to …" until it's connected. Repeat once in Airplane Mode: your saved music shows, with no error screen. *Failure:* any of those three screens, even briefly. Tell me which, and about how long it stayed (a screen recording helps).
3. **F06-4b (offline note):** Airplane Mode on, edit the test playlist, tap Done: under the songs, "N changes saved on this iPhone. They're sent when you're back online." Airplane Mode off: within a few seconds the note goes away and Jellyfin's web UI shows the change.
4. **D1 (song rows):** in Downloads, albums, playlists and Songs, titles use the row's width (no "Tidepool R…" beside an empty gap); the duration lines up at the right.
5. **Step 16 (comfort):** anything cramped, too small to tap, or hard to read on the iPhone 15 Pro, especially Now Playing's colored background, the zoom and lyrics scrolling.
6. **Step 17 (server plugins):** re-probed 2026-10-26 (read-only). Cover Art Archive and "Apple Music" are offered as album image fetchers, but there's **no lyric fetcher**, and the songs with lyrics are still 174 of 917. In Jellyfin's Dashboard › Plugins, check that **LrcLib Lyrics** is installed (restart the server after installing). Then Dashboard › Libraries › your music library › Lyric downloaders: tick LrcLib. Then Scheduled Tasks › "Download missing lyrics" › run. Tell me when it's done and I'll probe again.
7. **Deferred, by number:** Phase 06 R5 and steps 1–15 (Phase 06 section below; steps 2–8 change Jellyfin data, so use the test playlist; steps 13–14 report plays), Phase 05 A1–A7 and steps 4, 9, 12, 16, Phase 04 P1–P3. F3 (first long-press hang) and F4 (restart at 0:55) still wait for details.

**Still deferred from earlier phases** (report by number): Phase 06 R5 and steps 1–15 (below; R1a–R1c and R2 passed 2026-10-25, R3/R4 → F06-1 … F06-4); Phase 05 A1–A7 and steps 4, 9, 12, 16; Phase 04 P1–P3. Open issues F3 (first long-press hang) and F4 (restart at 0:55) still wait for details.

## Phase 06 manual validation steps (approved 2026-10-23; all deferred by the user, NOT VERIFIED)

**Phase 11 results (2026-10-27):** R5 (= step 5) and steps 1–15 **PASS** on the iPhone; F06-4b PASS (in step 6). Remark on step 3 recorded as P11-1 (Phase 13). Details: Phase 11 work log.

**Round-1 re-checks (R1–R5).** Install the new build from Xcode first (Product › Run), then:
- *User results 2026-10-25 (during Phase 07 round 3):* R1a, R1b, R1c, R2 **passed**; R3 and R4 **failed** (mini-player over the last rows, sideways drag, list jumping after a drop). Fixed as Phase 06 follow-ups; re-check as F06-1 … F06-4 in the Phase 07 steps. R5 and steps 1–15 still NOT VERIFIED.
- **R1a (hangs, Home Screen):** force-quit FinMusic, start it from the Home Screen (not Xcode). Note how long until Home shows. Then: play a song, open Now Playing, tap `…` (menu), close it, tap the heart, go to Library › Playlists › **+** (the name alert with keyboard). Each should react within about half a second. *Report* any step that freezes, and roughly how long.
- **R1b (hangs, from Xcode):** the same steps right after Product › Run (debugger attached). Expected: the first `…` and the first New Playlist (keyboard) may still pause noticeably: those are iOS first-use costs that the debugger makes much slower (see the work log), and they should be gone in R1a. The first song should no longer pause.
- **R1c (optional, Instruments):** Xcode › Product › Profile › Time Profiler on the iPhone, do R1a's steps, stop. The "Points of Interest" lane names each step (Play, Favorite, New Playlist, App init…); the Hangs lane shows any freeze under it. A screenshot of that is enough.
- **R2:** Now Playing › `…` › Add to Playlist…: tap the *empty right end* of a playlist's row (right of its name). It adds the song. Also tap an album tile and a Smart Playlist tile on Home just right of a short title: they open.
- **R3:** in a test playlist › Edit, drag a song to another place: it stays where dropped, with no blink or disappearing, and doesn't jump again a second later. Same after a swipe-delete.
- **R4:** outside Edit, a long press on a playlist song opens its menu (Play Next, …) and doesn't pick the row up. In **Edit**, drag a song by its handle (≡) and move your finger sideways: the row stays in the list's column, moving only up and down. The same in Now Playing › Up Next › Edit.
- **R5:** step 5 below.

Run FinMusic on the iPhone from Xcode (select the iPhone, Product › Run), signed in to your server, on home Wi-Fi. **Steps 2–5 change your Jellyfin data** (a favorite, a test playlist): use a playlist you create for this (step 3), never one you care about; you can undo everything (unfavorite, delete the test playlist). "Expected" is what should happen; *Failure* lists what to report.

**Favorites and the `…` menu**
1. Play any album song, open Now Playing. Next to `…` is a heart. Tap `…`: Go to Album, Go to Artist, Add to Playlist…, Favorite. Tap **Go to Album**: Now Playing closes and the album opens on the current tab. Open Now Playing again › `…` › **Go to Artist**: the artist's albums. *Failure:* nothing opens, the wrong album/artist, or Go to Artist greyed out for a song whose artist is in Library › Artists.
2. Tap the heart: it fills at once. Within a few seconds the song is a favorite in Jellyfin's web UI (song › heart). Back in FinMusic: the song row shows a small heart; Home shows **Favorite Songs**; Library › Playlists › Smart Playlists › **Favorite Songs** lists it. Tap the heart again: unfavorited in Jellyfin too. *Optional:* favorite a song on the web, then pull to refresh in FinMusic: it shows as a favorite.

**Playlist editing (use a test playlist)**
3. Library › Playlists › **+** › name it "FinMusic Test" › Create. Long-press three songs (from different albums) › **Add to Playlist…** › FinMusic Test (or Now Playing › `…` › Add to Playlist…). Adding a song that is already there asks "Already in …? Add Again". Check in Jellyfin's web UI: same songs, same order.
4. Open FinMusic Test › **Edit**: drag the last song to the top, swipe one song left › Delete, then Done. ⋯ › **Rename…** › "FinMusic Test 2". Refresh Jellyfin's web UI: same order, the song gone, the new name. *Failure:* a different order on the web, a song coming back, or another song removed.
5. Duplicates: add one song a second time (Add Again), and a third time. **Edit**: drag the *last* copy to the top; then swipe the *middle* copy left › Delete. Expected: no "Remove All" or "first copy" message; exactly that copy moves/goes, at once, and after a few seconds (and after leaving and reopening the playlist) the list is the same. Jellyfin's web UI shows the same order and the same number of copies. *Failure:* a copy missing or extra, a different order on the web, or "Some changes couldn't be made". (Behind the scenes FinMusic removes all copies of that song and adds the others back at their places, because Jellyfin 12.1 gives every copy the same ID.)
6. **Offline edit reconciliation:** turn on Airplane Mode. In FinMusic Test: add a song, remove a song, move a song. The playlist shows the changes at once, with "3 changes saved on this iPhone…" and a cloud mark on the added song. Turn Airplane Mode off: within a few seconds the note goes away and Jellyfin's web UI shows the same playlist. *Failure:* changes lost, applied twice, or applied to the wrong song.
7. **Conflict:** Airplane Mode on, in FinMusic remove song X from FinMusic Test. On the web (another device), remove the same song X and add it back twice (so the playlist has two copies of X), or delete the playlist. Airplane Mode off: FinMusic shows "Some changes couldn't be made" with the reason and Try Again / Discard My Changes; the web playlist is unchanged by FinMusic. Discard My Changes: the list shows the server's version.
8. Delete the test playlist: ⋯ › Delete Playlist… › Delete (needs a connection). It disappears in FinMusic and on the web. For a public playlist that isn't yours, Edit/Rename/Delete aren't offered (it says it belongs to someone else).

**Smart Shuffle and queue persistence**
9. Library › Songs › **Shuffle All** (top right). Look at Up Next ("Up Next · Shuffled"): no two songs in a row by the same artist (unless one artist dominates your library), albums mixed. Do it again two or three times: a different order each time, still spread.
10. Open an album, tap a song, open Now Playing, tap the **shuffle** button (bottom left): the song keeps playing, Up Next is shuffled. Long-press a song elsewhere › Play Next: it is the next song, before the shuffled ones. Tap shuffle again: the album continues in order from the current song.
11. Shuffle a playlist (Play/Shuffle buttons at the top), skip a few songs, pause, **force-quit** FinMusic and reopen: the same song, paused, the same shuffled Up Next, shuffle still on. Turn repeat to All on a small playlist and let it run (or skip) past the end: the next round is shuffled again and doesn't start with the songs that just ended.
12. *(Optional)* Where iOS offers a shuffle control for the playing app (e.g. some car or accessory controls), it turns Smart Shuffle on and off.

**History, Home, Heavy Rotation**
13. Listen to a few songs of one album to at least half (or 4 min) each — three or more listens of that album. Skip another song after a few seconds. Go to Home: **Recently Played** shows the album; **Heavy Rotation** shows it after 3 listens of its songs; **Smart Playlists** (marked "made on this iPhone") shows Recently Played and, after 2 listens of one song, Most Played; On Repeat needs 3 listens of a song in 14 days. Skipped songs aren't in Recently Played. **Recommended for You** shows other albums by the artists you listened to.
14. Play reports: after a song was listened to at least halfway, Jellyfin's web UI shows it as played (play count +1, last played now). A song skipped early is **not** counted. Offline: listen to a downloaded song past half in Airplane Mode, then go online: Jellyfin counts it once, with the time you listened. *Failure:* counted twice, or a skip counted.
15. Smart Cache still works from the same history: Phase 05 step 12 (two meaningful listens → Downloads › Smart Cache), and a favorite with one meaningful listen is cached too.

**Deferred re-checks from earlier phases** (Phase 05 round 2 A1–A7 and steps 4, 9, 12, 16; Phase 04 polish P1–P3): see "Phase 05 manual validation steps" below; report them by their numbers. Open issues F3 (first long-press hang) and F4 (restart at 0:55) still wait for details.

## Phase 05 work log (`APPROVED` 2026-10-22)

#### 2026-10-22 — approval → `APPROVED`

- The user replied: "APPROVE PHASE 5, push this testing phase for the next session. Give me the prompt for the next session and i will close this one". Read as explicit approval of Phase 05. "Push this testing phase for the next session" was read as deferring the round-2 re-checks, not as a `git push`: nothing was pushed.
- **Deferred by the user, NOT VERIFIED on the iPhone:**
  - Round-2 re-checks A1–A7 of the round-1 fixes (below): single-song progress ring, the offline wait and automatic resume, the hang check from the Home Screen, long-press removal in Downloads, the Tailscale switch and its banner, and details about the "Cherry Wine" restart.
  - Round-1 steps never reported: 4 (Ogg), 9, 12 (a song appears in Smart Cache), 16 (cellular quality).
  - Phase 04 polish P1–P3.
- Open issues carried forward:
  - F3, the first-long-press hang: not reproduced; the likely download-start cause was removed.
  - F4, a song restarting at 0:55 while the time kept counting: not explained; needs the user's details.
- Commit + annotated tag `phase-05-approved`.

Started 2026-10-22 in a handed-off session (the user is not available during the run; questions and decisions are recorded here instead of asked).

#### 2026-10-22 — start and baseline

- Matched `docs/HANDOFF.md`: clean tree at `phase-04-approved` (c077664); Xcode 27.1 (27A9275); simulators iOS 27.0 (iPhone 18 Pro, 18 Pro Max) and 27.1; iPhone 15 Pro "Crazynuget" `available (paired)`; Xcode was not running.
- `scripts/test.sh` (simulator shut down first): **PASS**, exit 0, 900 s. Package 213 tests / 28 suites; app `total=31 passed=24 failed=0 skipped=7`. About 10 min of it was again `xcodebuild` waiting on "Failure collecting diagnostics from simulator: Timed out after 600.0 seconds" after the tests. No difference from the handoff.

#### 2026-10-22 — live probe of single-file transcodes (read-only, own account)

`LIVE_FILTER=LiveDownloadProbeTests scripts/test-live.sh` (new opt-in `LiveDownloadProbeTests`): PASS, 15 s. Every candidate was downloaded completely to a temporary file and opened **from disk** with AVFoundation. Full table in `docs/ARCHITECTURE.md` › "Verified in Phase 05". Summary:
- `stream.m4a?audioCodec=aac&audioBitRate=256000` (also `stream.mp4`, `/universal` m4a/http): 200, MP4, **no `Content-Length`**; offline the duration is exact (FLAC 60.80 s, Ogg 88.90 s), decoding from the middle works, an `AVPlayer` seek lands exactly. **Chosen for transcoded downloads.** (Phase 04's −11850 applies to *streaming* progressive MP4 only.)
- `stream.aac` (ADTS) also plays and seeks offline, but its duration is only estimated (60.50 s for 60.80 s); not used for downloads.
- Originals (`stream?static=true`, FLAC/MP3) verify with exact durations.

#### 2026-10-22 — implementation

**Package (`Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/`):**
- New `Downloads/`:
  - `DownloadModels.swift`: partitions, `AudioQuality`, collections, jobs, files, `DownloadFailure`, `StorageUsage`, `ListenEvent`, `DownloadSettings` (defaults per the requirements, tolerant decoding), `NetworkAccess`.
  - `DownloadLocation.swift`: storage layout, ID-only file names, extension from sniffed bytes, path resolution that refuses escapes, backup exclusion and file protection, per-server deletion, job keys.
  - `AudioFileVerifier.swift`: byte sniffing (incl. `#EXTM3U`) and the AVFoundation check (audio track, duration ≈ `RunTimeTicks`, decodes at the start and the middle).
  - `DownloadDatabase.swift` (the manager's own SQLite connection) and `LibraryReader+Downloads.swift` (`downloadsSnapshot()` for the tab).
  - `DownloadSource.swift`: request builder (`stream?static=true` or `stream.m4a` AAC; favorites listing) + provider protocol.
  - `DownloadTransport.swift`: `URLSessionDownloadTransport` (foreground/background) and `FallbackDownloadTransport`.
  - `DownloadManager.swift` (actor): queue, retries, verification, atomic commits, removal, reconciliation, artwork of pinned albums, Smart Cache planning/eviction, playlist/album follow-up after syncs.
  - `SmartCache.swift`: `SmartCachePolicy` (pure scoring, eligibility, plan, commit-time eviction) and `ListenTracker`.
  - `DownloadsModel.swift` (`@MainActor @Observable`): UI state, commands, `LocalFileResolver` for the player.
- `Storage/LibrarySchema.swift`: **schema v3 appended** (download tables, `listen_event`); `LibraryReader` row helpers made module-internal; `LibraryStore.url`.
- `Playback/StreamSource.swift`: `StreamClient.source(…quality:)` (default implementation for existing clients), `LocalFileResolver`; `JellyfinStreamClient` honors AAC 128/256 for streaming.
- `Playback/PlaybackCoordinator.swift`: local files first (no stream client needed), background connect for the look-ahead, local-file failure → server, local artwork, `streamQuality`, `onListen`/`onLocalPlay` with `ListenTracker`.
- `Playback/PlaybackQueue.swift`: `QueueSource.downloads`. `Playback/AVQueuePlayerEngine.swift`: `isMuted` (tests).
- `LibraryModel.swift`: `onStoreChange`, `onSyncCompleted`. `Accounts/`: `ServerAccounts.downloadSource(for:)`, `AccountsModel: DownloadSourceProvider`. `Mock/SampleStreamClient.swift`: `SampleDownloadSource` (fixture tones through the real transport).

**App (`FinMusic/`, synchronized folders, no project changes):**
- New `Downloads/DownloadsFactory.swift` (background session + foreground fallback; fixtures use a fresh temporary folder per launch), `Views/Downloads/DownloadsView.swift` (tab: Downloading, Albums, Playlists, Songs, Smart Cache, Storage), `Views/Downloads/DownloadControls.swift` (album/playlist download button with progress, removal confirmation, retry; song context-menu items; state icons).
- Removed the placeholder `Views/PlaceholderTabs.swift`.
- `FinMusicApp.swift` (wiring; `.backgroundTask(.urlSession(…))`; server removal deletes downloads), `Playback/PlaybackSystem.swift` (`networkAccess` from `NWPath`), `Views/RootView.swift` (connection → downloads), `Views/LibraryView.swift` (download buttons, "available offline" mark on song rows), `Views/Player/PlayerViews.swift` (context menu, "Playing from Downloads"), `Views/SettingsView.swift` (Downloads and Audio Quality sections).

**Tests:**
- Package: `DownloadStorageTests` (+ `FallbackTransportTests`), `DownloadManagerTests`, `SmartCachePolicyTests`, `SmartCacheManagerTests`, `AudioQualityTests`, `OfflinePlaybackTests`, `DownloadsModelTests`; support `Support/DownloadFakes.swift`; live `LiveDownloadProbeTests` (opt-in) and `LiveDownloadEngineTests` (in the default live filter). `LibraryStoreTests`: the v1 migration test now expects `currentVersion`.
- App: `FinMusicTests/LiveDownloadTests.swift` (hosted, opt-in via `LIVE_APP=1`); UI test `testDownloadingAnAlbumShowsItInDownloadsAndPlaysIt`.
- `scripts/test-live.sh`: `LiveDownloadEngineTests` added to the default filter; `LIVE_APP=1` also runs `LiveDownloadTests`.

**Acceptance items → tests** (`phases/05-downloads.md`):

| Item | Tests |
|---|---|
| Interrupted transfers | `anInterruptedTransferIsRetriedAndCompletes`, `aRelaunchResumesQueuedAndInterruptedJobs` (manager killed mid-transfer; staging leftover deleted; jobs resume), `removingDuringATransferCancelsIt`, `aCutOffOneIsNot` (truncated M4A fails verification) |
| Resume / retry | `transientFailuresBackOffThenFailAndCanBeRetried`, `offlineJobsWaitWithoutUsingAttempts`, `anExpiredSessionStopsAllTransfersUntilANewConnection`, `anOriginalThatFailsVerificationIsFetchedAsATranscode`, `FallbackTransportTests` |
| Cache eviction invariants | `overTheLimitTheLeastUsefulCachedSongsGoFirst`, `cachedFilesAreKeptWhenThereIsRoom…`, `commitTimeEvictionTakesOnlyLessUsefulSongs`, `aNewCacheFileOnlyDisplacesLessUsefulOnes` (2 cases) |
| Pinned protection | `pinnedSongsAreNeverPlannedOrEvicted`, `evictionNeverTouchesPinnedFiles` (limit → 0), reconciliation keeps unknown Pinned files, `aPinnedDownloadSupersedesTheCachedCopy` |
| Threshold selection | `twoMeaningfulListensWithinFourteenDays…`, `aFavoriteNeedsOneMeaningfulListen`, `listensBecomeMeaningfulAtHalfTheSongOrFourMinutes`, `seekingDoesNotCountAsListening`, `onlyEarlyUserSkipsAreSkips`, `oneListenIsNotEnoughButAFavoriteWithOneIs`, `meaningfulListensAndSkipsAreReported` |
| Quality selection | `downloadsUseTheOriginalWhenItPlaysAndASingleM4AOtherwise`, `streamingFollowsTheNetworkQuality`, `defaultsMatchTheRequirements`, `streamsUseTheQualityTheAppSets`, `manualDownloadsUseTheDownloadQualityAndCellularSetting`, `repeatedListensFillTheCacheOnWiFiOnlyAt256kAAC` |
| Per-server isolation | `accountsAndServersNeverShareFiles`, `modelDownloadsAndResolvesLocalFilesForItsScopeOnly` |
| No-network playback | `downloadedSongsPlayWithoutTheServer` (zero server requests), `aSongThatIsNotDownloadedWaitsForTheServerAndIsNeverSkipped`, `offlineTheSavedDownloadsStillOpen`; hosted `LiveDownloadTests` with the real player on iOS |
| Relative paths after a container change | `filesStillResolveAfterTheContainerPathChanged` |
| Missing/orphan reconciliation | `launchReconciliationRepairsMissingAndOrphanFiles`, `pinnedFilesOfAnInterruptedRemovalAreCleanedUp` |
| HLS rejection | `hlsResponsesAreRejected` (playlist bytes, `mpegurl` type, verifier), `playlistsErrorPagesAndEmptyFilesAreRejected` |
| File-name sanitization | `relativePathsComeFromIDsOnly`, `hostileNamesAreRefusedOrHashed`, `storedPathsOnlyResolveInsideThePartitions`, `filesAreRecognizedByTheirBytes` |
| Backup exclusion, migration | `rootsAreExcludedFromBackupAtEveryLaunch`, `aVersion2DatabaseGainsTheDownloadTablesAndKeepsItsLibrary` |

**Decisions (made without the user; please confirm or overrule):**
1. **Transcoded downloads are AAC in M4A** via `stream.m4a` (probe above), at 256 kbps (Smart Cache, and originals the iPhone can't play) or 128 kbps when chosen.
2. **File layout adds a user folder**: `<Pinned|SmartCache>/<server>/<user>/<item>.<ext>` instead of `<server>/<item>.<ext>`, so two accounts of one server stay apart.
3. **Downloads keep using the library database** (schema v3) through a **second write connection** owned by the download manager. If the library database is ever rebuilt (corrupt or newer), pinned files survive and are registered again once their songs are synced.
4. **Background transfers** use a background `URLSession` (no capability needed) with a **foreground fallback** after 20 s without data or on a connection error. The background daemon holds the request (with the `Authorization` header) until the transfer ends; resume data of foreground transfers stays in memory only.
5. **Smart Cache is on by default** (2 GB, Wi-Fi only), per "per-user off switch" in the phase file. Settings are one set per iPhone, not per account.
6. **Manual downloads may use cellular** by default ("Download over Cellular" switch in Settings).
7. **Removing a server deletes its downloads**; signing out keeps them hidden until you sign in again.
8. Removing an album keeps songs that a downloaded playlist (or a single-song download) also holds.
9. Downloaded albums and playlists follow the server after each library sync (new songs downloaded, songs taken out of a playlist removed); songs deleted on the server stay downloaded.
10. Artwork: pinned albums get a 720 px cover stored with the downloads (Now Playing and the Lock Screen work offline). The artwork **disk cache** remains Phase 07; its 500 MB budget is stored and shown in Downloads (0 bytes until then).
11. "Skip" for Smart Cache = moving on by Next/Previous/jump after < 30 s heard; "meaningful" = half the song or 4 min heard. Favorites come from the server's `IsFavorite` filter (read-only).

#### 2026-10-22 — runs → `AWAITING_USER_VALIDATION`

| Command (underlying) | Result |
|---|---|
| `scripts/test.sh` (`swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=<iPhone 18 Pro, iOS 27.0>' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), simulator shut down first, final code | **PASS**, exit 0, 948 s (≈10 min of it the known "collecting diagnostics" timeout). Package **281 tests / 38 suites** (213 → 281; the live suites are counted and skip without credentials). App `total=33 passed=25 failed=0 skipped=8` (new: the download UI test passed; new skip: opt-in `LiveDownloadTests`) |
| `scripts/build.sh` (`xcodebuild build … -quiet`), final code | **PASS**, exit 0, 0 warnings, 0 errors |
| `xcodebuild test … -only-testing:FinMusicUITests/FinMusicUITests/testDownloadingAnAlbumShowsItInDownloadsAndPlaysIt` | PASS on the Simulator (first run failed only on a storage-row check below the fold; fixed by scrolling). Screenshots checked: album "Downloaded" with offline marks on each song; Downloads tab with Albums, Songs, Smart Cache, Storage |
| `LIVE_FILTER=LiveDownloadProbeTests scripts/test-live.sh` | PASS, 15 s (table in `docs/ARCHITECTURE.md`) |
| `LIVE_FILTER=LiveDownloadEngineTests scripts/test-live.sh` | PASS, 2.6 s: FLAC original → `.flac` 30.15 s (server 30.15), Ogg → `.m4a` 48.95 s (server 48.95), both verified offline; 2 pinned artwork files; favorites listing answered (0 favorites); a second reconciliation found nothing |
| `LIVE_APP=1 scripts/test-live.sh` (12:4x, before the last small changes listed below) | **PASS**, exit 0, 106 s. Package live **11/11** (incl. `LiveDownloadEngineTests`; earlier suites unchanged: 917 songs, auth matrix, artwork 8/8). App on the Simulator: `LiveArtworkTests` 4/4; `LiveDownloadTests`: **background-session** download of a FLAC song in 1.8 s, `.flac` 6,295,919 B, root excluded from backup; real player with a source provider that always fails: playing, delivery `.local`, 0 server requests, seek to the middle works |
| `LIVE_APP=1 LIVE_DEVICE=00008130-0010488810EB8D3A LIVE_FILTER='LiveServerTests/publicInfoAndSupportedVersion' scripts/test-live.sh` | **PASS on the iPhone 15 Pro (iOS 18.5)**, exit 0, 1,220 s (Xcode reported "Unlock Crazynuget to Continue" and waited until the phone was unlocked). `LiveArtworkTests` 4/4. `LiveDownloadTests`: **background-session download in 3.1 s** from the test server address, file protection `NSFileProtectionCompleteUntilFirstUserAuthentication`, offline playback through `AVQueuePlayerEngine`: playing, `.local`, 0 server requests, seek to the middle 15.5 s |
| `LIVE_APP=1 scripts/test-live.sh` (final rerun, 17:0x) | **FAILED for an environmental reason, exit 1, 758 s:** every request, including the unauthenticated `/System/Info/Public`, ended in `.timedOut` (package 11/11 failed, app 2/2 failed). The Mac had moved to another network (a 172.x address instead of the home LAN; internet worked: apple.com 200). The server wasn't reachable from the Mac; no code path was involved. Not rerun: the server address can't be changed by this session |

Changes made **after** the last passing live run (covered by unit tests, the final `scripts/test.sh` and build, not by a live rerun): `StreamSource.bitRate` / `PlaybackCoordinator.transcodeBitRate` (Now Playing shows the real AAC bit rate), a Smart Cache commit is dropped if the song was pinned meanwhile, promotion of cached copies only at equal quality, and the app's `FallbackDownloadTransport` (unit-tested with fakes; the hosted live test uses the background session directly).

**Verified automatically:** every acceptance item in the table above; schema v2 → v3 migration; HLS/redirect/401/404 handling; offline playback with zero server requests (package fakes; real player on the Simulator and the iPhone); background-session downloads on the Simulator and the iPhone (test server address, app in the foreground).

#### 2026-10-22 — second handed-off session: re-verification (status unchanged: `AWAITING_USER_VALIDATION`)

The original Phase 05 handoff prompt was pasted into a new session. It expected a clean tree at `phase-04-approved`, but the tree held this phase's uncommitted, complete work. **I didn't redo the phase or discard any work.** Following `docs/WORKFLOW.md` (startup step 3: fix current-phase defects only), the session reviewed the code, fixed one defect and re-ran the gates.

- Environment: Xcode 27.1 (27A9275), not running at the start; simulators unchanged; iPhone 15 Pro "Crazynuget" `available (paired)`.
- Baseline `scripts/test.sh` on the code as found (simulator shut down first): **PASS**, exit 0, 3,564 s. Package 281 tests / 38 suites. App `total=33 passed=25 failed=0 skipped=8`. Same counts as above. It was slow because the live package tests ran alongside it, and it hit the known 600 s "collecting diagnostics" timeout.
- **Defect fixed (`DownloadManager`):** a cancelled transfer that ended late, after the same song had been removed and downloaded again, cleared the new transfer's queue entry in its `finish`. The queue then started a third, duplicate transfer of that song. Through its post-`await` checks, the stale run could also commit, retry or fail on the new job's behalf. **Fix:** each run gets a run ID per job key; `finish` and every post-`await` check (`isCurrent`) act only for the run that owns the key. **Regression test:** `aCancelledTransferThatEndsLateDoesNotDisturbTheNextOne`, with the new fake answer `.hold` that ignores cancellation until released. It **failed before the fix** (3 requests instead of 2) and passes after it; 15/15 repeat runs, together with the other transfer tests, passed.
- Changed files: `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Downloads/DownloadManager.swift`, `Tests/JellyfinMusicCoreTests/DownloadManagerTests.swift`, `Tests/JellyfinMusicCoreTests/Support/DownloadFakes.swift`, `docs/ARCHITECTURE.md` (one line under "Download engine"), this file.

| Command | Result |
|---|---|
| `scripts/test.sh` (same underlying commands as above), simulator shut down first, final code | **PASS**, exit 0, **364 s** (no diagnostics timeout this time). Package **282 tests / 38 suites** passed. App `total=33 passed=25 failed=0 skipped=8` |
| `scripts/build.sh`, final code | **PASS**, exit 0, 0 warnings, 0 errors |
| `scripts/test-live.sh` (default filter, package only) | **FAILED for an environmental reason:** all 11 live tests ended in `.timedOut`, including the unauthenticated `/System/Info/Public` (97 s of tests; the rest was compilation alongside the simulator run). The Mac was on a 192.x network with internet access (apple.com 200), and a Tailscale process was running, but the server didn't answer from this Mac. No code path was involved: the same suites passed earlier today. Not diagnosed further: that would need the server address from `.env.test`, which this session must not read. `LIVE_APP=1` was not run, because the server was unreachable. **The last passing live runs are the ones recorded above (before the last small changes); the run-ID fix is covered by unit tests only.** |

#### 2026-10-22 — iPhone validation, round 1 (user report) and fixes (status stays `AWAITING_USER_VALIDATION`)

**User report, as given:** steps 1, 2, 3, 5, 6, 7 passed (as read from "validation 1, 2, 3, 5, 6, 7, 8 doesnt give me that message", with 8 being the failure); 10 worked but was "unintuitive by pressing the download button at the top"; 11, 13, 14 and 15 passed; 17 "is harder to test"; 4, 9, 12, 16 and P1–P3 weren't reported. Failures and requests:
- F1. **Step 8:** "Reconnecting… (1 of 5)" forever. After reconnecting to the internet it didn't try again.
- F2. **No progress shown** while an individual song downloads.
- F3. **The app hung** at the first long-press on a song, and when an album download was started.
- F4. "Cherry Wine" (grentperez): **55 s in, the song restarted, while the position kept counting from 0:55.**
- R1. **Request:** long-press a downloaded album in Downloads to remove it (like songs).
- R2. **Request:** when not on the local network, use the Tailscale (or another signed-in) address, and **show that it reconnected** that way.

**Causes and fixes:**
- F1 (cause found in code, reproduced by a test): offline, attempt 1 reopened the song with the cached client; AVPlayer didn't fail, it waited for data (`.waiting`). The coordinator started its stall watch only when it *wasn't* recovering, so nothing ended attempt 1. The retry closure had already cleared `pendingRetry`, so `networkBecameAvailable()` did nothing either. **Fixes (`PlaybackCoordinator`):**
  - A retry that only waits for data is bounded by the stall watch (`aRetryThatOnlyWaitsForDataStillMovesOnToTheNextAttempt`; it **failed before the fix**).
  - New status **`waitingForNetwork`** ("No connection. This song isn't downloaded, so it plays when you're back online."). With no network path (`isNetworkAvailable`, set from `NWPathMonitor`), a song that isn't downloaded waits without using up attempts, and a failure during playback waits too.
  - `networkBecameAvailable()` now retries from a recovery, a wait, a song still connecting (an attempt that hangs is ignored via `generation`), or a `.failed(.network/.server)` of the last 10 minutes. Pausing cancels that last case, so a paused song never starts by itself.
  - Tests: `offlineASongThatIsNotDownloadedWaitsForTheNetworkAndPlaysWhenItReturns`, `losingTheNetworkDuringPlaybackWaitsInsteadOfUsingUpAttempts`, `theNetworkReturningRetriesEvenWhileAConnectionAttemptHangs`, `aRecentNetworkFailureIsRetriedWhenTheNetworkReturns`, `aPausedSongIsNotStartedByTheNetworkReturning`.
  - **This changes Phase 04 step 15** (Airplane Mode during a song): it now shows the waiting message instead of "Reconnecting… (n of 5)" and resumes by itself.
- F2: song rows show a **download mark**: waiting (pulsing dotted arrow), a **progress ring**, failed (orange), or done (`SongDownloadMark`, `DownloadsModel.transfer(of:)`). Transcodes arrive without `Content-Length`, so their progress now uses an estimate (duration × bit rate + 3 %, `DownloadRequest.estimatedBytes`); before, even the Downloads tab showed only a spinner for them. Tests: `aSingleSongShowsItsDownloadUntilItIsDone`, `transcodesHaveAnEstimatedSizeForProgress`, UI test `testASingleSongFromItsMenuAndRemovingAnAlbumByLongPressInDownloads`.
- F3 (**not reproduced; one likely cause removed**): the Downloads tab read the free space (`volumeAvailableCapacityForImportantUsage`, which can take long on a device) **synchronously in `body`**, on every download event. It is now read in the background, at most every 15 s (`DownloadsModel.availableCapacity`). I found no other main-thread work in the long-press or download-start paths: SQLite and verification run on actors, and the menu items do a set lookup. A first-use stall of the context menu in a debug build under Xcode's debugger is a common system cost. **Needs the user:** does it also happen when FinMusic is opened from the Home Screen (not from Xcode)?
- F4 (**not explained; needs details**): the re-open path passes `startTimeTicks` and a fresh `playSessionId` (the Phase 04 rule against the server serving an old job from 0:00). A loopback experiment imitated the server's ADTS transcode (chunked, `Range` ignored, every request served from 0:00) and cut the connection mid-song. AVPlayer on macOS did **not** reconnect by itself: it stalled at 8.0 s for 40 s (`AVPlayerItemPlaybackStalled`), and the coordinator's stall watch then reopens the song correctly. So "AVPlayer silently re-requests the same URL" isn't supported on macOS; iOS on a network switch isn't verified. The experiment was deleted after the run (not part of the suite). **Questions for the user:** Wi-Fi or cellular? Was "Converted to AAC…" shown? Did "Reconnecting…" or "Loading…" flash at that moment? Did it happen again? Xcode console lines with category `playback` around that time would show the recovery decision.
- R1: albums and playlists in Downloads have a **long-press "Remove Download"** (with the same confirmation).
- R2 (`AccountsModel.networkChanged()`, `ServerAccounts.resolveAlias`, banner):
  - On every network path change (a path appears, or its interfaces change: Wi-Fi ↔ cellular, VPN), the account checks the server's addresses again (`ServerId` verified as before). It moves to the preferred one that answers: **local network, then Tailscale, then internet**. A less preferred address that answers first waits up to 1.5 s for a better one. Before, the first address to answer won, so at home LAN and Tailscale could flip.
  - Connected → connected changes only the address (no library sync). If nothing answers, the address is kept. After a connectivity failure (e.g. the app opened offline), it connects like "Try Again"; the library's launch sync then runs, as the existing "syncs whenever a connection appears" rule says.
  - Downloads get a source for the new address; songs opened later use it (`PlaybackCoordinator.serverAddressChanged()`).
  - A banner **"Connected via Tailscale / your local network / the internet"** appears for 3 s (VoiceOver announces it), and Settings › Server shows **Connected Via**.
  - Tests: `theLocalAddressIsPreferredWhenSeveralAnswer`, `aSlightlySlowerLocalAddressStillWins`, `awayFromHomeTailscaleIsUsedWithoutWaitingForTheLocalAddress`, `routesComeFromTheHost`, `leavingHomeMovesToTailscaleAndSaysSo`, `aNetworkChangeOnTheSameAddressChangesNothing`, `whenNothingAnswersTheConnectionIsKept`, `theNetworkReturningConnectsAfterAStartWithoutOne`, `songsOpenedAfterAnAddressChangeUseTheNewAddress`.
  - A Tailscale address must already be one of the server's addresses (Settings › server › Add Address). The app doesn't discover addresses by itself.
- During the work, my first `RootView` change keyed downloads on the account connection, which the fixture library doesn't have. Both download UI tests failed (downloads never started), so the connected trigger was restored, with address changes handled separately.

Files changed this round: `Playback/PlaybackCoordinator.swift`, `Accounts/AccountsModel.swift`, `Accounts/ServerAccounts.swift`, `Accounts/ServerProfile.swift` (`NetworkRoute`), `Downloads/DownloadsModel.swift`, `Downloads/DownloadManager.swift`, `Downloads/DownloadSource.swift`, `Downloads/DownloadLocation.swift`; tests `PlaybackCoordinatorTests.swift`, `AccountsModelTests.swift`, `ServerAccountsTests.swift`, `OfflinePlaybackTests.swift`, `Support/FakeJellyfin.swift` (`.delay`); app `Playback/PlaybackSystem.swift`, `FinMusicApp.swift`, `Views/RootView.swift`, `Views/LibraryView.swift`, `Views/Downloads/DownloadControls.swift`, `Views/Downloads/DownloadsView.swift`, `Views/Player/PlayerViews.swift`, `Views/Servers/ServerSections.swift`, new `Views/Servers/ConnectionBanner.swift`; UI test in `FinMusicUITests.swift`.

| Command (round-1 fixes, final code) | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --quiet` (repeatedly while fixing) | PASS, 299 tests / 39 suites |
| `scripts/test.sh`, simulator shut down first | **PASS**, exit 0, 983 s (incl. the 600 s diagnostics timeout). Package **299 / 39**. App `total=34 passed=26 failed=0 skipped=8` (new UI test `testASingleSongFromItsMenuAndRemovingAnAlbumByLongPressInDownloads` passed) |
| `scripts/build.sh` | **PASS**, exit 0, 0 warnings |
| `LIVE_APP=1 scripts/test-live.sh` (server reachable again) | **PASS**, exit 0, 98 s. Package live **11/11** (55 s; incl. `LiveDownloadEngineTests`: FLAC → `.flac` 30.15 s, Ogg → `.m4a` 48.95 s, both matching the server). App on the Simulator: `LiveArtworkTests` 4/4; `LiveDownloadTests`: background-session download in 1.7 s, offline playback `.local` with 0 server requests, seek to the middle (file protection "none" is expected on the Simulator; it was verified on the iPhone above) |
| Earlier this round, first `RootView` version | FAILED: both download UI tests (downloads never started with the fixture library); fixed as described above |

**NOT VERIFIED (needs the user's iPhone checks):**
- The airplane-mode test in the real app (steps 6–9 below); the Downloads tab, buttons and Settings on iOS 18.5.
- Background transfers while the app is **suspended** or relaunched by iOS (`.backgroundTask(.urlSession)`), and after a force-quit (step 5).
- Whether the background daemon reaches the server over the Tailscale HTTPS alias on cellular.
- Smart Cache on the device (steps 12–15); real eviction on the device (only by automated tests).
- Cellular streaming at AAC 128 kbps (step 16).
- Favorites as a Smart Cache signal: the request works, but the test account has 0 favorites.

## Phase 05 manual validation steps (approved 2026-10-22; round-2 re-check A1–A7 deferred)

**Phase 10 results (2026-10-27):** steps 9, 12, 16 and A1, A2, A4, A5 PASS; A6 parts 1–2 PASS, part 3 SKIPPED; step 4 and A3 SKIPPED (user); A7 not seen. Details: Phase 10 work log. Still NOT VERIFIED from this list: step 4 (Ogg download), A3, A6 part 3, and step 17 (Phase 05 round 1: "harder to test"; not part of Phase 10).

Run FinMusic on the iPhone from Xcode (select the iPhone, Product › Run), signed in to your server, on home Wi-Fi. "Expected" is what should happen; *Failure* lists what to report. Downloads only write to the iPhone; nothing changes on the server.

**Downloading**
1. Library › Albums › pick an album (preferably FLAC). Tap the download button (arrow in a circle, top right). It changes to "Downloading n of m", then a filled arrow ("Downloaded"). Each song row gets a small filled-arrow mark. *Failure:* it stays at "Downloading" for minutes on Wi-Fi, or shows a warning mark (long-press the button to see Retry; note the message shown in Downloads › Downloading).
2. Open the Downloads tab: the album is under **Albums**, its songs under **Songs**, and **Storage** shows the size under Downloads. Pull nothing: it updates by itself.
3. Download a **playlist** the same way (Library › Playlists › a playlist › download button), and one **single song** (long-press a song from another album › Download). Both appear in Downloads (Playlists / Songs).
4. Download something that contains an **Ogg** song if your library has one (it's converted to AAC on the server and stored as M4A). It should finish like the others.
5. Start an album download, then press the Home button (or lock the phone) for a minute, and come back: the download continued or finished. Then start another, **force-quit** FinMusic (swipe it away) and reopen: the unfinished songs continue from the queue (iOS cancels background transfers on force-quit; they restart at the next launch).

**Offline (mandatory)**
6. Force-quit FinMusic, reopen it, then turn on **Airplane Mode** (and make sure Wi-Fi is off too).
7. Downloads tab: everything downloaded is listed. Play the downloaded album from its first song: it plays at once, with its cover in the mini-player, Now Playing and on the Lock Screen; Next/Previous and seeking work; songs change by themselves. Lock the phone: playback continues.
8. Still offline, tap a song that is **not** downloaded: at once it shows "No connection. This song isn't downloaded, so it plays when you're back online." and stays on that song (it is never skipped). Then tap a downloaded song again: it plays. *(Changed in round 2; it said "Can't reach your server" before.)*
9. Turn Airplane Mode off.

**Removing**
10. Open the downloaded album › tap the filled download button › Remove Download › confirm. The marks disappear, the album leaves Downloads, and Storage shrinks. If the playlist from step 3 shares a song with the album, that song stays downloaded.
11. Remove the single-song download from step 3 (long-press the song › Remove Download).

**Smart Cache (automatic) and pinned protection**
12. Settings › Downloads: Smart Cache is on, 2 GB, Wi-Fi only. On Wi-Fi, play a song that is **not** downloaded to the end (or at least half of it) twice. Within a few seconds after the second play it appears in Downloads › **Smart Cache** (cached at 256 kbps). *Note:* thresholds are 2 meaningful listens in 14 days (or 1 for a favorite).
13. Turn Wi-Fi off (cellular on) and repeat step 12 with another song: nothing new is cached while on cellular (Wi-Fi only). Turn Wi-Fi back on: it is cached shortly after.
14. **Pinned vs Smart Cache:** keep one album downloaded (pinned) and have at least one song in Smart Cache (step 12). Settings › Downloads › Smart Cache Size › **1 GB** (the smallest choice), then back. Expected: the pinned album keeps all its marks and plays in Airplane Mode; Downloads › Storage shows Smart Cache "x of 1 GB". Actual eviction needs more than 1 GB of cached songs, which takes a lot of listening, so on the iPhone this step only checks that nothing pinned is touched; eviction itself (including "limit 0 removes every cached file and no pinned one") is covered by the automated tests `evictionNeverTouchesPinnedFiles` and `overTheLimitTheLeastUsefulCachedSongsGoFirst`.
15. Settings › Downloads › turn **Smart Cache off**. The songs already in Downloads › Smart Cache stay (and still play offline). Play another not-downloaded song twice: nothing new is added to Smart Cache. Turn it back on afterwards if you like.

**Quality**
16. Settings › Audio Quality: Cellular Streaming is "Data Saver (AAC 128 kbps)". On cellular (Wi-Fi off; the Tailscale HTTPS alias needed), play a non-downloaded FLAC song: Now Playing shows "Converted to AAC 128 kbps by your server" and it plays (the quality applies from the next song you start). On Wi-Fi with "Original", FLAC plays directly with no such line; an Ogg song shows "…256 kbps…".
17. Set Downloads quality to "High (AAC 256 kbps)", download a FLAC song: it finishes and is much smaller in Storage than the FLAC album. Set it back to Original if you prefer.

**Round 2: re-check after the round-1 fixes** (run FinMusic from Xcode again first, so the new build is installed)
- A1. (F2) Long-press a song that isn't downloaded › Download. Its row shows a pulsing dotted arrow, then a small ring that fills, then the filled arrow. Try an Ogg (converted) song too: its ring fills as well. *Failure:* no mark until done, or a ring stuck at empty.
- A2. (F1, step 8 again) Airplane Mode on (Wi-Fi off). Tap a song that isn't downloaded: the "No connection…" message at once, no "Reconnecting… (1 of 5)". Turn Airplane Mode off: within a few seconds the song starts by itself, from the beginning (or where it stopped). *Failure:* any message that stays forever, or no start after the network is back.
- A3. (F1) Play a non-downloaded song on Wi-Fi, then turn on Airplane Mode while it plays. When the buffer runs out it shows the waiting message; Airplane Mode off → it continues near where it stopped. Then repeat, but pause while it waits: turning the network on must **not** start it.
- A4. (F3) Open FinMusic **from the Home Screen** (not from Xcode). Long-press a song for the first time, then start an album download. Does either still hang? About how long? Then the same in the build run from Xcode, for comparison.
- A5. (R1) Downloads › long-press a downloaded album (and a playlist) › Remove Download › confirm: it leaves Downloads; songs also held by another download stay.
- A6. (R2) Make sure Settings › your server lists both the home (LAN) address and the Tailscale address (add the missing one with Add Address). At home on Wi-Fi: Settings › Server › Connected Via = "Local network". Turn Wi-Fi off (cellular with Tailscale on): within a few seconds a banner "Connected via Tailscale" appears at the top, and Connected Via says Tailscale. Non-downloaded songs keep playing (after "Reconnecting…" if the stream broke) and downloads continue. Turn Wi-Fi back on: "Connected via your local network". *Failure:* no banner, a banner on every small change while the address stays the same, or the library starting to update.
- A7. (F4) If a song restarts again while the time keeps counting, note: Wi-Fi or cellular, whether "Converted to AAC…" was shown, and whether "Reconnecting…" or "Loading…" flashed. Xcode console lines with the category `playback` from that moment help.

**Deferred Phase 04 polish re-check** (not yet seen on the iPhone; from Phase 04 › P1–P3):
- P1. Drag the scrubber and let go somewhere else: the bar stays where you dropped it, with no jump back. A tap without dragging doesn't seek.
- P2. The volume bar is as wide as the scrubber, between two speaker icons, and drags.
- P3. The header is a quiet two-line label under the grabber. The sheet's top corners are rounder. Tell me if they should be rounder still, or less round.

If something fails, note the step number and what you saw. In Xcode's console you can filter for `downloads` (category) or `Download failed`; the lines contain no tokens, but Xcode may show your server address, so replace it before sending.

## Phase 04 work log (`APPROVED` 2026-10-22)

#### 2026-10-22 — second user check, Now Playing polish, approval → `APPROVED`

- **User report** (iPhone, after the artwork fix): "Everything else passes." Open points:
  - The "Playing from" header and the UI "doesn't feel as polished as Apple Music".
  - The scrubber is jittery after dropping it at a new position.
  - The volume slider is too long.
  - The sharpness/roundness of the Now Playing sheet's top edges feels uncomfortable.
- **Scrubber cause:** `PlaybackCoordinator.seek` set `elapsed` to the target, but `AVPlayer`'s periodic time observer kept reporting the old position until the seek finished, so the knob jumped back, then forward.
  - **Fix:** time reports are ignored while an in-place seek is in flight.
  - Test: `timesReportedDuringASeekDontMoveThePositionBack`. `FakePlayerEngine` can hold seeks.
- **Polish** (details in `docs/ARCHITECTURE.md` › App integration):
  - No navigation bar: a top row with Close, the centered "Playing from" header (also above Up Next) and Edit.
  - 28 pt margins; left-aligned title with a round `…`.
  - A knobless capsule scrubber that thickens while dragged (relative drag, VoiceOver "Position" slider).
  - Volume between speaker icons, as wide as the scrubber, with capsule track images.
  - Gray icons; sheet top corners `presentationCornerRadius(40)`.
- Screenshots are checked from the UI test's attachments (`attachScreenshot`, kept in the `.xcresult`).
- **Changed:** `FinMusic/Views/Player/PlayerViews.swift`, `FinMusic/Views/RootView.swift`, `FinMusic/DesignSystem/Theme.swift`, `PlaybackCoordinator.swift`, `PlaybackCoordinatorTests.swift`, `FinMusicUITests.swift`.

| Command | Result |
|---|---|
| `scripts/test.sh` (simulator shut down) | **PASS**, exit 0, 882 s. Package 213 / 28; app `total=31 passed=24 failed=0 skipped=7` |
| `LIVE_APP=1 scripts/test-live.sh` | **PASS**, exit 0, 94 s. Package live 10/10; app live artwork 4/4 |
| `scripts/build.sh` | PASS, 0 warnings |

- **NOT VERIFIED on the iPhone** (deferred by the user to after the next session): the polished Now Playing (header, scrubber drop, volume width and look, sheet corners). The volume bar only draws on a device.
- **Approval:** the user asked to "commit the changes" and hand off to a new session. Asked whether that approves Phase 04, they chose "Approve 04, start 05" (2026-10-22). Phase 04 → `APPROVED`; commit and annotated tag `phase-04-approved`; not pushed.

#### 2026-10-21 — start

- Baseline matched `docs/HANDOFF.md`:
  - Clean tree at `phase-03-approved`; Xcode 27.1 (27A9275); simulators iOS 27.0/27.1 only; iPhone 15 Pro "available (paired)".
  - `scripts/test.sh` with the simulator shut down: package 133 tests / 19 suites passed; app `total=24 passed=19 failed=0 skipped=5`, exit 0.
- Official SDK 3.3.0 (shallow clone, commit 8ce10a1, 2026-10-02) checked for the stream endpoints:
  - `GET /Audio/{id}/stream` (`static`, `playSessionId`, `startTimeTicks`, …), `/stream.{container}` and `/universal` (`container`, `transcodingContainer`, `transcodingProtocol`, `audioCodec`, `maxStreamingBitrate`, `enableRedirection`, …), plus `POST /Items/{id}/PlaybackInfo`.
  - The 12.1 SDK has no `/Audio/{id}/master.m3u8` paths.

#### 2026-10-21 — live probe (read-only, own account)

- `LIVE_FILTER=LivePlaybackProbeTests scripts/test-live.sh` (new `LivePlaybackProbeTests`, new `LIVE_FILTER` option): passed, 37–39 s. Only formats, counts, status codes and content types are printed. Results are in `docs/ARCHITECTURE.md` › "Verified in Phase 04":
  - Format mix and normalization coverage: 917/917 songs have a `NormalizationGain`, 40 of them positive.
  - Endpoint matrix; the HLS 401/−1008 problem; ADTS AAC chosen for transcodes.
  - **Static streams are served without authentication** by this 12.1.0 server.
- Transcode seek check: an ADTS stream from end−10 s decoded to 10.03 s; the MP3 transcode ignored `startTimeTicks`.

#### 2026-10-21 — implementation increments

1. **Schema v2 + playback fields:** `BaseItemDTO`, `TrackRecord`, `Track` (now `Codable`), `LibrarySchema` (v2 appended), `LibraryWriter`, `LibraryReader`, fixtures (`MockTracks.json`). New tests cover v1→v2 migration (the watermark is dropped, so the next sync is full) and decoding.
2. **Core logic (package `Playback/`):**
   - `PlaybackQueue`, `VolumeNormalization` + `PlaybackProgress`, `StreamSource` (`DirectPlayPolicy`, `JellyfinStreamClient`), `PlaybackRecovery`, `PlaybackStateStore`.
   - `ServerAccounts.streamClient(for:)` (same identity checks as `libraryClient(for:)`).
3. **Coordinator:** `PlayerEngine` protocol and `PlaybackCoordinator` (`@MainActor @Observable`). `AccountsModel` conforms to `PlaybackSourceProvider` (reverifies without touching `status`). `SampleStreamClient` plays generated tones for the fixture library.
4. **Real engine:** `AVQueuePlayerEngine`, and a loopback HTTP test server (`Tests/…/Support/LoopbackHTTPServer.swift`).
   - Measured the `AVQueuePlayer` auto-skip and built the "ended only after `didPlayToEndTime`" rule.
   - Found the seeked-FLAC overrun and added the guard.
   - Found the transcode-job reuse and added a fresh `playSessionId` per transcode.
5. **Gapless:** `GaplessMeter` (debug-only, item-timebase method), `GaplessMeasurementTests` (macOS, opt-in `FINMUSIC_GAPLESS=1`), `LivePlaybackProbeTests.gaplessOnRealStreams`, the hosted `FinMusicTests/GaplessDeviceTests` and `scripts/gapless.sh [--device <UDID>]`.
6. **App:**
   - `Config/FinMusic-Info.plist` gets `UIBackgroundModes = [audio]`.
   - New `FinMusic/Playback/PlaybackSystem.swift` (audio session, interruptions, routes, Now Playing, remote commands, network hints, recovery background task, in-memory artwork) and `FinMusic/Views/Player/PlayerViews.swift` (mini-player, Now Playing, Up Next, playable song rows).
   - Changed: `FinMusicApp` (`PlaybackFactory`, `-FinMusicResetPlayback`), `RootView`, `LibraryView`, `SearchView`, `SettingsView` (Volume Normalization), UI tests.

Measurements so far (macOS 27, `swift test`; full tables in `docs/ARCHITECTURE.md`):
- `FINMUSIC_GAPLESS=1 swift test --package-path Packages/JellyfinMusicCore --filter GaplessMeasurementTests`: **0.0 ms** at every boundary for WAV, AIFF, ALAC, AAC 256k and FLAC, from local files and over loopback HTTP (62 s).
- `FINMUSIC_GAPLESS=1 LIVE_FILTER='LivePlaybackProbeTests/gaplessOnRealStreams' scripts/test-live.sh` (544 s):
  - Real direct MP3: −0.5 / −0.9 ms.
  - Real direct FLAC: −56.7 / −85.1 ms against AVFoundation's (over-reported) FLAC duration, i.e. no audible gap.
  - Seeked FLAC: +338 ms (guard).
  - AAC transcode: not measurable (ADTS clock inaccurate), NOT VERIFIED.
- `swift test --package-path Packages/JellyfinMusicCore --filter AVQueuePlayerEngineTests`: 7/7 passed (header on all 4 ranged loopback requests; 404 not skipped; non-audio → `unsupportedFormat`; resume position; audio-mix volume; buffered-item reuse).
- `scripts/build.sh`: passed with no warnings. `xcodebuild -showBuildSettings`: `INFOPLIST_FILE = Config/FinMusic-Info.plist`, `GENERATE_INFOPLIST_FILE = YES`. Built `Info.plist`: `UIBackgroundModes = ["audio"]`, `NSAppTransportSecurity = {NSAllowsLocalNetworking = true}`.

#### 2026-10-22 — final automated runs → `AWAITING_USER_VALIDATION`

| Command (underlying) | Result |
|---|---|
| `scripts/test.sh` (`swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS Simulator,id=<iPhone 18 Pro, iOS 27.0>' -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`), simulator shut down first | **PASS**, exit 0, 5 min 14 s. Package: **205 tests / 28 suites**. App: `total=29 passed=23 failed=0 skipped=6` (skips: opt-in ATS matrix, 4 opt-in benchmarks, opt-in `GaplessDeviceTests`). New UI tests passed: tapping a song plays it in the mini-player; Now Playing next/repeat/Up Next jump; queue and position survive terminate + relaunch. A run earlier the same night took 14 min 55 s with the same per-test times (about 4 min of tests): build and simulator setup after the large change |
| `scripts/build.sh` | PASS, no warnings |
| `scripts/test-live.sh` (`swift test --no-parallel --filter 'LiveServerTests\|LiveLibraryProbeTests\|LivePlaybackProbeTests'`, own account, read-only) | **9/9 PASS**, 49.6 s, exit 0. Real sync: 312 artists / 52 albums / 917 songs / 4 playlists / 44 genres in 946 ms (schema v2 store), incremental 263 ms with 0 changes; the second (Tailscale) alias verified; the auth-form matrix is unchanged. **Before `--no-parallel`**, 3 sign-ins in concurrently running suites got **403** (`accessDenied`); each suite passed when run alone, so the script now runs them serially |
| `scripts/gapless.sh` (simulator; `xcodebuild test … -configuration Debug -only-testing:FinMusicTests/GaplessDeviceTests`, `TEST_RUNNER_FINMUSIC_GAPLESS=1`, server credentials from `.env.test`) | PASS. Results in `docs/ARCHITECTURE.md` › "Gapless measurement" |
| `scripts/gapless.sh --device 00008130-0010488810EB8D3A` (iPhone 15 Pro, iOS 18.5) | Completed. One launch reported "the device is locked", and the run then produced results. Local WAV/ALAC/AAC gapless; generated FLAC +74/+90 ms; real FLAC −19.9 ms; **real MP3 +354 ms (NOT VERIFIED)**; seeked FLAC +392 ms (guard) |

**Verified automatically:**
- Queue mutations, repeat, look-ahead refill after edits, previous/restart, jump, end of queue, recovery transitions (backoff, re-verification from the second retry, transcode fallback, give-up without skipping, stall timeout, network-return retry, look-ahead failure), persistence and relaunch, account switching, server removal, normalization dB→linear clamping and the toggle, progress math, stream URLs (no token in URLs; header only; `playSessionId`), alias failover identity (a mismatching alias never gets a token), redaction of a token in a stream URL.
- With the real `AVQueuePlayer` on macOS: header on every ranged request, no skip after a 404, unsupported-format classification, resume position, audio-mix volume, buffered-item reuse.

**NOT VERIFIED (needs the user's checks or isn't measurable):**
- Lock Screen / Control Center / earbuds controls and artwork on the iPhone.
- AirPlay (whether the audio route works without a token fallback, and whether normalization applies over AirPlay); Bluetooth.
- Interruptions (call, Siri, alarm); headphone unplug.
- Network loss and recovery on the device; Wi-Fi ↔ cellular failover to the Tailscale alias.
- Locked-phone playback across song changes and while recovering.
- MP3 gapless on iOS 18.5 (+354 ms measured, see above); transcode gaps.
- Formats not in the library (m4b/mp4/aac/aif/aiff/caf); `AVURLAssetHTTPHeaderFieldsKey` behavior on iOS against a server that *requires* stream auth (this server streams static files without auth; the header requirement was proven only on macOS with the loopback server).

**Decisions and open items for the user:**
1. `AVURLAssetHTTPHeaderFieldsKey` is undocumented (not in the public SDK headers). It is kept, as the approved plan specifies, as a string key. The public-API alternative is an `AVAssetResourceLoaderDelegate` (more code), which could be revisited before any App Store submission (Phase 09).
2. This Jellyfin 12.1.0 server serves `/Audio/{id}/stream?static=true` **without authentication**. That is a server property, worth knowing for a server reachable over Tailscale.
3. Volume Normalization is **off by default**; 40 of 917 songs have a positive gain and are not boosted.
4. Tapping a song in Search now plays it (Phase 03 opened its album). The `…` menu items (Go to Album/Artist, Add to Playlist) are disabled placeholders.
5. Playback alias failover doesn't update the Settings connection status (deliberately, so playback never triggers a library sync).

#### 2026-10-22 — user report: crash on the iPhone, fix

- **Report:** running FinMusic from Xcode on the iPhone stopped in `libdispatch _dispatch_assert_queue_fail` ("Block was expected to execute on queue…"). The user pasted the assertion frame only; the backtrace (which closure) was not included.
- **Cause (most likely, not confirmed by a backtrace):** Swift 6's run-time isolation check.
  - The app target is main-actor isolated by default, so closures written in main-actor code are main-actor code.
  - iOS calls some of them on other queues. The Lock Screen artwork handler (`MPMediaItemArtwork`) is called on a background queue, and artwork only exists with a real server, so the fixture-based simulator tests never ran it.
  - The same risk applied to the remote-command handlers, the `NWPathMonitor` callback, and the engine's KVO and seek-completion callbacks.
- **Fix:**
  - The artwork handler is built in a `nonisolated` function (`PlaybackSystem.lockScreenArtwork`).
  - The other callbacks are explicitly `@Sendable`, so they have no isolation and hop to the main actor themselves.
- **Regression test:** `FinMusicTests/lockScreenArtworkCanBeDrawnOffTheMainThread` asks for the artwork from a detached task. It passes. With the old isolation the test doesn't compile (the compiler rejects sending main-actor state), so it guards the fix but doesn't reproduce the trap at run time.
- Hosted unit tests (`xcodebuild test … -only-testing:FinMusicTests`): 15 total, 9 passed, 0 failed, 6 skipped (opt-in). `scripts/build.sh`: passed with no warnings.
- `scripts/test.sh` after the fix: **PASS**, exit 0. Package 205 tests / 28 suites; app `total=30 passed=24 failed=0 skipped=6`.
- **Still NOT VERIFIED on the iPhone:** the user needs to run it again. If it still stops, the backtrace from Xcode's Debug navigator (left panel, the crashed thread's frames) names the closure.

#### 2026-10-22 — first user checks on the iPhone, handoff

- **User report** (after the isolation fix): songs play when Now Playing is opened and keep playing when the phone is locked; no crash was reported. Interpreted as checklist steps 2 (playing) and 8 (locked playback) working, without detail on the Lock Screen controls. The other steps were not reported.
- **Defect: no artwork anywhere.** The library lists are expected to show placeholders until Phase 07, but the mini-player, Now Playing and the Lock Screen should show the album art (Phase 04 scope) and don't.
  - The data exists: the live sync stored image tags for 860/917 songs and 47/52 albums (`scripts/test-live.sh`, 2026-10-22).
  - So the fetch path is broken somewhere: `TrackArtwork` → `ArtworkStore.image` → `PlaybackCoordinator.artwork` → `JellyfinStreamClient.artwork` (`GET /Items/{albumID ?? trackID}/Images/Primary?tag&maxWidth&maxHeight&quality=90`). Not diagnosed yet; no automated test covers that path against the real server.
- **User request:** a header at the top of Now Playing like Apple Music's ("Playing from" + the source, e.g. the album or playlist name).
- The user asked to hand the remaining work to a new session. Phase 04 is **not approved**. Nothing is committed (working tree only).

#### 2026-10-22 — artwork defect and "Playing from" header → `AWAITING_USER_VALIDATION`

**Baseline (new session), matched `docs/HANDOFF.md`:**
- HEAD `phase-03-approved`, Phase 04 uncommitted as listed. Xcode 27.1 (27A9275). Simulators iOS 27.0/27.1 only. iPhone 15 Pro "available (paired)". Xcode wasn't running.
- `scripts/test.sh` (simulator shut down): package 205 tests / 28 suites; app `total=30 passed=24 failed=0 skipped=6`, exit 0, 14 min 58 s. About 10 min of that was `xcodebuild` waiting on "Failure collecting diagnostics from simulator: Timed out after 600.0 seconds" after the tests had finished. The same wait happened in the final run.

**Artwork diagnosis** (read-only, own account; only sizes, status codes and counts recorded):

| Layer | How | Result |
|---|---|---|
| `JellyfinStreamClient.artwork` (macOS) | New `LivePlaybackProbeTests/artworkThroughTheStreamClient`: real sync into a temporary store, songs read back as the app does | 8/8 albums: 200 `image/jpeg`, decodes 720×720. Same over the Tailscale Serve HTTPS alias (URL taken from the phone's config, not printed) |
| `AccountsModel` → `PlaybackCoordinator.artwork` (macOS) | Same test | Data before play and while playing |
| App: coordinator → `ArtworkStore` → `UIImage`, Lock Screen artwork off the main thread | New hosted `FinMusicTests/LiveArtworkTests` via `LIVE_APP=1 scripts/test-live.sh` | Simulator iOS 27.0: 4/4 (144 and 720 px). **iPhone 15 Pro iOS 18.5** (`LIVE_DEVICE=00008130-0010488810EB8D3A`): 4/4 |
| The phone's data | `xcrun devicectl device copy from … --domain-type appDataContainer` (library DB, saved queue, `servers.json`), read-only into the scratchpad | Schema v2; songs 917, 860 with tags; albums 47/52. Queue 17/17 songs with tag and album ID. Aliases: `https://…ts.net` (first), `http://<LAN IP>:8096` |
| The running app on the phone | `xcrun devicectl device process launch --console` with `OS_ACTIVITY_DT_MODE=YES OS_ACTIVITY_MODE=debug`, 45 s, no interaction | Both artwork requests for the restored song: `GET /Items/{id}/Images/Primary -> 200` (24 and 41 ms, LAN alias). The Tailscale alias failed: `/System/Info/Public` URLError −1003 (name not resolved) |
| SwiftUI view | Fixture library given generated artwork; `testNowPlayingTransportRepeatAndUpNext` asserts `nowPlayingArtwork` | Passed on the Simulator. On the iPhone the UI test couldn't start: "Timed out while enabling automation mode" (needs Enable UI Automation on the device) |

- **Conclusion:** the user's "no artwork anywhere" was **not reproduced**. Every layer works, including the real app on the phone at launch.
- **Defect found:** a failed artwork load was never retried (`try?`, no log). `TrackArtwork`'s task was keyed by album and tag, so the rest of that album kept the placeholder; the Lock Screen loaded once per song. A fetch fails when it runs before the connection is up, or through an alias that stopped working (like the Tailscale name above). This is the most likely cause of the report, but **unconfirmed**.
- **Fix:**
  - `PlaybackCoordinator.connectionRevision` changes when playback gets a new stream client.
  - `TrackArtwork` and `PlaybackSystem` ask again then while showing no artwork. A cancelled load no longer writes a stale image.
  - `PlaybackCoordinator.artwork` logs failures by kind (`Artwork failed: …`).
  - `NetworkLog` logs HTTP statuses ≥ 400 at error level.

**"Playing from" header (user request):** `QueueSource` stored in `PlaybackQueue.source` (optional `Codable`, so older snapshots load), set by `play(_:startAt:from:)`. Shown at the top of Now Playing as "PLAYING FROM ALBUM / PLAYLIST / LIBRARY / SEARCH" over the name. Details: `docs/ARCHITECTURE.md` › "Verified in Phase 04" › App integration.
- **Decision:** a song played from Search shows "PLAYING FROM SEARCH" + the search text, not the song's album (only that song is queued).

**Changed files:**
- Package:
  - `Playback/PlaybackQueue.swift` (`QueueSource`, `source`)
  - `Playback/PlaybackCoordinator.swift` (`play(…from:)`, `connectionRevision`, artwork error logging)
  - `Networking/HTTPTransport.swift` (error statuses at error level)
  - `Mock/SampleStreamClient.swift` (generated artwork)
  - `Resources/MockTracks.json` (`AlbumPrimaryImageTag` on the 21 fixture songs)
- Package tests:
  - `PlaybackCoreTests` (+3: queue source, old snapshot decoding, artwork request through `FakeJellyfin`)
  - `PlaybackCoordinatorTests` (+3: source survives relaunch, artwork before and during playback, retry signal)
  - `LivePlaybackProbeTests` (+1 live)
  - `Support/FakeJellyfin` (image route)
- App: `Views/Player/PlayerViews.swift` (header, artwork retry and accessibility, `PlayableTrackRow.source`), `Playback/PlaybackSystem.swift` (Lock Screen retry), `Views/LibraryView.swift`, `Views/SearchView.swift`.
- App tests: new `FinMusicTests/LiveArtworkTests.swift` (opt-in); `FinMusicUITests` (header and artwork assertions, header after relaunch).
- `scripts/test-live.sh` (`LIVE_APP=1`, `LIVE_DEVICE=<UDID>`).

**Final runs:**

| Command (underlying) | Result |
|---|---|
| `swift test --package-path Packages/JellyfinMusicCore --quiet` | PASS, 212 tests / 28 suites |
| `scripts/build.sh` (`xcodebuild build … -destination 'platform=iOS Simulator,id=<iPhone 18 Pro, iOS 27.0>' -quiet`) | PASS, exit 0, 0 warnings |
| `scripts/test.sh`, simulator shut down first | **PASS**, exit 0, 908 s. Package 212 / 28; app `total=31 passed=24 failed=0 skipped=7` (new skip: opt-in `LiveArtworkTests`) |
| `LIVE_APP=1 scripts/test-live.sh` (`swift test --no-parallel --filter 'LiveServerTests\|LiveLibraryProbeTests\|LivePlaybackProbeTests'`, then `xcodebuild test -only-testing:FinMusicTests/LiveArtworkTests` with `TEST_RUNNER_JF_TEST_*`) | **PASS**, exit 0, 106 s. Package live 10/10: full sync 1,033 ms (312/52/917/4/44), image tags albums 47/52, songs 860/917; artwork 8/8. App live: 4/4 |
| `LIVE_APP=1 LIVE_DEVICE=00008130-0010488810EB8D3A LIVE_FILTER='LivePlaybackProbeTests/artworkThroughTheStreamClient' scripts/test-live.sh` (before the retry fix; the artwork path itself is unchanged) | PASS on the iPhone: 4/4 |
| `xcodebuild test … -only-testing:FinMusicUITests/FinMusicUITests/testNowPlayingTransportRepeatAndUpNext` | Simulator PASS. iPhone: not run ("Timed out while enabling automation mode") |

**NOT VERIFIED:**
- The artwork on the iPhone's screen (mini-player, Now Playing, Lock Screen). The fetch was seen to succeed, but nobody has looked.
- The retry after a real failure on the device.
- The header on iOS 18.5.

## Phase 04 manual validation steps (approved 2026-10-22; polish re-check deferred)

**Phase 10 results (2026-10-27):** P1 PASS, P2 PASS after the F10-1 fixes (R1b), P3 PASS.

**Deferred re-check of the Now Playing polish** (made after the user's last report; not yet seen on the iPhone):
- P1. Drag the scrubber and let go somewhere else: the bar stays where you dropped it, with no jump back. A tap without dragging doesn't seek.
- P2. The volume bar is as wide as the scrubber, between two speaker icons, and drags.
- P3. The header is a quiet two-line label under the grabber. The sheet's top corners are rounder. Tell me if they should be rounder still, or less round (`CornerRadius.nowPlayingSheet`).

The user reported on 2026-10-22 that everything below passed except the polish items above.

Run FinMusic on the iPhone from Xcode (select the iPhone, Product › Run), signed in to your server. Steps 1–5 are new (artwork fix, "Playing from" header). Steps 6–21 are the earlier checklist steps you haven't reported yet; the old numbers are in brackets. Playing a song and locked playback (old steps 2 and 8) were reported working on 2026-10-22.

**Artwork and header (new):**
1. On Wi-Fi at home, open Library › Albums, pick an album that shows a cover in Jellyfin's web UI, and tap its first song. Within about a second the mini-player shows the real cover instead of the colored placeholder. *Failure:* the placeholder stays for more than 5 s.
2. Tap the mini-player. Now Playing shows the large cover, and at the top "PLAYING FROM ALBUM" over the album's name. Tap Up Next: the header gives way to the Edit button; tap Up Next again and it comes back.
3. Lock the phone: the Lock Screen shows the same cover. Unlock, tap Next: the mini-player, Now Playing and (after locking again) the Lock Screen show the next song's cover.
4. Start songs from other places and check the header: a playlist → "PLAYING FROM PLAYLIST" + its name; Library › Songs → "PLAYING FROM LIBRARY / Songs"; a song in Search → "PLAYING FROM SEARCH" + your search text in quotes. Long-press another song → Play Next: the header stays the same.
5. Force-quit FinMusic and reopen it: the mini-player shows the cover of the saved song (paused) and Now Playing shows the same "Playing from" header. *Retry check (optional):* turn Wi-Fi off and cellular off, force-quit, reopen (placeholders are expected), turn Wi-Fi back on and tap Play. The cover appears once the song plays.
   - If a cover still doesn't show, note which song and screen. In Xcode's console, filter for `Artwork failed` or `-> 4` and send me those lines. They contain no tokens, but Xcode shows the server address, so replace it if you like.

**Earlier steps not reported yet:**
6. [3] Now Playing: title, artist and album, moving scrubber, elapsed/remaining, volume slider, output button, repeat, Up Next.
7. [4] Seek to the middle (resumes there); seek to about 5 s before the end: the next song starts (about 0.3–0.4 s pause is expected after a FLAC seek). *Failure:* silence with the time running past the end.
8. [5] Gapless by ear: an album whose tracks flow into each other, in FLAC and in MP3 if you have one; let tracks end without seeking. Report any gap.
9. [6] Next / previous (within 3 s → previous song; later → restart); repeat All wraps; repeat One repeats.
10. [7] Up Next: reorder, swipe to delete, Clear, tap to jump; long-press a song in a list → Play Next / Add to Queue.
11. [8, rest] Lock Screen controls: play/pause/next/previous work, and a song change while locked updates title, artist, artwork and scrubber.
12. [9] Background (another app) and Control Center controls.
13. [10] Bluetooth earbuds: play/pause/next; disconnect → pauses (no speaker blast).
14. [11] Interruptions: Siri / call / alarm → pauses, resumes after if iOS offers; another music app starting → FinMusic pauses and stays paused.
15. [12] Network loss: Airplane Mode during a song → "Reconnecting… (n of 5)" then "Can't reach your server" with Try Again; the same song stays (no skip). Network back during reconnecting → resumes near the position; after the error → Try Again resumes.
16. [13] Wi-Fi → cellular with the Tailscale HTTPS alias (Tailscale on): playback continues or recovers within seconds. On 2026-10-22 the phone couldn't resolve the Tailscale name at launch (−1003), so Tailscale was probably off then.
17. [14] Pause mid-song, force-quit, reopen: the same song, paused, at about the same position; repeat mode kept. Quit while playing: the position is within 10 s.
18. [15] AirPlay (speaker, Apple TV, or your Mac with AirPlay Receiver on): plays; controls work.
19. [16] Settings › Volume Normalization on: loud songs get quieter (about −9 dB median) at once; also check over AirPlay and Bluetooth.
20. [17] An Ogg song: "Converted to AAC 256 kbps for this iPhone"; seeking works with a short pause.
21. [18] Sign out with a queue: the player stops and the mini-player disappears; sign in again → the queue is back, paused, with its "Playing from" header.

## Phase 03 work log (`APPROVED` 2026-10-21)

#### 2026-10-21 — `AWAITING_USER_VALIDATION` → `APPROVED`

- **Approval:** the user replied **"APPROVE PHASE 03 prepare for handoff"** on 2026-10-21, after receiving the manual validation checklist below.
- **Manual results:** the user did not report results for individual steps. Which steps were run by hand (real library browsing, server add/remove, offline, iPhone) is therefore not recorded and stays **NOT VERIFIED** as individual evidence.
- **Git:** approval commit with the annotated tag `phase-03-approved`. Nothing pushed.

#### 2026-10-21 — start

**State validated:** clean tree at `3c911dd` (one doc-only commit after `phase-02-approved`). Xcode 27.1 (27A9275), Swift 6.4, simulator runtimes iOS 27.0/27.1 only. `xcrun devicectl list devices`: iPhone 15 Pro "available (paired)". `scripts/test.sh` (Xcode closed): package `78 tests in 14 suites passed`; app `Result: Passed total=17 passed=16 failed=0 skipped=1`, exit 0.

**User decision (2026-10-21):** no GRDB. The store benchmark compares SwiftData, Core Data and SQLite + FTS5 through the system `libsqlite3` (no third-party dependency). macOS's system SQLite is 3.54.0 with `ENABLE_FTS5`; iOS is checked on the device.

**Endpoint evidence (SDK `jellyfin-sdk-swift` `main`, generated `GetItemsAPI`/`ItemSortBy`/`ItemFields`):** `/Items` query keys `userId`, `startIndex`, `limit`, `sortBy`, `sortOrder`, `fields`, `includeItemTypes`, `recursive`, `minDateLastSaved`, `enableImages`, `enableUserData`, `enableTotalRecordCount`, `mediaTypes`. Sort values include `SortName`, `DateCreated`, `Album`, `ParentIndexNumber`, `IndexNumber` (no `Id`). Fields include `DateCreated`, `SortName`, `Genres`, `ChildCount`, `Etag`, `DateLastSaved`, `ParentId`.

#### 2026-10-21 — live endpoint probe and store benchmark

**Live probe (read-only, own account):** `scripts/test-live.sh` with the new `LiveLibraryProbeTests` (prints only field names, counts, sizes).
- Totals on 12.1.0: Audio 917, MusicAlbum 52, MusicArtist 401, `/Artists/AlbumArtists` 312, `/Artists` 358, MusicGenre / `/MusicGenres` 44, Playlist 4 (all `MediaType` Audio). `/Playlists/{id}/Items` entries carry `PlaylistItemId` and `IndexNumber`.
- `MinDateLastSaved`: 2100 returns 0 songs, 2000 returns 917; all 917 were saved within the last 30 days. `Fields=DateLastSaved` is requested but **not returned**.
- The HTTP `Date` header is present (server clock = Mac clock).
- Full song listing sorted `DateCreated,SortName`: 5 pages of 200, 917 unique, stable total, 1,167,702 bytes (about 1.27 KB per item), 365–391 ms over LAN.
- First run failure: the two live suites ran concurrently with the same `DeviceId`, and Jellyfin revoked the first token when the second signed in (`.sessionExpired`). Fixed by giving the probe its own device ID.
- `secondAliasHasSameServerID` ✘ `.unreachable`, because Tailscale is stopped on the Mac (`Tailscale is stopped`). Environment issue, not a regression.

**Store benchmark:** `FinMusicTests/Benchmark/`, `scripts/benchmark.sh` (new). Numbers and decision in `docs/ARCHITECTURE.md` › "Verified in Phase 03".
- Simulator: `scripts/benchmark.sh` (iPhone 18 Pro, iOS 27.0, Release): 3/3 candidates passed.
- iPhone: `scripts/benchmark.sh --device <UDID>` (iPhone 15 Pro, **iOS 18.5**, Release): 3/3 passed, 58 s.
- The first device attempt failed: no provisioning profile for `com.AC.FinMusicUITests.xctrunner`, and command-line `xcodebuild` reports "No Accounts". **User GUI step:** iPhone destination › Product › Build For › Testing in Xcode, then quit Xcode. The project file is unchanged (`git status`).
- **Decision: SQLite + FTS5 (system libsqlite3).**

#### 2026-10-21 — implementation → `AWAITING_USER_VALIDATION`

**Files (new unless noted):**
- Package `Sources/JellyfinMusicCore/`:
  - `LibraryClient.swift` (modified): paged adapter boundary plus `…Record` types.
  - `Jellyfin/JellyfinLibraryClient.swift`, `Jellyfin/BaseItemDTO.swift` (modified: new fields, lossy items, record mapping), `Jellyfin/JellyfinAPI.swift` (modified: `get` with the server `Date`).
  - `Accounts/ServerAccounts.swift` (modified: `libraryClient(for:)`), `Accounts/AccountsModel.swift` (modified: `LibrarySource`, `onServerRemoved`).
  - `Storage/SQLite.swift`, `LibraryLocation.swift`, `LibrarySchema.swift`, `LibraryWriter.swift`, `LibraryReader.swift` (+ `LibraryStore`), `LibrarySync.swift`, `Artwork.swift`.
  - `LibraryModel.swift` (rewritten, + `SampleLibrarySource`), `PagedList.swift`, `Models/LibraryItems.swift` (modified, + `Genre`, `PlaylistEntry`).
  - `Mock/MockLibraryClient.swift` (rewritten, paged). Fixtures modified: `MockAlbums`/`MockArtists`/`MockPlaylists.json`; new: `MockGenres.json`, `MockPlaylistEntries.json`.
- Package `Tests/`:
  - New: `LibraryStoreTests`, `LibrarySyncTests`, `PagedListTests`, `ArtworkTests`, `LiveLibraryProbeTests` (opt-in), `Support/FakeLibraryServer.swift`.
  - Modified: `DecodingTests`, `MockLibraryClientTests`, `LibraryModelTests`, `AccountsModelTests`, `LiveServerTests` (per-suite `DeviceId`).
- App:
  - Modified: `FinMusicApp.swift` (`LibraryFactory`; `-FinMusicMockLibrary sample|empty|failure` now runs the fixtures through the real store and sync), `RootView.swift` (activation task, shared destinations, `isShowingSettings` environment), `LibraryStateView.swift` (no server / signed out / loading / failed / empty, `LibrarySyncStatus`), `LibraryView.swift` (6 categories with counts, paged lists, details), `HomeView.swift`, `SettingsView.swift` ("Library on This iPhone"), `PlaceholderTabs.swift` (Downloads only).
  - New: `SearchView.swift`.
- App tests: `FinMusicTests/Benchmark/*` (opt-in benchmarks), `FinMusicTests.swift` (modified), `FinMusicUITests.swift` (sample library by default; 3 new tests).
- Scripts: `scripts/benchmark.sh` (new); `scripts/test-live.sh` (modified: runs `LiveServerTests|LiveLibraryProbeTests`).
- `project.pbxproj` is unchanged, and no Xcode GUI step was needed beyond the device Build For Testing.

**Decisions:**
- **Store:** SQLite + FTS5 by benchmark (see `docs/ARCHITECTURE.md`).
- **Storage:** one database per server + account under `Application Support/JellyfinMusic/Library/<server>/<user>.sqlite`, excluded from backup.
- **Sync on launch:** incremental (`MinDateLastSaved` = server clock − 1 h, plus a count check that falls back to a full listing).
- **Pull-to-refresh and first sync:** full listing. No periodic or background sync.
- **Removal:** only after complete, consistent listings; retained (pinned, Phase 05) songs are only marked removed.
- **Account changes:** signing out hides the account's saved library but keeps it; removing a server deletes the libraries of all its accounts.
- **Artists** = album artists (`/Artists/AlbumArtists`).
- **Tapping a song** opens its album (no playback until Phase 04).
- **Artwork:** only the cache contract and stored image tags. The UI keeps the placeholders until Phase 07.
- **No server:** the app shows a "No Server" state instead of the old sample library. The sample library only appears with `-FinMusicMockLibrary`.

**Bugs found and fixed during this phase:**
- **Watermark advancing early:** a sync stopped before songs and albums (offline at the artists step) still advanced the watermark. It now advances only when those sections completed (test `goingOfflineStopsTheRemainingKinds`).
- **Slow deep pages:** a songs page at offset 25,000 took 27–38 ms. The cause was a sort index without `id` and the per-row `removed_at` lookup. A partial index brought it to 1.1 ms on the iPhone.

**Automated evidence (2026-10-21, Xcode closed):**
- `swift test --package-path Packages/JellyfinMusicCore`: `133 tests in 19 suites passed` (three consecutive runs of the sync suite to check for flakiness).
- `scripts/build.sh` (iPhone 18 Pro, iOS 27.0): exit 0, no warnings.
- `scripts/test.sh` → `swift test … --quiet` + `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination "platform=iOS Simulator,id=3C3D13CF-…" -parallel-testing-enabled NO -resultBundlePath build/Tests.xcresult -quiet`:
  - **PASS**, exit 0, 3 min 37 s.
  - Package `133 tests in 19 suites passed`.
  - App `Result: Passed total=24 passed=19 failed=0 skipped=5`. The skips are the opt-in ATS matrix and the 4 opt-in benchmark cases.
- UI tests (12) include: No Server → Open Settings; Library › Albums › Coordinates › Due North; Playlists › Night Drive (6 rows, Undertow twice); Genres › Electronic › Coordinates; Search "copp" → Copper Rain + The Copper Lanterns → submit → recent search → Clear; failure and empty states; tabs; portrait; Settings; add server.
- **Two stalled runs (environment, not tests):** two earlier `scripts/test.sh` runs stalled with the simulator on its home screen and the runner never launching the app (the known Phase 01/02 issue). The first followed my own `simctl boot`/`launch` of the app. Both were stopped. Running with a shut-down simulator succeeded every time (3 runs). One real UI-test failure (counting rows by static text) was fixed.
- `scripts/test-live.sh` (own account, read-only plus own sign-in/out):
  - `libraryEndpointShapes` ✔; `syncTheRealLibrary` ✔: full sync 975 ms (first run 1,005 ms), 312 artists / 52 albums / 917 songs / 4 playlists / 44 genres, 0 skipped, 0 incomplete.
  - Integrity: 306 album-artist links with 0 dangling; 2 albums without an artist link; 79 album-genre links with 0 dangling; 58 songs without an album; 0 songs pointing to a missing album; image tags on 47/52 albums and 860/917 songs; 35 playlist entries, all resolvable.
  - Incremental re-sync: 0 changes, 271–364 ms.
  - `publicInfoAndSupportedVersion`, `unknownUserIsRejected`, `signInProbeLegacyFormsAndLogout` and `accountsFlowRestoresAndSignsOut` ✔.
  - `secondAliasHasSameServerID` ✘ `.unreachable`: **Tailscale is stopped on the Mac** (`Tailscale is stopped`). NOT VERIFIED this session; environment, not a regression.
- Benchmarks: store comparison on the iPhone (iOS 18.5) and the simulator, plus the shipping sync path (`CANDIDATES=app`) on both. Numbers are in `docs/ARCHITECTURE.md`. Highlights on the iPhone (iOS 18.5) at 50k songs:
  - First full sync 2.3 s; launch sync 10 ms; pull-to-refresh 0.25 s.
  - Search p95 16.8 ms; deep page 1.1 ms.
  - Main-actor gaps ≤ 6.2 ms during launch and refresh syncs. One 22–43 ms one-off occurs during the first large import of a process, also in an engine-only control with no app code on the main actor.

**NOT VERIFIED (needs the user):**
- Browsing the real library in the app on the simulator and the iPhone.
- A track added or removed on the server showing up after relaunch or pull-to-refresh.
- Offline browsing with the network really off (mock tests only).
- iPhone UI performance with the real library.
- Two real accounts or servers (mock tests only).
- `secondAliasHasSameServerID` (Tailscale stopped).

**Remaining issues / notes:**
- Artwork shows placeholders (Phase 07). Songs can't play yet (Phase 04).
- Playlist songs are fetched for every playlist on every sync: 4 requests for this library, more for libraries with many playlists.
- All 917 songs on the server have a save date within the last 30 days, so a server-wide rescan can make one launch sync fetch many items. That's slower but still correct.

## Phase 03 manual validation steps (user approved the phase, 2026-10-21; per-step results not reported)

Simulator (iPhone 18 Pro), Xcode › Run (⌘R), no launch arguments. Use your own account; never paste credentials into chat.

1. **No server:** if no server is configured, Home and Library show "No Server" and **Open Settings**. Add your server (`https://<host>.<tailnet>.ts.net`, or the LAN address with the toggle on) and sign in.
   - Expected: Home shows "Loading Your Library…", then "Updated just now" and a Recently Added shelf of your albums.
   - Library shows Artists 312, Albums 52, Songs 917, Playlists 4, Genres 44.
   - Settings › Library on This iPhone shows Songs 917 and Last Updated now.
2. **Browse:**
   - Artists › an artist › their albums. Albums › an album › songs in disc/track order.
   - Songs: scroll to the end without stalls (917).
   - Playlists › the playlist with 35 songs. Genres › a genre › its albums. Recently Added: newest first.
   - Missing metadata (songs without an album, albums without year or artwork) shows "–"/placeholders, never a crash.
3. **Instant relaunch:** stop and Run again. Expected: the library is there at once without a spinner; the status line changes to "Updated just now" a moment later.
4. **Server change (your own library; you make the change):**
   1. Copy one new song into a folder Jellyfin watches.
   2. Jellyfin Dashboard › Libraries › Scan All Libraries.
   3. In the app, stop and Run (launch sync). Expected: Songs 918, and Search finds the new song.
   4. Delete that song from the folder, scan again.
   5. In Library, **pull down to refresh**. Expected: Songs 917, the song is gone from Songs and Search.
5. **Offline:** turn off the Mac's Wi-Fi (and Tailscale), stop and Run.
   - Expected: the saved library shows immediately, with "Couldn't update the library. … Showing music saved on this iPhone."
   - Browse and search still work. Pull to refresh shows the error and keeps the music.
   - Turn the network back on, pull to refresh. Expected: "Updated just now".
6. **Search:**
   - Type a few letters of a song, then an artist, an album and a playlist name: results update with every keystroke, in Songs/Albums/Artists/Playlists sections, ignoring case and accents.
   - Tap a song (opens its album) or another result.
   - Clear the field: the search is under Recent Searches. Swipe one to **Delete**; tap **Clear** to remove all. Expected: "Search Your Library".
7. **Accounts:**
   - Settings › your server › Sign Out. Expected: Library shows "Signed Out".
   - Sign in again. Expected: the library appears at once.
   - Remove Server. Expected: "No Server". Adding it again runs a fresh first sync.
8. **Failure states:** Edit Scheme › Run › Arguments: `-FinMusicMockLibrary failure` shows "Couldn't Load Library"; `empty` shows "No Music"; `sample` shows the sample library with its notice. **Remove the argument afterwards.**

Failure cases to try:
- Force-quit the app (stop) during the very first "Loading Your Library…", then Run again. Expected: it finishes; no duplicates (Songs 917).
- Pull to refresh repeatedly and quickly. Expected: no duplicate counts, no freeze.

iPhone 15 Pro (iOS 18.5), Run from Xcode with your iPhone as destination (free provisioning lasts 7 days):

9. Sign in (or reuse the Phase 02 session). Expected: the library syncs, and scrolling Songs and Albums is smooth.
10. Airplane Mode on, swipe the app away, open it again. Expected: the library browses and Search works from saved data, with the "Couldn't update" line. Airplane Mode off, pull to refresh: "Updated just now".

## Phase 02 work log (`APPROVED` 2026-10-21)

#### 2026-10-21 — Phase 02 `AWAITING_USER_VALIDATION` → `APPROVED`

- **Approval:** the user replied **"APPROVE PHASE 02. Prepare the handoff"** on 2026-10-21.
- **Manually verified by the user (simulator):** add server over Tailscale HTTPS, wrong password, sign-in, relaunch restore, LAN alias with the opt-in, refused `*.ts.net` HTTP, fallback, sign-out and removal ("everything else tested fine").
- **Not verified manually:** step 10 (no network) and step 12 (sign out while unreachable), which both need the network off; covered by mock tests only. iPhone steps 15–17 (not paired). Two real servers and a real alias mismatch (one server; mocks only). `.local` aliases.
- **Git:** approval commit with annotated tag `phase-02-approved`. Nothing pushed.

#### 2026-10-21 — start

**State validated:** clean tree at `858e691` (`phase-01-approved`), nothing pushed. Xcode 27.1 (27A9275), simulators iOS 27.0/27.1 only. `scripts/test.sh`: package `18 tests in 3 suites passed`; app `Result: Passed total=11 passed=11 failed=0 skipped=0`, exit 0 (iPhone 18 Pro, iOS 27.0). `gh` CLI is not installed (the GitHub API was queried with `curl`).

**User answers (2026-10-21):** server version 12.1. Aliases: LAN `http://<LAN IP>:8096` and Tailscale MagicDNS `http://<host>.<tailnet>.ts.net:8096`. The user reported the LAN URL "not working on my macbook", but `curl` from the Mac's terminal got HTTP 200 (possibly macOS Local Network permission for the browser; not investigated). **Decisions:** reach Tailscale through **Tailscale HTTPS** (`tailscale serve`, user-side homelab step) instead of treating `*.ts.net` as a private HTTP host. Live tests use the user's **own account** (read-only calls plus sign-in/sign-out of the test's own session). **No second server**: live profile switching is NOT VERIFIED, covered by mock tests.

**Adapter decision:** own typed URLSession adapter in `JellyfinMusicCore`, no SDK dependency. Evidence from `jellyfin-sdk-swift` `main` (3.3.0): the endpoints are `GET /System/Info/Public`, `POST /Users/AuthenticateByName` (`Username`/`Pw`), `GET /Users/Me`, `POST /Sessions/Logout`. But `JellyfinClient.signOut()` calls `DELETE /Auth/Keys/{token}` (token in the URL path, an API-key admin endpoint) rather than `/Sessions/Logout`. Its request pipeline would also need wrapping for alias verification, the HTTP token policy and redaction, and it adds `Get` + `swift-nio-transport-services`. The SDK sends `Authorization: MediaBrowser DeviceId=…, Device=…, Client=…, Version=…, Token=…` (unquoted).

#### 2026-10-21 — implementation increments 1–5 (before the Info.plist GUI step)

**Files (new unless noted):**
- Package `Sources/JellyfinMusicCore/`: `Networking/Redactor.swift`, `Networking/ServerAddress.swift` (`ServerURL`, `HostKind`, `TransportPolicy`), `Networking/ConnectionError.swift` (+ `ServerVersion`), `Networking/HTTPTransport.swift` (`URLSessionTransport`, `NetworkLog`), `Jellyfin/AuthDTOs.swift`, `Jellyfin/JellyfinAPI.swift`, `Accounts/ServerProfile.swift`, `Accounts/SecretStore.swift`, `Accounts/ProfileStore.swift`, `Accounts/LocalNetworkProbe.swift`, `Accounts/ServerAccounts.swift`, `Accounts/AccountsModel.swift`.
- Package `Tests/`: `RedactorTests`, `ServerAddressTests`, `ServerAccountsTests`, `AccountsModelTests`, `LiveServerTests` (opt-in), `Support/FakeJellyfin.swift`.
- App: `FinMusicApp.swift` (modified: `AccountsModel` + `-FinMusicInMemoryAccounts`), `Views/SettingsView.swift` (modified), `Views/LibraryStateView.swift` (notice names the connected server), previews in `HomeView`/`LibraryView`/`RootView` (modified), `Views/Servers/{ServerComponents,ServerSections,AddServerView,SignInView,ServerDetailView}.swift`.
- App tests: `FinMusicTests/KeychainTests.swift` (real Keychain on the simulator), `FinMusicTests/ATSMatrixTests.swift` (opt-in measurement), 2 new UI tests and the in-memory launch flag in `FinMusicUITests.swift`.
- `Config/FinMusic-Info.plist` (partial plist; **not yet wired**, needs the user's GUI step). `scripts/test-live.sh` (rewritten), `scripts/test.sh` (`-parallel-testing-enabled NO`).

**Evidence:**
- `swift test --package-path Packages/JellyfinMusicCore`: `78 tests in 14 suites passed`, no warnings. The live suite skips without env vars.
- Live, unauthenticated (`JF_TEST_URL=<LAN> JF_TEST_ALIAS_URL=<ts.net http> swift test --filter Live`): `publicInfoAndSupportedVersion` passed ("server version 12.1.0"), `secondAliasHasSameServerID` passed. The credentialed tests were SKIPPED (no `.env.test`): **NOT VERIFIED**.
- `scripts/build.sh`: PASS.
- `scripts/test.sh` (first two runs, parallel testing on): **stalled**. The clones "Clone 1/2 of iPhone 18 Pro" booted to the home screen and the runner never launched the app (screenshot checked); stopped after 11 and 12 minutes, so no result. Launching the built app directly with `simctl launch` showed Home in about 1 s, so it isn't an app launch hang.
- `xcodebuild test … -parallel-testing-enabled NO`: ran in 169 s with 2 real failures. The add-server UI tests showed that a `.sheet` attached to a `List` `Section` dismissed Settings instead of presenting. Fixed by moving the sheets to `SettingsView` (`SettingsSheet`).
- `scripts/test.sh` (now `-parallel-testing-enabled NO`): **PASS**. Package `78 tests in 14 suites passed`; app `Result: Passed total=17 passed=16 failed=0 skipped=1` (the skip is the opt-in ATS matrix), exit 0, 138 s.
- ATS baseline (no `NSAppTransportSecurity` dictionary), `JF_ATS_URLS=… scripts/test-live.sh` on iPhone 18 Pro iOS 27.0: LAN IPv4 http **allowed**; Tailscale 100.x http **blocked (-1022)**; MagicDNS short name http **allowed**; `*.ts.net` http **blocked (-1022)**. Recorded in `docs/ARCHITECTURE.md`.

#### 2026-10-21 — Info.plist GUI step and live run

- **User GUI step:** app target › Build Settings › Info.plist File = `Config/FinMusic-Info.plist`. `xcodebuild -showBuildSettings`: app Debug and Release have `INFOPLIST_FILE = Config/FinMusic-Info.plist` and `GENERATE_INFOPLIST_FILE = YES`; `FinMusicTests`/`FinMusicUITests` have none. `git diff` of `project.pbxproj`: exactly 2 added `INFOPLIST_FILE` lines. The built `FinMusic.app/Info.plist` has `NSAppTransportSecurity = {NSAllowsLocalNetworking: true}`, the `NSLocalNetworkUsageDescription` text, and `UISupportedInterfaceOrientations = [Portrait]`. The partial plist is not copied as a bundle resource.
- `scripts/build.sh`: PASS. `scripts/test.sh`: **PASS**, package `78 tests in 14 suites passed`, app `Result: Passed total=17 passed=16 failed=0 skipped=1`, exit 0, 168 s.
- `scripts/test-live.sh` with the user's `.env.test` (own account) and `JF_ATS_URLS`:
  - `publicInfoAndSupportedVersion` ✔ (12.1.0), `unknownUserIsRejected` ✔, `signInProbeLegacyFormsAndLogout` ✔ (songs=917; `/Users/Me`: MediaBrowser header 200, `ApiKey` query 200, `api_key` query 401, `X-Emby-Token` 401, `X-MediaBrowser-Token` 401, `X-Emby-Authorization` 401; token rejected after logout), `accountsFlowRestoresAndSignsOut` ✔.
  - `secondAliasHasSameServerID` ✘ `.unreachable`: `JF_TEST_ALIAS_URL` is the `https://…ts.net` alias, and Tailscale Serve isn't running on the server yet (curl: no response).
  - ATS with `NSAllowsLocalNetworking`: LAN IPv4 http allowed; Tailscale 100.x http **blocked (-1022)**; `*.ts.net` http **blocked (-1022)**. MagicDNS short name and `https://…ts.net`: **not measurable** (-1003), because Tailscale was stopped on the Mac (`tailscale status`: "Tailscale is stopped").

#### 2026-10-21 — Tailscale HTTPS, final runs → `AWAITING_USER_VALIDATION`

- **User homelab step:** Tailscale restarted on the Mac; `tailscale serve` on the server proxies HTTPS to port 8096. `curl` from the Mac: `https://<host>.<tailnet>.ts.net/System/Info/Public` 200, `http://<short name>:8096/…` 200.
- `scripts/test-live.sh` with `.env.test` and `JF_ATS_URLS="<LAN http> <100.x http> <short name http> <ts.net http> <ts.net https>"`, exit 0, 41 s:
  - `Live Jellyfin server`: **5 tests passed** (`publicInfoAndSupportedVersion` 12.1.0, `unknownUserIsRejected`, `signInProbeLegacyFormsAndLogout` songs=917 with the same auth-form results as above, `secondAliasHasSameServerID` "second alias verified (same ServerId)" over `https://…ts.net`, `accountsFlowRestoresAndSignsOut`).
  - ATS matrix (`** TEST SUCCEEDED **`, `NSAppTransportSecurity = ["NSAllowsLocalNetworking": 1]`): #1 http privateAddress allowed (200); #2 http tailscale **BLOCKED (-1022)**; #3 http unqualifiedName allowed (200); #4 http publicHost (`*.ts.net`) **BLOCKED (-1022)**; #5 https publicHost (`*.ts.net`) allowed (200). Recorded in `docs/ARCHITECTURE.md`. `.local`: not measured (doesn't resolve on the user's network). Physical iPhone: **NOT VERIFIED**.
- **Changes:** `scripts/test-live.sh` ATS step also passes `-parallel-testing-enabled NO`. Copy fix so the UI doesn't promise plain HTTP to Tailscale IPs, which ATS blocks: `FinMusic/Views/Servers/ServerComponents.swift` hint and `ConnectionError.insecurePublicHost` description now say "local network addresses" only. `TransportPolicy` is unchanged (a `100.x` opt-in still exists and fails with `blockedByATS`).
- `scripts/test.sh` (Xcode closed): package `78 tests in 14 suites passed`; app `Result: Passed total=17 passed=16 failed=0 skipped=1` (skip = opt-in ATS matrix), 164 s. The exit code wasn't captured (zsh `PIPESTATUS`); result lines as shown.
- Real host names/IPs replaced with generic examples in `ServerAddressTests.swift` fixtures; `swift test --package-path Packages/JellyfinMusicCore`: `78 tests in 14 suites passed`. A grep of docs, scripts, app and package sources/tests finds no real host names. `build/`, `Packages/*/.build/` and `.env*` are gitignored.

**NOT VERIFIED (Phase 02):** physical iPhone (not paired): Local Network permission prompt and denial, ATS on iOS 18.5, Keychain on device. Live switching between two real servers (user has one server; covered by mock tests). Alias mismatch against a real second server (mock tests only). `.local` alias.

**Remaining issues / notes:** MagicDNS short names work over plain HTTP but depend on the DNS search domain; the HTTPS `*.ts.net` alias is recommended. Library content is still the Phase 01 sample library (real library is Phase 03).

## Phase 02 manual validation steps (approved by user, 2026-10-21)

**User report (2026-10-21):** signed in over both the LAN and the Tailscale HTTPS address, and the other steps "tested fine". **Step 10 (no network) was not tested: NOT VERIFIED manually** (covered by the mock tests for offline/timeout); step 12 also needs the network off and is not confirmed. The user noticed `https://<host>.<tailnet>.ts.net:8096` doesn't work. That's expected: Tailscale Serve terminates HTTPS on port 443 and proxies to Jellyfin's plain-HTTP port 8096, so TLS to `:8096` reaches a plain-HTTP listener.

Simulator (iPhone 18 Pro), Run with ⌘R from Xcode. Use your own account; never paste credentials into chat.

1. **Empty state:** gear › Settings › Server shows "Not connected" and "Add Server…".
2. **Refused address:** Add Server… › type `http://<host>.<tailnet>.ts.net:8096`. Expected: no toggle; hint "Unencrypted HTTP only works with local network addresses. Use HTTPS for this address."; Continue shows that error.
3. **Add over HTTPS:** replace with `https://<host>.<tailnet>.ts.net` › Continue. Expected: title becomes your server name; user name and password fields.
4. **Wrong password:** Sign In with a wrong password. Expected: "Incorrect user name or password.", still on the sign-in step.
5. **Sign in:** correct password. Expected: sheet closes; Status "Connected", Server "<name> (12.1.0)", Signed In As, Address with a lock, Songs 917. Home's notice names the server (library content is still the sample library).
6. **Restore:** stop and Run again. Expected: Connected without signing in.
7. **LAN alias:** Servers › your server › Add Address… › `http://<LAN IP>:8096`. Expected: "Allow Unencrypted Connection" toggle with an orange warning; it's refused while off and added once on.
8. **Alias fallback:** quit Tailscale on the Mac, stop and Run. Expected: Connected, Address shows the LAN address. Turn Tailscale back on.
9. **Not Jellyfin:** Add Address… with something that isn't Jellyfin (e.g. your router `http://<router IP>` with the toggle on). Expected: an error such as "doesn't look like a Jellyfin server" or "Couldn't reach the server"; nothing added.
10. **No network:** turn off the Mac's Wi-Fi (and Tailscale), stop and Run. Expected: an error row ("You're offline." / "Couldn't reach the server.") with Try Again. Restore the network › Try Again › Connected.
11. **Sign out:** server › Sign Out › confirm. Expected: "Signed out of <name>"; Sign In… works again. Optional: Jellyfin Dashboard › Devices shows a FinMusic entry while signed in, which should be gone after signing out.
12. **Sign out while unreachable:** with the network off, Sign Out. Expected: an alert explaining the session stays valid on the server, with "Sign Out on This iPhone".
13. **Remove:** server › Remove Server › confirm. Expected: "Not connected"; still empty after relaunch.
14. **Secrets:** at no point is a token or password visible in the UI.

iPhone (optional; only once paired; free provisioning lasts 7 days):

15. Run on the iPhone on home Wi-Fi and add the LAN address with the toggle on. Expected: iOS asks for Local Network access with FinMusic's text. Allow → Connected.
16. iPhone Settings › Privacy & Security › Local Network › turn FinMusic off › return › Try Again. Expected: "FinMusic can't access your local network." plus the Settings hint.
17. On cellular with the Tailscale app connected, the `https://…ts.net` address connects.

## Phase 01 work log (`APPROVED` 2026-10-21)

### 2026-10-21 — Phase 01 `AWAITING_USER_VALIDATION` → `APPROVED`

**Environment re-verified** (`xcodebuild -version`, `swift --version`, `sw_vers`, `xcrun simctl list runtimes`, `xcrun simctl list devices available`):
macOS 27.0.1 (26A434), Xcode 27.1 (27A9275), Apple Swift 6.4 (swiftlang-6.4.0.34.1). iOS simulator runtimes: 27.0 (24A434) and 27.1 (24A94425). **No iOS 18.x runtime is installed**, so iOS 18 behavior is covered only by the physical iPhone. Installing an 18.x runtime through Xcode › Settings › Components was not attempted. `xcbeautify` is not installed, so the scripts use `-quiet`.

**Decisions:**
- **App name `FinMusic`** (user decision 2026-10-21): project `FinMusic.xcodeproj`, targets `FinMusic`/`FinMusicTests`/`FinMusicUITests`, bundle ID `com.AC.FinMusic`. The local package keeps the name `JellyfinMusicCore`. Docs that say "JellyfinMusic" refer to the product/repo.
- **Project creation:** the first wizard attempt produced a nested `.git`, no test targets, and DerivedData in the repo root. With user approval it was deleted and recreated. The second attempt was correct, and Claude moved it to the repo root. `xcodebuild -list` shows the 3 targets and the `FinMusic` scheme, which is now shared (`xcshareddata/xcschemes/FinMusic.xcscheme`).
- **Build settings:** `Config/Shared.xcconfig` (iOS 18.0, Swift 6.0, `#include? "Local.xcconfig"`) is the base configuration of the project's Debug and Release. Values the wizard wrote into `project.pbxproj` take precedence over it and have to be removed or set in the GUI. The app target uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES` (wizard defaults, kept).
- **Development team:** the wizard writes `DEVELOPMENT_TEAM` on each target. It stays there (a team ID is not a secret). A gitignored `Config/Local.xcconfig` also holds it as a fallback, and `Config/Local.xcconfig.example` documents the format.
- **Jellyfin Swift SDK** (GitHub API + README, 2026-10-21): `jellyfin/jellyfin-sdk-swift` is active (last push 2026-10-21, not archived). Latest release 3.3.0 (2026-10-02, "Generate 12.1"), MPL-2.0, tools 6.0, iOS 16+, depends on `kean/Get` and `apple/swift-nio-transport-services`. It provides `JellyfinClient` (auth header, `signIn`/`signOut`, Quick Connect, WebSocket) and generated Entities/Paths usable with a custom network stack. **Decision:** the UI depends only on the `LibraryClient` protocol. Whether the live adapter uses the SDK or a typed URLSession client is decided in Phase 02 against the real server. No SDK dependency was added.
- **Simulator choice:** `scripts/lib.sh` prefers iOS 18.x, then a standard "iPhone NN Pro", then the newest runtime. `SIMULATOR_NAME` overrides it. "iPhone Duo" (iOS 27.1) ran the UI tests, but `simctl io screenshot` returned all-black images there, so it is no longer the default.

**Files (all new unless noted):**
- `FinMusic.xcodeproj` (wizard-generated, edited only through the Xcode GUI), `FinMusic.xcodeproj/xcshareddata/xcschemes/FinMusic.xcscheme`.
- `FinMusic/FinMusicApp.swift` (modified: injects `LibraryModel` backed by `MockLibraryClient`, plus the `-FinMusicMockLibrary empty|failure` launch option). `FinMusic/ContentView.swift` was deleted.
- `FinMusic/Views/RootView.swift` (4 tabs via the iOS 18 `Tab` API, Settings toolbar button on every tab), `HomeView.swift`, `LibraryView.swift` (Artists/Albums/Songs/Playlists, artist and album detail), `LibraryStateView.swift` (loading/failed/empty states, sample-data notice), `PlaceholderTabs.swift` (Downloads and Search say "isn't available yet"), `SettingsView.swift` ("Not connected", version).
- `FinMusic/DesignSystem/Theme.swift` (spacing, radius and artwork-size tokens, deterministic placeholder artwork), `FinMusic/Assets.xcassets/AccentColor.colorset` (purple light/dark accent).
- `FinMusicTests/FinMusicTests.swift` (Swift Testing), `FinMusicUITests/FinMusicUITests.swift` (XCTest UI).
- `Packages/JellyfinMusicCore/**`: models, `BaseItemDTO` mapping, `LibraryClient`, `MockLibraryClient` with fictional `/Items`-shaped JSON fixtures, `LibraryModel`, and 18 tests.
- `Config/Shared.xcconfig`, `Config/Local.xcconfig.example`; `scripts/lib.sh`, `build.sh`, `test.sh`, `test-live.sh`.

**Automated evidence (2026-10-21):**
- `swift test --package-path Packages/JellyfinMusicCore`: **PASS**, 18 tests in 3 suites, exit 0, no warnings.
- `scripts/build.sh` → `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination "platform=iOS Simulator,id=<resolved>" -resultBundlePath build/Build.xcresult -quiet`: **PASS**, exit 0.
- `scripts/test.sh` → `swift test --package-path Packages/JellyfinMusicCore --quiet`, then `xcodebuild test -project FinMusic.xcodeproj -scheme FinMusic -destination "platform=iOS Simulator,id=3C3D13CF-24BE-4218-95A6-ED96976D2277" -resultBundlePath build/Tests.xcresult -quiet` on **iPhone 18 Pro, iOS 27.0**: **PASS**, package 18/18, app `Result: Passed total=10 passed=10 failed=0 skipped=0` (4 unit, 6 UI), exit 0, about 3 minutes.
- The same app tests with `SWIFT_VERSION=6.0 IPHONEOS_DEPLOYMENT_TARGET=18.0` forced on the command line (iPhone Duo, iOS 27.1): **PASS**, 10/10, after one Swift 6 isolation fix in `FinMusicTests` (`@MainActor`).
- UI tests cover: switching all 4 tabs, each showing its screen; Library › Albums › "Coordinates" › track "Due North"; sample-data notice on Home; failure state ("Couldn't Load Library" + "Try Again"); empty state ("No Music"); Settings button with accessibility label "Settings" that opens and closes.
- `scripts/test-live.sh` without JF_TEST_*: `SKIPPED ... (NOT VERIFIED)`, exit 0.
- Claude's visual check: `simctl io screenshot` on iPhone 18 Pro in light and dark mode shows the Home notice, Recently Added shelf, Settings button and 4-tab bar rendering correctly.
- `git status --ignored`: `Config/Local.xcconfig`, `xcuserdata/`, `build/`, `.build/`, `.swiftpm/`, `.DS_Store` are ignored. No build products or secrets are untracked.

**Build settings verified** (`xcodebuild -showBuildSettings`, after the user's GUI fixes): all three targets have `IPHONEOS_DEPLOYMENT_TARGET = 18.0` and `SWIFT_VERSION = 6.0`. The app has `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`.

**Portrait-only on iPhone** (user request during manual validation, 2026-10-21): the user unchecked Landscape Left/Right in the app target's General tab. Effective setting `INFOPLIST_KEY_UISupportedInterfaceOrientations = UIInterfaceOrientationPortrait` (Debug and Release). The built `FinMusic.app/Info.plist` has `UISupportedInterfaceOrientations = [Portrait]`, while `~ipad` keeps all four (the target still lists iPad as a destination, `TARGETED_DEVICE_FAMILY = 1,2`, unchanged). New UI test `testStaysPortraitWhenDeviceRotates`. Recorded in `docs/PRODUCT_REQUIREMENTS.md`.

**Final run** (`scripts/test.sh`, iPhone 18 Pro iOS 27.0, Xcode closed): package `18 tests in 3 suites passed`, app `Result: Passed total=11 passed=11 failed=0 skipped=0`, exit 0.

**Negative check NOT VERIFIED:** I tried to show that the portrait test fails when landscape is re-enabled through a command-line `INFOPLIST_KEY_UISupportedInterfaceOrientations` override. Three runs (`-only-testing`, and a separate `-derivedDataPath`) stalled for over 10 minutes: the UI-test runner sat on the clone simulator's home screen and never launched the app. They were stopped, and the normal `scripts/test.sh` then passed. Cause not investigated. Known issue: avoid `-only-testing` / a custom `-derivedDataPath` for UI tests until it is understood.

**Not verified:** physical iPhone deployment (not paired; free personal team means 7-day provisioning), iOS 18.x behavior (no simulator runtime), VoiceOver by a human.

**User manual validation (2026-10-21):** user reported "everything was running fine" for the simulator checks below and asked for portrait-only. Portrait-only was then set and approved with the phase.

## Phase 01 manual validation steps (passed per user, 2026-10-21)

1. Open `FinMusic.xcodeproj`, pick the **iPhone 18 Pro** simulator, Run (⌘R). Expected: Home shows "Sample library. No server is connected yet." and a Recently Added shelf of 6 albums.
2. Tap Library, Downloads, Search, Home. Each shows its title; Downloads and Search say the feature isn't available yet; no crash.
3. Library › Albums › any album shows its numbered track list with durations. Library › Artists › an artist shows only their albums. Songs and Playlists show lists.
4. Tap the gear (top right) on any tab: Settings sheet shows "Not connected" and the version; Done closes it.
5. Rotate (⌘→ / ⌘←): the app **stays portrait**. Switch light/dark (⇧⌘A): layout and colors remain readable.
6. Stop and relaunch: the sample library appears again.
7. Failure cases: Product › Scheme › Edit Scheme › Run › Arguments, add `-FinMusicMockLibrary failure`. Expected: "Couldn't Load Library" + "Try Again" (retrying still fails, by design). Then `-FinMusicMockLibrary empty`: "No Music". **Remove the argument afterwards.**
8. Optional: Accessibility Inspector or VoiceOver. Tabs, the gear ("Settings") and album tiles have spoken labels.
9. Optional/NOT REQUIRED for Phase 01: run on the iPhone once paired (Signing & Capabilities uses your personal team; free provisioning expires after 7 days).

