# What a second `PlayerEngine` must match (read from the code, 2026-11-15)

**Status:** research for the playback-engine phases (`docs/research/FAST_START.md` § 10). Read-only: nothing was changed, built or run for it. Written from an agent's reading of every file in `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Playback/`, `FinMusic/Composition/PlaybackFactory.swift`, `FinMusic/Playback/PlaybackSystem.swift`, the playback tests and `docs/ARCHITECTURE.md`. Line numbers are those of 2026-11-15 (the working tree of Phase 27, round 8); check them again before relying on one.

Short names: **Coord** = `Playback/PlaybackCoordinator.swift`, **AVQ** = `Playback/AVQueuePlayerEngine.swift`, **Proxy** = `Playback/StreamProxy.swift`, **ARCH** = `docs/ARCHITECTURE.md`.

## 1. The `PlayerEngine` contract as the coordinator uses it

The protocol is `@MainActor` (`PlayerEngine.swift:47-49`); the coordinator installs `onEvent` in its init (Coord:152).

**`PlayerItemSpec`**
- `id` names the player item and stays the same while the entry is in the window, so the engine can keep its buffer.
- `startPosition` is non-zero only for sources that seek in place (Coord:770-773). Look-ahead items start at 0 (Coord:758).
- Repeat-one queues the same entry as several items with different `id`s and the same URL (`repeatOneQueuesTheSameEntryAsSeparateItems`).

**`setItems(_:)`** (called from `openWindow` Coord:784, `dropItems` Coord:664, `tearDown` Coord:1076)
- An item already in the engine (same `id`) keeps its buffer and playhead.
- If `items[0]` is the engine's next item, the engine moves on to it without reopening and **without** `.advanced` (AVQ:206-211, 577).
- The matching prefix of look-ahead items is kept, the tail replaced (AVQ:216-226).
- `setItems([])` stops audio at once and drops everything.
- The engine's own "wants to play" survives `setItems`; it never starts audio it wasn't asked for.
- **Nothing may be emitted synchronously inside `setItems`:** `openWindow` overwrites `engineDuration` and `delivery` after the call (Coord:781-790), so a `.ready` sent inside it is lost, and a `.failed` or `.paused` would re-enter the coordinator mid-update.

**`removeItems(keepingDownloadOf:)`** (only from `dropItemsForReopen`, Coord:669-673)
- Removes everything. If the engine holds the whole song of item `id` (the next transcode, downloaded ahead) it keeps it and returns true; the coordinator puts that slot back at index 1 (Coord:752-757).
- The kept song is taken over only if the next `setItems` has the same `id` **and** `source` at index 1. Any other `setItems`, an empty one or `rebuild()` lets it go.
- Only a song that arrived whole is kept (ARCH:1180).

**`play()` / `pause()`**
- After `play()` from paused the coordinator shows "Loading…" (Coord:341) until a `.state(.playing)` arrives.
- A start seek or a held item that finishes after `pause()` must not start audio.

**`seek(to:) async -> Bool`**
- Used only for sources that seek in place (Coord:401-414). A transcode is reopened by the coordinator instead (Coord:415-418).
- Until it returns, every `.time` is dropped (`pendingSeek`, Coord:874). It must return only when later times show the new position; a seek that never returns freezes the clock.
- AVQ seeks with zero tolerance.

**`setVolume(_:forItem:)`** may arrive at any moment of loading and must hold (`aVolumeChangeHoldsAtEveryMomentOfLoading`).

**`rebuild()`**: after a media-services reset (Coord:467-472): drop everything, recreate the audio objects, keep the mute state.

**`appBecameActive()` / `checkStreams()`**: `checkStreams` is called on every `play()` (Coord:329) and every move to another song (Coord:577). In AVQ both only probe the proxy's listener.

**`lastDataAt`**: about the current item only; nil for a local file. Read by the stall watch (Coord:1039-1056) and by `releaseLookAhead` (Coord:810-832).

**Events**
- **`.advanced(to:)`**: only when the current item played to its real end and the engine is in the next one (nil: none left). Never for a move caused by `setItems`. Never for an item that didn't end by itself.
- **`.failed(id, failure)`**: for the current item the engine has already stopped and emptied itself and never moves on. For a look-ahead item the engine drops it and everything after it. Once per item.
  - `.unsupportedFormat` on an original makes the retry a transcode; `.sessionExpired` and `.noServer` give up; `.network`, `.server`, `.other` retry after 1, 2, 4, 8, 16 s (`PlaybackRecovery.swift:74-102`). A new engine can return `PlaybackFailure` values directly.
