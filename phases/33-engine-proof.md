# Phase 33 — Playback engine, part 1: proof on the iPhone

**Status of this file:** written by Claude on 2026-11-15; reviewed at the phase's start the same day and approved by the user with nine corrections and all seven recommended answers (**"Approve, all recommended"**). The corrections are worked into the text below and listed in "The user's answers".

## Goal
Show on the iPhone that FinMusic can play a streamed FLAC through a path of its own (its own range requests, its own FLAC frame reader, Apple's decoder, Apple's sample-buffer output) with a start and a scrub of 1 to 2 s and seeks that land on the asked sample, and that this output behaves in the background, over AirPlay and through an interruption. The app plays everything as before; the proof is reachable only from a screen in debug builds.

This phase answers "does it work on the iPhone, and how well". The engine the app uses comes in Phase 34.

## Origin and decisions already made
- The target, the user, 2026-11-15: "When i pick a song on Manet, it plays within the first 1-2 seconds, then when i scrub it plays within the next 1-2 seconds again from that point if the song isnt fully loaded yet. I want an experience like that where it feels good to use and im not having to wait so long ever."
- The way, the user, 2026-11-15, after the drawbacks were laid out: **"I see, lets go with building our own playback engine beside the current one."** (`docs/research/FAST_START.md` § 9 and § 10: the three answers, the proposal, the order in three phases.)
- How it is worked on, the same message: "I want for you to be the planner and orchestrator of agents to complete this. Use the optimal agents and their thinking efforts for the tasks." And: "if there is a way to speed up/optimize the speed of our current tests then we can look to do that as well".
- This replaces "Fast start, exact seek on demand" (R27-29's first form, 2026-11-15) as the plan for the playback work.
- Research this phase builds on: `docs/research/FAST_START.md` (the FLAC slice tried on the Mac, § 6), `docs/research/ENGINE_PARITY.md` (what the current engine guarantees), and the Mac proof in `build/engine-spike/` (not in Git; its results are in § "What the Mac proof showed" below).

## What the Mac proof showed
The numbers and the method are in `docs/research/FAST_START.md` § 11. On loopback with the rate limited to 24 and 3 Mbit/s: a start in 0.11 to 0.2 s, a seek to a part that hadn't arrived in 0.19 to 0.34 s, 200 seeks on the asked sample, two songs joined without a gap in the timeline. None of it was on an iPhone or a real connection. What it means for this phase:

- **Decode first, then enqueue PCM** (`AudioConverter`, the frame count per packet set to the largest block size). Giving the renderer FLAC frames as they are also worked, but can't be verified.
- **A frame counts as found only when** its header checksum, its own second checksum and the sample number of the frame after it agree.
- **The engine keeps its own account of where the enqueued audio ends** and stops the clock before it gets there; it starts again by the bytes that have arrived, not by the renderer's queue (about 1 s).
- **Its own rule for a start:** the renderer's "enough data" signal made no difference.
- **The classic renderer calls are the ones to use** with a deployment target of iOS 18.0. The newer interface exists only from iOS 27 and isn't part of this phase.
- **The renderer is not `Sendable`.** The spike kept it in a class marked `@unchecked Sendable`; this project doesn't allow that. It is owned by one actor, and everything that touches it runs there (scope point 3).
- **The first thing to learn on the iPhone** is whether `AudioConverter` decodes FLAC on iOS 18.5 at all: the first increment of the engine's own code (the order is in "The user's answers").

## Decisions asked at the start (with options)
1. **Where the proof lives in the app.** A row "Engine Proof" under Settings › Diagnostics that exists only in debug builds (recommended: the user installs debug builds with Product › Run, and it needs hands on the iPhone for the Lock Screen, AirPlay and a call), or an opt-in hosted test without a screen.
2. **Which song the proof plays.** The song that is current in the player, taken over at a tap (recommended: no picker to build, any song of the library can be tried), or a fixed list.
3. **What it shows.** Proposed: seconds to the first sound, bytes fetched until then, a scrub bar with the loaded parts marked, seconds for each scrub, the sample it resumed at, "then play the next song" for the gap, and the same numbers as lines in the playback log (numbers only), so a Diagnostics export carries them.
4. **Live checks from the Mac against the user's server.** A read-only opt-in package test that fetches ranges of one original over the configured test address (it signs in and out: two POSTs to the session endpoints; GETs otherwise), or loopback and generated files only on the Mac, with the real server reached from the iPhone alone (recommended: loopback only; the iPhone is where it has to be shown).
5. **Commits:** one per increment on `main`, local only (recommended), or one at approval.
6. **Baseline:** the package suite and both builds before any change (recommended); the full `scripts/test.sh` once at the end, asked first.
7. **Faster tests first.** Whether the test changes of § "Test speed" are this phase's first increment (recommended) or wait.

## The user's answers (2026-11-15)
The user replied **"Approve, all recommended"** to the question "Approve the Phase 33 file with the nine corrections and my recommended answers?".

| Decision | Answer |
|---|---|
| 1. Where the proof lives | A row "Engine Proof" under Settings › Diagnostics, in debug builds only |
| 2. Which song | The song that is current in the player, taken over at a tap; "then play the next song" uses the next one in the queue |
| 3. What it shows | The full proposed set, and the same numbers as number-only lines in the playback log; also the kind of network and a notice when the song isn't FLAC |
| 4. Live checks from the Mac | None. Loopback and generated files only on the Mac; the user's server is reached from the iPhone alone |
| 5. Commits | One per increment on `main`, local only, each after the review agent and the session's own test run |
| 6. Baseline | The package suite and both builds before any change (the simulator build compiles only); the full `scripts/test.sh` once at the end, asked first |
| 7. Faster tests | `scripts/test-fast.sh` now, as the first increment; the motion measurement of the UI tests waits for the full run at the end |

**The nine corrections the user approved** (each is worked into the section it belongs to):

1. The renderer is owned by one `actor`; `@MainActor` is for the proof player only (the rules said otherwise).
2. The order of the first increments: the baseline, then `scripts/test-fast.sh`, then the decoder test on the iPhone. That test uses a small generated FLAC with its frame positions listed beside it, so it doesn't wait for the FLAC reader.
3. The proof does its own session handling: `PlaybackSystem` activates the audio session only when the app's player plays and passes interruptions and a lost route only to the coordinator. The proof activates the session itself and watches both itself, without a change to `PlaybackSystem`.
4. The Lock Screen and the remote commands stay with the app's player. The Lock Screen shows the app's paused song during the proof, and the proof stops itself when the app's player starts.
5. None of the three protected files is edited: `PlaybackCoordinator.pause()` is public already, and the original's source comes from the accounts model as `PlaybackSourceProvider`. The proof takes only songs whose original is FLAC and says so otherwise.
6. `scripts/test-fast.sh` runs the package only by default (the hosted unit tests install and launch on the simulator, so they are behind a flag and asked first) and leaves out both stream proxy suites, "Stream proxy" and "Stream proxy with the engine".
7. The cache is emptied when the proof screen opens and closes, not at launch, and its file stays readable with the screen locked.
8. The pass lines say how they are measured; "at once" is 0.5 s or less; two songs of different sample rates in a row are recorded without a pass line; the proof refuses on cellular and plays without Volume Normalization.
9. The table of agents names the models.

## Scope
New code goes into the package, in a folder of its own (`Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Playback/Engine/`), and touches no existing playback file except where a point below names one.

1. **The FLAC reader** (plain values, no I/O, tested on the Mac):
   - walks the header blocks (`fLaC`, STREAMINFO, the others skipped by their lengths, a picture block of several megabytes without fetching it, an ID3v2 tag before `fLaC`);
   - finds a frame at or after a byte: sync code, header checksum, the frame's own checksum, the frame's sample number and that the next frame follows on, for fixed and varying block sizes;
   - for a time: a first byte guess from the file's length, and the next guess from the frame found, until the frame that holds the sample is known;
   - says where the audio of a sample starts and how many samples of the first frame to drop.
2. **The fetcher** (an `actor`): range requests through a `URLSession` of its own (no cache, cookies or stored credentials; redirects refused; the `Authorization` header from the `StreamSource` only), what arrived kept in a sparse cache, the current need served first, a request that is no longer wanted cancelled at once, an idle timeout of its own, statuses mapped to `PlaybackFailure` on purpose (401, 404, 5xx, transport errors).
   - **Storage:** the cache is a file with a random name in one fixed folder inside the app's temporary folder, emptied when the proof screen opens and when it closes (not at launch: no debug code in the app's start-up). The file's protection lets it be read and written with the screen locked (complete until the first unlock). No name is built from anything the server sent; nothing is kept across launches in this phase.
   - **Logging:** every logged URL through the redactor; playback-log lines with numbers and the item tag only.
