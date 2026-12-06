# App Store screenshots (Phase 22; re-checked and extended in Phase 28)

Two sets of the same five screens: the large class here (1320 × 2868) and the medium class in `medium/` (1206 × 2622, added 2026-11-11, described further down).

**Large class.** Five full-screen captures of FinMusic running the **bundled sample library** (`-FinMusicMockLibrary sample`, generated placeholder artwork, fictional artists and albums, fixture lyrics) on the **iPhone 18 Pro Max simulator** (iOS 27.0, UDID `94D0B51D-6EFE-4B97-BA62-98B6DB231223`). No real album, song or lyric text appears in them; no server was connected.

| # | File | Screen | Appearance | Taken |
|---|---|---|---|---|
| 1 | `1-now-playing.png` | Now Playing: cover, title, progress, controls | Dark | 2026-11-09 |
| 2 | `2-library-albums.png` | Library › Albums grid | Light | 2026-11-09 |
| 3 | `3-album.png` | An album: cover, Play and Shuffle, song list | Light | 2026-11-09 |
| 4 | `4-lyrics.png` | Synced lyrics on Now Playing, the current line highlighted | Dark | 2026-11-09 |
| 5 | `5-queue.png` | Now Playing with the queue open (Now Playing and Up Next) | Dark | 2026-11-11 (retaken) |

## Re-check against the app of 2026-11-11 (Phase 28, the part beside Phase 27)

The five screens were opened again in a build of commit `924c602` (the code of `phase-30-approved`) and compared pixel by pixel with the files above. The numbers are in `docs/PHASE-28-PARALLEL-LOG.md` § 5.3.

- **1 to 4 are unchanged and were kept.** 2 and 3 are identical to the pixel. 1 and 4 differ only in what moves with the playback position: the progress bar, the two times, the scrolling artist line.
- **5 was retaken.** Since Phase 29 the covers in list rows are 40 pt (were 48). The queue's rows use them, so they are lower and "Up Next" sits higher.
- **All five are to be compared again after Phase 27,** in both classes: a fix made there could change a screen.

## Medium class (`medium/`, 1206 × 2622), taken 2026-11-11

The same five screens from the same build (commit `924c602`), the same sample library, launch arguments and 9:41 status bar, on **"FinMusic Shots"**: a simulator made only for this (device type iPhone 17 Pro, iOS 27.0, UDID `742908F1-64A4-4F6A-9AE4-99460A38255F`). "iPhone with Dynamic Island (medium display)" lists the iPhone 17 Pro, and the simulator renders exactly 1206 × 2622 at 3×.

| # | File | What it shows | Appearance |
|---|---|---|---|
| 1 | `medium/1-now-playing.png` | Now Playing, "Harbor Lights" at 0:13 / −4:01, Repeat off | Dark |
| 2 | `medium/2-library-albums.png` | Library › Albums grid: two rows and the top of the third | Light |
| 3 | `medium/3-album.png` | "Low Tide Signals": cover, Play and Shuffle, the first songs | Light |
| 4 | `medium/4-lyrics.png` | Synced lyrics, line 2 current, at 0:04 / −4:10; Repeat One on | Dark |
| 5 | `medium/5-queue.png` | The queue open (Now Playing and Up Next), at 0:17 / −3:56; Repeat One on | Dark |

What the smaller screen changes, all of it the app's own layout: the cover on Now Playing and the album screen is smaller; the song list on the album screen shows two whole rows above the tab bar; the lyrics show lines 1 to 7; the queue's third Up Next row sits right above the song title. Nothing is cut off under the Dynamic Island or at the home indicator. All five show the catalogue's length (see "The length shown under the progress bar" below).

## Order and choice of screens

The order and the mix (light first for the library, dark for the player) are the user's choices of 2026-11-09 ("5", "Raw full-screen", "Mix: light first, Now Playing dark", "Now Playing", "Library and an album", "Lyrics", "Now Playing with the queue open"). The Library root screen was not used because it carries the "Sample library. No server is connected." status line; the Albums grid shows the same library without it.

