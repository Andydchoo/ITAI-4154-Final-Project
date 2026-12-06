# Phase 34 — Playback engine, part 2: the new engine behind the app's player, for streamed FLAC originals

**Status of this file:** written by Claude on 2026-11-19, at Phase 33's approval ("APPROVE PHASE 33"). **Reviewed and approved by the user at the phase's start on 2026-11-19 (evening), with ten corrections** (C1 to C10, below); the start decisions and the agents were answered the same evening. The answers are under "The user's answers" at the end of this file; where they and the text above them differ, the answers hold.

## Goal
Streamed FLAC originals play through FinMusic's own engine (Phase 33's `EngineOutput`, fetcher and FLAC reader) as a second `PlayerEngine` behind the app's player, the coordinator, the queue, Now Playing and the Lock Screen. A switch in Settings turns it on; the current engine (`AVQueuePlayerEngine` with `StreamProxy`) stays the default. The user's target stays the one of Phase 33: a pick and a scrub sound within 1 to 2 s, also when the song hasn't fully arrived.

## Origin and what Phase 33 established
- The plan in three phases: `docs/research/FAST_START.md` § 10 (the user's choice of an engine of the app's own) and `docs/ROADMAP.md` (34: "the new engine as a second `PlayerEngine` for streamed FLAC originals, behind a switch in Settings; the current engine stays the default").
- **Phase 33 measured on the iPhone 15 Pro (iOS 18.5):**
  - starts: median 0.61 s at home, 0.57 s over the tailnet;
  - scrubs into parts not yet arrived: median 1.13 s at home, 2.64 s over the tailnet (missed: the server's first answer to a new request takes 1.3 to 2.1 s there);
  - scrubs into arrived parts: under 0.5 s with no request;
  - every seek on the asked sample, and joins on the next sample;
  - also: the locked screen, AirPlay and Bluetooth, headphones pulled, and a timer in two runs out of three.
  - Records: `docs/PROGRESS.md` › Phase 33, `docs/research/FAST_START.md` § 12, `docs/ARCHITECTURE.md` › Phase 33.
- **Left open by Phase 33:**
  - Run 1's timer failure: after an automatic flush while paused, the clock didn't move, cause unknown. The rebuild added for it has never run on the iPhone.
  - Not measured: the CPU share, and two songs of different sample rates in a row.
  - The tailnet scrubs.
  - The app's player still reads a whole original before it plays (the precise-duration option).

## Decisions asked at the start (with options; the recommendation first)
1. **The switch:**
   - (a) A row in Settings › Playback, "Fast Start for Originals (Beta)", off by default, taking effect at the next song.
   - (b) A row in the debug-only Diagnostics.
2. **Which songs:**
   - (a) Streamed FLAC originals on a non-metered network only. Everything else (converted songs, downloads, MP3/M4A, cellular) stays on the current engine, chosen per item.
   - (b) Every streamed original, with a fall-back to the current engine when the reader says "not FLAC".
3. **Volume Normalization:**
   - (a) Through the renderer's volume per item, from its first sample, as `PlayerItemSpec.volume` asks.
   - (b) None in this phase, the switch's footer saying so.
4. **The Lock Screen and remote commands:**
   - (a) Unchanged: the coordinator keeps owning them; the new engine only reports `PlayerEngineEvent`s.
   - (b) The engine reports more (for example its own buffering state).
5. **What the proof screen becomes:**
   - (a) It stays as a debug tool for measurements, reading the same engine.
   - (b) It is removed once the switch exists.
6. **The tailnet scrubs:**
   - (a) Recorded and left: the server's answer time is outside the engine.
   - (b) An experiment with a warm spare connection, measured on the iPhone.
7. **Run 1's timer case:**
   - (a) The engine's rebuild (`recover()`) is kept and wired to the coordinator's `rebuild()` and to a stuck clock, with a test, and checked again on the iPhone.
   - (b) Only `rebuild()`.

## Scope
1. **`OwnPlayerEngine`** (name to be agreed), in the package, conforming to `PlayerEngine`:
   - `setItems` with the next song kept (a gapless join through `EngineOutput.setNext`);
   - `removeItems`, `play`, `pause` and `seek(to:)` in seconds onto samples;
   - `setVolume(_:forItem:)`, `rebuild()`, `appBecameActive()`, `checkStreams()` and `lastDataAt` (from the fetcher);
   - the events `ready` (with the duration from STREAMINFO), `time` (about twice a second, from the output's clock), `state`, `advanced` at a join and at the end, and `failed`, with `EngineFailure` mapped to `PlaybackFailure` on purpose;
   - one `RangeFetcher` per song with the cache rules of Phase 33, its folder emptied at launch and when songs are let go, and no file name built from server text.
2. **Choosing the engine per item**, in the composition (`PlaybackFactory`): the current engine for everything the new one doesn't take. The coordinator itself is changed only where it has to know of two engines (one plays at a time; switching between songs of the two kinds).
3. **The audio session** stays `PlaybackSystem`'s. Interruptions and routes come through the coordinator as today, and the engine pauses and resumes on its commands.
4. **The switch in Settings**, with its footer, as decided at the start.
5. **Diagnostics:** the playback log lines of the new engine keep Phase 33's rules (numbers, enum words and item tags only; URLs through the redactor). A Diagnostics export says which engine played each item.

## Pass lines (on the iPhone, through the app's own player, the switch on)
| What | Pass line |
|---|---|
| Pick to first sound | 2 s or less (median of 5 at home and 5 over the tailnet) |
| Scrub into a part that hasn't arrived | 2 s or less at home (median of 5); over the tailnet recorded |
| Scrub into a part that has arrived | no request, 0.5 s or less |
| Two songs in a row | no gap (the logged join on the next sample) and the Lock Screen moves to the next song |
| Lock Screen, Control Center, headphone buttons | play, pause, next, previous and scrub work |
| Screen locked, app in the background | plays on for 10 minutes and through a song change |
| A call, an alarm or a timer | stops; plays again as the app's player does today |
| AirPlay and Bluetooth | plays through each; a scrub works there |
| Headphones pulled | pauses, no sound from the speaker |
| Switch off | the app plays exactly as before (the current engine) |

Recorded without a pass line: the CPU share next to the current engine on the same song; two songs of different sample rates in a row.

## How the work is divided (agents, as in Phase 33; models and efforts confirmed at the start)
| Work | Agent |
|---|---|
| `OwnPlayerEngine` and its tests against a fake coordinator | a general agent, Opus 5.5 (or Fable 5.2 when available), high effort |
| The per-item choice, the switch and Settings | a general agent, Sonnet 5.5, medium effort |
| Review of each piece before it is committed | a review agent that didn't write it, Opus 5.5, high effort |

## Rules for this phase
- The rules of Phase 33 stay: Swift 6; no `@unchecked Sendable` or `nonisolated(unsafe)`; state re-checked after every `await`; secrets and logging rules; no song text in committed files or log lines; generated test audio.
- `AVQueuePlayerEngine` and `StreamProxy` are not changed. With the switch off, nothing the user hears changes.
- Never hand-edit `project.pbxproj`. Never push.
- The full `scripts/test.sh` runs once at the end, after asking.

## Acceptance and actual verification
- The package and app tests are green: new tests for the engine's `PlayerEngine` behaviour (a fake renderer and loopback servers), the per-item choice and the switch.
- The simulator, signed device and Release builds have 0 warnings.
- The pass-line table is filled from the user's iPhone report and a Diagnostics export read with scripts.
- The documents are updated, then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, Product › Run)
Written from the built app at the end of the phase: the pass lines above with the switch on, then the same few checks with the switch off.

## Out of scope (Phase 35)
- Converted songs, downloads, MP3, M4A and other formats through the new engine.
- Making it the default.
- Removing the proxy or `AVQueuePlayerEngine`.
- Volume Normalization beyond the per-item volume.
- F27-1, F27-4 and F27-6, which are re-checked in Phase 35.

## The user's answers (2026-11-19, evening, at the phase's start)

Asked with options, the recommendation first; the user chose the recommended option every time.

- **The file:** to "Do you approve phases/34-engine-player.md with my ten corrections?" the user chose **"Approve with corrections (Recommended)"**. The corrections, found by reading the code at the start:
  - **C1 — Volume per item.** `AVSampleBufferAudioRenderer` has one volume for everything it plays, applied at once; it can't follow "per item from its first sample" at a gapless join. Each song's decoded samples are scaled before they are enqueued (decision 3).
  - **C2 — Knowing a song is FLAC.** `StreamSource` carries no container. An additive `container` field, filled from the track by the stream client, lets the choice route by format. Whether the network is metered comes from `PlaybackSystem.networkAccess` (the quality setting may be "original" on cellular too).
  - **C3 — Where the choice is made.** `PlaybackFactory` runs once at launch, so the per-item choice is a small routing `PlayerEngine` in the package that holds both engines and gives each item to one of them; the factory only builds it. That is what makes "at the next song" work without a relaunch.
  - **C4 — The one coordinator change.** The coordinator opens a streamed original alone and gives the next song only once no data of the current one has arrived for 1 s (`holdLookAhead` / `releaseLookAhead`). The new engine fetches the whole song in the background, so the next song would never be prepared (about 70 s for a 37 MB file at home, maybe never over the tailnet) and every song change would have a gap. A protocol property, defaulting to today's behaviour, lets an engine say it opens the next song itself; the coordinator then doesn't hold it. With a test.
  - **C5 — The audio session.** `PlaybackSystem` activates the session off the main thread and relies on Apple's player activating it when that player starts first; the renderer doesn't. The new engine's clock waits for the activation (a small, additive change in `PlaybackSystem`).
  - **C6 — Decision 7's wording.** `rebuild()` (after a media-services reset) makes a new `EngineOutput`; `recover()` is for a clock that doesn't move.
  - **C7 — A cache folder of its own,** emptied at launch: the proof empties its folder when its screen opens, which would delete a playing song's bytes.
  - **C8 — `lastDataAt`:** the fetcher's snapshot gains the time data last arrived (additive).
  - **C9 — Agents:** Fable 5.2 is limited until 2026-11-20, so the engine work goes to Opus 5.5.
  - **C10 — Documents:** `docs/ROADMAP.md`'s status paragraph had Phase 33's sentence "(the user approved its file with nine corrections …)" attached to Phase 34's status; fixed.
- **1. The switch:** **"Settings › Playback (Recommended)"**: a row "Fast Start for Originals (Beta)", off by default, taking effect at the next song, with a footer.
- **2. Which songs:** **"FLAC, unmetered only (Recommended)"**: streamed originals whose container is FLAC, on a network that isn't metered (`isExpensive || isConstrained`). Everything else (converted songs, downloads, MP3 and M4A, cellular, Personal Hotspot, Low Data Mode) stays on the current engine, chosen per song.
- **3. Volume Normalization:** **"Scale each song (Recommended)"**: each song's decoded samples are scaled before they are enqueued, exact from its first sample and at a gapless join; a change made mid-song is heard within the enqueued audio (2 s at most). Attenuation only, as today (`VolumeNormalization`).
- **4. The Lock Screen and remote commands:** **"Unchanged (Recommended)"**: the coordinator and `PlaybackSystem` keep owning them; the new engine only reports the `PlayerEngineEvent`s the current one does.
- **5. The proof screen:** **"Keep it (Recommended)"**: a Debug-only measuring tool on the same engine, with its own cache folder apart from the player's.
- **6. The tailnet scrubs:** **"Record and leave (Recommended)"**: recorded in the pass-line table with the server's first-answer time as the cause; nothing built for it.
- **7. Run 1's timer case:** **"Watchdog and rebuild (Recommended)"**: `rebuild()` after a media reset makes a new output; a watchdog calls `recover()` once when the clock hasn't moved 1 s after a start; with a test; checked again on the iPhone.
- **Agents:** **"As planned, Opus for engine (Recommended)"**:

  | Work | Agent |
  |---|---|
  | The engine's `PlayerEngine` conformance and the routing engine, with their tests | a general agent, Opus 5.5, high effort |
  | The switch and the Settings row | a general agent, Sonnet 5.5, medium effort |
  | Review of each piece before it is committed | an Opus 5.5 agent at high effort that didn't write it |

- **A failing test at the start:** the baseline `scripts/test-fast.sh` failed twice with one issue (`908 tests in 101 suites failed after 22.988 / 23.220 seconds`, `build/phase34/test-fast-00-baseline.log`, `-01-baseline.log`): `EngineOutputRecoveryTests.aRecoveryWhileASeeksStartWaitsIsThatSeeksStartOnTheNewRenderer`, `fresh.rate == 1`, an unchanged Phase 33 test; its suite alone passed 5 of 5 (`build/phase34/test-recovery-0*.log`), with the Mac's load about 4.5. To "What should I do with it?" the user chose **"Find the cause first (Recommended)"**: increment 1 finds whether the engine stalls right after a start under load or the test is too tight, and fixes the one that is wrong, before anything is built on the engine.
- **The engine's name** (2026-11-20; the scope's "name to be agreed"): to "What should the new engine's PlayerEngine type be called in the code?" the user chose **"OwnPlayerEngine (Recommended)"**.
- **The fetcher's backoff test** (2026-11-19, night): `RangeFetcherTests.theBackoffGrowsAndStartsOverOnlyAfterRealProgress` failed once in 15 repetitions under load; the user chose **"Find the cause later (Recommended)"**: a small increment of its own after the engine's player work, before the end-of-phase run.
- **A clock still stuck after the watchdog's one recovery** (2026-11-20, increment 3b): to "what should it do?" the user chose **"Fail the song (Recommended)"**: a failure (`.other`) to the coordinator, which retries or gives up as for any failed song. So the retries can't loop forever, the same item doesn't say `.playing` again until its clock has moved: the coordinator's attempts then count up to their limit.
- **An audio session that can't be activated at a start** (2026-11-20, increment 3b): the user chose **"Log and play anyway (Recommended)"**, as `PlaybackSystem` does today; the next Play asks again.
- **The switch's footer and place** (2026-11-20, increment 5): the user chose **"Full (Recommended)"**: "Plays FLAC originals through FinMusic's own player, which starts and scrubs faster. Used on Wi-Fi and wired networks only; other songs, downloads and cellular play as before. Takes effect from the next song." And **"Own section below (Recommended)"**: a second section under Volume Normalization, with its own footer.
- **iPhone run 2's bad start** (2026-11-21): to "What should I do in Phase 34?" the user chose **"Fix both, then run 3 (Recommended)"**: the next song is opened only once the current one has a safe buffer, and a reload of the same song keeps its cached bytes; then one more iPhone run.
- **The stuck-clock watchdog's limit** (2026-11-21): the clock took up to 681 ms to move after a start; the user chose **"Raise to 2 s (Recommended)"**.
- **The process** (2026-11-21, asked after iPhone run 3, when the user asked whether the process is efficient and effective): to "When should the process changes take effect?" the user chose **"WORKFLOW now, build in 35 (Recommended)"**, and to "Which of the five proposed process changes should be adopted?" **"1+3: API docs and log lines", "2: hostile tests", "4: bad-network iPhone runs"** (not "5: plan 2–3 iPhone runs"). The rules are in `docs/WORKFLOW.md` › "Process changes chosen by the user on 2026-11-21"; the slow-network harness, the scenario tests, the opt-in real-renderer suite and the export-to-table script are Phase 35's first increment. Nothing more is built in Phase 34.
