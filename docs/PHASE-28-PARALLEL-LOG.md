# PARALLEL PART DONE — waiting for Phase 27

**Phase 28, the part that runs beside Phase 27: work log. Done on 2026-11-11.** This is a checkpoint, not `AWAITING_USER_VALIDATION`: nothing here asks for or records an approval of Phase 28. What is done is in § 5 with its evidence; what waits for Phase 27 is the list in § 6. This is the log of the parallel part only. It is not a phase status: Phase 27 stays the current phase, and Phase 28 is not `IN_PROGRESS` or `AWAITING_USER_VALIDATION` anywhere. The record of the exception is `docs/HANDOFF-PHASE-28-PARALLEL.md` (§ 2 and § 3 are binding here).

## 1. Where this part works

- **Worktree:** a folder beside the repository, `../jellyPlayer-phase-28`. **Branch: `phase-28-store-followups`**, cut from `main` at `924c602` (the planning commit that added `docs/HANDOFF-PHASE-28-PARALLEL.md`, one commit after the tag `phase-30-approved`, `b2c26cc`).
- The session was started in the main checkout on `main`. The three checks (`git rev-parse --show-toplevel`, `git rev-parse --abbrev-ref HEAD`, `git worktree list`) showed that, so nothing was done there. Asked "May I create the phase-28-store-followups worktree beside the repository and continue only there?", the user replied **"Yes, create it"**.
- Command: `git -C <main checkout> worktree add -b phase-28-store-followups <the folder beside it> main`. Afterwards the main checkout was still on `main` with its two uncommitted Phase 27 files (`docs/PROGRESS.md`, `phases/27-device-checks-d.md`), untouched.
- This part commits only on its branch. It never merges, rebases, tags, pushes or touches `main`.

## 2. State check (2026-11-11, before any change)

| Check | Result |
|---|---|
| `git status` in the worktree | clean |
| The branch's base | `924c602`; the tag `phase-30-approved` (`b2c26cc`) is an ancestor |
| `phase-27-approved` | doesn't exist yet |
| Local ref `origin/main` | `9b22005` (nothing fetched or pushed) |
| `xcodebuild -version` | Xcode 27.1 (27A9275) |
| Load average | 9.9 / 9.1 / 9.1 |
| `Config/Local.xcconfig` | not in the worktree (gitignored); never copied or read |

Differences from `docs/HANDOFF.md` § 3:

- HEAD is one commit past the Phase 30 approval commit (the planning commit above), as `docs/HANDOFF-PHASE-28-PARALLEL.md` § 5 says.
- Booted simulators (iOS 27.0): iPhone 18 Pro, iPhone 18 Pro Max, iPhone 17e, iPhone 17, and one the handoff doesn't list, "Shrink Orbit QA SE" (taken as another project's; not touched). There is no iPhone 17 Pro simulator on this Mac.
- Icon Composer is installed inside Xcode 27.1 (`Xcode.app/Contents/Applications/Icon Composer.app`).

## 3. The user's decisions (2026-11-11, each asked with options)

| Decision of the phase file | The user's answer |
|---|---|
| 1. Medium screenshot class (1206 × 2622) | **"Capture it now (Recommended)"** |
| 2. Which simulator; does the booted iPhone 17 belong to another project | **"Not free: create one"**: the iPhone 17 is never touched; one new simulator named "FinMusic Shots" (iPhone 17 Pro, iOS 27.0) is created and used only for this, and the user is asked at the end whether to delete it |
| 3. Icon extras | **"None (Recommended)"** |
| 4. Placeholders (project contact, developer name) | **"Keep placeholders (Recommended)"** |
| 5. Requirements recheck | **"Download and compare (Recommended)"** |

The shared simulator, asked before each sitting on the iPhone 18 Pro Max:

| Sitting | Question | The user's answer |
|---|---|---|
| 1 (the comparison of the five screens) | "Is the Phase 27 session using that simulator now?" | **"Free: go ahead"** |

