# Phase 13 — Engineering follow-ups: T1/T2/T4, P11-1, MP3 gapless on iOS 18.5, battery and network use

## Goal
Close or precisely document the open engineering items: the flaky tests T1, T2 and T4, the playlist list lag P11-1, MP3 gapless behavior on the user's iPhone, and battery/network use during typical playback.

## Scope
- **T1** (`aSingleSongShowsItsDownloadUntilItIsDone`, Phase 05, about 4 failures in 23 runs):
  - Reproduce it with repeated targeted runs (`swift test --filter`, many iterations), and record the failure rate and the failure output.
  - Decide from the evidence whether it is a test timing problem or a product race in `DownloadManager`/the downloads model. Fix the actual cause. Don't just add sleeps or longer timeouts.
  - Re-run until the failure rate is demonstrably zero over a recorded number of runs.
- **MP3 gapless on iOS 18.5** (+354 ms measured earlier; FLAC gapless works):
  - Measure on the iPhone with the existing Debug-only `GaplessMeter` / `scripts/gapless.sh` path and the live gapless test (opt-in, read-only), on real MP3 album transitions. Record the numbers per format and delivery (direct file, download, transcode).
  - Research what AVFoundation documents about MP3 encoder delay/padding (LAME/iTunSMPB). Cite sources and say what couldn't be verified.
  - If a fix is feasible, present the options to the user with their trade-offs before implementing. Otherwise record the limitation honestly in the release notes.
- **Battery and network use:**
  - Check which tools work on the free team: `xcrun xctrace list templates`, Instruments Power Profiler / Energy Log / Network on the iPhone, and Xcode's energy gauge.
  - Define a short, repeatable scenario with the user (for example 30 minutes of streaming on Wi-Fi, 30 minutes of downloaded playback with the screen locked, a Smart Cache fill). The user runs the GUI parts and Claude gives exact steps.
  - Record the results and any regressions found. Fix obvious waste (wakeups, polling, redundant requests) only after the user agrees.
- **T2** (`testCrashReportConsentAndDiagnosticsExport`, failed once in a full run in Phase 10, then 3/3 alone): re-run it repeatedly; fix the cause if it recurs, or record it as not reproduced.
- **T4** (`DownloadsModelTests/offlineTheSavedDownloadsStillOpen`, `OfflinePlaybackTests.swift:193`, the 5 s `eventually` wait; added at the user's choice, Phase 12, 2026-10-28): failed once in a full `scripts/test.sh` run on 2026-10-27, then passed 20/20 alone. Treat it like T1: repeated targeted and full-suite runs, find the cause (test timing or a product race), fix it without just lengthening the wait, and record the run counts.
- **P11-1** (Phase 11, user report 2026-10-27; the user chose to record it for this phase): a playlist created in FinMusic, and the song counts after adding songs, appear in Library › Playlists only after a delay. Likely cause (code read, not yet proven by a test): the Playlists list reloads on `LibraryModel.revision`, which changes only after a library sync or reload, while `PersonalSync` writes playlists into the same store without notifying it. Reproduce it with a failing test first, then fix it so the list follows FinMusic's own playlist changes.
- Performance or behavior changes stay small and tested. No new features.

## Acceptance and actual verification
- T1: root cause recorded, fix tested, repeated-run evidence (command, iteration count, failures). If it's not fixable, it's recorded as BLOCKED with the evidence.
- MP3 gapless: measured numbers on iOS 18.5 recorded in `docs/ARCHITECTURE.md`; the decision made with the user is recorded.
- Battery/network: the measured scenario and results are recorded, or the tool limits that prevented a measurement are documented.
- T2 and T4: repeated-run evidence; fixed if they recur. P11-1: a test that failed before the fix, and an iPhone re-check (the user creates a test playlist by hand).
- `scripts/test.sh`, `scripts/build.sh` and the iPhone build pass.

## Manual user validation
- Listen to the MP3 album transitions on the iPhone. Run the Instruments scenario following Claude's steps. Confirm downloads still behave normally after the T1 fix.

## Out of scope
Crossfade, EQ, a new audio engine, analytics or any upload of measurements.
