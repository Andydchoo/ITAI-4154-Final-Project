# Phase 39 — Testing tools: the Diagnostics export over the cable, a checklist inside the app

**Status of this file:** written by Claude on 2026-11-28 at Phase 32's approval. **Reviewed by the user on 2026-11-28: "Approve with corrections"** (C1 to C6 below). **The same day the user took the export over the cable (R32-4) out of the phase;** what is built is the checklist (R32-5). "The user's review" below says what holds now; the sections after it are kept as first written, each with a note where the review changed it.

**Phase status: `APPROVED` on 2026-11-30** ("Approve Phase 39"; tag `phase-39-approved`; the record is in `docs/PROGRESS.md`). The iPhone run of seven steps came before it (the user's export of 2026-11-30: steps 1 to 6 pass, step 7, VoiceOver, skipped). Before that **`AWAITING_USER_VALIDATION`** since 2026-11-29, afternoon (`IN_PROGRESS` since 2026-11-28, evening). What was built, the runs and what is not verified are in `docs/PROGRESS.md` › Phase 39; the seven iPhone steps are in `docs/DEVICE_TEST_GUIDE.md` § 12. The current phase since 2026-11-28 (the user's order after iPhone run 1 of Phase 32: Phase 39, then Phase 38, then Phase 37).

## The user's review (2026-11-28): what holds now

- **Approved with corrections.** Asked "Do you approve phases/39-testing-tools.md with corrections C1 to C6?", the user chose **"Approve with corrections"**.
- **R32-4 is taken out.** After answering decisions 1 to 3 (all recommended, the probe included), the user wrote: **"actually lets just make the diagnostics the same way we had it before where i drop it in. I dont want you probing my phone."** So:
  - no probe was run and none will be; Claude runs no command against the iPhone;
  - no Mac copy command is built; the export is written, shown and shared exactly as before (the temporary directory, the Diagnostics screen, the share sheet), and the user drops the file into `diagnostics/`;
  - decisions 1, 2, 3, 4 and 11 fall away, and the user's answers to 1 to 3 are withdrawn;
  - decision 5 is "only when the Diagnostics screen is opened", as today (no "Save for the Mac" button);
  - decision 10: the screen's sentence stays as it is, since nothing but the share sheet moves the file (said to the user, decided by Claude as a consequence of their message).
- **Asked "should the phase still build the checklist":** **"Keep the checklist (Recommended)"**.
- **The corrections, after reading the code:**
  - C1 (the bundle identifier is set in the project file, not only in `Config/Local.xcconfig`): moot with R32-4.
  - C2 (the export's folder: `Application Support/JellyfinMusic/Diagnostics/` is the crash reports' and is deleted whole when they are turned off): moot for the export, which stays in the temporary directory. **It holds for the answers file:** a folder of its own, not the crash reports' folder, excluded from backup.
  - **C3, notes and the redactor.** `Redactor.scrub` replaces addresses, IDs, paths, tokens and the registry's personal strings (server and user names, alias hosts). It does not know song or artist names, so a note is written to the export as typed (after the scrub). The screen says so beside the note field; step titles in the committed list use made-up names only; Claude reads no note text unless the user asks.
  - **C4, the relaunch UI test.** The sample library's folders are emptied at every launch unless made with `keptAcrossLaunches: true`. The checklist's answers use a kept sample folder, emptied by the existing `-FinMusicResetPlayback`. No new launch argument.
  - C5 (the script reads a device listing itself): moot with R32-4.
  - **C6, the Release check.** "The Release build has no checklist" is checked by one Release build for the simulator, asked first, and a search of the built app for the screen's identifier.
- **Scope now:**
  - The package: a model for the checklist (steps, answers, saving, clearing) and a new export section with the answers and their times, scrubbed.
  - The app: a checklist screen in Settings › "Privacy & Diagnostics", Debug builds only, beside "Engine Proof".
  - The Mac: `scripts/pass_lines.py` reads the new section; tests in `scripts/test_pass_lines.py`. No new script.
  - The documents: `docs/DEVICE_TEST_GUIDE.md`, `docs/WORKFLOW.md`, `docs/ARCHITECTURE.md`, `docs/RELEASE_NOTES.md`.
