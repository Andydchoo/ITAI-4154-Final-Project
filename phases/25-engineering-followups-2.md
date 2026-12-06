# Phase 25 — Engineering follow-ups 2: dropped volume change, repeated transcode download, account-switch open, gapless outlier, T5

## Goal
Close or precisely document the engineering leftovers that phases 13, 18 and 20 recorded and no phase has scheduled: three product defects and two unexplained test results. Each defect gets a test that fails before the fix. No new feature and no visible change beyond the fixes.

## Origin and decisions already made
- The items come from `docs/PROGRESS.md` › "Known risks / blockers" and the Phase 22 handoff (`docs/HANDOFF.md` § 5 as committed at `phase-22-approved`). For the first one the user chose "Fix in a later phase" on 2026-11-02.
- In the roadmap 4 planning session (2026-11-10) the user chose **"Follow-ups 2 (Recommended)"** and the order **"Fix, clean, verify (Recommended)"**: this phase comes before the structural cleanup (Phase 26) and the iPhone checks (Phase 27).
- Not in this phase (not chosen): the Phase 16 risks (an iPhone SQLite benchmark), P13-2 (battery and network), Phase 19's seek-speed checks (they are iPhone checks and belong to Phase 27).

## Decisions asked at the start (with options)
1. **Baseline run.** A clean full `scripts/test.sh` has never run in one piece on this Mac. Run it once before any change (25–80 minutes, iPhone 18 Pro Max simulator), or start from the package suite only and run the full suite once at the end (recommended).
2. **F25-2, after the evidence is shown:** keep the already-loaded next song across a reopen (no second download; more state to carry through recovery), or keep today's behaviour and document it. Asked only once a test shows what exactly is downloaded again and how much.
3. **F25-4 time box:** how many repeated gapless runs to spend on the outlier before recording "not reproduced" (recommended: 30 runs of the MP3 transition).
4. **Commits:** one commit per fixed item (recommended: each revertible on its own) or one at approval. Never pushed.

## Scope
- **F25-1 — a volume change right after a song loads can be dropped** (found in Phase 18, also present on `phase-17-approved`). `AVQueuePlayerEngineTests.normalizationVolumeIsAnAudioMixOnTheItem` fails whenever it runs alone and sometimes in a full run. Recorded cause: `setVolume` rebuilds the audio mix from `item.tracks`, which can still be empty after the first mix was applied from the asset's tracks. Confirm the cause by reading the current code, make the failing run reproducible, fix the cause (no sleeps, no longer timeouts), and show the test passing alone and in the suite over a recorded number of runs.
- **F25-2 — a reopen after a network failure downloads the next transcoded song again** (Phase 18). The coordinator empties the engine before it retries, possibly on another address. Write a test that counts the requests for the next song across a failure and reopen. Then decision 2. A seek no longer causes it (Phase 18, session 5); keep that covered.
- **F25-3 — an open for account A still running when A is opened again after a quick switch to B and back** (Phase 20). `LibraryModel.activate()` waits for a running open of the same account, but this sequence isn't covered. Write the test for A → B → A while A's first open is still running; fix what it shows (the Phase 23 rule holds: nothing but corruption or a newer schema deletes the database), or record that the existing guard already covers it, with the test as evidence.
- **F25-4 — the −1008 ms simulator gapless outlier** (MP3, Phase 18, not reproduced in a rerun). Repeat the measurement with the existing Debug-only `GaplessMeter` path within the time box of decision 3. Record every value. If it recurs, find the cause; if it doesn't, record "not reproduced in N runs". No change to gapless behaviour without the user's choice.
- **F25-5 — T5** (one unidentified package test failure in 23 runs, Phase 13). Keep the full output of every package run in this phase under `build/phase25/`. If any run fails, identify the test and treat it like the items above; otherwise record the run count. The two load flakes seen since (`StreamProxyTests.aPausedStreamIsntTrickledPastTwiceTheLead`, `FinMusicUITests/testGoingToTheBackgroundSavesThePosition`) are recorded the same way if they recur, not chased by lengthening waits.
- Swift 6 rules as always: re-check state after every `await` inside an actor; `@MainActor` for the coordinator and the models.

## Rules for this phase
- A failing test first for F25-1, F25-2 and F25-3; the test's before and after results are recorded.
- No change to storage paths, schema (none is expected; any would be an append-only migration), accessibility identifiers or launch arguments.
- Wait before simulator runs when other projects load the Mac; iPhone 18 Pro Max simulator only; never touch other projects' processes or simulators.
- While iterating, run only the relevant tests (`swift test --filter`). The full `scripts/test.sh` runs once, after telling the user.

## Acceptance and actual verification
- F25-1: cause recorded; `normalizationVolumeIsAnAudioMixOnTheItem` passes alone 20 of 20 and in the full package suite.
- F25-2: a request-count test; the fix or the documented decision, with the measured extra download.
- F25-3: the A → B → A test, failing before a fix or passing as proof of cover.
- F25-4 and F25-5: run counts and values recorded; cause or "not reproduced".
- `swift test --package-path Packages/JellyfinMusicCore`: PASS (counts recorded).
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh`: PASS, no new warnings. The signed `generic/platform=iOS` build: PASS.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh`: once at the end, asked first; result, duration and skipped tests recorded.
- `docs/ARCHITECTURE.md` (playback: the mix rule, the reopen behaviour; library: the open guard) and `docs/PROGRESS.md` › "Known risks" updated: resolved items removed from the risks, the rest restated as they now stand.
- Then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, install over the existing build with Product › Run)
1. Volume normalization on (Settings): start several songs one after another and change the volume in the first second of a song; the loudness doesn't jump and the change holds.
2. Stream at a transcoding quality, turn Airplane Mode on for a few seconds mid-song and off again: playback recovers, and the next song starts without a long extra wait.
3. With two accounts or servers: switch A → B → A quickly; A's library appears, complete, without a re-sync from empty; Downloads and the queue are still there.
4. Let one MP3 song run into the next on an album: no new gap or cut compared with before.
5. General smoke: play, skip, seek, lock screen controls, a downloaded song in Airplane Mode.

## Out of scope
- The audit's tier 2 (Phase 26), any refactor beyond what a fix needs.
- New features, crossfade, EQ, a new audio engine.
- iPhone measurements of seek speed, battery or network (Phase 27 or unscheduled).
- CarPlay (Phase 21, `BLOCKED`).
