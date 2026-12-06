# Code audit: is FinMusic messy, and what would KISS refactors buy? (2026-11-08)

Read-only audit of the app target, the widget target and `Packages/JellyfinMusicCore`. Nothing was changed. Four area reads (playback; library/storage/network/accounts; downloads/personal/lyrics/artwork/privacy; app and widget targets) plus repo-wide measurements. Every item marked **verified** was re-checked against the code by hand; items marked *reported* come from one area read and were not re-checked.

Paths: `C/` = `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/`, `S/` = `…/Sources/JellyfinMusicShared/`, `A/` = `FinMusic/`.

## 1. Verdict

**The code is not messy in the way code from many sessions and models usually is.** The architecture the docs promise is the architecture in the code: the app target is a thin SwiftUI shell (no networking, SQL, sync, queue or lyrics logic in any view), logic lives in the package, Swift 6 isolation is clean, every logged URL goes through the `Redactor`, and the storage rules (relative paths, hashed components, backup exclusion, file protection) hold everywhere. All 19 protocols have at least one test double, so the abstraction layer earns its keep.

The debt is local and of four kinds:

1. **Three real defects** surfaced by the read (section 3, tier 0). None is a style issue.
2. **Copy-paste inside files and across the three "store + sync + model" stacks** (section 3, tiers 1–2): the same 5–15-line block pasted 3–7 times, and the Downloads and Personal models implementing the same account-following lifecycle twice.
3. **One god actor** (`DownloadManager`, 878 lines, 37 methods, about 8 concerns) and a coordinator whose size is partly accidental (`PlaybackCoordinator`, 1021 lines: six "open the song" verbs and repeated reset blocks).
4. **Hygiene**: about 25 dead members, mis-filed types, a public API surface twice as large as needed, and history narration ("Phase 16", "the user chose", dates, ticket IDs) in about 90 comment lines.

Where the big files are big because the problem is hard (`StreamProxy`, `AVQueuePlayerEngine`, `LibraryWriter` upserts, `PlaylistEditing`), the size is inherent and should stay (section 5).

## 2. Measurements (verified)

| Measure | Value |
|---|---|
| Source lines: package / shared / app / widget | 17,834 / 531 / 6,362 / 498 (25,225 total) |
| Test lines: package / app unit / app UI | 15,359 / 2,974 / 1,309 |
| Comment lines (all source) | 1,063 (4 %) |
| Comment lines narrating project history (phase, round, ticket, date) | 91 |
| `TODO` / `FIXME` / `HACK` | 0 |
| `@unchecked Sendable` / `nonisolated(unsafe)` | 0 |
| `try!` | 2 (static regexes) |
| Protocols / protocols with a test double | 19 / 19 |
| `public` types in the package / used by nothing outside the package | 254 / 116 (package tests use `@testable import` in 56 of 58 files) |
| Files over 600 lines | 6: `StreamProxy` 1257, `PlaybackCoordinator` 1021, `PlayerViews` 910, `DownloadManager` 878, `AVQueuePlayerEngine` 652, `PlaylistViews` 621 |
| Package build (`swift build`, cached) | clean, no warnings |

## 3. Findings, by tier

**Status (Phase 23, 2026-11-08):** tiers 0, 1 and 3 are done; `docs/PROGRESS.md` › Phase 23 records each item, what was kept on purpose, and two claims below that turned out wrong (`NetworkLog.cancelled` is used by `StreamProxy`; `Identified` was used by the test fakes). **Status (Phase 26, 2026-11-10):** tier 2 is done as well; each item's outcome is in the table under "Tier 2" below and in `docs/PROGRESS.md` › Phase 26.

Tiers are ordered by value ÷ risk. Each tier can be one increment. Existing tests that cover the behaviour are named so a refactor can be checked.

### Tier 0: defects to fix regardless of any refactor