- **Acceptance now:** as the list below, without the copy command's line; the Release check is C6's.
- **The iPhone run now:** open the checklist, answer its steps, open Diagnostics, share the file as before. Nothing with the cable.

## Goal

Make an iPhone test run shorter for the user and its results easier to read on the Mac:

- **R32-4, the export over the cable. Taken out by the user on 2026-11-28 (the review above); not built.** As first written: One command on the Mac copies the newest Diagnostics export from the plugged-in iPhone into `diagnostics/`. Today the user opens Settings › Diagnostics, taps Share, sends the file to the Mac and moves it into the folder.
- **R32-5, a checklist inside the app.** A screen in Diagnostics lists the steps of the current iPhone run. The user marks each step Pass, Fail or Skip and can add a note. The answers are written into the export with their times, so one file holds the playback log and what the user saw.

It is a small phase. Nothing in it changes playback, the library, the schema or what the app sends anywhere.

## Origin and decisions already made

- **The user's words (2026-11-28, iPhone run 1 of Phase 32, step 12):** "diagnostics shared. I would love for a way to make testing on my end more streamlined and efficient. Also for diagnostics sharing as well."
- Asked with four options (any number), the user chose all four: **"Screenshots first"**, **"Short iPhone lists"**, **"Export over the cable"**, **"Checklist inside the app"**. The first two are process rules since that day (`docs/WORKFLOW.md` › "Process changes chosen by the user on 2026-11-28"). The last two are this phase.
- Asked where they are built: **"Small phase before autoplay (Recommended)"**. So this phase runs right after Phase 32, before Phase 38 (autoplay) and Phase 37 (servers).
- Nothing else is decided. The decisions below are asked at the start, each with options.

## State of the code (read 2026-11-28)

**The export today**
- `DiagnosticsModel.makeExport(personal:)` (package `Privacy/DiagnosticsModel.swift`, `@MainActor @Observable`) builds the text off the main actor and writes it to `<tmp>/Diagnostics/FinMusic-Diagnostics-<time>.txt`. The directory is the initializer's `exportDirectory`, whose default is the app's temporary directory.
- `DiagnosticsExport` (package `Privacy/DiagnosticsExport.swift`) makes the text from three optional parts: the playback event log, the saved crash and hang reports, and the app's recent log lines. Every part goes through `Redactor.scrub` with the personal strings the app knows (`ServerRegistry.personalStrings`). `write(to:at:)` removes earlier exports in the directory and writes the new one with `AppDirectories.writeProtected` (file protection "until first user authentication").
- The export is made only when the Diagnostics screen is opened: `DiagnosticsView` (`FinMusic/Views/Settings/DiagnosticsViews.swift`) calls `makeExport` in its `.task`, shows the lines, and offers `ShareLink` (identifier `shareDiagnostics`). The screen's first line says: "This file stays on your iPhone unless you share it. Read it before you send it to anyone."
- Settings › "Privacy & Diagnostics" (`PrivacySection`, same file) has the crash-report switch, "Diagnostics" (`diagnosticsLink`) and, in Debug builds only, "Engine Proof" (`engineProofLink`).
- The headings the export writes and the tests name: `== Playback log ==`, `== Crash and hang reports (N) ==`, `== Recent app log …`.

**Reading an export on the Mac**
- `scripts/pass_lines.py` (547 lines, Python 3 standard library, run as `/usr/bin/python3 -I scripts/pass_lines.py <export> [--from …] [--to …] [--events]`) reads only the `== Playback log ==` section, up to the next `== ` heading, and prints numbers and fixed words only. Its tests are `scripts/test_pass_lines.py`.
- `build/phase33/tools/log_lines.py <file> <from> <to>` (not in Git) prints a time window the same way.
- `diagnostics/` is git-ignored and holds the user's exports, named `FinMusic-Diagnostics-<time>.txt`.