3. **Decoding and output:** FLAC frames to PCM with `AudioConverter`; output through `AVSampleBufferAudioRenderer` and `AVSampleBufferRenderSynchronizer` on one timeline; fed only while the renderer asks and never more than 2 s ahead; a seek as a flush and a new start at a known sample; the clock stopped before the enqueued audio ends and started again when enough bytes have arrived; the automatic-flush notification handled by enqueueing again from the time it names.
   - The renderer and everything that touches it belong to one `actor` (its executor the serial queue the renderer calls back on, or a feed loop without the callback: decided in the code review of the first version). No `@unchecked Sendable`.
   - **How far ahead the song is fetched:** all of it, as fast as the connection gives it, once it plays (the user, 2026-11-15, about the earlier design: "make the current song just instantly start playing … while also proactively downloading the rest of the song"). The app streams originals on Wi-Fi only unless the user changes that; the proof refuses on cellular.
   - **First increment of the engine's code** (after the baseline and `scripts/test-fast.sh`): a hosted device test that decodes a generated FLAC with `AudioConverter` on the iPhone and compares the samples. The FLAC is small, made on the Mac from generated audio, and comes with a list of its frame positions and its STREAMINFO, so the test needs no FLAC reader. If iOS 18.5 has no such decoder, the phase stops and asks.