- **`.ready(id, duration:)`**: used for the current item with a finite duration; shown only for `.direct` and `.local` (Coord:160-163).
- **`.time(id, seconds)`**: seconds into the item's **stream**. Song time for direct and local (it includes `startPosition`); stream time for a transcode, where the coordinator adds `startSeconds` (Coord:875).
  - None before the start seek is applied: a time near 0 would save position 0 (Coord:877-879).
  - About twice a second. The listen tracker counts only forward steps of 3 s or less (`Personal/ListenTracker.swift:54-61`).
- **`.state(.playing)`**: every time audio starts again after a load, a reopen or a resume. It cancels the stall watch, resets the attempt count and releases the look-ahead (Coord:930-938).
- **`.state(.waiting)`**: whenever the engine wants to play and has no audio, also at the start of every open. It arms the 20 s stall watch (Coord:939-945), the reopen of a never-started song when the network returns (Coord:493-497) and the app's background task (`PlaybackSystem.swift:249-262`).
- **`.state(.paused)`**: only "the system paused it". AVQ confirms it 300 ms later and then clears its own "wants to play" (AVQ:675-720). Not for its own `pause()`, an item swap, a start seek or a brief dip of the rate.

**The fake:** `FakePlayerEngine`, `Tests/JellyfinMusicCoreTests/PlaybackCoordinatorTests.swift:5-85`.

## 2. What `AVQueuePlayerEngine` does beyond the protocol

**Removed in Phase 36, increment 6 (2026-11-27):** this section describes `AVQueuePlayerEngine`, which is deleted. The text stays as the record; § 11 says where each point stands in the own engine.

- **No skip by itself** (AVQ:575-607): a change of the current item counts as an end only if that item posted its end; otherwise it is a failure.
- **End guard** (AVQ:650-673): after a seek in a real streamed FLAC Apple's player never ended the item; an observer at the duration plus 0.15 s moves on. Cost measured: a gap of +338 to +434 ms after a seek (ARCH:300, 313).
- **Exact MP3 end** (AVQ:618-648): a downloaded MP3's end padding is cut with the packet table's frame count.
- **Asset options** (AVQ:609-616): exact timing for direct and local, none for transcodes.
- **Start position** (AVQ:485-516): no play before the item is ready and the seek to `startPosition` is done; no times meanwhile.
- **Normalization from the first sample** (AVQ:433-462): a per-item audio mix. Only attenuation: `min(1, 10^(dB/20))` (`VolumeNormalization.swift:7-27`).
- **Mute** (AVQ:123-127), kept across `rebuild`. Tests and `GaplessMeter` use it.
- **The next transcode is held** until the proxy has it whole (AVQ:235-283, 308-316), kept across a seek's reopen (`downloadToKeep`) and across a failure's reopen ("parked").
- **Event log** (set by the factory through the concrete type, `PlaybackFactory.swift:44`): numbers and item tags only.

## 3. Sources and delivery kinds (`StreamSource.swift`)

- **`.direct`**: `GET /Audio/{id}/stream?static=true`, answers 206 with ranges. Chosen for flac, mp3, m4a, m4b, mp4, mov, aac, wav, aif, aiff, caf (`StreamSource.swift:96-106`). The Content-Type can't be trusted (ARCH:255). The library by container: 872 FLAC, 18 MP3, 17 WAV, 8 Ogg, 1 MOV with AAC, 1 M4A (ARCH:247).
- **`.transcode(startSeconds:)`**: `GET /Audio/{id}/stream.aac?…&playSessionId=<new>[&startTimeTicks=…]`: progressive ADTS AAC, status 200, no length, `Range` ignored (the server answers from byte 0). A new `playSessionId` per request, or the server replays the earlier job (ARCH:263).
- **`.local`**: a verified complete download: flac, mp3, m4a, wav, aiff, caf or aac. Ogg and unknown containers are downloaded as an M4A (AAC) conversion (ARCH:394-404).
- **Who seeks:** direct and local, the engine in place; a transcode, the coordinator by reopening (`reopenCurrent(at:)`, Coord:643-649).
- **`ADTSFrames`**: an index of the ADTS frames as they arrive; today only the proxy uses it, for pacing.

## 4. The proxy: what an engine that fetches itself still has to do

