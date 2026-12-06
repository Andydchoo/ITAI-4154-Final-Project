# FinMusic — Testing Strategy

**Written 2026-12-06, after the fact.** The project's testing rules were in [`WORKFLOW.md`](WORKFLOW.md), [`CLAUDE.md`](../CLAUDE.md) and the phase files, and they changed during the project. This document states the strategy as it stands, how it got there, and what was knowingly left untested. The author's positions come from an interview on 2026-12-06 (at the end).

---

## 1. The rule: only the iPhone counts

Asked what counted as proof that a feature works, the author answered: **only the iPhone**. Nothing counted until the author had tried it on the phone, whatever the tests said.

That is written into the workflow as a state machine. A phase whose code and automated tests are finished is `AWAITING_USER_VALIDATION`, not done. It becomes `APPROVED` only on the author's explicit phrase ("APPROVE PHASE NN") after the author's own check. The workflow says: "Do not mark `APPROVED` from automated tests, screenshots, Claude's own judgment, or silence."

The rule was earned. Code that passed every automated test failed on the device more than once: a volume bar, playback after the app had been suspended, downloads stopping in the background, a lyrics animation that ran correctly and matched nothing ([`AI_WORKFLOW_EVIDENCE.md`](AI_WORKFLOW_EVIDENCE.md), Case 3).

Automated tests still have a job: they are the AI's check on itself before it asks for the author's time, and they keep old behaviour from breaking.

## 2. The layers

| Layer | What it covers | Where it runs | How | Size |
|---|---|---|---|---|
| **Package tests** | All logic: API client, identity and transport rules, redactor, storage, sync, search, queue, Smart Shuffle, cache scoring, downloads, lyrics, the playback engine and its file readers | macOS, no simulator | `scripts/test-fast.sh` (seconds to minutes) | about 1,660 tests in 138 files |
| **App unit tests** | Code that needs the app or iOS: Keychain, backup exclusion, rendering checks, the engine on Apple's real audio renderer | iOS Simulator | `scripts/test.sh`; `scripts/engine-renderer.sh` (opt-in) | 37 tests |
| **UI tests** | Whole flows on the sample library: add a server, browse, play, search, download, settings, an accessibility audit of the main screens | iOS Simulator | `scripts/test.sh` (about 30 minutes in all) | 59 tests |
| **Live tests** | The real Jellyfin server: sign-in, session, which auth forms it accepts, stream probes. Read-only: they send nothing that changes the library | Mac against the author's server, opt-in | `scripts/test-live.sh`; skipped when credentials are absent | — |
| **Benchmarks** | Data-store candidates on 50,000 synthetic tracks | iPhone and simulator, opt-in | `scripts/benchmark.sh` | — |
| **Device checks** | Everything seen, heard or dependent on a real network | The author's iPhone 15 Pro | § 3 | [`DEVICE_TEST_GUIDE.md`](DEVICE_TEST_GUIDE.md) |

Supporting choices:

- **Realistic mocks.** A bundled sample library of fictional artists and albums, in the server's own JSON shape, decoded by the same code a live server's answers go through. Launch arguments force the empty and failure states.
- **Every outside boundary is a protocol with a test double** (server, storage, player, clock), so logic is tested without a network or a simulator.
- **Generated fixtures.** Audio test files (FLAC, MP3, MP4) are made by scripts in the repository, not taken from real music.
- **Tests that fail first.** For a fix, the test is written against the old code and must fail before the fix is made. The log records the cases where a test did not fail on the old code, so its value is known to be limited.

## 3. Testing on the iPhone

The four methods the author used:

1. **Numbered checklists.** At the end of a phase the AI gives numbered steps; the author reports pass, fail or skip for each. Phase 27 alone had 76 steps and 17 re-checks.
2. **Diagnostics exports.** After a run the author exports the app's diagnostics file (redacted on the phone) and hands it over. The AI reads what really happened: the playback event log holds numbers and state names only. From Phase 35, `scripts/pass_lines.py` turns an export into a table of the phase's pass lines (for example, seconds from tap to sound), so a run is judged by numbers, not by impression.
3. **Daily use.** FinMusic is the author's music player. Several defects were found by listening over days, not by a checklist.
4. **The in-app test checklist** (Phase 39, Debug builds only). The steps of a run are marked Pass, Fail or Skip inside the app, with a note, and the answers are written into the diagnostics export.

