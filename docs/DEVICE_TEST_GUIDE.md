# FinMusic: physical-device test guide

How to install FinMusic on the test iPhone, what to check before calling a build good, and how to collect evidence without leaking private data. Written in Phase 09 (2026-10-27). For the open items of each phase, see `docs/PROGRESS.md`.

## 1. Setup

- **Devices:**
  - Test iPhone: iPhone 15 Pro, iOS 18.5, "<the iPhone's name>" (`<the iPhone's identifier>`), paired with the Mac. Developer Mode is on.
  - Mac: Xcode 27.1.
- **Install:** open `FinMusic.xcodeproj` in Xcode, select the iPhone, then Product › Run. After that, quit the app and open it from the Home Screen: the debugger changes timing and some system behavior.
- **Free personal team:** a build expires after **7 days**, and then FinMusic won't open. Run it from Xcode again. Signing is automatic. If Xcode reports a signing problem, open the FinMusic target › Signing & Capabilities and choose your personal team again.
- **Command line** (Claude uses this; you don't need it):
  - Build: `xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'platform=iOS,id=<UDID>' -allowProvisioningUpdates -quiet`.
  - Install: `xcrun devicectl device install app --device <UDID> <path to FinMusic.app>`.
  - **Since 2026-11-28 (the user's choice at Phase 39's review: "I dont want you probing my phone") Claude runs no command against the iPhone:** no `devicectl` install, launch, file copy or listing, here or in the sections below, which are kept as they were written. The user installs with Product › Run and shares a Diagnostics export from the app. The signed build is made with `-destination 'generic/platform=iOS'` and without `-allowProvisioningUpdates`.
- **Server:** your Jellyfin server.
  - Read-only checks are safe.
  - Steps that change Jellyfin data (favorites, playlists, play counts) should use a playlist made for testing.
- **Network:**
  - At home: the LAN address (plain `http://` to a private IP needs "Allow unencrypted connection" on that address).
  - Away: the Tailscale HTTPS address (`https://<host>.<tailnet>.ts.net`, with the Tailscale app connected).

## 2. Collecting evidence without leaking private data

- **Diagnostics in the app (preferred):** Settings › Privacy & Diagnostics › Diagnostics.
  - It shows the scrubbed file: playback log, saved crash/hang reports, and the app's log lines from this run.
  - Addresses, names, IDs, file paths and tokens are already replaced.
  - Read it; the share button sends it where you choose.
- **Playback log straight from the iPhone** (Wi-Fi on, iPhone unlocked):
  `xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer --domain-identifier com.AC.FinMusic --source Library/Caches/JellyfinMusic/PlaybackLog.txt --destination <file>` (also `PlaybackLog.1.txt`).
- **Widget snapshot:** the same command with `--domain-type appGroupDataContainer --domain-identifier group.com.AC.FinMusic --source "Library/Application Support/Widget/WidgetSnapshot.json"`.
- **Live console:** `devicectl device process launch --console` with `DEVICECTL_CHILD_OS_ACTIVITY_DT_MODE=YES` shows **private values, including server URLs**.
  - Filter it before sharing.
  - It stops when the iPhone's Wi-Fi goes off.
- **Screenshots and screen recordings:** crop out server addresses (Settings › your server) before sending them.

## 3. Final smoke checklist (Phase 09)

The numbered steps with their expected results are in `docs/archive/PROGRESS-roadmap-1.md`, under "Phase 09 manual validation steps". Areas:

1. Fresh install and sign-in.
2. Online streaming, then an interruption and a reconnect.
3. Smart Shuffle restore after a force-quit.
4. Playlists.
5. Downloaded playback in Airplane Mode.
6. Settings.
7. Widgets.
8. Turning crash-report consent on and off, and a crash report arriving (Debug crash trigger, below).
9. Exporting diagnostics and reading them.
10. Key gaps:
    - ATS on the iPhone;
    - network switching;
    - VoiceOver;
    - the largest text size;
    - light-mode contrast.

### Crash-report check (Debug builds only)

1. Settings › Privacy & Diagnostics › turn on **Save Crash Reports**.
2. Leave FinMusic in the background, unlocked, on Wi-Fi. Claude runs `xcrun devicectl device process launch --device <UDID> --terminate-existing com.AC.FinMusic -- -FinMusicCrashForTesting` (the `--` is needed: without it devicectl reads `-F…` as its own option and fails with "Missing value for '-t <seconds>'"). FinMusic opens and crashes about 3 s later. No debugger is attached.
3. Open FinMusic from the Home Screen and wait a minute. iOS hands the report over at a launch after the crash, sometimes only at a later one, so if nothing shows, force-quit and reopen once more.
4. Expected:
   - Settings › Saved Reports = 1.
   - Diagnostics lists "1 crash" with a JSON report (call stacks, iOS version, device model), with no addresses, names or IDs.
5. Turn Save Crash Reports off: it asks "Turn off crash reports?" ("The 1 saved report on this iPhone will be deleted.") with a red **Turn off**. Expected: Saved Reports disappears, and Diagnostics shows "(none saved)".

The `-FinMusicCrashForTesting` argument does nothing in Release builds; it's compiled out.

## 4. When something goes wrong

- **A song restarts mid-song while the time runs on (P08-B1, "R7"):**
  - Note the time. Keep Wi-Fi on.
  - Open Diagnostics, or ask Claude to copy `PlaybackLog.txt`.
  - In the log:
    - (a) the app reopened the stream: `failure …`, `load at <t>`, `open … transcode(startSeconds: <t>)`;
    - (b) AVFoundation reconnected by itself: a new `access entry` mid-song with no `load`.
- **A hang or freeze:** turn on Save Crash Reports. iOS reports hangs over about 250 ms, and they show in Diagnostics after a later launch.
- **"iOS blocked this unencrypted connection":** plain `http://` works only for local-network addresses. Use the Tailscale HTTPS address.
- **"Local Network" access denied:** iOS Settings › Privacy & Security › Local Network › FinMusic on.

## 5. Matrix: what was checked on the device, and when

| Area | Last checked on the iPhone | Result |
|---|---|---|
| Sign-in over LAN and Tailscale HTTPS | Phase 02 (2026-10-21) | Pass ("all works") |
| ATS matrix on iOS 18.5 (http LAN, https ts.net on cellular) | Phase 09 step 3 (2026-10-27) | Pass |
| Streaming, recovery, network switching | Phase 08 (2026-10-26); Phase 10 (2026-10-27) | Pass; P08-B1/F4 not seen in Phase 10, still monitored |
| Reconnect after Airplane Mode (F09-7) | Phase 09 round 2 (2026-10-27) | Slow (80 s, three 20 s timeouts); fixed in round 3, NOT VERIFIED until R3-1 |
| Offline downloads in Airplane Mode | Phase 10 (2026-10-27) | Pass: A1, A2, A4, A5, steps 9, 12; A3 and step 4 (Ogg) skipped |
| Address switch LAN → Tailscale, cellular quality | Phase 10 A6, step 16 (2026-10-27) | Pass (back to Wi-Fi, A6 part 3, skipped) |
| Now Playing polish (scrubber, volume bar, header) | Phase 10 P1–P3, R1b (2026-10-27) | Pass after the volume-bar fix |
| Playlist editing on the server; favorites, history, Smart Shuffle | Phase 11 (2026-10-27) | Pass (Phase 06 R5, steps 1–15, F06-4b; edits made by the user by hand). P11-1: new playlists and song counts appear late in Library › Playlists (Phase 13) |
| Widgets and play/pause | Phase 09 step 13 (2026-10-27) | Pass; previous/next on the medium widget (round 2) NOT VERIFIED until re-checked |
| Crash reports (MetricKit delivery, deletion on turning off) | Phase 09 step 9 (2026-10-27) | Pass: 1 report after reopening, deleted when turned off |
| Light-mode contrast | Phase 09 step 7 (2026-10-27) | Pass |
| Launch states, scrolling names, song rows | Phase 12 LF1, M1c, D1 (2026-10-27) | Pass |
| Appearance and accent, Album Grid Size, cover colors off | Phase 12, Phase 07 steps 5–7 (2026-10-27) | Pass |
| Synced lyrics (follow, tap to seek, resume after a hand scroll) | Phase 12, Phase 07 step 9 (2026-10-27) | Pass. Karaoke-style word highlighting for line-timed lyrics requested (P12-3, unscheduled) |
| Offline note "Offline · not downloaded" | Phase 12 F09-1 (2026-10-27) | Pass |
| Song row marks with long durations; mini-player bar and corners | Phase 12 R1, R2, R3 (2026-10-28) | Pass. Corners made less round on request (P12-4, 10 pt) |
| Server lyrics (LrcLib Lyrics plugin) | Phase 12 step 17 (2026-10-28, read-only probe) | `HasLyrics` 174 → 306 of 917 after "Download missing lyrics" and a library scan; line-timed only |
| Diagnostics export (read on the iPhone, saved to Files) | Phase 12, Phase 09 step 10 (2026-10-27) | Pass, no leak found |
| VoiceOver, largest text | Phase 27 Part C, C1 to C4 and C6 to C10 (2026-11-12) | Pass. C5 (the download button's spoken "Downloading n of m") NOT VERIFIED: not run with VoiceOver |
| Fresh install (first launch, add server, sign in) | Phase 27 C15 (2026-11-12) | Pass. A setup flow for an app with no server was requested (R27-21, Phase 32) *(moved to Phase 37 by the user's choice at Phase 32's start)* |
| Library › Playlists follows edits online and offline (P11-1 fix) | Phase 13 Part A (2026-10-28) | Pass (test playlist "P13 test", made by the user) |
| Downloads after the T1/T4 fix | Phase 13 Part B (2026-10-28) | Pass |
| MP3: downloaded padded songs end at their exact length; album pauses | Phase 13 Part C step 11 (2026-10-28); `GaplessDeviceTests` on the iPhone (deleted with Apple's player at Phase 36, increment 6; on the own engine `EngineAudioStreamReaderTests.everyFileDecodesToApplesSamplesWithItsExactTotal`, `EngineAudioStreamOutputTests.twoPartsOfALAMEToneJoinOnTheNextSample` show the exact length and the join on the Mac, and `OwnPlayerEngineLocalTests.aLocalMP3PlaysToItsEndAndLogsItsSourceLine` that a downloaded MP3 plays to its end; not rerun on the iPhone) | Pass, not cut short. The pause between songs on both MP3 albums is 3.5–7.2 s of silence in the files (P13-1), not the player |
| Battery and network (Activity Monitor samples) | Phase 13 Part D (2026-10-28/29) | Partial: one 1-min streaming sample (6.5 % CPU, 83 wakeups/s, possibly Smart Cache caching: P13-2, NOT VERIFIED). Parts 1–3, Settings › Battery and request counts NOT VERIFIED (user's choice "Skip, record limits", 2026-10-29) |
| Update over an old build; Settings, About, add-server errors; search; Downloads and Smart Cache; the icon; widgets | Phase 27 Part A, A1 to A35 (2026-11-11) | Pass, with requests (R27-1 to R27-10) |
| Streams through the proxy: starts, seeks, recovery, normalization, Lock Screen, AirPlay, Airplane Mode | Phase 27 Part B, B1 to B11 (2026-11-11) | Pass. B11 (seek speed with the Link Conditioner) passed without a time in seconds |
| The address choice and its banner; Automatic at home and away | Phase 27 B12 to B17, RC6 to RC12, RC15 to RC17 (2026-11-11 to 14) | Pass, after four rounds of changes to the look and words |
| A long pause in the background, then a song that isn't downloaded; the same from the Lock Screen | Phase 27 B18, B19 (2026-11-11) | Pass, slow: F27-1 (about 15 s to resume a converted song). F27-4 seen later (2026-11-13): 31 s skipped, then 5 s pieces |
| On cellular over the tailnet: playing, Wi-Fi to cellular, skips, seeks in a converted stream, a download | Phase 27 B20 to B23 (2026-11-11) | Pass. Slow starts after several quick skips seen later (2026-11-13; R29-B finding 2) |
| Downloads while FinMusic is in the background; after a force-quit | Phase 27 B24, B25 (2026-11-11) | **Fail** at home: F27-2 (the background session delivers nothing for the local address) |
| Diagnostics exports read with scripts | Phase 27 B26 (2026-11-11), and 2026-11-14 | No private data by count. The dead-socket fix of Phase 30 works on the iPhone (12 replacements in two exports) |
| Lyrics: a hold and a scroll isn't a tap | Phase 27 RC14 (2026-11-12) | Pass |
| A song that fails while paused stays paused | Phase 27 RC18 (2026-11-14) | Pass as far as the user could tell ("It looked like rc18 passed though.") |
| A large original over Tailscale on Wi-Fi starts after one wait, without "Reconnecting…" | Phase 27 RC19 (2026-11-15) | Pass (79 MB after 26 s in one go). The wait itself stays (F27-5); an early start is planned (R27-29, since 2026-11-15 through the playback engine of phases 33 to 35) |
| Play from the Lock Screen after 20 minutes or more paused, then a skip | Phase 27 RC20 (2026-11-15) | Pass for the resume (0.2 s after 25 minutes). After two skips the time moved for a few seconds before the sound came (with F27-6, open) |
| Away from home, a streamed original loads alone and starts sooner; the next song follows without a gap | Phase 27 RC21 | NOT VERIFIED (given 2026-11-15). Before the fix: three files at once, 18 to 60 s, once "Reconnecting…" (F27-7) |
| Reading checks: listing, screenshots, website pages, privacy draft | Phase 27 C11 to C14 | Skipped by the user (Phases 28 and 31 are replacing them) |
| One engine: streamed FLAC and MP3, a converted song, a downloaded FLAC; starts, scrubs, 7 joins | Phase 36 runs 1 and 1b (2026-11-27) | Pass. Starts 0.78 to 1.68 s through the server's new address (one of 6.38 s), a download 0.10 s, scrubs in place 0.03 to 0.15 s, converted reopens 0.54 to 0.61 s (`phases/36-engine-only.md` › "iPhone run 1", "iPhone run 1b") |
| One engine: Lock Screen scrubs, the background through song changes, an alarm or a call, AirPods or Bluetooth or AirPlay, headphones pulled | Phase 36 runs 1 and 1b (2026-11-27) | Pass |
| Volume Normalization toggled mid-song | Phase 36 run 1 (2026-11-27) | Pass: the level changed at once (Phase 35 run 2: 2 to 3 s late) |
| Offline: a streamed song waits and plays again by itself; a download plays | Phase 36 runs 1 and 1b (2026-11-27) | Pass |
| An original on cellular (the slow-link start) | Phase 36 run 1 (2026-11-27) | Pass by the pass line: 11.01 s to start and 17.17 s for a scrub ahead, no stall after either. The waits were late request answers (R36-2, open) |
| A bad network: the AAC 128 fallback and its line "Lower quality · slow connection" | Phase 36 | NOT VERIFIED. Deferred by the user (2026-11-27), carried into Phase 32's iPhone run |
| A WAV; a join between two sample rates | Phase 36 run 1b (2026-11-27) | NOT VERIFIED (not in the export). Carried into Phase 32's iPhone run by the user |
| F27-6: a look-ahead song kept across about an hour paused | Phase 36 | NOT VERIFIED (carried from Phase 35, not run) |
| The library's update to schema 8 on the iPhone; search by a begun last word, a 3-letter name and a name's Latin spelling | Phase 32 iPhone run 1 (§ 10, steps 1 to 4) | NOT VERIFIED. Built and tested on the Mac and the simulator (`docs/PROGRESS.md` › Phase 32, increments 1 and 2); iOS 18.5's readings of Japanese, Korean and Cyrillic names are the run's |
| Artists, Albums and Playlists: A to Z or Z to A, kept after a relaunch | Phase 32 iPhone run 1 (§ 10, step 5) | NOT VERIFIED (UI tests passed on the simulator) |
| Home: the two Shuffle buttons, the song shelves, the new order | Phase 32 iPhone run 1 (§ 10, steps 6 and 7) | NOT VERIFIED (UI tests passed on the simulator with the sample library; not with a real download or by ear) |
| Download and Remove Download in the big player's menu (R35-1) | Phase 32 iPhone run 1 (§ 10, step 8) | NOT VERIFIED (a UI test passed on the simulator) |
| The 2 AAC songs with the container word `mov,mp4,m4a,3gp,3g2,mj2` play as originals (R36-1) | Phase 32 iPhone run 1 (§ 10, step 9) | NOT VERIFIED |
| VoiceOver and the largest text size on the new controls | Phase 32 iPhone run 1 (§ 10, step 10) | NOT VERIFIED (the accessibility audit and the largest-size UI test passed on the simulator) |

### Battery samples with Instruments (Phase 13)

- Start each recording with the iPhone **unlocked**, then lock it. A recording that starts while locked ends with "Device got disconnected".
- If xctrace says "Timed out waiting for device to boot", run `xcrun devicectl device info processes --device <UDID>` first. Also check for stale `xctrace record` processes from earlier sessions.
- Saving takes longer than recording: use 1-minute samples (`build/phase13/tools/record_parts.sh <label> 1 1`).
- **Never use the Network template:** it captures tokens and server addresses.

## 6. The engine proof (Phase 33, debug builds only)

The proof plays one song through FinMusic's own engine (its own range requests, FLAC reader, Apple's decoder and sample-buffer output). It is reachable only in a build installed with Product › Run; a Release build doesn't contain it.

- **Where:** Settings › Privacy & Diagnostics › **Engine Proof** (next to Diagnostics).
- **Before:** on Wi-Fi (the proof refuses a metered network: cellular, Personal Hotspot, Low Data Mode). Start a FLAC song in the app's player as usual, so it is the current song; the proof takes that song, pauses the app's player, and plays the original directly from the server. A song that isn't FLAC, or isn't sent directly, gets a notice instead.
- **Controls:** Start; Pause / Play; Stop; the slider scrubs on release; "Then Play the Next Song" adds the queue's next entry, which must be FLAC too.
- **What it measures** (on screen, and as `ENGINE-PROOF` lines with numbers only in the playback log):
  - pick to sound, from the tap until the clock moves with audio enqueued, with its parts (source ready, session active, load sent);
  - each scrub, from the release, and whether the landing frame's bytes had already arrived (then the line is 0.5 s, otherwise 2 s);
  - where each seek landed: the landing frame's own first sample, the samples dropped, and whether they add up to the asked sample;
  - stalls and resumes, the join of two songs, the network kind, failures.
- **The checks** (the phase's pass lines): five starts and five scrubs at home, and the same over the tailnet; two songs in a row (also one of another sample rate, if you have one, listening at the join); ten minutes with the screen locked; a call or an alarm (it stops; Play on the screen starts it again); AirPlay and Bluetooth, with a scrub on each; headphones pulled (no sound from the speaker); leaving the screen stops it. Then the app's ordinary playback as before.
- **Afterwards:** Diagnostics › share the export into the repository's `diagnostics/` folder right after the runs (the playback log keeps about 100 KB, so a long session pushes older lines out). Claude reads it only with scripts that print numbers and enum words.
- **The timer or alarm check, in detail:** play with the proof, set a timer in the Clock app (so FinMusic goes to the background), let it ring, stop it, wait a minute, come back to the proof screen and tap Play. Do it twice. The "Renderer" row shows the output's state, and "Rebuilds" counts the times the proof rebuilt the output because its clock didn't move 1 s after a start.
- **Not part of the proof:** the Lock Screen keeps showing the app's paused song, and its controls belong to the app's player; pressing play there stops the proof.

## 7. Fast Start for Originals (Beta) (Phase 34)

**Since Phase 35's router increment (2026-11-25) the switch is gone:** every song the own engine reads goes to it, on every network, and there is no row to turn it off. The checks below were Phase 34's; § 8 is Phase 35's.

The switch sends streamed FLAC originals through FinMusic's own engine inside the app's ordinary player, Lock Screen and queue included. It is in every build.

- **Where:** Settings › Playback, the section below Volume Normalization: **Fast Start for Originals (Beta)**, off by default. It takes effect from the next song (a song already playing, or already placed after it, keeps its engine).
- **Which songs:** FLAC originals streamed from the server, on Wi-Fi or a wired network. Converted songs, downloads, MP3/M4A, cellular, Personal Hotspot and Low Data Mode play as before.
- **The checks** (the pass lines of `phases/34-engine-player.md`), with the switch on:
  - five picks at home and five over the tailnet (time to first sound);
  - five scrubs into a part that hasn't arrived yet at home (far ahead in a long song, soon after it starts), and a few over the tailnet;
  - a few scrubs back into a part already played (no wait);
  - two songs in a row, listening at the join; the Lock Screen moves on to the next song;
  - the Lock Screen, Control Center and the headphone buttons: play, pause, next, previous and a scrub;
  - the screen locked, the app in the background, for 10 minutes and through a song change;
  - a call, an alarm and a timer: playback stops, and plays again as it does with the switch off;
  - AirPlay and Bluetooth, each with a scrub;
  - headphones pulled: it pauses, no sound from the speaker.
- **Then the switch off:** a few picks and scrubs; it behaves exactly as before (an original is read whole before it starts).
- **On a bad network** (`docs/WORKFLOW.md`, from 2026-11-21): one run with the iPhone's Settings › Developer › Network Link Conditioner on, with a profile you pick; say which one.
- **Afterwards:** Diagnostics › share the export into `diagnostics/` right after the run. The playback log says per song which engine took it (`engine own`, or `engine queue` with the reason); Claude reads it only with scripts that print numbers and fixed words.

## 8. Every song through the own engine (Phase 35, iPhone run 1, before the router increment)

What is built so far still sits behind the Phase 34 switch. With **Settings › Playback › Fast Start for Originals (Beta) ON**, the own engine plays streamed FLAC, WAV, AIFF, CAF, MP3, ADTS AAC and M4A/M4B/MP4/MOV originals on Wi-Fi or a wired network, every download it can read, and **converted songs on every network**, cellular included. Originals on cellular, and files it can't read, stay on the previous player. With the switch **OFF** the app plays exactly as before Phase 35. (The Settings footer still says "FLAC originals … Wi-Fi only"; it is out of date and gets changed at the router increment.) The pass lines are in `phases/35-engine-everywhere.md` › "Pass lines".

**Before you start:** install with Product › Run, then quit FinMusic and open it from the Home Screen. Check that the switch is on. Write down the clock time when you start each block below; the export's times are UTC, so a rough local time is enough. The Now Playing screen says "Converted to AAC … kbps by your server" for a converted song.

**What to write down at each step:** the time, what you did, and what you heard: how long until the first sound ("about 1 s", "felt instant", "3–4 s"), any gap, click or tick at a join, any part of a song skipped or repeated, and any message on screen.

1. **Streamed originals, at home on Wi-Fi** (Settings › Audio Quality › Wi-Fi Streaming: **Original**):
   - five picks of FLAC songs (time to first sound);
   - two or three picks each of an MP3, a WAV, the M4A and the MOV song;
   - in a long FLAC song and in the MP3: five scrubs far ahead soon after the start (a part not yet arrived), then a few scrubs back into what has already played (should be instant).
2. **Downloads** (Airplane Mode on is the strictest test): pick a downloaded FLAC, MP3 and AAC/M4A song, and a WAV or CAF if you have one; time to first sound (should feel instant); a few scrubs in each.
3. **Converted songs** (Settings › Audio Quality › Wi-Fi Streaming: a converted quality such as AAC 256):
   1. five picks (time to first sound);
   2. a scrub inside what has arrived (a few seconds back): instant, no new start;
   3. a scrub far ahead (near the end of a long song): it reopens; note how long;
   4. let one song play to its end and listen at the join into the next converted song (a faint tick at most is expected; write down what you hear);
   5. **F27-1:** pause a converted song, leave FinMusic in the background (screen locked) for **20 minutes or more**, then press Play: it should play within 5 s and go on without a pause a few seconds later (the reconnect joins in place; listen for a tick at the join and say roughly when it came);
   6. **F27-4:** after the same long pause, check that no part of the song is skipped (the time moves on from where it was, with no jump);
   7. **F27-6:** a queue of several converted songs, paused for **about an hour** in the background, then Play and let it run into the next song: the next song should start at the join, without a long wait.
4. **Joins between kinds** (a queue or playlist in this order): a FLAC original → an MP3 original → a downloaded AAC song → a converted song. Listen at each join; the Lock Screen should move on each time. If you have two songs of different sample rates (for example 44.1 and 48 kHz), play them in a row too.
5. **System behaviour** (switch ON, with any of the kinds above, converted included):
   - Lock Screen, Control Center and headphone buttons: play, pause, next, previous and a scrub;
   - the screen locked for 10 minutes and through a song change;
   - **a phone call** (still open from Phase 34), an alarm and a timer: playback stops, then plays again;
   - AirPlay and Bluetooth (AirPods): plays through each, a scrub on each;
   - headphones pulled: it pauses, no sound from the speaker;
   - Volume Normalization on: each song at its own level from its first sample.
6. **Cellular** (if you can, Wi-Fi off): a converted song (Cellular Streaming: a converted quality): a pick, a scrub ahead, a join into the next song.
7. **Bad network** (Settings › Developer › Network Link Conditioner, a profile you pick, for example "3G" or "Very Bad Network"; **say which one**): a few picks and scrubs of a FLAC original and a converted song. What matters: no skipped part, no failure without a message; write down the times.
8. **The switch OFF:** a few picks and scrubs of a FLAC original and a converted song: it should behave exactly as before Phase 35.
9. **Right after the run:** Settings › Privacy & Diagnostics › Diagnostics › share the export into the repository's `diagnostics/` folder (the playback log keeps about 100 KB, so share before a long break; if the run is long, share once after step 4 and once at the end). Claude reads it only with `scripts/pass_lines.py`, which prints numbers and fixed words.

### iPhone run 2 (Phase 35): what run 1 left open
On a build from the router increment on, there is no switch: every song the own engine reads goes to it, cellular included, and step 11 below falls away (decision 6). On a build from before it, the switch on unless a step says otherwise. Write down times and what you heard, as in run 1.

1. **Converted picks at home:** five picks of converted songs on Wi-Fi (Wi-Fi Streaming: a converted quality); time to first sound.
2. **Lock Screen, Control Center, headphone buttons:** play, pause, next, previous and a scrub, once each, with a FLAC original and with a converted song.
3. **Screen locked for 10 minutes while playing**, through at least one song change.
4. **An alarm** (Clock app): it stops playback; Play afterwards plays again. **A phone call** while the own engine plays, if you can (Phase 34's record still has it as not verified).
5. **Bluetooth** (AirPods): plays through them, a scrub there. **Headphones pulled:** it pauses, no sound from the speaker.
6. **AirPlay mid-song, watching both screens:** start a FLAC song, let it play to about 0:30, then connect AirPlay to the MacBook. Write down what time the iPhone shows and what time the Mac shows, and whether the song actually jumped back to the start or only the Mac's display said 0:00.
7. **Volume Normalization on:** a loud song then a quiet one; each at its own level from its first sample.
8. **Two sample rates in a row**, if you know two songs of different rates (for example 44.1 and 48 kHz); listen at the join.
9. **F27-6:** a queue of several converted songs, paused for **about an hour** with the screen locked, then Play and let it run into the next song.
10. **Bad network** (Settings › Developer › Network Link Conditioner, a profile you pick; say which): a few picks and scrubs of a FLAC original and a converted song. Turn it off afterwards.
11. **The switch OFF:** a few picks and scrubs of a FLAC original and a converted song; it should behave as before Phase 35.
12. **Right after the run:** share the Diagnostics export into `diagnostics/` (once after step 8 too if the run is long).
13. **An original on cellular** (do it before step 12; a build from the router increment on; Wi-Fi off, Settings › Audio Quality › Cellular Streaming: Original): a FLAC pick, a scrub far ahead, a scrub back, a join into the next song. Then set Cellular Streaming back to what you use.

## 9. One engine (Phase 36, iPhone run 1)
On a build from `1a5a5f2` on (Xcode's Product › Run): FinMusic has only its own engine; the previous player and the stream proxy are gone. Write down times to first sound and what you heard, as in Phase 35. The library count of 2026-11-27 found FLAC, MP3 and WAV originals, and Ogg and 2 AAC songs that play converted; no song has more than 2 channels or one of increment 3's codecs, so step 11 is only for a file you add.

**At home, on Wi-Fi**
1. **Every kind of song:** pick, then scrub far ahead and back, in a FLAC, an MP3, a WAV, a converted song (an Ogg one) and a downloaded song. Each should sound within 1 to 2 s.
2. **Joins:** queue a FLAC, an MP3, a downloaded song and a converted song in a row; listen at each join for a gap, a tick or a repeat.
3. **Two sample rates in a row** (for example 44.1 and 48 kHz), if you know two such songs; listen at the join. (Carried from Phase 35.)
4. **Volume Normalization:** toggle it in Settings while a song plays; the level should change at once. (Carried.)
5. **The system:** Lock Screen and headphone buttons (play, pause, next, previous, a scrub); the screen locked for 10 minutes through a song change; an alarm or a call; AirPods or AirPlay; headphones pulled (it pauses, no sound from the speaker).
6. **Offline:** Airplane Mode on. A downloaded song plays. A song that isn't downloaded shows "Offline · not downloaded" and waits; Airplane Mode off, and it plays by itself.
7. **F27-6:** several converted songs queued; pause for about an hour with the screen locked; Play, and let it run into the next song. (Carried.)

**On cellular**
8. **The slow-link start:** Wi-Fi off, Settings › Audio Quality › Cellular Streaming: Original. A FLAC pick, a scrub far ahead, a scrub back, a join into the next song. Note the time to first sound and whether it stalls right after starting. Then set Cellular Streaming back.

**On a bad network**
9. **The AAC 128 fallback:** Settings › Developer › Network Link Conditioner, a profile you pick (say which; "Very Bad Network" gave no bytes at all in Phase 35). Pick a FLAC original and watch the status line: "Reconnecting… (1 of 5)", then "(2 of 5)", then the song should play, and the big player should show **"Lower quality · slow connection"** (the small player keeps the artist name). Scrub once inside that song. Let the next song start: the line should be gone unless that song falls back too.
10. **A converted song on the same profile:** one pick and one scrub. Turn the Link Conditioner off afterwards.

**Only if you add such a file**
11. A 5.1 song (how it sounds on the speaker and on headphones), or a WAV, AIFF or CAF in µ-law, A-law, ADPCM or GSM (that it plays as the original).

**Right after the run**
12. Settings › Privacy & Diagnostics › Diagnostics › share the export into the repository's `diagnostics/` folder (once after step 5 too if the run is long; the playback log keeps about 100 KB). Claude reads it only with `scripts/pass_lines.py`.

### iPhone run 1b (Phase 36): what run 1's export doesn't have
Run 1 (2026-11-27, 19:12 to 19:40 UTC; the table is in `phases/36-engine-only.md` › "iPhone run 1") had no converted song and no WAV on the one-engine build. The build on the iPhone is the right one; nothing has to be installed. About 5 minutes, at home on Wi-Fi.

1. **A converted song:** pick an Ogg song (or set Settings › Audio Quality › Wi-Fi Streaming to an AAC quality for this step and pick any song). Note the time to first sound. Scrub far ahead, then back.
2. **Joins with a converted song:** queue a FLAC, then a converted song, then a FLAC; scrub near each end and listen at both joins for a gap, a tick or a repeat. Set the quality back if you changed it.
3. **A WAV:** pick one, scrub far ahead and back.
4. **Only if you have a minute** (each is NOT VERIFIED on this build otherwise):
   - headphones pulled while a song plays (it pauses, no sound from the speaker);
   - Airplane Mode on: a downloaded song plays, and a song that isn't downloaded shows "Offline · not downloaded";
   - two songs of different sample rates in a row.
5. Settings › Privacy & Diagnostics › Diagnostics › share the export into `diagnostics/`.

**Run 1b's result (2026-11-27, 20:00 to 20:05 UTC):** steps 1 and 2 pass (a converted start 0.78 s; a scrub back to 0:00 after a scrub ahead reloads in about 0.5 s, R36-3); step 3's song was an MP3 by the server's word, so the WAV is NOT VERIFIED; headphones and Airplane Mode pass; the 48 kHz song was picked, not joined. The table is in `phases/36-engine-only.md` › "iPhone run 1b".

**Carried out of Phase 36 by the user (2026-11-27)** into Phase 32's iPhone run: steps 9 and 10 above (the bad network: the AAC 128 fallback and its line), a WAV picked and scrubbed, and a join between two songs of different sample rates. F27-6 (step 7) stays NOT VERIFIED.

## 10. Feature requests (Phase 32, iPhone run 1)
**Run on 2026-11-28; the report is in `phases/32-feature-requests.md` › "iPhone run 1".** Since increment 7 the Shuffle buttons of step 6 are small pills (the second reads "Shuffle Downloaded"), the tiles of step 7 are smaller, and the directions of step 5 start A to Z at each launch. The list below is as it was given.

On a build from `1fcea29` on (Xcode's Product › Run over the existing build; then quit FinMusic and open it from the Home Screen). Settings › Audio Quality › Wi-Fi Streaming stays on **Original** unless a step says otherwise. Write down times and what you saw, as in § 8 and § 9. Names below are not from your library: use an artist of yours that fits each line.

1. **The update:** the first launch after Product › Run changes the library to schema 8 on the iPhone. Say how long that launch took. Still signed in; the library, the downloads, the history and the queue as before; typing in Search finds songs at once, without a pull to refresh.
2. **Search, a begun word:** a two-word artist name, the second word's first letter mistyped (type "marlow x" for "Marlow Quince"). The first word's results stay, under "Showing results for “marlow”", instead of "No Results". With more letters typed ("marlow xuince") the typo rules take over and the line names the corrected text.
3. **Search, a 3-letter name:** a song, album or artist of exactly 3 letters, typed with one wrong letter. It is found, after any other results; when nothing else matched, "Showing results for …" names what was searched. A word with two wrong letters isn't corrected.
4. **Search, a name in another script, typed in Latin letters:**
   - where it should work: a Japanese-script artist of yours in kana (type its sound, once with a long vowel and once without it) and a Korean-script one in Hangul (type it both ways, for example "l" and "r" for ㄹ): each is found, as an artist and in its songs and albums;
   - **a song title** in Japanese or Korean script, typed whole in Latin letters: is that song in the list, and about how far down? (R32-3: a song found through its reading can rank low when many names share the typed letters; say what you typed and whether you had to scroll.)
   - the known limits, each written down as found or not found: a Japanese name in kanji (the reading may be wrong: say which letters found it), a Korean family name written "Kim" (the app writes "gim"), and a name an artist spelled in Latin letters in their own way. Not finding these is expected, not a failure.
5. **Artists, Albums, Playlists:** in each, the Sort menu at the top right › Z to A: the list reverses, and A to Z restores it. Close FinMusic (swipe it away), open it again: each list is still in the direction you left it in. In Playlists only "On Your Server" changes; "Smart Playlists" keeps its order.
6. **Home, the buttons:** "Shuffle All" plays a shuffled queue ("Playing from Library"). "Shuffle All Downloaded" plays only downloaded and Smart Cache songs ("Playing from Downloads"), also in Airplane Mode. With no downloads and no Smart Cache songs on the iPhone the second button is gone and "Shuffle All" is full width (the UI test covers this; try it only if your iPhone has none).
7. **Home, the shelves:** "Recently Played" and "Recommended for You" show song tiles with the cover, the title and the artist. A tap plays that song and the shelf's songs after it follow (Up Next). A long press shows the song menu. "Smart Playlists" sits under "Recently Played"; its "Recently Played" tile opens the whole list. "Recommended for You" shows a few songs of several albums, in the same order when you leave Home and come back the same day without playing anything in between.
8. **R35-1, the big player's "…" menu:** on a song that isn't downloaded it has "Download"; tap it and the song appears under Downloads › Songs. The menu then says "Remove Download".
9. **R36-1, the 2 AAC songs that played converted:** pick each (Wi-Fi Streaming on Original) and scrub once: Now Playing no longer says "Converted to AAC … kbps by your server". Download one and play it in Airplane Mode. The export (step 12) shows the source word `direct mp4` for them.
10. **VoiceOver and the largest text size on the new controls:** the sort menus say "Sort Artists, A to Z" (and "Sort Albums", "Sort Playlists"; the direction changes with the choice); a song tile reads its title and its artist; at the largest text size the two Shuffle buttons stack, with whole labels.
11. **Carried from Phase 36:** the bad network (§ 9, steps 9 and 10: the AAC 128 fallback and its line "Lower quality · slow connection"); a WAV picked and scrubbed; a join between two songs of different sample rates (for example 44.1 and 48 kHz).
12. **Right after the run:** Settings › Privacy & Diagnostics › Diagnostics › share the export into the repository's `diagnostics/` folder (once after step 7 too if the run is long). Claude reads it only with `scripts/pass_lines.py`.

## 11. Feature requests (Phase 32, iPhone run 2: three steps)
**Run on 2026-11-28: all three steps passed; the tiles of step 2 felt a bit too small and are 2.5 across since increment 8** (two whole tiles and half of the third). The one thing left to look at on the iPhone after installing that build: the tile size on Home.

A short list by the rule of 2026-11-28 (`docs/WORKFLOW.md`): only what needs the real iPhone. Install the build of increment 7 with Xcode's Product › Run. Answer as "1 ok, 2 ok, 3: what you saw". No export is needed.

1. **Search:** type a word, press Search on the keyboard, then Cancel. The search field is still in view, without a pull down. (Only your iPhone can show this: the simulator runs a newer iOS with another search bar.)
2. **Home:** the Shuffle pills and the tiles at your iPhone's width: three whole tiles and half of the fourth in every shelf. Say if anything is still too big, or now too small.
3. **Artists:** Sort › Z to A, open another tab and come back (still Z to A), swipe FinMusic away and open it: A to Z again.

**Already checked on the simulator, not steps for you:** the pills' size and tap area, 3.5 tiles across, the largest text size, the directions in all three lists, the accessibility audit of Home.

**Still open from run 1, your choice whether to do them:** the 2 AAC songs of R36-1 (run 1, step 9), VoiceOver on the new controls (step 10), a WAV, and the lower-quality fallback on a slow but usable profile ("3G" or "Edge" instead of "Very Bad Network").

## 12. Phase 39: the test checklist
**Run on 2026-11-30 (your export of that day, read with `scripts/pass_lines.py`): steps 1 to 6 Pass, step 7 (VoiceOver) Skip, so VoiceOver's wording stays NOT VERIFIED.** Before the run this line said: "Not run yet: everything below is NOT VERIFIED on the iPhone until you report." Install the build with Xcode's Product › Run (a Debug build; the checklist is not in a Release build). Then quit FinMusic and open it from the Home Screen.

**How an iPhone run goes from now on**
- The steps of a run are built into the Debug build as the Test Checklist (Settings › Privacy & Diagnostics › Test Checklist). You mark each step Pass, Fail or Skip and may add a note.
- When you are done, open Diagnostics, share the file as before and drop it into the repository's `diagnostics/` folder.
- Claude reads it with `/usr/bin/python3 -I scripts/pass_lines.py <export>`, which prints the answers as numbers (step, result, time, the length of a note). A note's text is printed only with `--notes`, and Claude does that only when you ask. The redactor doesn't know song or artist names, so a note goes into the file as you typed it.
- Nothing is copied over the cable, and Claude runs no command against the iPhone (your choice of 2026-11-28). Answering "1 ok, 2 ok, 3: what you saw" in chat still works.

**Already checked on the simulator, not steps for you** (the iPhone 18 Pro Max simulator, iOS 27.0, 2026-11-28): the two UI tests `testTheTestChecklistKeepsAnswersAndShowsThemInDiagnostics` and `testTheTestChecklistAtTheLargestTextSize`. They cover marking Pass and Fail; a note typed after a tap beside the text line, inside the note box; the accessibility audit of the screen; the answers and the note after a relaunch; the "Test checklist" section in Diagnostics; Clear Answers (the section is gone afterwards); and the three buttons of a step stacked and tappable at the largest text size.

**The list** (answer each in the app's checklist; "1 ok, 2 ok, 3: what you saw" is also fine)
1. The checklist opens and lists these steps (Settings › Privacy & Diagnostics › Test Checklist).
2. A tap near the edge of the grey note box brings up the keyboard (mark a step Fail first; tap the box beside the text, not on it; type a short note; Done).
3. A note stays when Fail is changed to Pass.
4. Answers are still there after closing and reopening FinMusic (close it from the app switcher).
5. Diagnostics shows the Test checklist section at the top.
6. Share the Diagnostics file as before (and drop it into `diagnostics/`).
7. VoiceOver reads a button as Pass, step 2, and says when it is selected (optional; mark Skip if you don't want to try it).
