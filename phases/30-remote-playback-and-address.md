# Phase 30 — Remote playback failures and the server address choice

## Goal
Find and fix why playback over cellular through the tailnet stops for good after two skips or a seek, until the app is restarted. Decide with the user what the app should do about the address it connects through (it shows the home network while the tailnet is on, and offers no manual choice), and build that.

## Origin and decisions already made
- Both come from the user's iPhone (iPhone 15 Pro, iOS 18.5), reported on 2026-11-10 during Phase 29:
  - **R29-A:** "when im connected to my tailnet but on the home network it shows in the app that im connected via the home network rather than tailscale and I dont have an option to even manually pick either."
  - **R29-B:** "when on data and connected via my tailnet when playing an album on shuffle, then skipping twice the next song wont play and it seems to disconnect and wont play any other songs until i restart the app. It also happened when i seeked in a currently playing song it would disconnect and say Reconnecting... then go through all 5 attempts and not work until restarted."
- Asked where they go, the user chose **"New Phase 30, after 29 (Recommended)"** (2026-11-10): after Phase 29, before the device checks (Phase 27), so that round covers the fixes.
- This phase file was written by Claude on 2026-11-11 at Phase 29's approval. **Reviewed by the user on 2026-11-11** at the start of the phase: after a summary of its goal, scope, rules, acceptance and out-of-scope list and four proposed corrections (A: "State of the code" brought up to date; B: a second evidence round before `BLOCKED`; C: decision 1 made exact; D: where the address choice is stored and applies), the user replied **"Approve with fixes A–D (Recommended)"**. They are applied below.

## State of the code (read 2026-11-11, not investigated further; re-check at the start)
- **R29-A is what the code does on purpose.** `ServerAccounts.resolveAlias` (`Accounts/ServerAccounts.swift`) probes every address of the server at once and takes the most preferred route that answers within 1.5 s of the first: local network, then Tailscale, then internet (`NetworkRoute`). It was built in Phase 05 round 1 so that at home the two addresses stop alternating. Settings › "Connected Via" shows the address in use. There is no setting to prefer or fix an address. A network change runs the choice again (`AccountsModel.networkChanged()`).
- **R29-B: cause unknown. Nothing below is a finding.** What is involved when a song is skipped to or seeked on cellular:
  - On an expensive network the stream quality is AAC 128 kbps: every song is a transcode (`stream.aac`, ADTS), opened through `StreamProxy` on 127.0.0.1 with a new `playSessionId`. A transcode can't be seeked in place: a seek reopens it at `startTimeTicks`. A skip to a song outside the loaded window opens a new one too.
  - A failure goes through `PlaybackCoordinator.handleFailure` and the recovery policy ("Reconnecting… (n of 5)"), which re-verifies the server address and reopens the song. After the last attempt playback stops with a failure. The user's words say later songs fail as well until a restart, so something outlives the song: candidates to check, none confirmed, are the cached stream client and its address, the proxy's listener or its upstream connections, the server's transcodes left running by earlier opens, and the address choice itself on a tailnet-only path.
  - Open risks recorded earlier that touch the same path: a cut transcode can look like a normal end (Phase 25, NOT VERIFIED on the iPhone); the proxy's listener wait and its `, not ready` case have no test (Phase 26); a seek in a transcoded stream on a slow connection was never checked on the iPhone (Phase 19, planned for Phase 27).