**Removed in Phase 36, increment 6 (2026-11-27):** this section describes `StreamProxy`, which is deleted, and what an engine that fetches itself must do in its place. The text stays as the record; the duties in "Still needed" are now `RangeFetcher`'s and `ProgressiveFetcher`'s, and § 11 says where each stands.

**Still needed**
- The `Authorization` header on every request, never in a URL, a log, a file or a cache.
- Redirects refused (Proxy:1260-1265, 1344-1350), so the header never reaches another host.
- A session without cache, cookies or stored credentials; its own idle timeout of 30 s of server silence (Proxy:257-259, 1160-1184).
- Statuses mapped on purpose: 401 gives `.sessionExpired`, 404 and 5xx `.server`, transport errors `.network`.
- A dead address fails promptly as `.network`; choosing another address is recovery's work (Coord:712, 1004-1015).
- A transcode can't resume by range. Keep its bytes (the proxy keeps up to 64 MB) or fail so the coordinator reopens at the position; never splice in an answer that starts at 0:00 (Proxy:1351-1360).
- A cut transcode (no length) must not look like the song's end: that would be a skip.
- Only the next transcode is downloaded ahead.
- Every transfer of a removed item is cancelled at once: stale requests held the next song up by 13 to 17 s on the iPhone (ARCH:1049).
- `lastDataAt` with the meaning the coordinator expects.
- Logged URLs through the redactor; event-log lines with numbers and item tags only.
- Still open and owned by whoever fetches: requests on a reused connection that went unanswered after skips or a suspension (R29-B finding 2, ARCH:1277, 1319).

**No longer needed**
- The loopback listener, its routes, the listener check and its replacement, the one blocking wait on the main thread.
- Roles, pacing, the continuation of a stream the player asks for again, the stale-stream rule and its exception, answers kept open until the player closes them.
- With them go F27-1 (15 s to resume a converted song) and F27-4 (a resumed converted song that skipped 31 s).

## 5. The audio session and the system (owner: the app, `FinMusic/Playback/PlaybackSystem.swift`)

- Category `.playback`, policy `.longFormAudio`, set at init (`:50-59`). The session is activated off the main thread when the coordinator wants to play (`:61-83`); a comment there relies on Apple's player activating it by itself if it starts first. **An engine with its own output can start before that activation finishes: to be checked.**
- Interruptions, a lost output route and a media-services reset are handled there and passed to the coordinator (`:88-121`). Apple's player also pauses itself on a lost route; a new engine gets that pause only from the coordinator.
- Now Playing and the remote commands are written there on every coordinator change (`:143-244`). The Lock Screen counts on from the rate, so `.playing` must mean audible.

## 6. Tools for measuring

**Removed in Phase 36, increment 6 (2026-11-27):** `GaplessMeter`, `LiveSeekProbeTests`, `GaplessDeviceTests`, `GaplessMeasurementTests`, `StreamProxyEngineTests`, `AVQueuePlayerEngineTests`, `TranscodeStreamDeviceTests` and `scripts/gapless.sh` are deleted. `PlayPauseStateTests` was rewritten for the own engine; the rest of this list stays as the record.

- **`GaplessMeter`** (DEBUG, `Playback/GaplessMeter.swift`): the gap between two items from the player's timebase. Tied to AVQ (`engine.player`, `spec(of:)`); a new engine needs its own.
- **`LiveSeekProbeTests`**: where a seek really lands, by comparing captured audio with a reference decode. Opt-in.
- **`GaplessDeviceTests`** (hosted, `scripts/gapless.sh`), **`GaplessMeasurementTests`** (package, macOS).
- **Real-engine tests on loopback:** `StreamProxyEngineTests`, `AVQueuePlayerEngineTests` (with `Support/LoopbackHTTPServer.swift`), `PlayPauseStateTests`, `TranscodeStreamDeviceTests`.
- Opt-in switches by name: `FINMUSIC_GAPLESS`, `FINMUSIC_SEEK_PROBE`, `FINMUSIC_TRANSCODE_CHECK`, `FINMUSIC_STREAM_PROXY_PROBE` (with `TEST_RUNNER_` for the app), and the `JF_TEST_*` set for the live server.

## 7. Where a switch between two engines can go

**Removed in Phase 36, increment 6 (2026-11-27):** there is one engine and no switch (the Settings row went at Phase 35's router increment, the router with the previous player at Phase 36's increment 6). `PlaybackFactory.make` builds one `OwnPlayerEngine` and sets its `eventLog`. The text stays as the record.