| # | Finding | Where | Evidence | Coverage |
|---|---|---|---|---|
| 0.1 | **`LibraryStore.open` deletes and rebuilds the database on *any* writer error**, not only corruption or a newer schema as its doc says. The database also holds downloads, listening history and offline edits. Phase 20 met one instance ("disk I/O error" from two concurrent opens) and worked around it in `LibraryModel`; the catch-all is still there. Fix: catch only `LibrarySchema.Error.newerVersion` and corruption (`SQLITE_CORRUPT`, `SQLITE_NOTADB`), rethrow the rest so the state becomes `.unavailable`. **Verified.** | `C/Storage/LibraryReader.swift:310-315` | `do { writer = try LibraryWriter(url:) } catch { deleteDatabase; retry }` | `corruptDatabaseIsRebuilt`, `databaseFromANewerAppVersionIsRebuilt`, `overlappingActivationsOpenTheFileOnce` |
| 0.2 | **`LibraryModel.load` installs the change observer without re-checking `generation` after `await reload()`.** If `close()` runs during the reload, the observer is installed for a closed store, and its Task keeps that store's two SQLite connections alive. One `guard attempt == generation` fixes it. **Verified.** | `C/LibraryModel.swift:190-192` | `await reload(); observe(store)` with no guard between | `switchingAccountsShowsOnlyThatAccountsLibrary` |
| 0.3 | **`PlaybackCoordinator.advanced(to:)` re-implements `beginSong()` and omits three resets** (`cancelStallWatch()`, `recoveryPosition = nil`, `networkFailureAt = nil`). Either the omission is intentional for a natural advance (then document it) or it is drift. Resolve one way and make both paths call one helper. **Verified.** | `C/Playback/PlaybackCoordinator.swift:565-577` vs `:785-792` | side-by-side | `PlaybackCoordinatorTests` (47 tests: play / next / advance / fail) |
| 0.4 | *Reported:* Downloads and Personal refresh their source after a connection change, but `generation` changes only on `attach`, so two quick connected flips can let an older fetch win. | `C/Downloads/DownloadsModel.swift:193-206`, `C/Personal/PersonalModel.swift:265-283` | | `PersonalModelTests`, `AppSessionTests` |
| 0.5 | *Reported:* `PersonalSync` swallows failed database writes on its failure paths (`try? await writer.markConflict`, `try? deletePending`), so a change can stay `sent` forever with nothing logged. | `C/Personal/PersonalSync.swift:292, 297, 361-369` | | `PersonalSyncTests` |

### Tier 1: low-risk consolidation (pure extraction; tests cover the behaviour)

