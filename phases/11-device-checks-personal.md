# Phase 11 — Device checks B: favorites, playlists, history, Smart Shuffle (test-only)

## Goal
Run the deferred Phase 06 iPhone checks (personal data and playlist editing) on the current build, record the actual results, and fix only the defects the user reports here.

## Scope
- Install the current build on the iPhone (the user runs it from Xcode again if the profiles have expired).
- Write one consolidated checklist built from these items, keeping their IDs:
  - **Phase 06:** R5 (duplicates = step 5) and steps 1–15: favorites and the `…` menu, playlist create/add/reorder/delete/rename, duplicates, offline edit reconciliation, conflict, delete, Smart Shuffle and its restore, history and Home sections, play reports, Smart Cache from history.
  - **Phase 07 round 4/6:** F06-4b (the offline playlist note).
- **Server writes:** steps 2–8, 13 and 14 change Jellyfin data (favorites, a test playlist, play counts). The **user performs them by hand** in the app, on a playlist named for the test, as in Phase 09 step 5. Claude sends no write requests. A conflict step (7) needs a second client (Jellyfin web). Say before each such step what it changes.
- Re-read today's code and UI text before writing the steps (wording and behavior changed in Phases 07–09). Write expected results from the current behavior.
- Defects: diagnose and fix within this phase, with tests. Ask product/behavior questions with options.
- Record PASS / FAIL / SKIPPED / NOT RUN per item, with the date.

## Acceptance and actual verification
- `scripts/test.sh` and `scripts/build.sh` pass before installing and after any fix. iPhone build passes, 0 warnings.
- Every item has a recorded user result or is explicitly left NOT VERIFIED by the user. Server state after the playlist steps matches what the user saw in the app, or the difference is recorded as a defect.
- `docs/PROGRESS.md` deferred lists updated.

## Manual user validation
- The consolidated checklist on the iPhone, with Jellyfin's web UI open for comparison.

## Out of scope
New features, automated live write tests (no authorized test account), Phase 07/09 visual and accessibility items (Phase 12), Phase 13 measurements.