- `PlaybackFactory.make` builds the engine in one line (`FinMusic/Composition/PlaybackFactory.swift:34`) and sets `engine.eventLog` through the concrete type (`:44`): both engines need to offer it.
- The factory runs once in `FinMusicApp.init`: a switch takes effect at the next launch, unless an engine that forwards to one of two is built.
- A setting read before the coordinator exists has a pattern: `PreferencesModel.normalizationEnabled(in:)` (`Preferences.swift:97-122`), with its row in `FinMusic/Views/Settings/PlaybackSection.swift:9-21`.
- Launch arguments are read in `FinMusic/Composition/LaunchOptions.swift:6-55`. There are no debug-only Settings rows; Settings › Diagnostics is the nearest place for one.

## 8. Coordinator rules shaped by Apple's player

**Removed in Phase 36, increment 6 (2026-11-27):** `holdLookAhead`, `releaseLookAhead`, `lookAheadSettle`, `lookAheadHeld` and `PlayerEngine.keepsNextItemsFromCompeting(with:)` are deleted; the stall watch, `pendingSeek` and the other rules stay. The text stays as the record; § 11 goes through each rule.

- **`holdLookAhead` / `releaseLookAhead`** (Coord:686-688, 739-744, 796-832): after a load, a streamed original is opened alone; the songs after it open on `.playing` once `lastDataAt` has been quiet for 1 s. **An engine that fetches a song bit by bit while it plays keeps `lastDataAt` fresh, so the next song is never prepared** and every song change after a cold start has a gap.
- **Stall watch** (Coord:1034-1061): 20 s, armed only by `.waiting`, counted from `lastDataAt`. An engine that never says `.waiting` has no stall protection; one that reports `lastDataAt` for a trickle is never failed.
- **A song that played and is only buffering** when the network returns is left to the engine to recover by itself (`aSongThatPlayedIsNotReopenedWhenTheNetworkChanges`): the new engine must resume its range requests itself.
- **`pendingSeek`**, the skip onto a buffered item that keeps showing Playing (Coord:588-593), the display duration from the engine for direct and local only.

## 9. The ten things a new engine is most likely to get wrong

1. `.playing` after **every** start, also after pause then play and after a reopen.
2. `.waiting` whenever it wants to play without audio, from the first moment of an open.
3. `.paused` only for a pause the system caused.
4. No event from inside a command.
5. The time base (song time or stream time), no time before the start position is applied, times at least twice a second, a seek that returns when the times are right.
6. `lastDataAt` and the look-ahead: section 8.
7. Never skip: an end only after a real end; a cut transcode is a failure; an undecodable file is `.unsupportedFormat`.
8. Transcodes can't resume by range.
9. The identity rules of `setItems` and what is kept across a reopen.
10. Exact song ends for every format, normalization from the first sample, and the audio session's activation, which Apple's player no longer does for it.

The gapless numbers to match: 0.0 ms on local WAV, Apple Lossless, AAC and FLAC; −56 ms on real FLAC against the duration Apple's framework reports (ARCH:293-318).

## 10. Where the own engine stands against this list (Phase 35, 2026-11-25)

Written at the end of Phase 35's increments, from the phase file (`phases/35-engine-everywhere.md`) and `docs/ARCHITECTURE.md` › "Since Phase 34" and "Since Phase 35". "Mac" means the package's tests on macOS; "iPhone" means a Diagnostics export or the user's report. The line numbers in §§ 1 to 9 are those of 2026-11-15 and have moved.

- **§ 2, beyond the protocol:**
  - no skip by itself: an end is said only when the clock has played the song's last sample; a cut converted song plays out what arrived and fails (Mac; iPhone run 1: 0 failures, 0 skips heard);
  - the end guard after a seek isn't needed: the own engine ends by its sample count, not Apple's end notification;
  - exact ends: MP3 by the LAME/Xing tag, AAC by `iTunSMPB`, the edit list or the packet table (2112 samples assumed without one, as Apple does), FLAC and PCM by their sample count (Mac); converted joins carry no encoder information and are recorded (C10);
  - normalization from the first sample: each song's samples are enqueued at its volume (`EngineOutput`'s levels, Phase 34; iPhone not checked in Phase 35);
  - the next converted song: only `items[1]` is opened, once the current song is whole or 30 s of it lie ahead, and its fill is held until the join (Mac).
