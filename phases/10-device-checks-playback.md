# Phase 10 — Device checks A: playback, offline, downloads (test-only)

## Goal
Run the deferred iPhone checks for playback, offline use and downloads that earlier phases left NOT VERIFIED, record the actual results, and fix only the defects the user reports here.

## Scope
- Rebuild and install the current `main` build on the iPhone 15 Pro (iOS 18.5). The free-team profiles expire on 2026-11-02, so the user may need to run it from Xcode again (`docs/DEVICE_TEST_GUIDE.md`).
- Write one consolidated, numbered checklist (about 20–30 minutes on the iPhone) built from these deferred items. Keep each item's original ID so results map back to the old lists in `docs/PROGRESS.md`:
  - **Phase 04 polish:** P1 (scrubber drop), P2 (volume bar), P3 (Now Playing header and corners).
  - **Phase 05 steps** 4 (Ogg → AAC download), 9 (Airplane Mode off after offline play), 12 (Smart Cache after two meaningful listens on Wi-Fi), 16 (cellular quality "Converted to AAC 128 kbps").
  - **Phase 05 round 2:** A1–A7. **A4 is F3** (the first long-press / album-download hang) and **A7 is F4** (a song restarting at 0:55 while the time keeps counting, related to P08-B1). Both are evidence-gathering: the diagnostics export (Settings › Privacy & Diagnostics › Diagnostics, Phase 09) and `PlaybackEventLog` replace the old Xcode-console instructions.
- Before writing a step, re-read today's code and UI text. Earlier wording may be out of date (e.g. F09-1 shortened the offline note; Phase 09 round 3 changed reconnect behavior). Write expected results from the current behavior, and say where an old step was changed.
- Defects the user reports: diagnose and fix them in this phase, with tests, in small increments. A product or behavior question gets asked with options; don't decide it alone.
- Record every result as PASS / FAIL / SKIPPED (user) / NOT RUN, with the date. Never mark an item verified without the user's report.

## Acceptance and actual verification
- `scripts/test.sh` and `scripts/build.sh` pass before installing, and again after any fix. iPhone build passes with 0 warnings and `codesign --verify`.
- Every listed item has a recorded user result, or is explicitly left NOT VERIFIED/SKIPPED by the user. Reported defects are fixed and re-checked, or recorded as open with evidence.
- `docs/PROGRESS.md` and the deferred lists are updated: items that passed are moved off the NOT VERIFIED lists, and the remaining ones are named.

## Manual user validation
- The consolidated checklist on the iPhone: Now Playing polish, downloads (Ogg, single songs, removal), Airplane Mode playback and the "no connection" message, network loss and return, Smart Cache, cellular quality, the address matrix (A6), and F3/F4 observations.

## Out of scope
New features, Phase 06/07/09 items (Phases 11 and 12), T1, MP3 gapless measurement, battery/network measurement (Phase 13), automated live writes.