**Tests that name these and must keep working**
- Package: `DiagnosticsTests.swift`, `DiagnosticScrubTests.swift`.
- UI: `testCrashReportConsentAndDiagnosticsExport` (the identifiers `crashReportsToggle`, `crashReportCount`, `diagnosticsLink`, `shareDiagnostics`, the navigation title "Diagnostics" and the three headings above).

**The Mac side**
- Xcode 27.1 has `xcrun devicectl device copy from --device <…> --source <…> --domain-type appDataContainer --domain-identifier <bundle ID> --destination <…>` (its help was read on 2026-11-28; **it was not run against the iPhone**). Not known yet: how `--source` is written for a file inside the app's container, whether a file in the temporary directory can be read that way, and whether the iPhone must be unlocked.
- The app's bundle identifier comes from `Config/Local.xcconfig`, which Claude never reads. A script has to get it another way (decision 3).
- There is no script that talks to the iPhone today. `scripts/` holds `build.sh`, `test.sh`, `test-fast.sh`, `test-live.sh`, `benchmark.sh`, `engine-renderer.sh`, `lib.sh`, the fixture makers and `pass_lines.py` with its tests.

## Decisions asked at the start (with options; the recommendation first)

*Since the review: decisions 1, 2, 3, 4 and 11 fell away with R32-4; 5 and 10 follow from the user's message; 6, 7, 8, 9 and 12 were asked and are answered under "The user's answers".*