- **§ 3, delivery kinds:** `.direct` through `RangeFetcher`, `.transcode` through `ProgressiveFetcher` (one answer from the start position, a fresh `playSessionId` per request), `.local` through `LocalFileSource`; seeks in place for all three within what arrived (`canSeekInPlace`), a converted song beyond it reopened by the coordinator.
- **§ 4, the proxy's duties, now the fetchers':** the `Authorization` header only, redirects refused, a session without cache, cookies or stored credentials, statuses mapped as before, a cut converted song a failure and never an end, a body that repeats the stream's start refused (6b's check), every transfer of a removed item cancelled. Open: requests on a reused connection after a suspension (R29-B finding 2) on the iPhone, beyond what `noteAppActive()`'s grace finds.
- **§ 5, the session and the system:** the engine waits for the app to activate the session before it starts (`activateSession`, Phase 34); interruptions, a lost route and the remote commands go through the coordinator as before. iPhone: AirPlay and a timer in run 1, the rest from Phase 34; run 2 repeats them on this build.
- **§ 6, tools:** the engine logs its own joins (`joined at tick`), starts, scrubs, stalls and fetches; `scripts/pass_lines.py` turns an export into the table; the opt-in real-renderer suite drives Apple's renderer on the simulator. `GaplessMeter` stays tied to the queue engine.
- **§ 7, the switch:** built in Phase 34 as `RoutingPlayerEngine` with a Settings row; the row went at Phase 35's router increment, and the router stays for the songs the own engine refuses until Phase 36.
- **§ 8, the coordinator's rules shaped by Apple's player:** the own engine says it keeps the next songs from competing (`keepsNextItemsFromCompeting`), so `holdLookAhead` doesn't hold its songs; the stall watch still counts from `lastDataAt`, which the engine sets from its time poll. Phase 36 removes the rules that only the queue engine needs.
- **§ 9, the ten things:** 1 to 4 and 9 by the engine's tests and the coordinator's (Mac), and run 1 (iPhone); 5, the time base: a converted song's times are its stream's, the coordinator adds the start, and a start inside the stream (the last 10 s) is the engine's (Mac); 6 as § 8; 7 and 8 as § 4; 10 as § 2 and § 5.

## 11. One engine (Phase 36, 2026-11-27)

Written at the end of Phase 36's code from the code in `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Playback/` and the tests in `Packages/JellyfinMusicCore/Tests/JellyfinMusicCoreTests` (test names, as the line numbers of §§ 1 to 9 have moved). "Mac" means those package tests; nothing here was run on the iPhone except where `docs/research/FAST_START.md` § 15 says so. `AVQueuePlayerEngine`, `StreamProxy`, `RoutingPlayerEngine` and `GaplessMeter` are gone, and `OwnPlayerEngine` is the coordinator's only engine; `PlayerEngine` stays as the seam for `FakePlayerEngine`.

