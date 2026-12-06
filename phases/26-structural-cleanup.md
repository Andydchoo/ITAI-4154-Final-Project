# Phase 26 — Structural cleanup: tier 2 of the code audit (items 2.1–2.8)

## Goal
Finish the 2026-11-08 code audit: the eight structural items of tier 2 (`docs/research/CODE_AUDIT.md` § 3). Each one changes the shape of the code, not what the app does. One increment per item, each checked with its named tests before the next begins.

## Origin and decisions already made
- Phase 23 did tiers 0, 1 and 3 (the user's choice "Tiers 0, 1 and 3", 2026-11-08) and left tier 2 "open for a later phase".
- In the roadmap 4 planning session (2026-11-10) the user chose **"Tier 2 cleanup (Recommended)"** and **"One phase (Recommended)"**: eight increments, one full `scripts/test.sh` run and one round of iPhone checks at the end.
- It runs after Phase 25, so the Phase 25 fixes and their tests are in place before the code around them moves.

## State since the audit (checked 2026-11-10; re-check at the start)
The audit's line numbers predate Phase 23. Locate every site again before editing. Already done by Phase 23:
- the refresh race named in 2.2 (audit item 0.4) is fixed with a per-call ticket in both models;
- the `DownloadDatabase` extension left `DownloadManager.swift` (part of 2.1); the file is 859 lines now;
- `ListenTracker` moved to `Personal/ListenTracker.swift` (part of 2.8);
- the three one-method provider protocols still exist (`PlaybackSourceProvider`, `PersonalClientProvider`, `DownloadSourceProvider`); `StreamProxy.waitBriefly` still spins `usleep` (`StreamProxy.swift:308`); `shuffleLimit` still sits on a view (`FinMusic/Views/Playlists/PlaylistViews.swift:10`).

## Decisions asked at the start (with options)
1. **2.7, the proxy's blocking wait:** open against `unavailableURL` and let recovery retry (the audit's alternative; no blocking wait on the main actor, one more recovery path to test), or keep the wait and only document it. Asked after the current recovery behaviour is read and shown.
2. **2.4, error texts:** the new cases (`.notCurrentAccount`, `.unknownServer`) need descriptions. Show where today's "The request was cancelled." can reach the screen or the Diagnostics file, and ask for the wording if any place is visible to the user.
3. **2.2, the provider protocol:** one protocol with three requirements replacing the three (recommended), or keep three and share only the lifecycle.
4. **2.5, the normalization setting's owner:** move it into `AppPreferences` with the stored key unchanged (recommended), or leave the two owners and document them.
5. **Commits:** one commit per item (recommended: each revertible on its own) or one at approval. Never pushed.
6. **Baseline:** whether to run the full `scripts/test.sh` before starting (25–80 minutes) or rely on Phase 25's final run (recommended if Phase 25 ended with a clean one).

## Rules for this phase
- **No behaviour change** except what decisions 1 and 2 allow. Anything else that would change behaviour is stopped and asked.
- **Storage path strings, the database schema, saved-state formats and `UserDefaults` keys stay byte-identical:** the user's iPhone has a library, downloads, history and a saved queue on disk, and an update must find them.
- **Nothing the UI tests or the app tests name may change:** accessibility identifiers, label texts, launch arguments, and the factory names `FinMusicTests` uses.
- No new dependencies, targets, capabilities or `project.pbxproj` edits. New files stay inside the synchronized folders and the package.
- Swift 6: `actor` only for services that own shared mutable state; re-check state after every `await` inside an actor; no `@unchecked Sendable`, no `nonisolated(unsafe)`.
- After every item: `swift build` and the named tests (`swift test --filter`), then the full package suite. `scripts/test.sh` once at the end, after telling the user (iPhone 18 Pro Max simulator only).
- Record each item in `docs/PROGRESS.md` by its audit number with the files, the lines before and after, and the tests run. An audit claim that turns out wrong is recorded as wrong, as in Phase 23.

