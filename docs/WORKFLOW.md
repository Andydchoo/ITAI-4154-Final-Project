# Mandatory phase workflow and handoff protocol

## Source of truth and states

`docs/PROGRESS.md` is authoritative. Status is one of:

- `PLANNED` — not started.
- `IN_PROGRESS` — implementing this phase.
- `BLOCKED` — missing prerequisite or test failure requiring resolution.
- `AWAITING_USER_VALIDATION` — coding and available automated checks finished; awaiting user physical/device checks and **explicit approval**.
- `APPROVED` — the user explicitly approved this phase and approval evidence is recorded.

Only one phase may be current. Do not mark `APPROVED` from automated tests, screenshots, Claude's own judgment, or silence. Do not approve based on ambiguous phrases like 'looks good' unless context unmistakably confirms the *phase* acceptance; if ambiguous, ask once.

## Startup routine (every new Claude Code session)

1. Read `CLAUDE.md`, this file, `docs/PROGRESS.md`, `docs/ROADMAP.md`, and the current phase's instructions; use `docs/PRODUCT_REQUIREMENTS.md` and `docs/ARCHITECTURE.md` as needed.
2. Inspect repo/branch/Git status, relevant code/tests and previous evidence. Don't trust stale progress text blindly.
3. If `AWAITING_USER_VALIDATION`, **do not code next phase**. Re-present the validation checklist and ask what failed or whether the user explicitly approves. Fix current-phase defects if needed.
4. If `APPROVED`, inspect the next phase and `docs/HANDOFF.md`, then propose the next-session prompt without starting that phase unless the user explicitly requests to start it in this session.
5. If `IN_PROGRESS`/`PLANNED`, work on current phase only. If `BLOCKED`, first address blocker or provide concrete guidance.

## Implementation and verification loop

- Before edits: explain phase goal, assumptions, acceptance criteria, and likely iPhone manual checks.
- Work in small increments, run real simulator builds and targeted tests, keep change scope narrow.
- Record exact build/test commands, dates/outputs/exit codes and any environment limitations. Avoid unverifiable 'all tests pass' claims. Mark device/server functionality `NOT VERIFIED` until actually tested.
- For live Jellyfin, prefer read-only calls and a test account for write tests; secure credentials; ask before destructive writes.
- If tests fail, diagnose and repair within scope, or record `BLOCKED` with clear reason and next action.

### Process changes chosen by the user on 2026-11-21 (Phase 34, after iPhone run 3)

Asked "When should the process changes take effect?", the user chose **"WORKFLOW now, build in 35 (Recommended)"**; asked which of five proposed changes to adopt, they chose changes 1, 2, 3 and 4. Change 5 ("plan two or three iPhone runs per phase") was not chosen. The tooling for changes 2 and 3 is built as **Phase 35's first increment**; until it exists, these rules apply as far as the existing tools allow.

1. **Read the API's documentation first.** Before building on an Apple (or other platform) API, read its documentation and its headers for gotchas (asynchronous effects, threading, documented delays, limits). List what was found in the phase file under a heading "API gotchas", with the source of each, before the code that relies on it. (Phase 34's clock defect came from a sentence in `AVSampleBufferRenderSynchronizer`'s header.)
2. **Hostile tests.** Network-dependent work is tested under bad conditions, not only on a quick loopback:
   - slow-network modes in the loopback test server (a slow first byte, a low byte rate, stalls mid-transfer, dropped connections);
   - scenario tests that check the phase's pass lines under those modes;
   - one opt-in suite that drives Apple's real renderer on the simulator (not run by `scripts/test-fast.sh`; asked before it runs, like any simulator run).
3. **Log lines and a report script with each new piece.** A new piece of playback or network code ships with the log lines needed to judge its pass lines from a Diagnostics export (numbers, enum words and item tags only), and a script that turns an export into the phase's pass-line table (prints numbers and short words only, never raw lines).
4. **iPhone runs on a bad network too.** Each phase with network pass lines asks for at least one iPhone run under a deliberately bad network (the iPhone's Settings › Developer › Network Link Conditioner, a profile the user picks), recorded beside the normal runs.

### Process changes chosen by the user on 2026-11-28 (Phase 32, after iPhone run 1)

The user: "I would love for a way to make testing on my end more streamlined and efficient. Also for diagnostics sharing as well." Asked with four options (any number), they chose all four. Two are rules from now on; two are things to build (R32-4 and R32-5 in `phases/32-feature-requests.md`). **R32-4, the export over the cable, was taken out by the user at Phase 39's review the same day** ("I dont want you probing my phone"): the user shares a Diagnostics export from the app and drops it into `diagnostics/`, and Claude runs no command against the iPhone.

1. **Screenshots first.** Before an iPhone run is asked for, the user gets simulator screenshots of every screen whose look changed (the standard text size, and the largest one where the layout differs), and approves the look from them. A simulator run is still asked first. (Run 1 of Phase 32 found buttons and tiles "way too huge" only after an install; the screenshots existed and were not shown.)
2. **Short iPhone lists.** An iPhone checklist holds only what needs the real iPhone: the user's library, their network, sound, VoiceOver, a migration on real data. Each step is one line and says what to look at; the answer is expected as "1 ok, 2 ok, 3: what you saw". What the simulator showed is listed apart as already checked, not as a step.
3. **The checklist in the app (Phase 39).** The steps of an iPhone run are also built into the Debug build as the Test Checklist (Settings › Privacy & Diagnostics). Each run has a new list id, written in `FinMusic/Views/Settings/TestChecklist/TestChecklistSteps.swift`, with made-up wording only. The answers arrive in the Diagnostics export the user shares into `diagnostics/`; `scripts/pass_lines.py` prints them as numbers, and a note's text only with `--notes`, which Claude uses only when the user asks (the redactor doesn't know song or artist names).

