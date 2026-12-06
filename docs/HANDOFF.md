# Handoff: Phase 38 — Autoplay of similar songs, `IN_PROGRESS` (mid-phase, 2026-12-03): the code is in; the iPhone list and the end gate remain

**Start here.** A session that continues this work pastes the prompt of § 5. This handoff was written on 2026-12-03 by the orchestrator (Fable 5.2) because its context had grown large, as the user's rules ask. **Phase 38 is the current phase, `IN_PROGRESS`.** Increments 1 to 5 and the first part of increment 6 are committed locally. What remains: the iPhone list, the builds, the full test run (asked first), the acceptance checks, `AWAITING_USER_VALIDATION`, the user's iPhone run and their approval. The handoff as it stood at Phase 39's approval is in Git: `git show phase-39-approved:docs/HANDOFF.md`.

## 1. The phase so far

- **What is built:** when the user's queue is about to end with Repeat off, FinMusic adds up to 10 songs that fit the last song the user chose, and goes on doing so. The picks come from the saved library (album artists, genres, decade, favourites, listens), helped by the server's Instant Mix when it answers within 3 seconds; offline only downloaded songs are added. A switch "Autoplay Similar Songs" in Settings › Playback (on by default) and an "Autoplay" section with the same switch in Up Next. The full description: `docs/ARCHITECTURE.md` › "Phase 38". The user's answers and the plan with its seventeen acceptance checks: `phases/38-autoplay.md`.
- **The user's approvals and answers in this phase, not to be asked again:**
  - The outline: **"Approve with corrections (Recommended)"** (2026-11-30). The plan: **"approve the plan"** (2026-11-30).
  - Twelve decisions, all in the phase file's "The user's answers".
  - Agents: **"Lean + Opus for the queue (Recommended)"**.
  - The server probe: **"No probe"** (2026-12-03). No request was sent to the user's server in this phase.
  - Simulator runs: each was asked and answered yes ("Yes, run them", "Yes, rerun", "Yes, run them"). **Every later run that installs or launches on the simulator is asked again.**
- **Decided by the orchestrator along the way and told to the user (the user has not objected; none was explicitly confirmed):**
  - The seven points listed in the plan ("Decided by Claude"), accepted with the plan's approval.
  - Queue: an upcoming autoplayed song that ends up before one of the user's own loses its mark; with Repeat on, every autoplayed song but the current one is removed and the current one becomes an ordinary entry.
  - Rule: a skip in the last 2 hours keeps a song out too.
  - Coordinator: a queue edit during the 5-second wait that makes a song follow plays it; Previous during the wait plays; a hanging picker can't block the next request.
  - Client: song IDs keep the server's own form.
  - Screens: Clear removes only the user's own upcoming songs and shows only when there are some; the line "Off while Repeat is on." (the orchestrator's text) shows only while the switch is on; no "Nothing else is queued." line while autoplay is on and nothing is queued.
