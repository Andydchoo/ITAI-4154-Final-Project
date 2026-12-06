# Phase 12 — Device checks C: visuals, lyrics, accessibility, diagnostics (test-only)

## Goal
Run the remaining deferred iPhone checks for appearance, lyrics, accessibility and diagnostics, then the optional fresh install, record the actual results, and fix only reported defects.

## Scope
- Install the current build on the iPhone.
- One consolidated checklist, keeping the original IDs:
  - **Phase 07:** round-6 M1c (scrolling names), LF1 (launch states), D1 (song rows); steps 5 (appearance and accent), 6 (Album Grid Size), 7 (cover colors off), 9 (synced lyrics), 16 (comfort on the iPhone 15 Pro), 17 (server plugins: the user's server configuration, re-probed read-only only).
  - **Phase 09:** steps 10 (Diagnostics export: read it for leaked addresses, names, IDs), 11 (VoiceOver), 12 (largest text), and the final F09-1 text ("Offline · not downloaded").
  - **Phase 09 step 1 (fresh install), optional and last.** It deletes the downloads, history and saved queue on the iPhone, so it runs only if the user says so, after every other item.
- Re-read today's code and UI text before writing the steps. Write expected results from the current behavior.
- Defects: fix within this phase, with tests (UI tests where the simulator can show it). Ask product/behavior questions with options.
- After this phase, update `docs/RELEASE_NOTES.md` › "Not verified on the iPhone" and `docs/DEVICE_TEST_GUIDE.md` to match the recorded results.

## Acceptance and actual verification
- `scripts/test.sh` and `scripts/build.sh` pass before installing and after any fix. iPhone build passes, 0 warnings.
- Every item has a recorded user result or is explicitly left NOT VERIFIED. The diagnostics file check either finds no private data or the leak is fixed and re-checked.
- The deferred lists in `docs/PROGRESS.md` and `docs/HANDOFF.md` show only what is really still unverified.

## Manual user validation
- The consolidated checklist on the iPhone (light/dark/accent, grid size, lyrics, VoiceOver, largest text, diagnostics export saved to Files and not sent anywhere), then the optional fresh install.

## Out of scope
New features, LRCLIB lookups from the app unless the user has set the contact line themselves, Phase 13 measurements.
