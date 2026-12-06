# Phase 23 — Engineering cleanup (KISS): three defects, consolidation, hygiene

## Goal
Make the code simpler without changing what the app does: fix the three defects the 2026-11-08 code audit found, collapse the repeated blocks into single helpers, and remove dead code, mis-filed types and history narration. The evidence and the item numbers used below are in `docs/research/CODE_AUDIT.md` (tiers 0, 1 and 3). Tier 2 (structural changes: splitting `DownloadManager`, one lifecycle for the Downloads and Personal models, the error-case rename, business rules out of views, the coalescing-task helper) is **not** in this phase.

## Origin and decisions already made
- The user asked on 2026-11-08: "look through this app and use KISS and best engineering principles to refactor it … i want to see if it is messy and can be improved." The audit (`docs/research/CODE_AUDIT.md`) answered: not messy; local debt in four tiers.
- Asked "Which tiers should I refactor first?", the user chose **"Tiers 0, 1 and 3"** (2026-11-08). Tier 2 waits for a later phase.
- **Phase 22 (brand and store page) is docs and assets only and touches no code.** Proposal: it stays `IN_PROGRESS` and resumes after this phase; this phase doesn't touch `Design/`, `docs/store/` or the asset catalog. The user confirms this with the approval of this file.

## Decisions asked at the start (with options)
1. **History narration in code comments** (91 lines with phase numbers, dates, ticket IDs, "the user chose"): strip the phase/date/choice clauses and keep the reason and the measured numbers (recommended; the history stays in `docs/PROGRESS.md`), or leave comments untouched.
2. **Commits:** one commit per tier, not pushed (recommended: each step revertible on its own), or one commit at approval as in earlier phases.