- **Open with the user (asked, no answer yet):** whether the Up Next switch's on state should be stronger (the reviewer found it pale; `Color.white.opacity(0.4)` in `AutoplayHeader`, one number); whether anything else in the look should change (screenshots were sent: `build/phase38/shots-run1/`, `shots-run2/`).
- **Commits (all local, none pushed):** `e69bdee` (research and plan), `4279a14` (the plan's approval, the baseline), `6d9dbd7` (1, the queue), `6e65efc` (2, the rule), `879d1dd` (3, the coordinator), `8b4a935` (4, the request and the picker; autoplay live in the app), `39d7b4d` (5, the screens), `f54bbfe` (6 first part: the report script, architecture, release notes), then this handoff's commit. Who wrote and reviewed each piece, with which model, every finding and what was left: `docs/PROGRESS.md` › Phase 38.

## 2. The repository now

- **Branch `main`:** clean after this handoff's commit. Everything since `9b22005` (the local ref `origin/main`) is local. Claude has never pushed or fetched.
- **Worktrees:** the main checkout; `jellyPlayer-phase-28` (`fde5adb`); `jellyPlayer-phase-31` (`5d9231f`). Both untouched (§ 6).
- **Schema:** version 8, unchanged by this phase. `PlaybackSnapshot.currentVersion` is 1, unchanged; the saved queue has one new optional key.
- **The Test Checklist:** the list built into the Debug build is still `phase-39-run-1`. **The next step rewrites it** (§ 4).
- **New in this phase, where to look:**
  - `Playback/PlaybackQueue.swift` (autoplay marks), `Playback/Autoplay.swift`, `Playback/PlaybackCoordinator.swift` (`// MARK: - Autoplay`);
  - `Personal/AutoplayRule.swift`, `Personal/AutoplayCandidates.swift`, `Personal/AutoplayPicker.swift`, `InstantMixClient.swift`, `Jellyfin/JellyfinLibraryClient.swift` (`instantMix`);
  - `FinMusic/FinMusicApp.swift` (the picker and the preference wired), `Views/Settings/PlaybackSection.swift`, `Views/Player/PlayerViews.swift` (`UpNextView`, `AutoplayHeader`), `DesignSystem/ReorderableRows.swift` (a second group);
  - `scripts/pass_lines.py` (the "autoplay" block).
- **Not in Git, kept on purpose:** `build/phase32/` to `build/phase39/`, **`build/phase38/`** (test logs, the three UI result bundles `ui-run1` to `ui-run3`, the screenshots), `build/DeviceDD/` (**a signed iPhone build from before this phase: it has no autoplay**), `build/RendererDD/`, `build/ReleaseCheckDD/`, `diagnostics/`, `account-transition/` (leave it alone).

## 3. Tests: what ran, and on what

| Command | Result |
|---|---|
| `scripts/test-fast.sh`, the baseline before increment 1 (2026-11-30) | 1476 tests in 140 suites; 1 issue in the load-dependent `aLinkThatNeverKeepsUpStartsAtTheCapAndPlaysLongerFirst`; alone it passed |
| `scripts/test-fast.sh`, last whole run, by the author of increment 5 (2026-12-03) | **1659 tests in 147 suites**; 2 issues, both in the load-dependent `aLinkTheMarginCoversPlaysWithoutAnEarlyStall`; alone it passed |
| `/usr/bin/python3 -I scripts/test_pass_lines.py` (the orchestrator, after increment 6's first part) | 52 tests, OK |
| `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh` and `xcodebuild build-for-testing …` (increment 5) | exit 0, 0 warnings each |
| UI run 3 (`build/phase38/ui-run3.xcresult`): the two new autoplay tests | 2 passed |
| `testNowPlayingTransportRepeatAndUpNext` (UI runs 1 and 2) | passed twice |
| The full `scripts/test.sh` | **not run in this phase** |
| The signed iPhone build, the Release check | **not run in this phase** |

- **No whole package run was made after the last package change by the orchestrator** (one test deadline in `AutoplayPickerTests.swift`, increment 4) **nor after increment 6's script change;** filtered runs passed. The end gate's full run covers it.
- **The load-dependent tests** (each passes alone): the twelve of the previous handoff (`git show phase-39-approved:docs/HANDOFF.md`, § 3). In this phase `aLinkTheMarginCoversPlaysWithoutAnEarlyStall` missed in most whole runs, `aLinkThatNeverKeepsUpStartsAtTheCapAndPlaysLongerFirst`, `aSongWhoseDataIsStillArrivingIsNotEndedByTheStallWatch` and `aCutDuringPlaybackIsAWaitWhileTheFetcherRetries` once each. Run a miss alone before judging.
- **Existing UI tests with autoplay live: NOT RUN** except the one above. A reviewer read them all and judged them safe as written (none depends on playback stopping at the end of a queue or on an empty Up Next); the full `scripts/test.sh` is the first real check. The sample library's songs last about 19 seconds, so a test that leaves a short album playing now sees autoplayed songs follow.
- **Runs on this Mac:** as in the previous handoff, § 3 (wait until the 1-minute load is under 5 and the 5-minute load under 10 before a UI run; a few UI tests alone with `-only-testing:` and a new `-resultBundlePath`; `xcresulttool get test-results summary` and `export attachments`). In this phase a wait loop on `sysctl -n vm.loadavg` took about 3 to 6 minutes each time.
- **Reading an export:** `/usr/bin/python3 -I scripts/pass_lines.py diagnostics/<file>` now also prints the "autoplay" block. `--notes` only when the user asks. Never print raw lines; never repeat the iPhone's name or identifier.

## 4. What remains in Phase 38

1. **Ask the user the two open look questions** (§ 1) if they have not answered; a change of the switch's tint is one number and needs a new screenshot (a simulator run, asked first).
2. **The iPhone list.** Rewrite the JSON in `FinMusic/Views/Settings/TestChecklist/TestChecklistSteps.swift` with a new id (`phase-38-run-1`), steps numbered from 1, titles of at most 80 characters, made-up wording only, and only what needs the real iPhone. The plan's likely steps (`phases/38-autoplay.md`, "On the iPhone"):
   - a song from Search plays, similar songs follow, the join is heard without a stop;
   - an album's last song is followed by songs that fit it;
   - Up Next shows the Autoplay section; its switch removes the songs; Clear leaves them;
   - the Lock Screen's next button goes into autoplay;
   - Airplane Mode with downloads: only downloaded songs follow;
   - one run on a bad network (Network Link Conditioner): autoplay still follows;
   - a downloaded album followed by songs that are not downloaded: the join (the bug fixed in increment 3);
   - VoiceOver reads the Autoplay heading and its switch;
   - whether the picks feel fitting for the user's library (the user's judgment).
   `FinMusicTests/TestChecklistStepsTests` and the two checklist UI tests use only the list's first two steps and not its id; check they still hold. Write the same list into `docs/DEVICE_TEST_GUIDE.md`, with what the simulator already showed listed apart.
3. **Builds:** `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh`; the signed iPhone build (`xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'generic/platform=iOS' -derivedDataPath build/DeviceDD -quiet`, never `-allowProvisioningUpdates`); the Release check as in Phase 39's end gate (`docs/PROGRESS.md` › Phase 39, "The end gate": the Release app holds none of the checklist's texts).
4. **Ask the user, then run the full `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh` once** (about 30 minutes; ask whether another session uses the simulator). If its package stage misses on a load-dependent test the script stops before its app stage: run the miss alone, and ask before running the app stage by itself or repeating anything. **Expect that existing UI tests may fail because autoplay is now on by default in the mock library;** find out for each whether the test or the code is wrong before changing either, and existing identifiers, labels and launch arguments stay unchanged unless the user allows a change.
5. **Walk the seventeen acceptance checks** of the phase file one by one and record for each the test or run that shows it, or NOT VERIFIED.
6. **Update `docs/PROGRESS.md`** (the end gate, what is not verified), mark Phase 38 **`AWAITING_USER_VALIDATION`**, commit, and stop with the iPhone list for the user. The user installs with Xcode's Product › Run, answers in the app's Test Checklist and drops a Diagnostics export into `diagnostics/`.
7. **After the user's run:** read the export only with `scripts/pass_lines.py` (the checklist block and the autoplay block); fix failures in this phase; ask for the explicit approval. On approval: `APPROVED`, the tag `phase-38-approved`, the handoff for Phase 37. Do not start Phase 37.