- The playback log (`PlaybackEventLog`, Settings › Diagnostics export, redacted) records opens, failures with their classification, recovery decisions, proxy requests and the listener wait. No log from the failing iPhone has been seen yet.
- **Read again at the start of the phase (2026-11-11, fix A). Facts from the code, none of them a finding about the cause:**
  - **Retries:** the first retry reuses the cached stream client; the addresses are verified again only from the second retry on (`RecoveryPolicy.decide`, `reverify: attempt >= 1`).
  - **What outlives a song and is renewed only by restarting the app:** the proxy's one `URLSession` to the server (`StreamProxy.sessionBox`, never recreated; `AVQueuePlayerEngine.rebuild()` keeps the proxy), its listener, and the `AVQueuePlayer` itself (replaced only after a media-services reset). The player object wasn't among the candidates above.
  - **Two separate sessions:** address checks and `/Users/Me` go through the accounts transport, streams through the proxy's session. An address check can pass while every stream fails.
  - **A seek in a transcode** (`seek` → `reopenCurrent`) opens the song again with the cached client. It doesn't change `generation`, reset `attempt`, or cancel a stall watch that is already running.
  - **On cellular** every `ServerAccounts.connect` (a reverified retry, `networkChanged()`) waits the whole `aliasPreferenceGrace` (1.5 s) for the home address before it takes the tailnet one.
  - **Gaps in the playback log:** it never says which kind of address a stream client uses (`NetworkRoute`), nor the outcome of an address re-check. A listener restart is only an `os.Logger` notice: the export's app-log section has it for the current run only. The playback log's files survive a restart.
  - **R29-A:** the choice is made in one place, `ServerAccounts.resolveAlias`, which `connect` (library, playback's re-checks through `PlaybackSourceProvider`), `signIn(serverID:)` and `signOut` use; downloads and personal changes use the current connection. `ServerProfile` is saved in `servers.json`, not in the library database.

## Decisions asked at the start (with options)
1. **The evidence for R29-B.** The user reproduces it once more and exports Diagnostics right after it fails, before restarting the app (recommended); or Claude first tries to reproduce it on the Mac with a slow or cut connection. Claude reads only the redacted export, never host names or tokens.
   - **Exactly (fix C):** on cellular with the tailnet on, make it fail (shuffle an album and skip twice, or seek in a playing song) and let it run through its attempts. **Without closing the app:** Settings › Diagnostics, the share button at the top right, and send the file to the Mac (AirDrop, or Save to Files). Put it into `diagnostics/` at the top of this repository (gitignored; nothing in it is ever committed) and say so. Note roughly what was done and when (which of the two cases, the time of day).
   - Before restarting matters: the export's app-log section covers the current run only. The playback-log section survives a restart, so an export taken after one is still useful, as long as not much was played since.
2. **Live checks against the user's server.** Read-only probes and the gapless or live scripts (they sign in and out: POSTs to the session endpoints) over the tailnet address from the Mac: allowed for this phase or not. No writes to the library in either case.
3. **R29-A, what the user wants.** Options: a per-server choice "Automatic / this address" in Settings (the chosen address is still verified by its `ServerId` before any token is sent, and the transport rules still apply); keep the automatic choice and explain it where "Connected Via" is shown; change the automatic order (Tailscale before the local network). And what a fixed address does when it doesn't answer: fail with a clear message, or fall back to automatic.
   - **Where a choice lives and what it covers (fix D):** per server, in the saved server list (`ServerProfile` in `servers.json`; an older file without the field reads as "Automatic"), so no library migration. It applies wherever an address is picked: connecting and the library sync, playback's address re-checks during recovery, the source downloads get, sign-in again and sign-out. The options are shown as mock-ups before anything is built.
4. **Whether the two are fixed in one phase** (recommended: R29-B first, since it makes remote listening unusable; R29-A after it in the same phase) or R29-A is split off.
5. **Commits:** one per increment (recommended) or one at approval. Never pushed.
6. **Baseline:** the full `scripts/test.sh` was not run in Phase 29 (the user's choice; its last run was at the end of Phase 26). Run it before starting, after restarting only the iPhone 18 Pro Max simulator, or rely on the package suite and the targeted UI tests.

## The user's answers (2026-11-11, each asked with options)
1. **Evidence: "I reproduce and export (Recommended)".** The user makes it fail on the iPhone, exports Settings › Diagnostics before closing the app and puts the file into `diagnostics/`. No Mac reproduction first.
   - **Later the same day:** the user reported **"its not doing the disconnecting issue anymore after i reset my jellyfin server and pc so i guess i cant recreate it now."** Asked how to go on: **"Export now, then decide (Recommended)"** (an export of the log as it is now; the failures of 2026-11-10 may still be in it; if not, fix B's log lines and `BLOCKED` on evidence). Asked what the reset was: **"Restarted both"** (Jellyfin and its PC, nothing reinstalled or wiped).
2. **Live checks: "Yes, if the export points there (Recommended)".** Only when the evidence points at the server or the tailnet path, announced before each run. They include sign-in and sign-out (two POSTs to the session endpoints) and transcode GETs that start ffmpeg jobs. No library writes.
3. **The address: "Per-server choice (Recommended)"**, chosen from three text mock-ups (a per-server choice; an explanation only; a two-way order switch). The mock-up chosen: Settings › Servers › the server has "Connect Via" with Automatic and one row per address (its kind and the address); a footer says what Automatic does; Settings › Server shows the address in use and, under "Connected Via", its kind with "· chosen".
   - **When the chosen address doesn't answer: "Fall back and say so (Recommended)".** The app uses another verified address of the same server for now, says "Chosen address not reachable · connected via …", and returns to the choice when it answers again. Music keeps playing.
4. **Order: "One phase, start R29-A now (Recommended)".** Both reports stay in Phase 30. The address choice is built while the user makes the export; R29-B starts when the export is in `diagnostics/`.
5. **Commits: "One per increment (Recommended)".** Local only, never pushed.
6. **Baseline: "Package suite + build (Recommended)".** The package suite and the simulator build before any change; the one full `scripts/test.sh` at the end, asked first.

7. **How to check "Connect Via" on the simulator** (the sample library has no server): **"Test-only render (Recommended)"**. A hosted app test draws the screens over an in-test server; nothing of it ships.
8. **Tall Settings rows the render showed on iOS 27** ("Status", "Connected Via"; existing code): **"Fix both rows now (Recommended)"**.
9. **R29-B after the export** (three findings, `docs/PROGRESS.md` › Phase 30):
   - Finding 1, the proxy's listening socket dead after a suspension: **"On failure + coming forward (Recommended)"**.
   - Finding 3, a stream stopped after the server paused for 15 s: **"Fix it now (Recommended)"**.
   - Finding 2, requests the server didn't answer, cause not established: **"Logging only, mark BLOCKED (Recommended)"**. A mitigation without proof (the retry over a new connection) was offered and not chosen.

## Scope
- **R29-B:** the cause found from evidence (the iPhone's playback log, or a reproduction), written down before any fix; a failing test first that shows it (package level, with the real `StreamProxy` and a scripted upstream where the cause allows); the fix; the user's re-check on cellular over the tailnet.
  - **A second evidence round before `BLOCKED` (fix B):** if the first export doesn't settle the cause, Claude adds playback-log lines for what it can't tell apart (the kind of address as a word: local network, Tailscale or internet, never a host; the outcome of each address re-check; listener restarts), the user installs that build, reproduces once more and exports again. Log lines are not a fix and change no behaviour.
  - If the cause still isn't found, the phase records what was ruled out, keeps that logging, and says so plainly: no speculative fix.
- **R29-A:** what the user decides in decision 3, with package tests for the choice rule and UI for it in Settings.
- Swift 6 rules; `@MainActor` for the coordinator and models; actors only where state is owned; re-check after every `await`.
- **Documents:** `docs/ARCHITECTURE.md`, `docs/PROGRESS.md`, `docs/PRODUCT_REQUIREMENTS.md` (the servers paragraph, as the user decides).

## Rules for this phase
- No authenticated request to an address that didn't answer with the server's `ServerId`; no relaxed TLS or ATS exception; tokens only in the Keychain and in memory; every logged URL through the redactor.
- Claude sends no writes to the user's server; live probes only as allowed in decision 2. Never read or print host names, IPs, tokens or `.env*`.
- Playback must never skip a song to keep the music going, and the queue and position survive a failure (invariants 3 and the playback requirements).
- While iterating, run only the relevant tests. Simulator runs only with `SIMULATOR_NAME="iPhone 18 Pro Max"`; wait when other projects load the Mac. The full `scripts/test.sh` once at the end, asked first.
- Never hand-edit `project.pbxproj`.

## Acceptance and actual verification
- The cause of R29-B stated with its evidence, a test that failed before the fix and passes after it, and `swift test --package-path Packages/JellyfinMusicCore` PASS (counts recorded). Or, if not found: what was ruled out, the added logging, and `BLOCKED` on evidence for that item.
- R29-A as decided: package tests for the rule, the Settings UI checked on the iPhone 18 Pro Max simulator with the sample library where possible.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh` and the signed `generic/platform=iOS` build: PASS, no new warnings.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh`: once at the end, asked first.
- Documents updated. Then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, install over the existing build with Product › Run)
Written from the built behaviour at the end of the phase. At least:
1. On cellular with the tailnet: play an album on shuffle and skip several times in a row; every song plays.
2. On cellular with the tailnet: seek in a playing song several times; it continues from there.
3. After a real loss of connection (Airplane Mode on and off) playback recovers without restarting the app.
4. At home with the tailnet on: the address shown, and the choice, behave as decided in decision 3.
5. Leaving home (Wi-Fi off): the app moves to the tailnet address by itself, or stays on the fixed one, as decided.
6. The downloads, the queue and the history are untouched.

## Out of scope
- CarPlay (Phase 21, `BLOCKED`), search filters, StoreKit.
- Discovering server addresses automatically; any change to the Tailscale or server set-up (the user's).
- Changing streaming qualities or the transcode format, unless the cause of R29-B requires it (then asked first).
- The Phase 27 device checks themselves.