4. **The proof player** (`@MainActor`): one song and optionally the next one after it, play, pause, seek, the measurements of decision 3. It is **not** a `PlayerEngine` and is not wired to the coordinator, the queue, Now Playing or the remote commands.
   - **The song and its source:** the song that is current in the app's player. It pauses the app's player with the public `PlaybackCoordinator.pause()` and asks the accounts model (`PlaybackSourceProvider`) for the original's `StreamSource`. It takes only songs whose original is FLAC and says so otherwise. It refuses on cellular (originals stay Wi-Fi only). It plays without Volume Normalization.
   - **The audio session:** the app's session and category, but the proof activates it itself and watches interruptions and a lost output route itself (in the app target, debug-only), because `PlaybackSystem` does both only for the app's player. `PlaybackSystem` is not edited.
   - **The Lock Screen** keeps showing the app's paused song, and its controls keep belonging to the app's player. The proof stops itself when the app's player starts, so the two never sound together.
5. **The proof screen** (app target, `#if DEBUG`), as decided in 1 to 3.
6. **Tests in the package** (macOS, `swift test`): the reader against generated files (every case of point 1, with samples that say where they are); the fetcher against a loopback server made per test (ranges, a slow server, a cut, a 401, a redirect, cancelling); a seek's decoded samples against a reference decode of the whole file; two songs in a row on one timeline without a gap. No test waits in real time where the result can be read from samples or timestamps, and no suite shares state, so none needs to run one test after another.
7. **Documents:** `docs/ARCHITECTURE.md` (a "Phase 33" section: what was built, what was measured), `docs/PROGRESS.md`, `docs/research/FAST_START.md` (the iPhone's numbers), `docs/DEVICE_TEST_GUIDE.md` (how to run the proof).

## Pass lines (what "it works" means here)
Measured on the iPhone 15 Pro (iOS 18.5) with the user's own FLAC files, at home and on Wi-Fi over the tailnet, five starts and five scrubs each, every value recorded:

| What | Pass line |
|---|---|
| Pick to first sound | 2 s or less (median), for a file of any size |
| Scrub into a part that hasn't arrived, to sound | 2 s or less (median) |
| Scrub into a part that has arrived | no request, sound in 0.5 s or less |
| Where a seek lands | the asked sample: 0 samples off in the package tests; on the iPhone the logged sample equals the asked one |
| Two songs in a row | the second starts on the sample after the first's last one |
| Screen locked, app in the background | plays on for 10 minutes |
| A phone call or an alarm | stops; plays again from the proof screen afterwards |
| AirPlay and Bluetooth | plays through each; a scrub works there |
| Headphones pulled | no sound from the speaker |

**How "to sound" is measured:** the logged time from the tap (or the end of the scrub) to the moment the output's clock moves with audio enqueued, and the user's ear confirms that sound came about then.

Recorded without a pass line: the CPU share while playing (Xcode's gauge), next to the current engine's on the same song; two songs of different sample rates in a row, and what is heard at the join.

**If the output fails one of the last four lines and no narrow fix is found,** the phase stops there, records the evidence, and the user is asked whether Phase 34 takes way A instead (exact FLAC slices through the proxy to Apple's player, `docs/research/FAST_START.md` § 5), which uses this phase's reader and fetcher.

## How the work is divided
The user asked for planned, orchestrated agents. The session that runs the phase plans, writes each brief, reads every result and runs the builds and tests itself; agents never report a test as passed that the session hasn't seen.

| Work | Agent | Why |
|---|---|---|
| FLAC reader and its tests | a general agent, Opus 5.5, high effort | bit-exact logic with a written format to follow; fully testable on the Mac |
| Fetcher, sparse cache and their tests | a general agent, Fable 5.2 (the session's model), high effort | an actor with cancellation and re-checks after every `await` (Swift 6) |
| Decoder and output | a general agent, Fable 5.2, high effort | Apple APIs whose behaviour has to be checked in the SDK, not assumed |
| Proof player and screen | a general agent, Sonnet 5.5, medium effort, after the three above | small, follows existing SwiftUI patterns |
| Review of each piece before it is committed | a review agent that didn't write it: Opus 5.5, high effort; Fable 5.2 for the output's actor | a second reading for the rules: secrets, redaction, storage, concurrency |

- **Change of 2026-11-16 (the user):** the Fable 5.2 limit stopped the fetcher and decoder agents and lasts until 2026-11-20. Asked which model should do that work, the user chose **"Opus 5.5, high"**: the fetcher, the rest of the decoder and output, and the review of the output's actor go to Opus 5.5 agents at high effort (a reviewer never reviews its own piece).
- The first three write separate new files and can run at the same time; each brief names the only files it may create. One build or test run at a time: the session runs them.
- Every brief carries the project's rules, since an agent starts without this conversation: no secrets read or printed, no server writes, no simulator without the user's word, no library names in files, no hand edits to `project.pbxproj`.

## Test speed (asked for by the user on 2026-11-15)
Measured from the last full run (22.4 minutes, `build/phase27/test-full-03.log` and `build/Tests.xcresult`; the Mac was loaded):

- 1,192 of 1,342 s are the 39 UI tests: 46 app launches (about 5.5 s each) and 721 waits for the app to be idle (369 s). Fixed sleeps are about 44 s.
- The hosted unit tests take 0.2 s.
- The package suite's 77 to 102 s is one suite, "Stream proxy", whose 54 tests run one after another; the other tests finish beside it. (Counted at the phase's start: two stream proxy suites that run their tests one after another, "Stream proxy" with 52 tests and "Stream proxy with the engine" with 4.)

Proposed, in this order:

1. **`scripts/test-fast.sh`** for everyday work: the package suite without the two stream proxy suites ("Stream proxy" and "Stream proxy with the engine") unless a flag asks for them. The hosted unit tests are behind a second flag, because they install and launch on the simulator and that is asked first each time. The full `scripts/test.sh` stays as it is and stays the end-of-phase gate.
2. **The new engine's tests are written fast from the start** (scope point 6).
3. **One measurement before anything else is changed in the UI tests** (the user, 2026-11-15: it waits for the full run at the end of the phase)**:** one UI test run with and without motion (the existing `reduceMotion` preference through `-FinMusicPreferencesJSON`) on a quiet Mac, to see how much of the idle waiting is the app's animations. Only if it saves time is it applied to the tests that don't check motion.
4. **Not proposed:** making "Stream proxy" run in parallel (the proxy and most of its tests go when the new engine takes over, Phase 35); two simulator clones at once (it failed on 2026-10-21 and this Mac is shared with other projects' simulators), unless the user wants it tried.

## Rules for this phase
- The app's own playback doesn't change: `AVQueuePlayerEngine`, `StreamProxy`, `PlaybackCoordinator` and `PlaybackSystem` are not edited. (The proof pauses the player through the public `pause()`; no exception is needed.)
- Tokens only in the Keychain and in memory, only in the `Authorization` header; no relaxed TLS, no ATS exception; no request to an address that isn't the verified one of the `StreamSource`.
- Claude sends no writes to the user's server. The proof on the iPhone makes the same read-only stream requests the app makes today.
- Swift 6: `@MainActor` for the proof player, an `actor` for the fetcher and one `actor` that owns the renderer, `Sendable` values for the reader; state re-checked after every `await`; no `@unchecked Sendable`.
- Nothing audible on the Mac during tests: the output is muted there.
- While iterating, only the relevant tests. Simulator runs only with `SIMULATOR_NAME="iPhone 18 Pro Max"`, asked first; wait when other projects load the Mac.
- Never hand-edit `project.pbxproj`; a new folder inside the package needs no project change.
- No album, song, artist or lyric text in committed files; test audio is generated.

## Acceptance and actual verification
- `swift test --package-path Packages/JellyfinMusicCore` PASS, with the new suites and their counts recorded.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh` and the signed `generic/platform=iOS` build PASS, no new warnings; a Release build doesn't contain the proof screen.
- The full `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh` once at the end, asked first.
- The table of pass lines filled with the iPhone's values from the user's report and a Diagnostics export read with scripts.
- Documents updated. Then `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, Product › Run)
Written from the built screen at the end of the phase. At least: the five starts and five scrubs at home and over the tailnet; two songs in a row; ten minutes with the screen locked; a call or an alarm; AirPlay; Bluetooth; headphones pulled; then a Diagnostics export into `diagnostics/`. And that the app's ordinary playback is as before.

## Out of scope
- The `PlayerEngine` protocol, the coordinator, the queue, Now Playing, the Lock Screen's controls, a switch in Settings (Phase 34).
- Converted songs, downloads, MP3, M4A and other formats through the new path; making it the default; removing the proxy or `AVQueuePlayerEngine` (Phase 35).
- A cache of songs that outlives the app's run; Smart Cache fed from it.
- F27-2 (downloads in the background at home) and R29-B finding 2 (unanswered requests), except that the fetcher logs what it sees.
- The feature requests kept for Phase 32; CarPlay (Phase 21, `BLOCKED`); EQ and crossfade.