| # | Refactor | Removes | Where |
|---|---|---|---|
| 1.1 | **One `AppDirectories` helper**: `applicationSupport(subpath:)`, `caches(subpath:)`, `excludeFromBackup(_:)`, one protected atomic write, one relative-path resolver. **Verified**: base-directory resolution is copied 6×, backup exclusion 5×, protected write 3× (+2 unprotected), and there are two `resolve` functions of different strictness (`DownloadLocation.resolve` rejects `\`, NUL and empty components; `ArtworkCache.resolve` does not, and `LyricsCache` depends on the weaker one). | ~40 lines; one home for the storage rules | `C/Storage/LibraryLocation.swift:30-35,51-54`, `C/Downloads/DownloadLocation.swift:24-29,47-50,79-86`, `C/Accounts/ProfileStore.swift:20-25`, `C/Playback/PlaybackStateStore.swift:39-41,72`, `C/Privacy/CrashReportStore.swift:31-36,89-92`, `C/Storage/Artwork.swift:64-76`, `C/Lyrics/LyricsModel.swift:50-54`, `C/Artwork/ArtworkDiskCache.swift:73-77`. `S/WidgetSnapshotStore.swift` keeps its own copy (must not link Core). Tests: `BackupExclusionTests`, `LibraryStoreTests`, `DownloadStorageTests`. |
| 1.2 | **`PlaybackCoordinator`: four helpers.** `beginSong()`-style reset (2×), "adopt slot 0 as current" (3×), `do { try openWindow } catch { handleFailure(PlaybackFailure.classify(error)) }` (5×, **verified** at `:611, 628, 637, 656, 723`), `slots = []; engine.setItems([])` (5×), empty-queue reset (2×). | ~60 lines; one place that says what "a new song started" means | `C/Playback/PlaybackCoordinator.swift:541-545, 565-577, 586-587, 608-638, 653-668, 708-724, 785-798, 877-878, 911-912, 942-948`. Tests: `PlaybackCoordinatorTests`, `PlaybackCoreTests`, `OfflinePlaybackTests`. |
| 1.3 | **`StreamProxy`: a response-head builder** (`ok`, `partial`, `notSatisfiable`, `chunk`). **Verified**: the literal `HTTP/1.1 200 OK` head appears 7×; the 416 body, 206 head and 200-complete head 2× each; header serialization is written 4 ways; chunk framing 2×. Makes the "answer from memory" and "pump" paths provably answer alike. | ~40 lines | `C/Playback/StreamProxy.swift:673-748, 800-835, 867-886, 1020, 1168-1172, 1245`. Tests: `StreamProxyTests` (41, byte-level). |
| 1.4 | **`ServerAccounts` / `AccountsModel`**: `ActiveConnection.scope` (built 6×) and `credentials(for:)` for the profile/alias/token guard (pasted 4×). | ~30 lines | `C/Accounts/AccountsModel.swift:217, 235, 240, 251, 263`; `C/Accounts/ServerAccounts.swift:146-194`. Tests: `ServerAccountsTests` (33), `AccountsModelTests` (14). |
| 1.5 | **`LibrarySync`: one page loop** (3 copies of `while true { checkCancellation; fetch; totals/skipped; start += received }` and 2 copies of the "complete and consistent" check), and drop the `Identified` protocol: **verified** that neither generic function reads `.id`. | ~25 lines; the removal-safety rule lives in one place | `C/Storage/LibrarySync.swift:216-322`. Tests: `LibrarySyncTests` (17, incl. `listingThatChangesWhileSyncingRemovesNothing`, `undecodableItemsPreventRemoval`). |
| 1.6 | **App: server forms on one scaffold.** **Verified**: the `isWorking = true; defer {…}; error = nil; do/catch ConnectionError` block appears 5×; NavigationStack + Form + Cancel/confirm toolbar + `WorkingButtonLabel` + `.disabled(isWorking)` + `.interactiveDismissDisabled(isWorking)` 3×; the user-name/password field pair 2×. A `ServerFormSheet` plus a `run(_:)` helper. | ~120 lines | `A/Views/Servers/AddServerView.swift:17-80,105-130`, `SignInView.swift:20-73,87-134`, `ServerDetailView.swift:109-129`. UI tests: `testAddServer*`, `testFirstUseStepsRespond` (identifiers `serverAddressField`, `continueButton`, `connectionError`, `allowInsecureToggle` must stay). |
| 1.7 | **App: one `ItemRow(artwork:title:subtitle:detail:trailing:)`** for the 7 artwork + title + subtitle layouts; **`SongMenuItems`** for the song context menu written twice (each with its own add-to-playlist sheet); the optional→Bool binding written 4× (two names for the same body); the "Remove Download?" dialog 2×. | ~100 lines | `A/Views/LibraryView.swift:110-114,449-465`, `SearchView.swift:161-193,261-276`, `DownloadsView.swift:81-89,147-199`, `PlayerViews.swift:643-672,753-767,894-906`, `PlaylistViews.swift:140-178,583-585`, `RootView.swift:124-126`, `ServerDetailView.swift:131-133`, `DownloadControls.swift:42-48`. The `trackRow` identifier (6 UI-test uses) stays on `TrackRow`. |
| 1.8 | **App: composition root.** **Verified**: `MockLaunchOption.behavior(from:)` is parsed 9× across 8 factory enums, 9 factory enums live in the `@main` file, `Bundle.main` version is read 7×. Parse launch options once into a `LaunchOptions` struct, move the factories to `A/Composition/`, add `AppInfo`. Keep the names `FinMusicTests` uses (`PlaybackFactory.make/resetArgument/normalizationKey`, `MockLaunchOption.behavior/argument`, `AccountsFactory.make/inMemoryArgument`). | `FinMusicApp.swift` 371 → ~140 lines | `A/FinMusicApp.swift:148-371`, `A/Downloads/DownloadsFactory.swift:26`, `A/Privacy/DiagnosticsFactory.swift:28`, `A/Views/AboutView.swift:81`. UI tests depend only on the argument strings. |
| 1.9 | **Shared SQL constants** between the downloads and personal stores (`listenEvents`, `favoriteTrackIDs`, `pinnedTrackIDs`, the `download_pin` lookup 3×), following the existing `PersonalSQL.effectiveFavorites` precedent. | ~20 lines | `C/Downloads/DownloadDatabase.swift:46,66,123-125,313-323`, `C/Personal/PersonalStore.swift:284-295`, `C/Downloads/LibraryReader+Downloads.swift:115`, `C/Downloads/DownloadManager.swift:865`. |
| 1.10 | **Static date formatters.** `JellyfinDecoding.parseDate` allocates two `ISO8601DateFormatter`s per decoded date (about 100k allocations in a 50k-song full sync); the same pattern in two more places. Use `Date.ISO8601FormatStyle` (a `Sendable` value) or a static. | allocation per item | `C/Jellyfin/BaseItemDTO.swift:148-153`, `C/Jellyfin/JellyfinAPI.swift:179-182`, `C/Personal/PersonalClient.swift:261-264`. Tests: `DecodingTests` (10). |
| 1.11 | **`Duration.timeInterval`** is a Foundation helper at the bottom of the coordinator, used by Lyrics and Downloads, and re-implemented twice in `StreamProxy`. Move to a small `Foundation+Extensions.swift`. **Verified.** | 3 copies | `C/Playback/PlaybackCoordinator.swift:1016-1021`, `C/Playback/StreamProxy.swift:111-112, 954-957`. |
| 1.12 | **Delete the artwork-cache measurement in `DownloadsModel`.** Every `.changed` event walks the artwork directory on a detached task, while `ArtworkDiskCache.usage()` already holds the total and `SettingsView` already reads it. Removes `artworkCacheBytes`, the ticket counters and dead `StorageUsage.artworkCache` (**verified**: declaration only). | ~25 lines and a directory walk per event | `C/Downloads/DownloadsModel.swift:232-252`, `C/Downloads/DownloadModels.swift:171`. |

### Tier 2: structural (medium risk; bigger payoff; one increment each)

**Outcome (Phase 26, 2026-11-10).** The table below is the audit as written; line numbers are from 2026-11-08.

| # | Outcome |
|---|---|
| 2.1 | **Done.** `DownloadReconciler`, `PinnedArtworkSync` and `DownloadKey` have their own files; `DownloadManager.swift` 871 → 713 lines and still the one actor. The queue, file moves and Smart Cache plan stay in it (they use its state on nearly every line) |
| 2.2 | **Lifecycle done, protocols kept on purpose.** `AccountFollower` holds the shared `attach` / connection / refresh rule with its ticket. The three provider protocols stay (the user's choice): seven test doubles each implement exactly one |
| 2.3 | **Done for five copies; two kept on purpose; one claim wrong.** `CoalescingTask` replaces the artwork passes, the Smart Cache re-plan (which now also runs again for a request made meanwhile), `PersonalSync`'s flush and retry timer, and the widget publisher. The progress throttle and the `wake` timer do something else and stay. `PersonalModel` has no such copy (an edit chain and a stream loop) |
| 2.4 | **Done.** `.notCurrentAccount` and `.unknownServer` at the 10 sites; `requireAccounts()` throws `.storageFailure`. **The audit undercounted twice:** `.cancelled` was matched in four places, not two (also `LibrarySync.stopsSync` and `PlaybackFailure.classify`), and six more `.cancelled` throws existed (`PersonalSync` × 4, `PlaybackCoordinator.fetchLyrics` × 2), which are real abandonments and stay |
| 2.5 | **Done, with one claim half right.** Every listed rule is in the package with a test; the normalization setting is `PreferencesModel`'s under its old key. `SongListView`'s state machine moved into `PagedList.show`, but the identity change stays as `.id(list.key)`: that is what returns a `List` to its top |
| 2.6 | **Done.** `record` only stamps and queues; a serial queue writes; the proxy records directly |
| 2.7 | **Kept on purpose (the user's choice), and measured.** The wait stays; its length goes to the playback log whenever it waited. The alternative would make every item created in that window fail first |
| 2.8 | **Done.** `ListeningHistory` in `Personal/Listening.swift`; Smart Cache's two functions are adapters on it. `ListenTracker` had moved in Phase 23 |


| # | Refactor | Why | Where |
|---|---|---|---|
| 2.1 | **Split `DownloadManager`** (878 lines, 37 methods). Seams: `reconcile()` touches only database, location, scope, transport and `settings.downloadQuality` → a `DownloadReconciler` returning the report; `syncArtwork` is a second mini download pipeline (fetch → status → move → protect → row) duplicating `run/check/commit` → `PinnedArtworkSync`; the trailing `DownloadKey` / `DownloadDatabase` extensions belong in their own files. | One actor, one job | `C/Downloads/DownloadManager.swift:297-394, 447-611, 766-819, 852-878`. Tests: `DownloadManagerTests` (455 lines), `DownloadStorageTests`, `OfflinePlaybackTests`, `SmartCacheTests`. |
| 2.2 | **One account-following lifecycle for `DownloadsModel` and `PersonalModel`** (`attach` / `setConnected` / `refreshSource` are the same shape, with the same race 0.4), and **one provider protocol** instead of three one-method `@MainActor` protocols conformed by the same two types (**verified**: `AccountsModel` and `SampleLibrarySource` conform to all three). | Two stacks, one pattern | `C/Downloads/DownloadsModel.swift:108-206`, `C/Personal/PersonalModel.swift:179-283`, `C/Downloads/DownloadSource.swift:41-44`, `C/Personal/PersonalClient.swift:55-58`, `C/Playback/PlayerEngine.swift:71-74`, `C/Accounts/AccountsModel.swift:228-264`, `C/Mock/SampleStreamClient.swift:124,152`, `C/LibraryModel.swift:444`. |
| 2.3 | **A coalescing-task helper** ("start if idle, run again if asked meanwhile"), written 6× (~80 lines). | One tested primitive | `C/Downloads/DownloadManager.swift:715-728, 766-776, 828-849`; `C/Personal/PersonalSync.swift:175-192, 240-251`; `C/Widgets/WidgetSnapshotPublisher.swift:157-202`; `C/Personal/PersonalModel.swift:253-263`. |
| 2.4 | **Stop throwing `ConnectionError.cancelled` for "wrong account / unknown server".** **Verified** at 10 sites; its description is "The request was cancelled." Add `.notCurrentAccount` / `.unknownServer`. `PersonalSync` matches `.cancelled` as "stop quietly" at `:288, 358`, so the new case must join those matches. Also `requireAccounts()` throws `.invalidResponse` for "secure storage unavailable" though `.storageFailure` exists. | Honest errors | `C/Accounts/ServerAccounts.swift:99,106,128,249`, `C/Accounts/AccountsModel.swift:193,218,238,241,252,264`, `C/LibraryModel.swift:446`. Tests: `AccountsModelTests`, `PersonalSyncTests`. |
| 2.5 | **Business rules back into the package.** `shuffleLimit = 5_000` lives on a view (**verified**, `A/Views/Playlists/PlaylistViews.swift:10`, used from `LibraryView:340`); `DownloadsView` re-derives the transcode bit rates (`aac128 ? "128" : "256"`, `?? 256_000`) that `AudioQuality` owns; `DownloadsView` derives "empty" from five arrays; `AddToPlaylistView.choose` holds the duplicate-in-playlist rule; `PlaylistRouteView` lower-cases IDs and scans `library.playlists()` while `PersonalStore` already has a lookup; the normalization setting has two owners (**verified**: `@AppStorage` in `SettingsView:245` and `UserDefaults` in `PlaybackFactory:175`) while `AppPreferences` persists everything else; `SongListView` is a small state machine with an `.id(listOrder)` scroll-reset hack that `PagedList.reload(order:)` would absorb. | Rules testable without a view | `A/Views/Playlists/PlaylistViews.swift:10,27,563-571,614-619`, `A/Views/Downloads/DownloadsView.swift:13-15,234`, `A/Views/Player/PlayerViews.swift:461`, `A/Views/SettingsView.swift:245-253`, `A/Views/LibraryView.swift:305-359`. UI tests: Songs order (`songSortMenu`, "Length", "Descending"). |
| 2.6 | **Event-log I/O off the main actor.** `PlaybackEventLog.record` does createDirectory / attributes / FileHandle open-seek-write synchronously; the coordinator calls it on the main actor on every load, seek, state change and failure, and the proxy deliberately hops to main to call it although the struct is `Sendable`. | No file I/O on main per event | `C/Playback/PlaybackEventLog.swift:34-50`; callers `PlaybackCoordinator.swift:378,617,698,796,823,876`, `StreamProxy.swift:277`. Tests: `PlaybackEventLogTests`. |
| 2.7 | **`StreamProxy.waitBriefly` spins `usleep` up to 500 ms on the main actor** (reached via `localURL` from `AVQueuePlayerEngine.makeEntry`). Documented, rare (after iOS reclaims the socket). Alternative: open against `unavailableURL` and let recovery retry. | The one blocking main-thread wait | `C/Playback/StreamProxy.swift:309-314`, `C/Playback/AVQueuePlayerEngine.swift:333`. |
| 2.8 | **One listening-history model.** `ListeningStats.from` ≡ `ListeningInsights.histories`; `SmartCachePolicy.weight(of:)` ≡ `ListeningInsights.decay`; `ListenTracker` lives under `Downloads/` but is used only by the playback coordinator. Move to `Personal/Listening.swift`. | One definition of "how much was this listened to" | `C/Downloads/SmartCache.swift:18-29,72-75,203`, `C/Personal/ListeningInsights.swift:71-84`. Tests: `ListeningInsightsTests`, `SmartCacheTests`. |

### Tier 3: hygiene (near-zero risk; mechanical)

**Dead code** (repo-wide grep; counts exclude the declaration):

- Zero references: `PlaybackCoordinator.artwork(for:size:)` (**verified**; `fetchArtwork` superseded it), `PlayerEngine.rebuild()` default implementation, `StorageUsage.artworkCache`, `LibrarySync.isRunning`, `SearchVocabulary.count`, `BaseItemDTO.unknownAlbum`, `BaseItemDTO.mediaType`, `ItemsResponseDTO.startIndex`, `NetworkLog.cancelled`, `SQLiteConnection(readOnly:)` parameter (the reader uses `PRAGMA query_only`), `LibraryItemKind: CaseIterable`, `removeUnseen(now:)` parameter, `LibrarySearchResults.init(songs:albums:artists:playlists:)` parameters, `Identified` protocol and its 5 conformances, `ArtworkSize.gridMinimum` (`A/DesignSystem/Theme.swift:30`), `DownloadManager.currentProgress`, `DownloadsModel.activeCount`, `PlaybackSnapshot.savedAt` (written, never read), `QueueItem.init(id:)` parameter, `StreamProxy` init knobs `memoryLimit:lead:trickleInterval:paceInterval:` (set by nothing), `UserItemData.playCount` and `PlaylistDTO.openAccess` (decoded, never read), `AVFoundationAudioVerifier.absoluteTolerance/relativeTolerance`, `ArtworkPalette.darkened(secondaryOpacity:)`.
- Production-dead, kept alive by tests only: `LibraryWriter.retain` (the writer's doc says it owns the only write connection, yet `DownloadDatabase` writes `retained_item` on its own connection; fix the doc or route retention through the writer), `SongOrder.by`, `Duration(jellyfinTicks:)` (and `BaseItemDTO.swift:222` inlines the division), `Redactor.redact(headers:)` / `redact(body:)`, `LibrarySyncReport.succeeded`, `LibrarySyncState.lastFullSync`, `PlaybackQueue.clear()` / `.history` / `init(tracks:)`, `PlaybackProgress.remaining`, `ADTSFrames.offset(at:in:)`, `GaplessMeter.swift` and `MP3GaplessInfo.swift` (`#if DEBUG` measurement tools used only by tests; candidates for `Tests/Support`), `StreamClient`'s 3-argument `source` requirement, `PersonalSync.isConnected`.
- Pre-release compatibility paths (no public release exists yet): `WidgetSnapshotStore.removeOldFolder` ("first Phase 08 builds"), `PlaylistEdit.removeAll`, `PlaylistConflict.sharedEntryIDs`.
- Vestigial error layer: `LibraryClientError` is thrown by nothing in production except the mock's fixture loader; `JellyfinLibraryClient` throws `ConnectionError`, so `LibrarySyncError.library(_)` only fires in tests.
- Public test hooks in production API (tests use `@testable`): `DownloadManager.idle()`, `evaluateSmartCacheNow()`, `DownloadsModel.lastReconciliation`, `WidgetSnapshotPublisher.writeCount`, `PersonalModel.editsSaved()`, `AVQueuePlayerEngine.player` / `isMuted`, `NetworkLog.observer`.

**Public surface**: 116 of 254 public package types are referenced by nothing in the app, the widget or the app tests (**verified**). Tighten to internal, except what `FinMusicTests/Benchmark/*.swift` uses without `@testable` (or add `@testable` there).

**File hygiene** (moves only, synchronized folders need no project edit):

- `C/Lyrics/Lyrics.swift` holds five types (model, `LRCParser`, `ServerLyrics`, `LyricsTimeline`, `LyricsClock`); `LyricsModel.swift` opens with the `LyricsCache` actor.
- `C/Personal/PersonalModel.swift`: `PlaylistContents`, `HomeContent`, `PlaylistActionError` → own file; playlists (`:327-522`) and Home (`:524-597`) → extension files.
- `LibraryStore` and three result types live in `C/Storage/LibraryReader.swift`; `SampleLibrarySource` in `LibraryModel.swift:422-449` belongs in `Mock/`.
- `ServerID.normalize` (`JellyfinAPI.swift:46`), `JellyfinID.isValid` (`JellyfinLibraryClient.swift:104`) and `LibraryLocation.component` (`LibraryLocation.swift:77`, called from Lyrics, Artwork, Playback and Downloads for non-library paths) are three pure ID functions in three unrelated files → one `JellyfinID` namespace.
- App: `ArtworkStore` (a 95-line cache service) sits in `DesignSystem/ArtworkViews.swift` → `A/Artwork/`; `.preview()` helpers on five package models sit in `RootView.swift:253-289` → `A/Previews/`; Settings sections are spread over `SettingsView.swift`, `DiagnosticsViews.swift`, `Servers/ServerSections.swift` and `AboutView.swift` → `A/Views/Settings/`; presentation strings for package enums are spread over 8 files (`PlayerViews:12-39,380-401`, `SearchView:279`, `LibraryView:391`, `PlaylistViews:180,438-460`, `ConnectionBanner:4-30`, `AboutView:54`, `Theme:111-159`; `RGBColor` split across `Theme:161` and `LyricsViews:318`) → one `Presentation/` folder or next to the enums.
- `WidgetPlaybackAction` (`A/Intents/TogglePlaybackIntent.swift:10-12`) mirrors `WidgetCommand` 1:1 through a switch because the intents file also compiles into the widget; moving `WidgetCommand` to `JellyfinMusicShared` removes the mapping.
- `EmptyListView` (`LibraryView:542-549`) is a one-line alias for `ContentUnavailableView(_:systemImage:)` used 8×.

**Comment noise**: 91 lines narrate history (phase numbers, "round 3", ticket IDs, dates, "the user chose"). Share per file is small (3–4 % of comments; `StreamProxy` and `AVQueuePlayerEngine` type docs carry most of it). Keep the measured numbers and the reason; strip the phase, date and user-choice clauses (they live in `docs/PROGRESS.md`). Stale comments: `C/Storage/LibraryWriter.swift:30` names a non-existent `LibraryWriter+Personal.swift` (**verified**; the code is in `Personal/PersonalStore.swift`); `C/Storage/Artwork.swift:4-5` says nothing downloads images yet; `C/Jellyfin/JellyfinAPI.swift:53` "the handful of endpoints Phase 02 uses"; `A/DesignSystem/Theme.swift:5-6, 34-35` placeholder notes.

**Naming**: `serverIdentifier:` labels with `var serverID { serverIdentifier }` shims (`StreamSource.swift:122-126`, `DownloadSource.swift:62-64`); `deleteData(serverID:)` vs `removeServer` for the same operation; `setNetwork(NetworkAccess)` vs `setNetworkAvailable(Bool)` for the same signal; one event with three names (`PersonalModel.record` → `DownloadsModel.listenRecorded` → `DownloadManager.listened`); three `now` injection signatures; three ways off the main actor (`@concurrent`, `nonisolated static async`, `Task.detached`); `DownloadDatabase.init` throws `newerVersion` for an *older* schema; the `LibraryReader+Downloads.swift` naming is not mirrored by `PersonalStore.swift` (which is writer and reader extensions plus `PendingChange`).

**Formatting duplicates**: two duration formats (`DurationLabel` uses `Duration.formatted(.time(pattern:))`, the scrubber uses `PlaybackProgress.format`, which lives in `VolumeNormalization.swift`; **deliberate, as Phase 23 found**: the list column shows minutes past an hour so it stays as wide as "00:00"); `ByteCountFormatter.string(…, .file)` 6× in the app; `Logger(subsystem: "com.AC.FinMusic"` 6×; the 44-pt hit size 15× while `Theme` owns the other spacing.

## 4. What the audit did not find

- No `TODO`/`FIXME`, no `@unchecked Sendable`, no `nonisolated(unsafe)`, no `print`, no `AnyView`, no `#available` branches in the app, no observable created inside a `body`.
- No token, header or URL logged outside the `Redactor`. Nine logger lines bypass it, none carrying a URL, header or body (`ArtworkDiskCache.swift:79` is the one worth aligning).
- No absolute path persisted; no file name built from a server string.
- Fire-and-forget `Task {}`s in the coordinator are all owned or generation-guarded.

## 5. Looks messy, is justified (leave alone)

- `StreamProxy` as a `final class` with `Mutex<State>` (URLSession-delegate and `NWConnection` callbacks are synchronous on their queues; "collect actions under the lock, run them after" is the right pattern) and its size (about 60 % is memory and pacing machinery driven by measured iPhone behaviour).
- `URLSessionDownloadTransport` as `NSObject` + `Mutex`; `DownloadDatabase` as a second write connection (gives the actor check-and-write without a suspension point).
- `LibraryWriter` upserts with long `ON CONFLICT … WHERE x IS NOT excluded.x` lists (the no-op-skip mechanism); `LibrarySchema` migrations (append-only).
- `AVQueuePlayerEngine`'s `onMain` + `MainActor.assumeIsolated` KVO pattern; `Entry` as a mutable class.
- `PlaylistEditing` / `PlaylistRebuild` length (Jellyfin 12.1 shares entry IDs across copies; pure and heavily tested).
- `LyricsModel.resolve` re-checking `generation` after every await (the project rule).
- `PlaybackSystem.swift` in the app target (AVAudioSession, remote commands, path monitor); `ReorderableRows` and the volume views as UIKit islands; the widget re-implementing small views (links only `JellyfinMusicShared`).
- The 32 `try?` in `DownloadManager` (best-effort removals that reconciliation cleans anyway); the closure hooks on `LibraryModel` and `ConnectionGated` (wired once in the app; simpler than another protocol).
- `MockLibraryClient` mirroring `JellyfinLibraryClient.fetch` so fixtures exercise real decoding.

## 6. Process note (not code)

`docs/PROGRESS.md` is 4,168 lines (596 KB) and `docs/ARCHITECTURE.md` 1,196 lines; `CLAUDE.md` asks every session to read both. Archiving the roadmap-1 and roadmap-2 phase logs (phases 01–16) into `docs/archive/` and keeping only the current roadmap in `PROGRESS.md` would cut every session's start-up read by most of that. The approval records would still exist, in the archive and in the `phase-NN-approved` tags.

## 7. Suggested sequencing

Each tier fits the project's "one increment, verify, approve" loop, and tier 0 can go first on its own:

1. Tier 0 (defects) with regression tests for 0.1 and 0.2.
2. Tier 1 (consolidation) and tier 3 (hygiene), both low risk, run with `swift test` after each file.
3. Tier 2 items one at a time, each with the named tests, since they change shape, not just placement.

Verification for every step: `swift test --package-path Packages/JellyfinMusicCore`, then `scripts/build.sh` and `scripts/test.sh` with `SIMULATOR_NAME="iPhone 18 Pro Max"` at the end of the increment (the full run takes about 30 minutes and is run once, not per file).