By the author's instruction, the AI runs no command against the physical iPhone in the later phases; exports are handed over by the author.

## 4. When something fails

The author's rule: **it depends on severity.** Anything that breaks the feature is fixed and re-checked before the phase is approved; a small or rare problem is recorded with its evidence and moved to a later phase.

In practice:

- Fixes happen in rounds inside the phase (Phase 07 had six), each with its own re-check steps.
- A problem that is moved gets an identifier (F27-2, P08-B1) and stays in "Known risks" in the progress log and in the release notes until it is closed.
- Three phases (10, 11, 12) and a fourth (27) were device-check phases: their only purpose was to run the iPhone steps that earlier phases had left open.
- Nothing is reported as passed that was not run. The allowed words are `PASS`, `FAIL`, `NOT VERIFIED` and `BLOCKED`.

## 5. How the strategy changed

| When | What happened | Change |
|---|---|---|
| Phase 09–12 | Device checks had piled up behind approvals | Dedicated device-check phases |
| Phase 18, 2026-11-02 | The AI reran the 30-minute suite three times after unrelated failures; the author asked "Are you stuck in a loop or diving too deep?" | After one flaky failure, record it and ask before rerunning |
| Phase 19, 2026-11-03 | "Do not spend too long doing unnecessary testing and running every single test. Just the ones relevant." | While fixing feedback, only the named tests for the change; the full suite once per phase |
| Phases 33–35 | The author asked whether the tests could be made faster | `scripts/test-fast.sh`: the package suite alone, for everyday work |
| Phase 34, 2026-11-21 | Several iPhone runs were needed for one engine phase | Four process changes: read an API's documentation before building on it; **hostile tests** (a loopback server with a slow first byte, a low byte rate, stalls and dropped connections); log lines and a report script shipped with each new piece; iPhone runs judged from a pass-line table |
| Later phases | The author asked to see changed screens before installing a build | Simulator screenshots of changed screens before every iPhone run |
| Phase 39 | Reporting checklist results by chat was slow and error-prone | The in-app test checklist |

## 6. Gaps accepted knowingly

All four are the author's decisions, confirmed in the interview, and each is recorded where a reader of the release notes will find it.

| Gap | Why | What covers it instead |
|---|---|---|
| **No write tests against a real server.** Playlist creation, reordering and deletion were never run against the author's Jellyfin | No separate test account existed, and the project's rule forbids changing the real library without specific approval | Mocks built from the server's source; read-only live checks of the fields involved |
| **Some bad-network cases deferred** | They need a controlled bad network; the hostile-test server covers the engine, not every case on a real cellular link | Recorded as open issues (slow starts after quick skips on cellular) |
| **Skipped checklist steps:** certain formats (Ogg), some VoiceOver labels, battery and network use | The author's choice in the phase concerned | Listed as "Not verified on the iPhone" in the release notes |
| **Fewer full test runs** | The full suite takes about 30 minutes on a Mac that is often under load | The fast suite per piece; the full suite once at the end of a phase; when it did not run on the final code, the handoff says so |

Also open: battery use was never measured against a target, and no independent tester has used the app.

## 7. Where the evidence is

| What | Where |
|---|---|
| Exact commands and results for every phase | [`PROGRESS.md`](PROGRESS.md) and [`archive/`](archive/) |
| The manual steps and the matrix of what was checked on the device, and when | [`DEVICE_TEST_GUIDE.md`](DEVICE_TEST_GUIDE.md) |
| What is verified and what is not, for a user | [`RELEASE_NOTES.md`](RELEASE_NOTES.md) |
| The test code | `Packages/JellyfinMusicCore/Tests/`, `FinMusicTests/`, `FinMusicUITests/` |
| The scripts | [`scripts/`](../scripts/) |

---

## The interview (2026-12-06)

Asked by Claude with fixed options; the author's selections are given as chosen.

| Question | Answer |
|---|---|
| What did you accept as proof that a feature works? | Only the iPhone |
| How did you test on the iPhone? | Numbered checklists; diagnostics exports; daily use; in-app test checklist |
| Which gaps in testing did you knowingly accept? | No server write tests; bad-network cases deferred; skipped checklist steps; fewer full test runs |
| When something failed on the iPhone, what was your rule? | Depends on severity |