- **§ 8, the coordinator's rules:**
  - **`holdLookAhead` / `releaseLookAhead`:** removed with `lookAheadSettle`, `lookAheadHeld` and `keepsNextItemsFromCompeting`. The own engine opens the next song only once the current one is safe (`EngineOptions.NextOpen.safe`), so every window goes in one `setItems`. `EngineLookAheadTests` (4: at a load, while the current song waits for its bytes, after a scrub's reopen, after a recovery) passed before and after the removal; 3 of the 4 failed when the engine was made to answer like the old player.
  - **The stall watch:** kept. It counts from `lastDataAt`, which the engine sets from its time poll: `aSongWhoseDataIsStillArrivingIsNotEndedByTheStallWatch`, `aSongThatNeverStartsIsEndedByTheStallWatch`. A start waiting for the slow-link margin is not ended, because bytes keep `lastDataAt` fresh and the margin's cap (8 s) is below the 20 s (`docs/PROGRESS.md` › Phase 36, increment 4; I found no coordinator test of this pair).
  - **A song that played and is only buffering when the network returns:** kept: `aSongThatPlayedIsNotReopenedWhenTheNetworkChanges`, `aSongThatNeverStartedIsOpenedAgainWhenTheNetworkChanges`. The own engine resumes its range requests by itself (the fetcher's retries): `aCutDuringPlaybackIsAWaitWhileTheFetcherRetries`.
  - **`pendingSeek`, the skip onto a buffered item, the display duration:** kept in the coordinator: `timesReportedDuringASeekDontMoveThePositionBack`, `skippingToTheBufferedSongKeepsShowingPlaying`; a converted song says no duration and the coordinator keeps the library's: `theCoordinatorKeepsTheLibrarysLengthForAConvertedSongPlayedToItsEnd`.
- **§ 2, beyond the protocol:** no skip by itself and exact ends are the engine's own (an end only when the clock has played the last sample; Phase 35's list in § 10 stands). The end guard after a seek, the MP3 end padding rule (`downloadedMP3End`), the asset options and the audio mix are removed with the player; each song's PCM is scaled instead (`EngineVolume`). The held next transcode is now the next converted song fetched whole and kept across a reopen (`parkedNext`): `theNextConvertedSongArrivedWholeIsKeptAcrossAReopen`. Mute is `EngineOptions.muted`, for tests.
- **§ 4, the proxy's duties:** now the fetchers'. The header only in `Authorization`: `theTokenTravelsOnlyInTheAuthorizationHeader`. Redirects refused: `aRedirectIsRefusedAndItsTargetNeverAsked`, `statusesAreFailuresOnPurposeAndARedirectIsNeverFollowed`. A cut transfer never an end, never asked again: `aTransferCutInsideAChunkFailsAsNetworkAndIsNeverAskedAgain`, `aTransferCutMidSongPlaysWhatArrivedThenFailsAsNetwork`. Still open: requests on a reused connection that got a late answer (R29-B finding 2), recorded again as R36-2.
- **§ 9, the ten things:**
  1. `.playing` after every start: `pauseSaysNothingAndPlayAfterItSaysPlayingAgain`; `PlayPauseStateTests.commandsKeepTheButtonAndThePlayerInStep` (the button and the renderer's rate in step).
  2. `.waiting` from the first moment: `aLoadSaysWaitingFirstThenReadyThenPlayingAndNothingInsideACommand`, `aStallSaysWaitingWhileItWantsToPlay`.
  3. `.paused` only for a pause the system caused: **changed.** The own engine never says `.paused`; the system's pauses reach it as `pause()` from the coordinator (`interruptionBegan`, `outputRouteLost`): `PlayPauseStateTests.aPauseTheSystemAsksForShowsPlayAndStopsTheRenderer`, `interruptionsPauseAndResumeOnlyWhenPlayingBefore`, `losingTheOutputRoutePauses`. Apple's player's 300 ms confirmation is gone.
  4. No event from inside a command: the same first test, and the engine's one task chain and epoch.
  5. The time base: `timesAreInSongTimeSeveralTimesASecondWhilePlaying`, `aStartPositionPlaysNothingFromZeroAndNoTimeComesBeforeIt`, `aSeekReturnsOnlyWhenTheTimesShowTheNewPosition`; a converted song's stream times: `aConvertedSongPlaysWithItsStreamsTimesNoDurationAndItsLogLines`.
  6. `lastDataAt` and the look-ahead: the stall watch and the removed hold above.
  7. Never skip: `engineFailuresMapToTheCoordinatorsOnPurpose`, `aStreamedSourceThatIsntHTTPIsRetriedAndGivenUpWithoutASkip`, `aDownloadWhoseExtensionHasNoReaderComesBackAsAConvertedSong`, `aNearlyStalledLinkWaitsOrFailsWithAReasonButNeverSkipsOrEnds`.
  8. Transcodes can't resume by range: one request and no retry (`ProgressiveFetcher`), or a continuation that is checked (`ConvertedContinuationTests`: `aContinuationThatRepeatsTheStreamsStartIsRefused`).
  9. Identity rules: `setItemsKeepsAnItemMovesOnToTheNextWithoutAdvancedReplacesTheTailAndEmpties`, `repeatOneGivesEachItemATagOfItsOwn`, `aReloadOfTheSameEntryUnderANewIDGoesOnFromItsCachedBytes`.
  10. Exact ends, normalization, the session: `everyFileDecodesToApplesSamplesWithItsExactTotal` (the readers' tests), `EngineVolumeTests.atAJoinTheFirstSongStaysWholeAndTheNextIsScaledFromItsFirstSample`, `aSlowSessionActivationHoldsTheStartAndTheTimesBeginAfterIt`.
- **Not on the iPhone yet** (`docs/PROGRESS.md` › Phase 36): the bad network and the AAC 128 fallback (deferred by the user), a WAV and a join between two sample rates (carried by the user into Phase 32's iPhone run), and F27-6. iPhone runs 1 and 1b (2026-11-27) checked the rest on the one-engine build (`phases/36-engine-only.md`).