## Scope (one increment each)
- **2.4 — honest errors.** Stop throwing `ConnectionError.cancelled` for "wrong account" and "unknown server": add `.notCurrentAccount` and `.unknownServer`, and make `PersonalSync`'s "stop quietly" matches include the new case. `requireAccounts()` throws `.storageFailure` for unavailable secure storage. Tests: `AccountsModelTests`, `ServerAccountsTests`, `PersonalSyncTests`.
- **2.3 — a coalescing-task helper** ("start if idle, run again if asked meanwhile"), with its own tests, replacing the hand-written copies in `DownloadManager`, `PersonalSync`, `WidgetSnapshotPublisher` and `PersonalModel`. A copy whose semantics differ stays as it is, with the difference recorded.
- **2.1 — split `DownloadManager`.** `reconcile()` becomes a `DownloadReconciler` that returns the report; the artwork pipeline becomes `PinnedArtworkSync`; the trailing extensions get their own files. `DownloadManager` stays the one actor that owns the download state. Tests: `DownloadManagerTests`, `DownloadStorageTests`, `OfflinePlaybackTests`, `SmartCacheTests`.
- **2.2 — one account-following lifecycle** for `DownloadsModel` and `PersonalModel` (`attach` / `setConnected` / refresh, with the Phase 23 ticket), and the provider protocol per decision 3. Tests: `PersonalModelTests`, `DownloadsModelTests`, `AppSessionTests`; a Downloads-side copy of `anOlderConnectionCheckCannotOverrideANewerOne` is added first.
- **2.8 — one listening-history model.** `ListeningStats.from` and `ListeningInsights.histories` become one function, `SmartCachePolicy.weight(of:)` and `ListeningInsights.decay` one definition, in `Personal/`. Tests: `ListeningInsightsTests`, `SmartCacheTests`; one test first that both pairs give equal results today.
- **2.6 — event-log I/O off the main actor.** `PlaybackEventLog.record` no longer creates directories or writes files synchronously on the main actor; the order of the log lines and the file's format stay the same, and the proxy no longer hops to the main actor just to log. Tests: `PlaybackEventLogTests`, plus one for ordering under concurrent records.
- **2.7 — the proxy's `usleep` wait**, per decision 1. Tests: `StreamProxyTests`, the coordinator's recovery tests.
- **2.5 — business rules back into the package.** `shuffleLimit` to the package; the transcode bit rates read from `AudioQuality`; Downloads "is empty" from the model; the duplicate-in-playlist rule out of `AddToPlaylistView`; the playlist lookup through `PersonalStore`; the normalization setting per decision 4; `SongListView`'s order change through `PagedList.reload(order:)` instead of the `.id(listOrder)` reset, if the UI tests for the Songs order still pass. Each rule gets a package test. UI tests: the Songs order (`songSortMenu`, "Length", "Descending"), playlists, downloads.

## Order of work
2.4 → 2.3 → 2.1 → 2.2 → 2.8 → 2.6 → 2.7 → 2.5. Small and self-contained first; the helper before the split that uses it; the app-target item last, so one simulator build and UI-test pass covers it.

## Acceptance and actual verification
- Each item: the named tests PASS, and the full package suite PASS after it (counts recorded).
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh`: PASS, no new warnings. The signed `generic/platform=iOS` build: PASS.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh`: once at the end, asked first; result, duration and skipped tests recorded.
- A table in `docs/PROGRESS.md`: item, files, lines before and after, tests run. Totals as in Phase 23: source lines, files over 600 lines, `DownloadManager.swift`'s length, the count of `ConnectionError.cancelled` throw sites.
- `docs/ARCHITECTURE.md`: the downloads split, the shared lifecycle and protocol, the coalescing helper, the error cases, the event-log write path, the 2.7 decision, the listening model.
- `docs/research/CODE_AUDIT.md`: each tier 2 item marked done, kept on purpose, or wrong.
- Then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, install over the existing build with Product › Run)
1. The library, downloads, history and saved queue from before the update are still there.
2. Download an album, watch its progress, remove one song, then the album; Downloads › Storage shows sensible numbers.
3. Play a few songs twice over a day or leave Smart Cache as it is: Smart Cache still lists and plays its songs offline.
4. Favorite a song, add one to a test playlist, remove it; the changes appear in Library and survive a relaunch.
5. Switch accounts or sign out and in: Downloads, Home and playlists follow the account.
6. Songs: change the sort order and direction; the list jumps to the top and shows the new order. Shuffle the whole library.
7. Settings: toggle volume normalization, relaunch, the toggle kept its value; the Downloads quality text matches the chosen quality.
8. Stream a song, lock the phone for several minutes while paused, resume; then export Diagnostics and check the playback log has entries for the session.
9. The widgets still show the current song after a change.

## Out of scope
- Tiers 0, 1 and 3 (done in Phase 23); the items §5 of the audit says to leave alone.
- Any visual change, new feature or new setting.
- Phase 22 material (`Design/`, `docs/store/`, `website/`, the asset catalog).
- CarPlay (Phase 21, `BLOCKED`).