## Build and test commands

- Use the repo scripts once Phase 01 creates them: `scripts/build.sh`, `scripts/test.sh` (package + app tests), `scripts/test-live.sh` (opt-in live Jellyfin tests). Record the script invocation **and** the underlying `xcodebuild`/`swift` command in `docs/PROGRESS.md`.
- **Destination:** resolve it from `xcrun simctl list devices available`, and pick any installed iOS simulator runtime **≥ 18.0** (the deployment target stays iOS 18.0). Use the exact device name/OS from that output and never guess an ID. Prefer an iOS 18.x runtime when one is installed, since it matches the user's iPhone. Otherwise note that iOS 18 behavior is covered by the physical device only.
- **Output volume:** always pass `-quiet` to `xcodebuild`, or pipe through `xcbeautify` with `set -o pipefail` (without `pipefail` the pipe hides failing exit codes). Write results with `-resultBundlePath build/<name>.xcresult` and inspect failures with `xcrun xcresulttool` rather than printing raw logs.
- **Fast loop:** logic in `Packages/JellyfinMusicCore` is tested with `swift test --package-path Packages/JellyfinMusicCore` on macOS where it doesn't depend on iOS-only APIs. The full app is still built and tested on a simulator before any phase reaches `AWAITING_USER_VALIDATION`.

## Live Jellyfin test credentials

- Credentials are supplied **only** through environment variables, e.g. `JF_TEST_URL`, `JF_TEST_USER`, `JF_TEST_PASSWORD`. `xcodebuild test` forwards a variable into the simulator test runner only when it is prefixed with `TEST_RUNNER_` (e.g. `TEST_RUNNER_JF_TEST_URL`). `swift test` reads them directly. Tests read them via `ProcessInfo.processInfo.environment`.
- When a variable is missing, live tests **skip** (`XCTSkip` in XCTest, `.enabled(if:)` in Swift Testing) and are reported as skipped/NOT VERIFIED, never as passed.
- The user stores the values in the macOS Keychain or a gitignored `.env.test`, which `scripts/test-live.sh` sources. Claude never reads, prints or asks for those values. Never put credentials in a shared Xcode scheme (`xcshareddata` is committed), test fixtures, or commit messages.
- Live write tests run only against a dedicated test account after the user has authorized them.

## At automated completion — STOP for user validation

Update `docs/PROGRESS.md` to `AWAITING_USER_VALIDATION`, and respond with:

- What was implemented (brief).
- Actual build/test evidence and unverified areas.
- Numbered instructions to test on Simulator/iPhone/server, expected observations, and **specific failure cases** to try.
- Request: **'Please test these steps. Reply `APPROVE PHASE NN` if they all pass, or send failures/screenshots/logs; I will fix the same phase before advancing.'**

If phase is ready but not approved, you MAY inspect the next phase and draft possible work internally; do not present next phase as ready, do not mark approved, and do not start coding it.

## On explicit user approval — create a copy-paste handoff

1. Confirm which phase was approved and record date/confirmation (without creating fake approval evidence).
2. Mark the current phase `APPROVED` in `docs/PROGRESS.md` and advance `Current phase` to the next `PLANNED` phase. No coding of the next phase.
3. Re-read the next phase file, inspect the actual code/files and known limitations.
4. Write `docs/HANDOFF.md` using this structure:

   - Previous approved phase + user validation record.
   - Current repository state, important files/components, decisions, known limitations.
   - Actual test commands and status, remaining unverified conditions.
   - Next phase ID/file, goals, exact scope restrictions and acceptance criteria.
   - **READY-TO-PASTE NEXT-SESSION PROMPT** written in first person, starting 'You are continuing JellyfinMusic...' that tells the next Claude session which documents to read, to validate repo/test status, to implement only the next phase, to stop after testing for human approval, and to not auto-start any following phase.
5. Commit the approval updates and create an annotated tag on that commit: `git tag -a phase-NN-approved -m "Phase NN approved by user on YYYY-MM-DD: <exact approval phrase>"`. The user's explicit approval authorizes this commit and tag only. It does not authorize a push. If uncommitted work unrelated to the phase is present, ask before committing.
6. Show the ready-to-paste prompt **in your final reply**, and point to `docs/HANDOFF.md`. The user should be able to close this session, start a new one in the same repository, paste the prompt, and continue without asking another assistant.
7. If this was the last phase, write a final completion report and optional future-roadmap prompt instead of inventing another phase.

## Unexpected interruption / context exhaustion

If the session ends before testing or user approval, update `docs/PROGRESS.md` with precise partial state, unfinished changes, commands tested and next step. Never advance. At next session, read progress and resume the **same phase**.

## Git discipline

Use Git for recoverable checkpoints; show relevant diffs. Never force push, discard the user's work, or delete large datasets to clean the working tree. If user approval is needed for a commit or remote push, ask first. Do not commit secrets or generated sensitive logs.

- `.gitignore` (committed before any code) blocks `.env*`, `Config/Local.xcconfig` / `*.local.xcconfig`, signing files, `DerivedData/`, `build/`, `.build/`, `.swiftpm/`, `*.xcresult`, `xcuserdata/`, `.DS_Store` and `diagnostics/`. Check `git status` before every commit for anything that looks like a secret, log or build product.
- Non-secret build settings (deployment target, shared flags) go in a committed `Config/Shared.xcconfig`, which does `#include? "Local.xcconfig"` for per-developer values (team ID, bundle ID prefix). Don't block all `*.xcconfig`.
- `.claude/settings.json` denies Claude `Read` access to secret-bearing files. Don't weaken those rules without the user's request.
- Each approved phase gets an annotated tag `phase-NN-approved`. Roll back to a tag rather than rewriting history.