## Format (Apple's requirements, `docs/store/RESEARCH.md` § 2, rechecked 2026-11-09 and 2026-11-11)

- **1320 × 2868 px**, portrait, PNG: the "iPhone with Dynamic Island (large display)" class, which lists the iPhone 18 Pro Max. The simulator renders exactly this size at 3×.
- **No alpha channel.** `xcrun simctl io … screenshot` writes RGBA; `strip-alpha.swift` rewrites the files as opaque RGB with the same pixel values (checked: every source pixel already had alpha 255).
- Apple's page names "iPhone with Dynamic Island (medium display)" (1206 × 2622) as the required class in one place and describes a fallback chain around the large classes in another (RESEARCH.md § 6 item 1). On 2026-11-11 the user chose to capture the medium class too ("Capture it now"), on a simulator made only for that: **"FinMusic Shots"** (device type iPhone 17 Pro, iOS 27.0, UDID `742908F1-64A4-4F6A-9AE4-99460A38255F`), whose captures are 1206 × 2622. The booted iPhone 17 belongs to another project and the iPhone 18 Pro runs the user's other app: neither is ever touched. The files are in `medium/` under the same five names (above).

## How they were taken

```bash
UDID=94D0B51D-6EFE-4B97-BA62-98B6DB231223
SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh
xcrun simctl install "$UDID" ~/Library/Developer/Xcode/DerivedData/FinMusic-*/Build/Products/Debug-iphonesimulator/FinMusic.app
xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
xcrun simctl ui "$UDID" appearance light        # or dark
xcrun simctl launch "$UDID" com.AC.FinMusic -FinMusicMockLibrary sample -FinMusicInMemoryAccounts -FinMusicResetPlayback -FinMusicResetPreferences
# navigate in the simulator, then:
xcrun simctl io "$UDID" screenshot --type=png Design/Screenshots/<name>.png
swift Design/Screenshots/strip-alpha.swift Design/Screenshots/<name>.png
xcrun simctl status_bar "$UDID" clear
```

The player shots use the album "Low Tide Signals", track 1 ("Harbor Lights"), whose fixture lyrics are synced (`SampleStreamClient.lyrics(for:)`). Because the sample clip is 20 s, Repeat One was on while the lyrics and queue frames were taken, so that button shows as active in shots 4 and 5. The artist line under the title scrolls when it is long; frames were taken when it rested at its start.

Things to know when taking them again (2026-11-11):

- **In a git worktree the build has its own `DerivedData/FinMusic-*` folder**, so the glob above matches more than one. Install the app from the folder whose `info.plist` (`WorkspacePath`) names the checkout that was built.
- **The length shown under the progress bar.** The sample clips are 20 s long while the catalogue lists minutes. A song opened with a tap shows the clip's own length during its first pass (0:12 / −0:07, the bar almost full). A song the queue moved on to shows the catalogue's, and so does a looping song from the second pass of Repeat One on. In the large class shots 1 and 5 show the catalogue's length (−3:56, −4:01) and shot 4 the clip's (−0:15); in the medium class all five show the catalogue's. The code that picks the length is unchanged since Phase 22.
- **Now Playing with Repeat off and the catalogue's length** (shot 1): let the song loop with Repeat One until the catalogue's length shows, start a continuous capture (`xcrun simctl io … screenshot` in a loop), switch Repeat off, and pick a frame from before the clip ends in which the artist line rests at its start. Without the continuous capture the clip is over before the next frame is taken.
- **A simulator the desktop app hasn't driven before** needs the user's approval for taps once ("FinMusic Shots": given 2026-11-11).

The website uses half-size JPEG copies (`website/assets/screenshot-N.jpg`, 660 × 1434) made with `sips -Z 1434 -s format jpeg -s formatOptions 88`. Since 2026-11-11 `website/` belongs to Phase 31 (the user's note of that day): `screenshot-5.jpg` there shows the Phase 22 queue until that phase refreshes it from the file here.

## Evidence (not store assets)

`evidence/` holds the simulator home screen with the FinMusic icon in light, dark and tinted appearance, scaled down (acceptance check of `phases/22-brand-and-store-page.md`).