1. **Where the export file lives on the iPhone so the Mac can copy it.**
   - A fixed folder in the app's own data, for example `Library/Application Support/Diagnostics/` (recommended: the temporary directory can be emptied by iOS; the folder is not shown in the Files app). Only the newest export is kept, as today.
   - Stay in the temporary directory, if the probe of decision 2 shows the Mac can read it.
   - `Documents/`, also visible in the Files app if the app is ever set up for that (not recommended: it needs an Info.plist key and shows the file to other apps' pickers).
2. **A probe before any code (asked first; it touches the iPhone).** With the iPhone plugged in and unlocked, list and copy one file from the installed app's container with `devicectl`, to learn the path form and what is readable. The output is written to a file under `build/phase39/` and only its file names and sizes are read, never the device's name or identifier. Options: run the probe (recommended), or build on the documented behaviour and find out in the iPhone run.
3. **How the command knows the app and the iPhone.**
   - The bundle identifier is read from the built app's `Info.plist` under `build/DeviceDD` (recommended: no secret file is read, and the build the user installed is the one asked), or from an environment variable the user sets once.
   - The iPhone: the only connected one is used; with none or several the command stops and says so with a count, not a name (recommended). Or the user passes the device.
   - The command never prints the device's name or identifier, and `devicectl`'s own output is not shown.
4. **What the command does after the copy.**
   - Copies the newest export into `diagnostics/`, prints the file's name and size, then runs `scripts/pass_lines.py` on it (recommended: one step for the user).
   - Copies only.
5. **When the app writes the file the command copies.**
   - Whenever the Diagnostics screen is opened, as today, plus a button "Save for the Mac" on the checklist screen that writes it without opening the long text (recommended).
   - Only when the Diagnostics screen is opened.
   - Also each time the app goes to the background (not recommended: it writes a file the user didn't ask for).
6. **Where the checklist's steps come from.**
   - A file in the repository that is built into the app, for example a JSON list written with each iPhone run (recommended: every run has a fresh build anyway, and the steps are reviewed in Git like the guide).
   - Copied to the iPhone by a Mac command before the run, with no rebuild.
   - Typed into the app by the user.
7. **Which builds have the checklist.**
   - Debug builds only, beside "Engine Proof" (recommended: it is a development tool; a Release build has none of it). The export's new section appears only when there are answers.
   - Every build, behind a switch.
8. **What an answer holds and where it is kept.**
   - Pass, Fail or Skip, an optional note, the time of the answer and the step's number and short title. Kept in a small file in the app's data, cleared when a new list of steps arrives or by a "Clear Answers" button (recommended; no schema change).
   - The same in the library database (not recommended: a migration for a test tool).
9. **The note's text in the export.** The user types it, so it can hold a song or artist name.
   - It goes through the redactor like everything else and is written to the export; the Mac script prints the answers and, for the notes, only their length unless the user asks for the text with a flag (recommended: the user's rule that library text is not repeated holds by default).
   - The script prints the notes.
   - No notes at all, only Pass, Fail and Skip.
10. **The screen's sentence** "This file stays on your iPhone unless you share it." It stays true if "share" covers the cable command the user runs. Options: keep it (recommended), or reword it to name the cable copy; a reworded sentence is also checked against `website/privacy.html` and the privacy drafts.
11. **Who runs the Mac command during a test run:** the user in the Terminal (recommended, with the command in a `bash` block), or Claude after asking each time.
12. **How the phase is worked on:** the agents (the lean scheme: Sonnet 5.5 high for the pieces and the review, the orchestrator for small changes), one commit per increment, the baseline quick run, and the full `scripts/test.sh` once at the end, asked first.

## Scope

*As first written; "Scope now" in the review above is what holds (no export folder change, no button of decision 5, no `scripts/pull-diagnostics.sh`).*

- The package: where the export is written (decision 1); a model for the checklist (steps, answers, saving, clearing); a new export section with the answers and their times, scrubbed.
- The app: a checklist screen reached from Settings › "Privacy & Diagnostics" (decision 7), with large enough controls for one hand, Dynamic Type and VoiceOver labels; the button of decision 5.
- The Mac: a script `scripts/pull-diagnostics.sh` (name open) for the copy; `scripts/pass_lines.py` reads the new section and prints the answers beside the times, with tests in `scripts/test_pass_lines.py`.
- The documents: `docs/DEVICE_TEST_GUIDE.md` (how a run goes with the two tools), `docs/WORKFLOW.md` (the iPhone-run rule names them), `docs/ARCHITECTURE.md`, `docs/RELEASE_NOTES.md`.

## Rules for this phase

- Tests first, with made-up names, each failing against the unchanged code. One review of each piece on its diff, with mutation checks.
- Swift 6 language mode; `@MainActor` for UI models; no `@unchecked Sendable` or `nonisolated(unsafe)`; state re-checked after every `await`.
- **No schema change** unless the user chooses it in decision 8 (the next migration would be version 9; version 8 is shipped and never edited).
- Everything written to the export goes through the redactor. No file name is built from text the user or the server supplied: the export's name stays `FinMusic-Diagnostics-<time>.txt`, in a path relative to a known base.
- The export leaves the iPhone only by the user's act: the share sheet, or the cable command run on their Mac. Nothing is uploaded; no network request is added.
- The Mac script never prints the iPhone's name or identifier, and Claude never runs a device listing whose output it reads. *(Since the review: Claude runs no command against the iPhone at all.)*
- Existing accessibility identifiers, the texts the tests name and the launch arguments stay unchanged unless the user allows a change.
- Playback is not changed. F32-1, F32-2, R36-2, R36-3 and F27-6 are not part of this phase.
- Screenshots of the new screen go to the user before any iPhone run; the iPhone list holds only what needs the real iPhone.

## Acceptance and actual verification

- Package tests: the checklist model (answers saved, read again after a relaunch, cleared by a new list); the export with and without answers (the section absent when there are none; a note scrubbed; times in the export's format).
- `scripts/test_pass_lines.py`: the new section is read; a note's text is not printed by default (decision 9); an export without the section reads as before.
- UI tests on the sample library: the checklist screen opens, a step is marked, the answer is still there after a relaunch, and the export text shows it; the accessibility audit on the new screen. `testCrashReportConsentAndDiagnosticsExport` passes unchanged.
- The copy command: shown on the iPhone in the manual run. If a simulator form of the copy is built for an automated check, it is named as such and not counted as the iPhone's. *(Fell away with R32-4.)*
- `scripts/build.sh` and the signed iPhone build with 0 warnings; the Release build has no checklist if decision 7 says Debug only. *(Decision 7 says Debug only; the check is C6's.)*
- The full `scripts/test.sh` once at the end, asked first.
- The documents updated; then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, Product › Run; a short list, written at the end from what was built)

Expected to be about four steps: open the checklist and answer its steps (the steps are this list); tap the save button; run the Mac command with the iPhone plugged in and see the file arrive in `diagnostics/`; the same with the iPhone locked or unplugged, to see the command's message.

*Since the review: open the checklist and answer its steps; open Diagnostics and share the file as before; drop it into `diagnostics/`. No save button, no Mac command, nothing with the cable.*

## Out of scope

- Any upload or sharing service; reading the export over Wi-Fi; a Mac app.
- Automating taps on the real iPhone.
- Playback changes and the open playback findings (F32-1, F32-2, R36-2, R36-3, F27-6).
- Autoplay (Phase 38) and the server screens (Phase 37).

## API gotchas (to fill before the code that relies on each)

*Since the review: `devicectl` is not used, so its two items fall away (its help was read on 2026-11-28; nothing was run against the iPhone). The export stays in the temporary directory, as before.*

- `devicectl device copy from` and `devicectl device info files`: the path form for an app's data container, what is readable while the iPhone is locked, the exit codes with no device or several. From the probe of decision 2 and the tool's help; nothing here is verified yet.
- File protection: the export is written with "until first user authentication". Whether a copy over the cable needs the iPhone unlocked at that moment is to be seen in the probe.
- The temporary directory: iOS may empty it while the app isn't running (the reason for decision 1's recommendation).

## The user's answers

Asked on 2026-11-28, each with options, the recommendation first.

| Decision | The user's answer |
|---|---|
| The file | **"Approve with corrections"** (C1 to C6) |
| 1, where the export lives | "Own folder (Recommended)", **withdrawn** by the message below |
| 2, the probe | "Run the probe (Recommended)", **withdrawn**; it was never run |
| 3a, the bundle identifier | "From the built app (Recommended)", **withdrawn** |
| 3b, which iPhone | "The only connected one (Recommended)", **withdrawn** |
| 4, 5, 6, 7 (first asking) | Not answered: the user sent the message below instead |
| The message | **"actually lets just make the diagnostics the same way we had it before where i drop it in. I dont want you probing my phone."** |
| The scope after it | **"Keep the checklist (Recommended)"** |
| 6, where the steps come from | **"A file built into the app (Recommended)"** |
| 7, which builds | **"Debug only (Recommended)"** |
| 8, an answer and where it is kept | **"A small file (Recommended)"**: Pass, Fail or Skip, an optional note, the time, the step's number and short title; cleared by a new list of steps or by "Clear Answers"; no schema change |
| 9, the notes | **"Lengths by default (Recommended)"**: written to the export as typed; `scripts/pass_lines.py` prints a note's length, and its text only with a flag |
| 12, the agents | **"The lean scheme (Recommended)"**: Sonnet 5.5 high for the pieces, the documents and every review; Haiku 5.5 for mechanical or read-only chores; the orchestrator (Fable 5.2 high, the only Fable agent) where a brief would cost more than the change; one review per piece on its diff only, with mutation checks; fixes back to the same author, re-checked by the same reviewer; no tracked file edited by the orchestrator while a reviewer runs |

| How the built-in list is stored (asked later the same day) | **"Debug-only source file (Recommended)"**: the JSON text inside a Swift file compiled only in Debug builds, so a Release build holds neither the screen nor the step texts |

**Decided by Claude, said to the user:** decisions 5 and 10 as consequences of the message (the export is written only when the Diagnostics screen is opened; the screen's sentence stays); decisions 4 and 11 have nothing left to decide.