**Not verified anywhere yet (carry into the end gate's record):** everything on the iPhone; what the user's server returns for an Instant Mix (no probe); playlist edit mode and Up Next's edit mode on screen (the playlist table's top gap was a regression fixed by reasoning from UIKit's defaults, not seen); the "Off while Repeat is on." line and the switch with the cover-colour background off; VoiceOver; the genre query's time on the iPhone for a large library.

**Scope:** only Phase 38. The engine is not changed apart from what the queue hands it. F32-1, F32-2, R36-2, R36-3 and F27-6 are recorded playback findings and not part of this phase unless the user says so. The schema stays at version 8.

**The agents:** the user's scheme for this phase: Sonnet 5.5 high for pieces, documents and reviews; Haiku 5.5 for chores and web fetches; Opus 5.5 writes and reviews only queue pieces that feed the gapless look-ahead; the orchestrator (Fable 5.2, the only Fable agent) where a brief would cost more than the change; one review per piece on its diff only, with mutation checks; fixes back to the same author, re-checked by the same reviewer; no tracked file edited by the orchestrator while a reviewer runs. In this phase the orchestrator made four small changes after a last review round that no reviewer read (listed in `docs/PROGRESS.md`); say so when it happens again.

## 5. READY-TO-PASTE NEXT-SESSION PROMPT (Phase 38, the end gate; start the session on Fable 5.2, effort High)

```
You are continuing JellyfinMusic (app name: FinMusic), a native SwiftUI iOS Jellyfin music client, in this repository. You run on Fable 5.2 at high effort and you are the orchestrator of this session and its only Fable agent: every subagent you start uses Opus 5.5, Sonnet 5.5 or Haiku 5.5, never Fable. Phases 01–20, 22–27, 29, 30, 32–36 and 39 are APPROVED and tagged. Phase 21 (CarPlay) is BLOCKED on its gate. The current phase is Phase 38 — Autoplay of similar songs when the queue ends (phases/38-autoplay.md), IN_PROGRESS: I approved its outline and its plan, the code of increments 1 to 5 and the report script are committed locally, and autoplay is live in the app. What remains is the iPhone list, the builds, the full test run, the acceptance checks, AWAITING_USER_VALIDATION, my iPhone run and my approval.

1. Read CLAUDE.md, docs/WORKFLOW.md (all of it), docs/HANDOFF.md (all of it), docs/PROGRESS.md (the header's first sentences, "Completed phases", the whole Phase 38 entry), phases/38-autoplay.md (all of it), docs/ARCHITECTURE.md › "Phase 38" and › "Phase 39", docs/research/AUTOPLAY.md, docs/DEVICE_TEST_GUIDE.md, and in the Phase 39 entry of docs/PROGRESS.md "The end gate" (for the Release check's commands). Then the code docs/HANDOFF.md § 2 names.
2. Validate the real state without changing it and tell me any difference from docs/HANDOFF.md § 2 and § 3: git status (expected: clean), git log --format='%h %s' -8 (without the email), git worktree list (the Phase 28 and Phase 31 worktrees, untouched), xcodebuild -version, that the iPhone 18 Pro Max simulator exists. Then run scripts/test-fast.sh once (expected: the script tests 52 OK, the package about 1659 tests in 147 suites; a load-dependent miss is run alone before judging).
3. Ask me the open questions of docs/HANDOFF.md § 1 (the Up Next switch's on state; anything else in the look), with options and your recommendation, unless I have answered them in this prompt. Don't ask again what § 1 lists as settled.
4. Do what docs/HANDOFF.md § 4 lists, in its order: the iPhone list in FinMusic/Views/Settings/TestChecklist/TestChecklistSteps.swift with the new id phase-38-run-1 (only steps that need the real iPhone, made-up wording, titles of at most 80 characters) and the same list in docs/DEVICE_TEST_GUIDE.md; SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh, the signed iPhone build (xcodebuild build -project FinMusic.xcodeproj -scheme FinMusic -destination 'generic/platform=iOS' -derivedDataPath build/DeviceDD -quiet, never -allowProvisioningUpdates) and the Release check; then ask me, and run the full SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh once (about 30 minutes; if its package stage misses on a load-dependent test, run the miss alone and ask me before running the app stage by itself or repeating anything). Existing UI tests may fail because autoplay is now on by default: find out whether the test or the code is wrong before changing either; existing accessibility identifiers, label texts the tests name and launch arguments stay unchanged unless I allow a change. Walk the phase file's seventeen acceptance checks one by one and record what shows each, or NOT VERIFIED.
5. Update docs/PROGRESS.md, docs/ARCHITECTURE.md, docs/DEVICE_TEST_GUIDE.md and docs/RELEASE_NOTES.md where they changed, mark Phase 38 AWAITING_USER_VALIDATION, commit locally (never push), and stop: give me the short iPhone list and what stays not verified. Automated green is not my approval, and neither is silence.
6. After my iPhone run: read my Diagnostics export only with /usr/bin/python3 -I scripts/pass_lines.py <file> (the checklist block and the autoplay block; build/phase33/tools/log_lines.py <file> <from> <to> for a window, times HH:MM:SS UTC); use --notes only when I ask for a note's text; never print raw lines and never repeat my iPhone's name or identifier. Fix what failed inside Phase 38, in small verified increments, tests first, one local commit each ending with the Co-Authored-By line of the model that wrote it and "Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>". Then ask for my explicit approval. On it: mark APPROVED, create the annotated tag phase-38-approved, write the handoff for Phase 37 with a ready-to-paste prompt. Do not start Phase 37.
7. Agents: the scheme I chose for this phase (docs/HANDOFF.md § 4, "The agents"). Tell me whenever you change something after the last review round without a re-check.
8. Engineering rules: Swift 6 language mode; @MainActor for UI models and the playback coordinator; actors only where state is owned; state re-checked after every await; no @unchecked Sendable or nonisolated(unsafe). The schema stays at version 8; a shipped migration is never edited. The engine is not changed apart from what the queue hands it; F32-1, F32-2, R36-2, R36-3 and F27-6 are not part of this phase unless I say so. Every logged URL, header or body goes through the redactor; tokens only in the Keychain and in memory; no file name from text I or the server supplied. No request to an outside service. The Test Checklist stays Debug-only.
9. Tests: filtered runs while iterating (scripts/test-fast.sh --filter …); Swift Testing traps: #expect(optionalInt64 == 5 * 4096) is false (write Int64(...)); no await, mutating call or key path inside #expect. A UI test run loads this Mac heavily: wait for a quiet Mac before one and keep them few. Ask me before every run that installs or launches on the simulator, before the full scripts/test.sh, and before repeating any long run; ask whether another session is using the simulator.
10. The iPhone: you run no command against my iPhone, ever (no devicectl, no listing, no copy, no launch). Send me simulator screenshots of every new or changed screen before any iPhone run (those of 2026-12-03 are in build/phase38/shots-run1 and shots-run2; send new ones if a screen changes). I install with Xcode's Product › Run, answer in the app's checklist and drop a Diagnostics export into diagnostics/. The iPhone's identifier is still in two older lines of docs/PROGRESS.md and, with its name, in docs/archive/: I said "Leave them", so don't ask again.
11. Rules: never touch the Phase 28 or Phase 31 worktrees or their branches, or the account-transition/ folder. Claude sends no writes to my server, and no request at all unless I allow a read-only probe, asked first (for Phase 38 I said "No probe"). Never read, print or write down my server's address. No pushing, TestFlight, App Store, analytics or uploads. Never read or print .env*, Config/Local.xcconfig, signing files, provisioning profiles, tokens, passwords, my email, or server host names and addresses. Never hand-edit project.pbxproj; any Xcode GUI step is mine, with exact instructions. Use only the iPhone 18 Pro Max simulator; never touch the iPhone 18 Pro simulator or other projects. No album, song, artist or lyric text from my library in committed files, tests or documents. Ask me questions with options instead of deciding alone, and tell me plainly what you decided yourself. When your context gets large, write the next handoff the same way and tell me.
```

## 6. The other sessions and phases

| What | Where | State (the worktrees as recorded on 2026-11-15; not touched since) |
|---|---|---|
| Phase 28, store follow-ups | worktree `jellyPlayer-phase-28`, branch `phase-28-store-followups`, tip `fde5adb` | Its parallel part is done. The finishing part can start when the user says so |
| Phase 31, website | worktree `jellyPlayer-phase-31`, branch `phase-31-website`, tip `5d9231f` | Done on its branch. It waits for the user's word that the main checkout is free; `PLANNED` in the shared documents |
| A later playback phase | not planned, no file | R36-2, R36-3 and F27-6 are recorded for it (`phases/36-engine-only.md`), and since 2026-11-28 F32-1 and F32-2 (`phases/32-feature-requests.md` › "iPhone run 1"; the user: "Record both for later") |
| Phase 37, adding and editing servers | `phases/37-servers.md` | A short file, not reviewed. After Phase 38 (current, `IN_PROGRESS`) |

- **Never touch those worktrees or branches.** Their merges into `main` are asked first, each by its own session.
- **Before any run that installs or launches on the iPhone 18 Pro Max simulator,** ask the user whether another session is using it.

## 7. Environment and rules that stay in force

- **Device:** iPhone 15 Pro, iOS 18.5, installed from Xcode with a free personal team (7 days). **The server moved on 2026-11-27:** since then the playback log shows the address word `tailscale` on Wi-Fi at home too. `.env.test` may still hold the old address; the user updates it before any live test.
- **Mac:**
  - Xcode 27.1 (27A9275), with iOS 27 simulators and no iOS 18.x runtime.
  - It is often loaded by other projects: wait before simulator runs and before timing anything.
- **Simulator:** only `SIMULATOR_NAME="iPhone 18 Pro Max"`. Never touch the iPhone 18 Pro simulator, "FinMusic Shots", other simulators or other projects' processes.
- **Process:**
  - One phase at a time, with explicit approval. **Ask the user instead of deciding alone.**
  - Schema changes are append-only migrations (the schema is at version 8; the next is version 9).
  - Simulator screenshots go to the user before any iPhone run; an iPhone list holds only what needs the real iPhone, and is also built into the Test Checklist with a new id.
  - Approval records and old evidence are never rewritten. `docs/archive/` and `AGENTS.md` are never edited.
- **Server and outside contact:**
  - Claude sends no writes to the user's server; live probes are read-only and opt-in.
  - No pushing, TestFlight, App Store, analytics or uploads. No CarPlay checks.
- **The iPhone (the user, 2026-11-28: "I dont want you probing my phone"):** Claude runs no command against it: no `devicectl` install, launch, listing or file copy, not even read-only or asked first. The user installs with Product › Run and shares a Diagnostics export from the app.
- **Private data:**
  - Never read or print `.env*`, `Config/Local.xcconfig`, signing files, tokens, passwords, the user's email or server host names and addresses. `git log` and `git show` print the author's email: use `--format` without it.
  - No album, song, artist or lyric text from the user's library in committed documents, tests or screenshots.
  - Nothing about the user, their server or their library goes into a web search or any other outside request.
- **Project files:** never hand-edit `project.pbxproj`. Xcode GUI, signing and capability steps are the user's.

## 8. READY-TO-PASTE NEXT-SESSION PROMPT B (Phase 21 — CarPlay, only when its gate is met)

Phase 21 is `BLOCKED` since 2026-11-04. Its gate needs:
- a paid Apple Developer Program membership with FinMusic's targets signed by that team;
- Apple's grant of `com.apple.developer.carplay-audio` for FinMusic's App ID;
- the CarPlay capability added in Xcode.

The prompt is unchanged from the previous handoff except for the list of approved phases:

```
You are continuing JellyfinMusic (app name: FinMusic), a native SwiftUI iOS Jellyfin music client, in this repository. Phases 01–20, 22–27, 29, 30, 32–36 and 39 are APPROVED and tagged; Phase 38 (autoplay of similar songs, IN_PROGRESS since 2026-11-30) and the rest of Phase 28 are under way or planned, and more of them may be approved by now (docs/PROGRESS.md says which). Phase 24 moved the logs of phases 01–16 into docs/archive/; never edit those files. AGENTS.md is my own file (tracked): never edit it. I want to take up Phase 21 — CarPlay now, BLOCKED since 2026-11-04 on its gate; I believe the gate is now met.

1. Read CLAUDE.md, docs/WORKFLOW.md, docs/HANDOFF.md, docs/PROGRESS.md (header, the Phase 21 entry, "Known risks"), docs/ROADMAP.md, phases/21-carplay.md, docs/research/CARPLAY.md (§ 7.2, § 8, § 9, § 10) and docs/ARCHITECTURE.md (the app session, playback, widgets). If another phase is IN_PROGRESS or AWAITING_USER_VALIDATION, tell me and ask whether to finish it first: only one phase may be current.
2. Check the gate first: ask me whether I have a paid Apple Developer Program membership with FinMusic signed by that team, and whether Apple has granted the CarPlay Audio entitlement for FinMusic's App ID; check with grep whether FinMusic/FinMusic.entitlements contains com.apple.developer.carplay-audio. Never read provisioning profiles or other signing files. If any item is missing, keep Phase 21 BLOCKED in docs/PROGRESS.md with the missing item and the evidence, tell me what I need to do, and stop.
3. Only if the gate is met: validate the real state without changing it and report any difference from docs/HANDOFF.md; ask before the full scripts/test.sh baseline; use only SIMULATOR_NAME="iPhone 18 Pro Max".
4. Before any code, ask me with options: the list orders and section titles for Recents, Playlists, Albums and Downloads; the error and offline alert wording; whether Artists appears anywhere; and the SwiftUI App + CarPlay scene setup (verify the APIs in Apple's documentation first).
5. Implement only Phase 21, in small verified increments, with Swift 6 rules; never hand-edit project.pbxproj; any Xcode GUI, scene-manifest, capability or signing step is mine, with exact instructions.
6. Run the phase file's acceptance checks, update the documents, mark Phase 21 AWAITING_USER_VALIDATION, give me numbered car or CarPlay Simulator checks, and stop for my approval. Don't start the next phase.
7. Rules: Claude sends no writes to my server; live probes are read-only and opt-in. No pushing, TestFlight, App Store, analytics or uploads. Never read or print .env*, Config/Local.xcconfig, signing files, tokens, passwords, my email, or server host names/IPs. Never run a command against my iPhone (no devicectl); I install with Xcode's Product › Run. Ask me questions instead of deciding alone.
```