## Rules for this phase
- **No behaviour change** except the three tier-0 fixes, each with a regression test.
- **Storage path strings stay byte-identical** (`JellyfinMusic/Library`, `JellyfinMusic/Playback`, `JellyfinMusic/Diagnostics`, `JellyfinMusic/servers.json`, `Pinned/`, `SmartCache/`, `Staging/`, `<Caches>/JellyfinMusic/Artwork`): the user's iPhone has a library, downloads and a saved queue on disk, and an update must find them.
- **Nothing the UI tests or the app tests name may change:** accessibility identifiers (`docs/research/CODE_AUDIT.md` lists the load-bearing ones), label texts, launch arguments, and the factory names `FinMusicTests` uses (`PlaybackFactory.make/resetArgument/normalizationKey`, `MockLaunchOption.behavior/argument`, `AccountsFactory.make/inMemoryArgument`).
- No new dependencies, targets, capabilities or `project.pbxproj` edits. File moves stay inside the synchronized folders and the package.
- Public API used by the app, the widget or `FinMusicTests` stays public; the rest may become internal.
- After every item: `swift build` and the named tests (`swift test --filter`). After every tier: the full package suite. `scripts/test.sh` once at the end, after asking the user (the suite takes 25–80 minutes depending on the Mac's load; iPhone 18 Pro Max simulator only).
- Record each item in `docs/PROGRESS.md` by its audit number with the lines removed and the tests run.

## Scope

### Tier 0 — defects (first, each with a test that fails before the fix)
- **0.1** `LibraryStore.open` (`Storage/LibraryReader.swift:310-315`) rebuilds the database only for `LibrarySchema.Error.newerVersion` and corruption (`SQLITE_CORRUPT`, `SQLITE_NOTADB`); any other error propagates, so `LibraryModel` shows `.unavailable` and nothing is deleted. Test: a transient open failure leaves the file in place. The Phase 20 `overlappingActivationsOpenTheFileOnce` test keeps passing.
- **0.2** `LibraryModel.load` (`LibraryModel.swift:190-192`) re-checks `attempt == generation` after `await reload()` before `observe(store)`. Test: a close during the reload installs no observer.
- **0.3** `PlaybackCoordinator.advanced(to:)` (`:785-792`) and `beginSong()` (`:565-577`) share one reset helper. First read `cancelStallWatch`, `recoveryPosition` and `networkFailureAt` to decide whether a natural advance must keep any of them; record the decision and the reason in `docs/ARCHITECTURE.md`. Test: the coordinator's state after a natural advance equals its state after `next()`.
- **0.4 / 0.5** (reported by one area read, not yet re-checked): confirm or dismiss the refresh race in `DownloadsModel`/`PersonalModel` and the swallowed `markConflict`/`deletePending` writes in `PersonalSync`. Fix if confirmed (a generation bump per refresh; a logged error instead of `try?`), otherwise record "not reproduced" with the evidence.

### Tier 1 — consolidation (pure extraction; tests cover the behaviour)
- **1.1** One `AppDirectories` helper in the package (`applicationSupport(subpath:)`, `caches(subpath:)`, `excludeFromBackup(_:)`, one protected atomic write, one strict relative-path resolver used by downloads, artwork and lyrics). `JellyfinMusicShared` keeps its own copy. Tests: `BackupExclusionTests`, `LibraryStoreTests`, `DownloadStorageTests`, `ArtworkTests`, plus one test that the resolved paths are unchanged.
- **1.2** `PlaybackCoordinator`: song-reset helper (from 0.3), "adopt slot 0" helper, `openOrFail`, `dropItems`, one empty-queue reset. Tests: `PlaybackCoordinatorTests`, `PlaybackCoreTests`, `OfflinePlaybackTests`.
- **1.3** `StreamProxy`: a response-head builder for the 200 / 206 / 416 heads, header serialization and chunk framing. Tests: `StreamProxyTests` (byte-level).
- **1.4** `ServerAccounts.credentials(for:)` and `ActiveConnection.scope`. Tests: `ServerAccountsTests`, `AccountsModelTests`.
- **1.5** `LibrarySync`: one page loop with the "complete and consistent" check in one place; the `Identified` protocol removed. Tests: `LibrarySyncTests`.
- **1.6** App, server forms: `ServerFormSheet` scaffold and a `run(_:)` helper for the busy/error block. UI tests: `testAddServer*`, `testFirstUseStepsRespond`.
- **1.7** App: `ItemRow` for the artwork + title + subtitle layouts, `SongMenuItems` with one add-to-playlist sheet, one optional→Bool binding, one remove-download dialog. UI tests that touch rows and menus.
- **1.8** App composition root: `LaunchOptions` parsed once, the nine factories moved to `FinMusic/Composition/`, `AppInfo` for the bundle version. `FinMusicApp.swift` shrinks to the scene and wiring.
- **1.9** Shared SQL constants between `DownloadDatabase`, `PersonalStore` and `LibraryReader+Downloads`.
- **1.10** Static date parsing (`Date.ISO8601FormatStyle` or statics) in `JellyfinDecoding.parseDate`, `JellyfinAPI` and `PersonalClient`. Tests: `DecodingTests`.
- **1.11** `Duration.timeInterval` moved to a Foundation-extensions file; the two copies in `StreamProxy` removed.
- **1.12** The artwork-cache measurement removed from `DownloadsModel` (Settings already reads `ArtworkDiskCache.usage()`); `StorageUsage.artworkCache` deleted.

### Tier 3 — hygiene (mechanical)
- **Dead code:** the members listed in `CODE_AUDIT.md` § 3 tier 3, re-checked with a repo-wide grep before each deletion. Members kept alive only by tests: delete the member and the test when the test only exercises that member; otherwise keep. The pre-release compatibility paths (`WidgetSnapshotStore.removeOldFolder`, `PlaylistEdit.removeAll`, `PlaylistConflict.sharedEntryIDs`) go, with a note that the iPhone has run every build since Phase 08.
- **Public surface:** the public types used by nothing in the app, the widget or `FinMusicTests` become internal. `FinMusicTests/Benchmark` imports the package without `@testable`; add `@testable import` there (the benchmark builds with `ENABLE_TESTABILITY=YES`) rather than keep internals public. Record the before/after counts.
- **File moves:** `Lyrics.swift` split by type; `PersonalModel.swift` types and extensions into their own files; `LibraryStore` and the result types out of `LibraryReader.swift`; `SampleLibrarySource` to `Mock/`; `ListenTracker` and the listening types to `Personal/`; `GaplessMeter` and `MP3GaplessInfo` to `Tests/Support`; one `JellyfinID` namespace for `ServerID.normalize`, `JellyfinID.isValid` and `LibraryLocation.component` (typealiases keep the call sites compiling); app: `ArtworkStore` to `FinMusic/Artwork/`, previews to `FinMusic/Previews/`, Settings sections to `FinMusic/Views/Settings/`, presentation strings for package enums into one `Presentation/` folder, `WidgetCommand` to `JellyfinMusicShared` so `WidgetPlaybackAction` goes.
- **Comments:** per decision 1 above. Stale comments fixed regardless (`LibraryWriter.swift:30`, `Artwork.swift:4-5`, `JellyfinAPI.swift:53`, `Theme.swift:5-6, 34-35`).
- **Naming:** `serverIdentifier:` → `serverID:` (shims removed); one name for "delete a server's data" and one for the network signal; `DownloadDatabase.init`'s error for an older schema named for what it is.
- **Formatting:** one duration formatter (the scrubber's `m:ss` / `h:mm:ss` rule) used by `DurationLabel` too; `ByteCountFormatter` and the logger subsystem behind one helper each; the 44-pt hit size in `Theme`.

## Order of work
Tier 0 → tier 1 (1.1, 1.11, 1.10 first: they are leaf helpers the others build on; then the package items 1.2–1.5, 1.9, 1.12; then the app items 1.6–1.8) → tier 3 (dead code, moves, access levels, comments, naming, formatting). The full package suite after each tier.

## Acceptance and actual verification
- Tier 0: three regression tests that failed before their fix and pass after; 0.4 / 0.5 confirmed-and-fixed or recorded as not reproduced.
- `swift test --package-path Packages/JellyfinMusicCore`: PASS after each tier (counts recorded).
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh`: PASS, no new warnings.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh`: PASS once at the end (asked first; result and duration recorded; skipped tests listed).
- A table in `docs/PROGRESS.md`: item, files, lines before/after, tests run. Totals: source lines, public types, files over 600 lines, history-comment lines, before and after.
- `docs/ARCHITECTURE.md`: `AppDirectories`, `JellyfinID`, the 0.1 rebuild rule, the 0.3 decision, the new folder layout.
- `docs/research/CODE_AUDIT.md`: each item marked done or deferred.
- Then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, install over the existing build with Product › Run)
1. The library, downloads and saved queue from before the update are still there (no re-sync from empty, Downloads shows the same songs, the queue resumes paused).
2. Sign out and in again; add a second alias; the error text for a wrong address still appears.
3. Play a streamed song, skip, seek, let one song advance into the next; lock the screen; the lock screen controls work.
4. Play a downloaded song in Airplane Mode.
5. Add a song to a playlist from the context menu and from the Now Playing more-menu.
6. Open Settings › each section; Diagnostics export still produces a file.
7. The widgets still show the current song after a change.

## Out of scope
- Tier 2 of the audit (structural changes), any visual change, any new feature.
- Phase 22 material (`Design/`, `docs/store/`, the asset catalog).
- Archiving `docs/PROGRESS.md` (the process note in the audit) unless the user asks.
- CarPlay (Phase 21, `BLOCKED`).