Sittings 2 and 3 were on "FinMusic Shots", the simulator made for this part; the Phase 27 session doesn't use it, so there was nothing to ask for them. The final build (5.7) only compiles: it doesn't boot, launch on or change a simulator.

Access to the new simulator: the desktop app asks the user once before taps are sent to a simulator it hasn't driven. The first request went unanswered (5.6). Asked "Are you at the Mac to approve tap access to the FinMusic Shots simulator if I ask again?", the user replied **"Yes, ask again"**, and approved the request.

## 4. Notes from the user during this part

**2026-11-11, Phase 31 owns `website/`.** The user wrote:

> A note for this Phase 28 session. On 2026-11-11 I added a Phase 31 — Website, which runs in its own worktree and owns website/ from now on (docs/HANDOFF-PHASE-31-WEBSITE.md on main is the record; you don't have it in your worktree and don't need to merge for it). So please leave website/ alone: your scope item 6 (the website refresh and its local check), the website half of decision 4 (placeholders on the pages; the listing's placeholders stay yours) and manual check 3 move to Phase 31. Your acceptance then expects git status to show only Design/, docs/store/ and your log. If you already changed anything under website/, don't revert it by yourself: tell me what you changed and I decide. Phase 31 will take your retaken screenshots read-only from your branch, so tell me the branch name and say in your log when the large-class screenshots in Design/Screenshots are final for now. Record this note with my words in docs/PHASE-28-PARALLEL-LOG.md.

What follows from it here:

- **Nothing under `website/` was changed by this part**, before or after the note (`git status` showed no change when it arrived; the pages and `website/assets/` were only listed).
- Dropped from this part: scope item 6, the website half of decision 4, manual check 3. The acceptance of this part expects `git status` to show only `Design/`, `docs/store/` and this log.
- The branch for Phase 31 to read from is `phase-28-store-followups`. § 7 says when the large-class screenshots are final for now.

## 5. Work

### 5.1 Requirements recheck (decision 5)

- **Downloaded 2026-11-11, 13:16 UTC,** read only, with `curl -sS -L -A "curl"` into the session scratchpad (never the repository): S1 platform version information, S2 app information, S3 screenshot specifications (App Store Connect Help) and S4 "Creating your product page". All four HTTP 200. Nothing was signed in to or submitted.
- A script took the text out of each page and searched for every limit, size and rule that `docs/store/RESEARCH.md` § 1 and § 2 quote: **all found, unchanged.**
  - S1: promotional text 170 characters, description and What's New 4000 characters, "HTML format isn't supported", keywords "up to 100 bytes", review notes "up to 4000 bytes", keywords "greater than two characters", "Names of other apps or companies aren't allowed", "without requiring an updated submission".
  - S2: name "at least two characters and no more than 30 characters", subtitle "can't be longer than 30 characters".
  - S3: "at least one screenshot and can upload up to 10 screenshots per device size in .jpeg, .jpg, or .png formats", "Images can't include alpha channels or transparencies", "At least one screenshot for iPhone with Dynamic Island (medium display)", the sizes 1320 × 2868, 1290 × 2796, 1260 × 2736, 1206 × 2622, 1179 × 2556, 1284 × 2778, 1242 × 2688, the iPhone Duo's 1398 × 2034 and 2007 × 2853, "Starting in April 2027", the large Face ID class "Required if app runs on iPhone and screenshots for iPhone with Dynamic Island (large display) aren't provided", "you only need to provide screenshots for the highest required resolution"; the iPhone 18 Pro Max in the large class and the iPhone 17 Pro in the medium class.
  - S4: subtitle "up to 30 characters long", promotional text "up to 170 characters long", keywords "limited to 100 characters total, with terms separated by commas and no spaces", "at any time without having to submit a new version".
- Not re-read: the icon pages S7 to S14 (decision 3: no icon work), the review guidelines S15, the comparable apps C1 to C6.
- The conflict on S3 stands as recorded (RESEARCH.md § 6 item 1): the heading names the medium class as required, the per-class notes describe a chain around the large classes.

### 5.2 Build

| Command (in the worktree) | Result |
|---|---|
| `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh` | **PASS**, exit 0, 08:16:41 to 08:17:09 local time (`build/phase28/build-01.log`, not committed). Built without `Config/Local.xcconfig` |
| `xcrun xcresulttool get build-results --path build/Build.xcresult` | succeeded, 0 errors, **0 warnings** |

The worktree has its own `DerivedData/FinMusic-*` folder (three exist on this Mac). The app that was installed is the one whose `info.plist` names the worktree; its bundle identifier is `com.AC.FinMusic`, the same as the build already on the simulator, so installing replaced that build.

### 5.3 Scope 1: today's app against the Phase 22 screenshots

**Sitting 1, iPhone 18 Pro Max simulator (iOS 27.0), 2026-11-11, 08:17 to 08:27 local time.** The worktree's build installed over the existing one; status bar overridden to 9:41; launched with `-FinMusicMockLibrary sample -FinMusicInMemoryAccounts -FinMusicResetPlayback -FinMusicResetPreferences`; the same five screens opened (taps through the simulator tool, each confirmed with a fresh capture). Captures with `xcrun simctl io … screenshot`, compared with the committed files by a script that counts the pixels whose largest channel difference is over a threshold (8 of 255 unless noted) and lists the rows they are in. **At the end:** FinMusic stopped, `xcrun simctl status_bar … clear` (the list of overrides is empty), appearance back to light (it was light before).

| # | Screen | Pixels that differ | Where | Verdict |
|---|---|---|---|---|
| 1 | Now Playing (Repeat off, as in the Phase 22 shot) | 17,242 of 3,785,760 (0.46 %) | Only rows 1950–2004 (the artist line, which scrolls), 2101–2121 (the progress bar) and 2161–2187 (the two times) | **No difference** in the app; only the playback position. Kept |
| 2 | Library › Albums | 0; largest channel difference 0 | – | **Identical.** Kept |
| 3 | An album | 0; largest channel difference 1 | – | **Identical.** Kept |
| 4 | Lyrics (line 2 current, 0:04) | 63,123 over 8; 5,221 over 24 | Over 24: only the progress bar and the times. Between 8 and 24: lyric lines 4 to 8, a little lighter or darker (lines fade as the current one changes); no line moved | **No difference** in the layout. Kept |
| 5 | Now Playing with the queue open | 173,820 (4.6 %) | Rows 609–1687: every row of the queue | **Differs. Retaken** (5.4) |

**What changed on screen 5.** The covers in the queue's rows are 118 px tall (were 142): 40 pt instead of 48. One row to the next is 212 px (was 234): 70.7 pt instead of 78. So "Up Next" and the three rows under it sit higher; the last row ends at y 1552 instead of 1641. This is Phase 29's round-1 change R1-3 (`ArtworkSize.row` 48 → 40; it was 48 at `phase-22-approved`). The queue's rows are `ItemRow`s with that default width (`FinMusic/Views/Player/PlayerViews.swift`, `UpNextView`). **The Phase 29 record says Up Next was not changed ("32 pt"); the pictures show it was** (the 32 pt in that file is the More button). To correct in `docs/PROGRESS.md` in the finishing part (§ 6).

**Not on any of the five screens:** the Downloads screen (Phase 29), Settings › Server and a server's screen (Phase 30). The other lists whose covers shrank (Library › Songs, Search, Playlists, Downloads) aren't among the five either: screen 2 is a grid and screen 3's song list has numbers, not covers.

**The length shown on the player screens.** The sample clips are 20 s long while the catalogue lists minutes. A song opened with a tap shows the clip's own length during its first pass (seen: 0:18 / −0:01 on the large simulator, 0:12 / −0:07 and 0:17 / −0:02 on the medium one). A song the queue moved on to shows the catalogue's (0:04 / −3:48), and so does a looping song from the second pass of Repeat One on (0:02 / −4:12). `git diff phase-22-approved HEAD` shows no change to that rule in `PlaybackCoordinator.swift` or `AVQueuePlayerEngine.swift`. The Phase 22 set mixes both: shots 1 and 5 show the catalogue's length (−3:56, −4:12), shot 4 the clip's (−0:15). That is a matter of when a frame was taken, not a difference in the app; shot 4 was kept as approved.

### 5.4 Scope 2: the large class (1320 × 2868)

- **`Design/Screenshots/5-queue.png` retaken** in sitting 1: "Harbor Lights" of "Low Tide Signals" playing at 0:13 / −4:01, the artist line at rest, Repeat One and the queue button active as in the Phase 22 shot, dark appearance. `swift Design/Screenshots/strip-alpha.swift Design/Screenshots/5-queue.png`: "1320 x 2868, alpha removed"; the stripped file equals the capture pixel for pixel (0 pixels differ at threshold 0).
- `1-now-playing.png`, `2-library-albums.png`, `3-album.png`, `4-lyrics.png`: **kept** (the Phase 22 files, unchanged in git).
- `sips -g pixelWidth -g pixelHeight -g hasAlpha -g space Design/Screenshots/5-queue.png`: 1320 × 2868, `hasAlpha: no`, RGB.
- **All five are to be compared again after Phase 27** (a fix there could change a screen).
- `Design/Screenshots/README.md`: the "Taken" column, the re-check, the note on the two lengths, the worktree's build folder, and that `website/` is Phase 31's.

### 5.5 Scope 4 and 5: the listing and the privacy and rating drafts against today's code

**How.** A shell function checked, for each file cited in `docs/store/LISTING.md` § 4 and `docs/store/PRIVACY_AND_RATING.md`, that it exists in the worktree (`924c602`) and that each quoted string is in it (`grep -qF`). Where a citation names a rule and not a string, the code was read (`grep -n` for the names). What phases 25, 26, 29 and 30 changed was taken from `git diff phase-22-approved HEAD` (17 app files; six package files added).

**Listing: every claim stands; no field text changed.**

- All cited files exist. All quoted strings are still there: the three Smart Cache labels and four `QualityPicker`s; the three quality titles; the Volume Normalization footer; the LRCLIB footer; `player.seek(to: time)`; the two Appearance footers and three labels; both widget descriptions; the five Home shelf titles and the Smart Playlists sentence; "On Repeat" and "Forgotten Favorites"; the three required-reason codes and `NSPrivacyTracking` in the privacy manifest; `IPHONEOS_DEPLOYMENT_TARGET = 18.0`.
- One citation named a file by a loose name: `Package.swift` is `Packages/JellyfinMusicCore/Package.swift` (no `.package(` in it; its targets depend only on each other). One named a heading that doesn't exist: "Phase 04 › Recovery" is the `RecoveryPolicy` bullet under "Verified in Phase 04" in `docs/ARCHITECTURE.md`.
- Rules read in the code: `ServerVersion.minimumSupported = 10.9.0` (`Networking/ConnectionError.swift`); pinned songs are left out of Smart Cache's planning and eviction (`Downloads/SmartCache.swift`); Smart Cache needs 3 whole listens within 14 days, a favorite one (same file; the footer in `FinMusic/Views/Downloads/DownloadsView.swift`); normalization is false until set (`Preferences.swift`); the LRCLIB request carries `track_name`, `artist_name`, `album_name`, `duration`.
- The review notes' directions: "Open Settings" and "Add Server" exist as written; the mini player opens Now Playing on a swipe up (`DragGesture`, `PlayerViews.swift`) and on a tap; the queue is the `list.bullet` button and lyrics the `quote.bubble` button.
- **Eight citations changed** (listed in `docs/store/LISTING.md` § 6): the server version's constant; downloads never removed automatically; Smart Cache's rule since Phase 29; Volume Normalization's owner since Phase 26; the recovery row with Phase 30; the package file's path; the playlist files; "Connect Via".
- **Recount** (`python3 -I - docs/store/LISTING.md`, the script in its § 5): name 8, subtitle 28, promotional text 152, description 2630 characters (2670 bytes); keywords 99 characters, 99 bytes; review notes 1421 bytes. Limits 30 / 30 / 170 / 4000 characters, 100 bytes, 4000 bytes: **all within**, the same numbers as on 2026-11-09.

**Privacy and rating: every citation points at an existing file; no answer changed.**

- Phase 26 moved none of the cited files. It added `Personal/Listening.swift`, `Downloads/DownloadKey.swift`, `DownloadReconciler.swift`, `PinnedArtworkSync.swift`, `Support/AccountFollower.swift` and `CoalescingTask.swift`; none sends anything anywhere new.
- Two citations made exact: the package file's path (§ 1.2), and `AboutLinks.swift` as the place where an About row is made only when its build setting is set (§ 2.2; `AboutView.swift` shows `links.rows`).
- `git diff phase-22-approved HEAD --stat` over the privacy manifest, `Config/FinMusic-Info.plist`, the entitlements, the widget, the package file, `LRCLIBClient.swift` and `Privacy/`: one line in `DiagnosticsExport.swift`, nothing else.
- The only URL literals added to the sources since `phase-22-approved` are three made-up example addresses (help text in `ConnectionError.swift`, three previews in `ConnectionBanner.swift`).
- `grep -rl` for `CoreLocation`, `AppTrackingTransparency`, `WKWebView` and `SFSafariViewController` in the app, the widget and the package: 0 files each. `CrashReportStore.maxReports` is 20.
- New since the drafts, all on the iPhone only: Smart Cache removals and the whole-listen flag (Phase 29), the address chosen under "Connect Via" and more playback-log lines (Phase 30). The Diagnostics file still has its three sections (playback log, crash and hang reports, recent app log) and leaves only when the user shares it.

**For Phase 31, read only:** `website/privacy.html` describes the Diagnostics file as "those reports and FinMusic's own logs, with server addresses, names and tokens removed". Nothing in phases 25 to 30 contradicts that sentence.

### 5.6 Scope 3: the medium class (1206 × 2622)

- **The simulator (decision 2, "Not free: create one").** `xcrun simctl create "FinMusic Shots" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-0` → UDID `742908F1-64A4-4F6A-9AE4-99460A38255F`; `xcrun simctl boot`, `bootstatus`: finished. Nothing else was created or installed on the Mac. The iPhone 17, iPhone 17e, iPhone 18 Pro and "Shrink Orbit QA SE" simulators were not touched.
- **Load.** Right after the first boot the load average rose to 121, then 306 (the new simulator's first-boot work, a game running on the iPhone 17 simulator and a headless browser of another project). Nothing was run on a simulator from 08:28 to 08:46 local time; a background loop waited until the one-minute value was under 14 (11.5 at 08:46). The listing and privacy re-checks (5.5) were done meanwhile.
- **Sitting 2, 08:46 to 08:48: stopped at the first tap.** The build was installed and the sample library launched, but the tap was refused: the access request for the new simulator went unanswered, and a second try wasn't shown to the user. The five screens can't be reached without taps (no launch argument opens a screen; the `finmusic://` links only navigate), and no other way of sending taps was tried. The sitting was closed (app stopped, override cleared) and the item recorded as BLOCKED in commit `c1db83f`. The user then approved the access (§ 3).
- **Sitting 3, 11:04 to 11:15 local time, load average 9.5 at its start.** The same build (`924c602`, bundle `com.AC.FinMusic`), status bar overridden to 9:41, `-FinMusicMockLibrary sample -FinMusicInMemoryAccounts -FinMusicResetPlayback -FinMusicResetPreferences`. Light appearance for screens 2 and 3 (each captured twice two seconds apart: 0 and 6 differing pixels), dark for the player. Every tap was followed by a wait and a fresh capture.
  - **Lyrics and queue:** "Harbor Lights" looping with Repeat One; a burst of frames each; picked by eye from a sheet of the bursts: the queue at 0:17 / −3:56 and the lyrics with line 2 current at 0:04 / −4:10, both with the artist line at rest.
  - **Now Playing with Repeat off took three tries.** Opened by a tap with Repeat off, the song shows the clip's own length (0:12 / −0:07, the bar almost full): not used. Switching Repeat off inside a loop and then capturing came too late twice: a tap takes several seconds to arrive, and the 20 s clip was over. What worked: 90 captures in a background loop, Repeat switched off while it ran, then each frame compared with two reference crops (the title and artist line at rest; the Repeat button off). Six frames matched both exactly; the one at 0:13 / −4:01 was taken.
  - **At the end:** FinMusic stopped, `xcrun simctl status_bar … clear` (the list of overrides is empty), appearance back to light. The simulator was shut down afterwards at the user's choice (§ 8), with FinMusic installed.
- **The files:** `Design/Screenshots/medium/1-now-playing.png`, `2-library-albums.png`, `3-album.png`, `4-lyrics.png`, `5-queue.png`. `swift Design/Screenshots/strip-alpha.swift` on each: "1206 x 2622, alpha removed"; each stripped file equals its capture pixel for pixel (0 pixels differ at threshold 0).
- **What the smaller screen shows differently** (the app's own layout): a smaller cover on Now Playing and on the album screen; two whole song rows above the tab bar on the album screen; lyric lines 1 to 7; the queue's third Up Next row right above the song title. All five show the catalogue's length.
- **All five are to be compared again after Phase 27.**
- `Design/Screenshots/README.md` has the medium table, the device, the runtime, the arguments and how the Now Playing frame is taken. `docs/store/LISTING.md` names both classes in its "Screenshots" row (no counted field changed).

### 5.7 Acceptance checks that apply now

| Check | Result (2026-11-11) |
|---|---|
| `sips -g pixelWidth -g pixelHeight -g hasAlpha -g space` on `Design/Screenshots/[1-5]-*.png` | five files, each **1320 × 2868**, `hasAlpha: no`, RGB |
| The same on `Design/Screenshots/medium/*.png` | five files, each **1206 × 2622**, `hasAlpha: no`, RGB |
| The difference list is recorded; each differing screenshot was retaken | 5.3 and 5.4: one screen differs (the queue), retaken; four kept |
| The listing recount (`python3 -I - docs/store/LISTING.md`, its § 5) after the last edit | name 8, subtitle 28, promotional text 152, description 2630 characters; keywords 99 bytes; review notes 1421 bytes: **all within** 30 / 30 / 170 / 4000 / 100 bytes / 4000 bytes. Changed citations: eight, listed in `docs/store/LISTING.md` § 6 |
| The website's four pages, console and requests | **Not this part's any more** (the user's note, § 4): Phase 31. No preview configuration was created here, so there is none to remove |
| `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh` | **PASS** twice. 08:16: exit 0, the first build in this worktree's own build folder; `xcresulttool`: succeeded, 0 errors, **0 warnings**. 11:16, after the last change: exit 0 in 6 s (nothing to compile again: no Swift file changed); succeeded, 0 errors, 0 warnings (`build/phase28/build-02.log`) |
| `scripts/test.sh` | **NOT RUN**, as the phase says: no code changed |
| `git status` / what the branch changed since `924c602` | only `Design/Screenshots/` (the retaken `5-queue.png`, `medium/`, `README.md`), `docs/store/` (`LISTING.md`, `PRIVACY_AND_RATING.md`, `RESEARCH.md`) and this log. Nothing under `website/`, `phases/`, `Config/`, no Swift file, no `project.pbxproj`, none of the shared documents |
| Simulators | iPhone 18 Pro Max: used in sitting 1 only; override cleared, appearance light; this worktree's build replaced the FinMusic build that was installed there. "FinMusic Shots": override cleared, appearance light; shut down afterwards at the user's choice (§ 8) |
| Outside requests | Four read-only downloads of Apple's public help pages (5.1). No request to the user's server; nothing uploaded, hosted, published or submitted; nobody contacted |

Not done in this part, by decision: icon extras (decision 3, "None (Recommended)"); placeholders (decision 4, "Keep placeholders (Recommended)": the contact, the developer name, the URLs and the demo server stay placeholders in `docs/store/LISTING.md`).

## 6. What waits for Phase 27 (the finishing part)

Starts only when the user says Phase 27 is `APPROVED` (the tag `phase-27-approved` exists on `main`). Ask the user before merging `main` into this branch.

1. **The screens to compare again**, with the final code, in both classes (ten files): Now Playing, Library › Albums, an album, lyrics, the queue. Retake what a Phase 27 fix changed. Each sitting on the iPhone 18 Pro Max is asked for first; "FinMusic Shots" is this phase's own.
2. **The listing item that applies Phase 27's results** (`docs/store/LISTING.md` § 4 and § 6): the server versions the app was tested with ("Only 12.1.0 was ever tested"), any accessibility statement (VoiceOver, the largest text), and the NOT VERIFIED marks (seek speed over slow connections, MP3 gapless by ear, Phase 30's fixes). Then the recount again.
3. **A choice for the user after Phase 27:** whether the description gets a sentence on Phase 29's removals or Phase 30's "Connect Via" (`docs/store/LISTING.md` § 6).
4. **Edits to shared documents,** none of which was touched here:
   - `docs/research/PUBLIC_RELEASE.md` § 12: the annotations of steps 9 (both screenshot classes, the retake), 15 and 16 (the re-checks of 2026-11-11).
   - `docs/PROGRESS.md` › "Known risks" › Phase 22: the medium class is captured; what stays open.
   - `docs/PROGRESS.md`: the Phase 28 entry, with this log folded in. It should say that Phase 29's record is wrong about Up Next (5.3): its rows did change with the 40 pt covers. The approved Phase 29 record itself isn't rewritten.
   - `docs/ROADMAP.md`, `docs/HANDOFF.md`, `docs/ARCHITECTURE.md` (status only), as the workflow asks at approval.
5. **The acceptance as a whole** (`phases/28-store-followups.md`), then `AWAITING_USER_VALIDATION` with the numbered checks, the user's approval, the merge into `main` (asked first), the tag `phase-28-approved` and the handoff. Manual check 3 (the website pages) is Phase 31's now; whether Phase 28 then has three numbered checks or still four is for the user to say.
6. **`website/assets/screenshot-5.jpg`** shows the Phase 22 queue until Phase 31 refreshes it from `Design/Screenshots/5-queue.png`. Not this phase's file.

## 7. For Phase 31 (the website)

- **Branch to read from: `phase-28-store-followups`.**
- **The large-class screenshots in `Design/Screenshots/` are final for now** since commit `1dec338` (2026-11-11): `1-now-playing.png` to `4-lyrics.png` are the Phase 22 files, `5-queue.png` is the retake. "For now" means until Phase 27 is approved: the finishing part compares all five again and says here if one changes.
- The medium class in `Design/Screenshots/medium/` was added later the same day, in its own commit. The website's copies were made from the large class (`sips -Z 1434 -s format jpeg -s formatOptions 88`, 660 × 1434).
- `website/privacy.html` was read, not changed: its sentence on the Diagnostics file still matches the app after phases 25 to 30 (5.5).

## 8. The simulator made for the medium class

Asked at the end of this part "Keep the FinMusic Shots simulator (shut down) for the finishing part, or delete it now?", the user replied **"Keep it, shut down"** (2026-11-11). `xcrun simctl shutdown 742908F1-64A4-4F6A-9AE4-99460A38255F`: done; `xcrun simctl list devices` shows it as Shutdown, and the iPhone 18 Pro, 18 Pro Max and 17 as they were. It keeps FinMusic installed (the build of `924c602`); the finishing part boots it, installs the final build over that one and compares the five medium screens. Whether to delete it is asked again when Phase 28 ends.
