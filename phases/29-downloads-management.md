# Phase 29 — Downloads management: remove songs from Smart Cache, select several downloads to remove

## Goal
Give the user control over what is stored on the iPhone: take a song out of Smart Cache, and remove several downloads in one step instead of one at a time. Local storage only; nothing on the server changes.

## Origin and decisions already made
- The user asked for both on 2026-11-10, with the Phase 25 iPhone report: **"there's no option to remove downloaded songs from the smart cache. id also like to be able to bulk select for deletion as well."**
- Asked where they should go, the user chose **"Phase 29, after 26 (Recommended)"** (2026-11-10): a new phase, run **after Phase 26** (the structural cleanup splits `DownloadManager`, which this phase changes) **and before Phase 27** (so the iPhone round covers it). Phase 28's screenshot and listing re-check then sees the final Downloads screen.
- These are the first new features of roadmap 4 (its planning had "None in this roadmap"). The phase file was written by Claude on 2026-11-10.
- **Reviewed by the user at the start of the phase (2026-11-10):** after a summary of the goal, scope, rules, acceptance and out-of-scope list and four proposed corrections (A: this section brought up to date and decision 5's sentence corrected; B: the open point in decision 3; C: the playback line in the scope; D: decision 9), the user replied **"Approve with fixes A–D"**. The four are applied below.

## State of the code (re-checked 2026-11-10 at the start of the phase, after Phase 26)
- `FinMusic/Views/Downloads/DownloadsView.swift` (259 lines): sections Downloading, Albums, Playlists, Songs, Smart Cache, Storage. Albums and playlists have a context menu "Remove Download" with a confirmation (`removeDownloadDialog`). The Smart Cache rows are plain `PlayableTrackRow`s: no removal. No list has swipe actions, an Edit or Select button, or multi-selection. `DownloadsSnapshot.isEmpty` decides the empty state.
- **A single song's "Remove Download" doesn't ask:** the song's context menu (`SongDownloadMenuItems`, `FinMusic/Views/Downloads/DownloadControls.swift`) removes at once. It is offered only for a song downloaded on its own (its own `song` collection).
- **The Songs section lists every pinned song with a file,** also the songs that came with a downloaded album or playlist (`LibraryReader.downloadsSnapshot()`). Only a song downloaded on its own can be removed alone today.
- `DownloadsModel` (338 lines) follows the account through `AccountFollower`; `download(_:)` and `remove(_:)` take one `DownloadCollection` (album, playlist or song). `DownloadManager.remove(_:)` (`Downloads/DownloadManager.swift`, 713 lines) unpins and deletes the pinned files nothing else pins (`deletePinned`: files first, then rows). `DownloadDatabase.removeDownload` is one transaction per collection: several collections in one command need a new database method.
- Smart Cache files are in the `cache` partition. `DownloadManager.evaluateSmartCache()` plans from the listening history (`SmartCachePolicy.plan`): a cached song deleted by hand would qualify again at the next plan and be downloaded again, so removal needs a rule (decision 1). `evictCached` deletes rows first, then files, and only in the cache partition. Turning Smart Cache off keeps the cached files (product requirement).
- `scheduleSmartCache()` and the artwork pass run on `Support/CoalescingTask` (Phase 26): a request made during a re-plan or a pass causes one more, so a removal can simply ask for both.
- The library schema is at version 5 (`LibrarySchema.currentVersion`); a stored fact per removed song is migration 6.
- Playback (`Playback/PlaybackCoordinator.swift`): a queue entry with a local file that exists when its item is built plays the file; a local file that fails is retried from the server (`skipLocal`), and without a network the song waits ("Offline · not downloaded"). Read from the code; what a removal during playback really does is shown to the user before decision 6.
- `LaunchOptions` has no option that puts songs into Smart Cache for the sample library, and the sample library's download folder is emptied at every launch (decision 9).

## Decisions asked at the start (with options)
1. **What happens to a song removed from Smart Cache afterwards.** It must not come straight back. Options: it stays out until it is played again a number of times after the removal (the history before the removal no longer counts for it); it stays out for good until the user undoes that; it stays out for a fixed time. Each needs one stored fact per song (an append-only migration).
2. **"Clear Smart Cache"** (all cached songs at once) in addition to single and selected songs: yes or no, and whether cleared songs follow the rule of decision 1 or may be cached again normally.
3. **Where selection applies.** The Downloads tab's Albums, Playlists, Songs and Smart Cache sections together (one selection across sections), or per section; and whether a downloaded album's or playlist's own song list also gets it. **Also (fix B): a song in the Songs section that came with a downloaded album or playlist.** It has no download of its own to remove; options: it can't be selected alone (its album or playlist is what gets removed), or the Songs section lists only songs downloaded on their own.
4. **How selection starts and ends.** A "Select" button in the navigation bar with a bottom bar ("Remove (n)"), the system's edit mode with selection circles, or both plus swipe-to-remove on single rows. Show the options as simulator screenshots or mock-ups before building.
5. **The confirmation.** Wording, and whether it names the count and the space freed. Today the removal of an album or playlist asks once, and a single song's "Remove Download" removes at once without asking (fix A); a selection asks once for all. Whether single rows keep that.
6. **A song that is playing or queued from a removed file.** Keep playing from the stream if connected (today's behaviour for a removed download; verify and show the user first), and what the row shows offline.
7. **Commits:** one per increment (recommended) or one at approval. Never pushed.
8. **Baseline:** the full `scripts/test.sh` before starting, or rely on Phase 26's final run.
9. **How UI tests get cached songs in the sample library (fix D).** A new launch argument (the existing ones unchanged), or listens made inside the test.

## The user's answers (2026-11-10, each asked with options)
1. **"When played again (Recommended)".** Listens from before the removal no longer count for that song. It is cached again only by the normal rule from listens after the removal (2 meaningful listens in 14 days, or 1 for a favorite). No extra screen. Downloading the song by hand ends the rule for it.
2. **"Yes, same rule (Recommended)".** A "Clear Smart Cache" button in the Smart Cache section, with a confirmation; cleared songs follow the rule of decision 1.
3. **"Downloads tab, all sections (Recommended)"**: one selection across Albums, Playlists, Songs and Smart Cache; Downloading and Storage aren't selectable; nothing inside an album's or playlist's own song list. **"Not selectable alone (Recommended)"**: the Songs section stays as it is; in selection mode a song that came with an album or playlist is dimmed and can't be ticked, and a footer says to remove its album or playlist instead.
4. **"Top bar + swipe (Recommended)"** (shown as mock-ups): "Select" at the top right; while selecting, the title counts ("3 Selected"), Cancel at the top left, a red Remove at the top right; the mini-player and tab bar stay as they are; single rows can also be removed by swiping left. No Select All.
5. **"Count and space freed (Recommended)"**: "Remove 3 Downloads?" with about how much space is freed, counting only files that are really deleted; for cached songs only, "Remove 5 Songs from Smart Cache?" with "They'll be cached again only if you play them again." **Single rows: "As today (Recommended)"**: an album or playlist asks; one song (downloaded on its own, or cached) is removed at once; Clear Smart Cache always asks.
6. **"Keep today's behaviour (Recommended)"**, after being shown it: the playing song keeps playing from the removed file to its end (seeking included), a next song the player already loaded also plays from it, later queue entries are opened from the server when connected and wait as "Offline · not downloaded" offline. Measured with a scratch AVFoundation probe on macOS 27 (M4A and FLAC: the deleted file played to its end and seeked; an already queued M4A item played after its file was deleted; an item made after the delete failed with −11800) and read from `PlaybackCoordinator`; not run in the app or on the iPhone. **No playback code change**; a package test pins down that later queue entries use the server once the file is gone.
7. **"One per increment (Recommended)"**: a local commit after each verified increment. Never pushed.
8. **"Package suite only (Recommended)"**: one full package run before the first code change; the full `scripts/test.sh` once at the end, asked first. (The user's commit `9b22005` changed only documents and `AGENTS.md`, so Phase 26's final full run was on this code.)
9. **"New launch argument (Recommended)"**: a new argument that works only with the sample library and writes a few listens into its history at launch, so the real Smart Cache planner caches those songs. The existing arguments stay unchanged.

## Round 1: the user's requests after the iPhone checks (2026-11-10/11)
The user reported "All checks pass" and asked for four changes (the words are in `docs/PROGRESS.md` › Phase 29 › "Round 1"). Two of them widen this file's scope at the user's request: row sizes throughout the app, and how Smart Cache counts a listen (listed under "Out of scope" below as written before).
- **The Songs list: "Only own downloads (Recommended)"** (asked with options). It lists only songs downloaded on their own; this replaces answer 3's "Not selectable alone".
- **A downloaded playlist's row gets the download mark** (a plain fix).
- **Smart Cache counts whole listens:** where, **"Smart Cache only (Recommended)"**; how many, the user's own answer **"3 listens in 14 days"**; old listens, **"Count only new ones (Recommended)"**. A whole listen as proposed in the question: the song plays through to its end and at least 90 % of it was really heard. The favorite rule (1 listen) wasn't mentioned in the answer and is kept, now as 1 whole listen.
- **Row heights (rows with a cover are too tall; the same sizes throughout the app):** options shown as simulator screenshots (covers of 48, 44 and 40 pt). The user: **"i want them to be the same height as non cover list rows."** Covers in list rows are 40 pt; the text decides the height of every row.

## Scope
- **Package (`Packages/JellyfinMusicCore`):**
  - Remove one or more songs from the cache partition, with the rule of decision 1. The Smart Cache plan respects it; tests for the plan with a removed song, for the rule ending, and for a song that is pinned afterwards.
  - Remove several collections (albums, playlists, songs) in one command: one database transaction per command where the schema allows, one snapshot emit, one artwork pass; a failure in the middle leaves a consistent state. Songs pinned by something not selected keep their file.
  - Any schema change is an append-only migration; storage path strings stay byte-identical.
  - Swift 6 rules: the download actor owns this state; re-check after every `await`.
  - **Playback (fix C):** today's behaviour for a song playing or queued from a removed file is verified and shown to the user first (decision 6). Playback code changes only if the user's answer needs it; that change is then named here before it is made.
- **App (`FinMusic/Views/Downloads/`):** the selection and removal UI per decisions 3–5; the Smart Cache rows get removal; empty states and the Storage section update at once. New accessibility identifiers for the new controls; existing identifiers, label texts the tests name, and launch arguments unchanged.
- **Accessibility:** the selection state is spoken by VoiceOver; the controls work at the largest text size; hit targets at least the existing minimum.
- **Tests:** package tests first for each rule; UI tests on the sample library for selecting, removing and cancelling, and for removing a Smart Cache song (the sample setup needs cached songs: check what `LaunchOptions` offers before adding anything).
- **Documents:** `docs/PRODUCT_REQUIREMENTS.md` (the Downloads and Smart Cache paragraphs, as the user decided), `docs/ARCHITECTURE.md`, `docs/PROGRESS.md`.

## Rules for this phase
- Nothing is sent to the server: downloads and Smart Cache are local. No live write, no live test needed.
- No removal without the user's action; Smart Cache's automatic eviction stays as it is.
- Never delete a file that something not selected still pins; never build file names from server-provided strings.
- While iterating, run only the relevant tests. Simulator runs only with `SIMULATOR_NAME="iPhone 18 Pro Max"`; wait when other projects load the Mac. The full `scripts/test.sh` once at the end, asked first.
- Never hand-edit `project.pbxproj`.

## Acceptance and actual verification
- Package tests for every rule of decisions 1–3 and 6 PASS; `swift test --package-path Packages/JellyfinMusicCore` PASS (counts recorded).
- UI tests for the new flows PASS on the iPhone 18 Pro Max simulator; XCTest's accessibility audit on the Downloads screen in selection mode.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh` and the signed `generic/platform=iOS` build: PASS, no new warnings.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh`: once at the end, asked first.
- `docs/PRODUCT_REQUIREMENTS.md`, `docs/ARCHITECTURE.md` and `docs/PROGRESS.md` updated. Then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, install over the existing build with Product › Run)
Written from the built behaviour at the end of the phase. At least:
1. The downloads, Smart Cache, history and queue from before the update are still there.
2. Remove one song from Smart Cache: it disappears, Storage shrinks, and it doesn't come back by itself (per decision 1).
3. Select several albums, playlists and songs and remove them: one confirmation, all gone, Storage updated; a song that an unselected album still needs is still there.
4. Start a selection and cancel it: nothing is removed.
5. Remove a song that is playing from its file: playback behaves as decided (decision 6).
6. Airplane Mode: what is left plays; what was removed shows as not downloaded.
7. VoiceOver and the largest text size on the selection controls (or left to Phase 27).

## Out of scope
- Bulk download, bulk favorite, bulk playlist editing, selection in the Library lists.
- Changing how Smart Cache chooses or evicts songs beyond the rule of decision 1.
- Deleting anything on the Jellyfin server.
- Search filters, StoreKit, CarPlay (Phase 21, `BLOCKED`).
