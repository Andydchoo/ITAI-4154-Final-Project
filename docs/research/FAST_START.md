# Fast starts and fast seeks for original-quality songs (research, 2026-11-15)

**Status:** research for the playback phase that follows Phase 27 (R27-29). Nothing here is built. Written at the user's request during Phase 27's validation; no app code was changed for it.

## 1. The target, in the user's words

"im looking to mimic the seamlessness of Manet's player, apple music, and spotify. … When i pick a song on Manet, it plays within the first 1-2 seconds, then when i scrub it plays within the next 1-2 seconds again from that point if the song isnt fully loaded yet. I want an experience like that where it feels good to use and im not having to wait so long ever." (2026-11-15)

So: **a song plays 1 to 2 s after it is picked, and 1 to 2 s after a scrub to a place that hasn't arrived yet, and a seek lands where it was asked.** Away from home as well as at home.

## 2. Where FinMusic stands (the iPhone, exports of 2026-11-11 to 2026-11-15)

- An original is opened with `AVURLAssetPreferPreciseDurationAndTimingKey` (`AVQueuePlayerEngine.assetOptions(for:)`, Phase 19). With it the iPhone's player reads the whole file before it plays: in 19 of 20 starts the bytes counted at the start were the file's length. At home that is 2 to 6 s (24 to 33 MB); over the tailnet on Wi-Fi 9 s for 22 MB, 26 s for 79 MB (about 24 Mbit/s).
- The option is there because without it seeks in the user's own FLAC files landed 13.3 s and 15.3 s off, and the song stayed that far from its clock and lyrics (`docs/ARCHITECTURE.md`, "Seek accuracy"). The player guesses the byte for a time from the average bit rate and doesn't correct the clock afterwards.
- A converted song (cellular) is different: the proxy keeps it in memory and paces it, and a seek opens a new conversion at the target (`delivery: .transcode(startSeconds:)`). It starts in 1 to 2 s and its seeks are exact, because the stream starts where the song time is known.
- Phase 27 took away what made it worse (a song ended and fetched again at 20 s; three originals fetched at once) but not the whole-file read.

## 3. How the players the user names get there

No app was taken apart for this. Apple Music's and Spotify's streams are protected and all three apps are closed; what follows is from public sources, and it is enough.

- **Manet** (a Jellyfin client): its release notes speak of its own "audio playback engine", rewritten in version 0.7.0, with its own audio decoding, direct play of AAC, ALAC and FLAC, and fixes for "certain FLAC files" (App Store release notes, read 2026-11-15). An engine that decodes itself reads a FLAC file's frames itself: it can start as soon as the first frames are there, and after a jump into the file it knows from the frame it lands on which sample that is.
- **Apple Music** streams in segments (HTTP Live Streaming, lossless as Apple Lossless). A playlist says which segment holds which time, so a start needs one segment and a seek fetches the segment of the target. Apple's player takes FLAC in such streams too (WWDC 2020, session 10158).
- **Spotify** (general knowledge, not checked in this session): files fetched in pieces by byte range, with an index of where each time is.
- **What they share:** nothing needs the whole file. Either the stream carries an index of time to bytes (segments, a seek table), or the player reads the format's own frame headers and so always knows where it is.

## 4. FLAC carries what is needed

Every FLAC frame begins with a header that holds its position in the song (the frame number, or the sample number when block sizes vary) and a checksum of that header. So a reader that jumps to any byte can find the next frame, check it, and know its exact time. A seek is then: guess a byte from the average rate, read a few kilobytes there, find a frame, step once or twice if the guess was off.

## 5. Ways to reach the target in FinMusic

| | What | Start | Seek | Exact | Cost and risk |
|---|---|---|---|---|---|
| **A. Exact slices through the proxy (recommended)** | The stream proxy gives the player a FLAC stream that begins at the frame of the wanted time: the file's own header, then the original frames from there on, untouched. From the start of a song that is the file itself. A seek to a place that hasn't arrived opens a new slice there; the player plays it from its own zero, and the coordinator adds the slice's start, as it does for conversions today. No precise option. | A first buffer: 1 to 2 s | 1 to 3 small requests to find the frame, then a first buffer | Yes: the slice's first sample is known | Medium. New code in `StreamProxy` (frame search, a virtual file with ranges mapped onto the original) and a new delivery kind beside `.direct` and `.transcode`. Lossless, no load on the server, works with any Jellyfin. To check on the iPhone first: that its player starts a FLAC stream without the precise option before all of it has arrived, and song changes without a gap. |
| B. Segments from the server | Ask Jellyfin for an HLS stream that carries the FLAC unchanged in fragmented MP4. | One segment | One segment | Yes | Unknown until tried against the user's server (read-only, opt-in): whether Jellyfin 12.1 repackages FLAC without converting, how fast, and whether song changes stay gapless with Apple's player. The proxy would have to carry playlists and segments. Server work on every play. |
| C. An engine of FinMusic's own | Decode and schedule audio in the app, as Manet does. | As fast as it gets | As fast as it gets | Yes | Large: replaces `AVQueuePlayerEngine` and what was verified with it over 27 phases (gapless, Lock Screen, AirPlay, recovery, normalization). Not for one phase. |
| D. Fast start, exact seek by reopening whole (the choice of 2026-11-15, before this research) | Start without the precise option; at the first seek open the song again with it. | 1 to 2 s | As long as a start takes today: 9 to 26 s away from home | Yes | Small, but the scrub is the wait the user doesn't want. A is D with the seek solved. |
| E. A converted song when the server is remote (R27-28) | AAC over Tailscale or the internet, also on Wi-Fi. | 1 to 2 s | 1 to 2 s | Yes | Small; not lossless. A setting for Phase 32, useful beside A on slow links. |

## 6. What was tried on the Mac (2026-11-15)

Scripts in `build/phase27/spike-flac-slice/` (not in Git): `slice.py`, `probe.swift`. A 90 s FLAC made with ffmpeg (44.1 kHz, 16 bit, stereo, 1024 samples per frame, 1.18 MB).

- Asked for 47.3 s: a byte guessed from the average rate, the next frame found by its sync code and header checksum, one step back, then forward to the last frame at or before the target: **byte 625191, first sample 2085888 = 47.299048 s, two guesses**.
- The slice: `fLaC`, the STREAMINFO block with the total set to the 1,883,112 samples that remain and the MD5 cleared, then the file from that byte on.
- `afinfo`: FLAC, 42.700952 s, 1839 packets. `afconvert` to PCM: **1,883,112 samples, identical byte for byte to the original from sample 2085888 on.**
- AVFoundation without the precise option (`AVURLAsset`, `AVAssetReader`): duration 42.70095 s, 1,883,112 frames decoded, first timestamp 0.

So Apple's decoder takes a FLAC stream that begins mid-song, and its time zero is a sample the app knows exactly. Not tried: `AVPlayer` over HTTP, the iPhone, the user's own files.

## 7. What the phase has to find out first, in this order

1. **On the iPhone, without the precise option, does the player start a streamed FLAC before all of it has arrived?** One build with the option off for originals played from their start, one export, `diag_starts.py`. If it still reads the file whole, A falls back to B.
2. **The user's real files:** block sizes that vary, an ID3 tag before `fLaC`, several megabytes of cover art before the first frame (the header blocks have to be walked with small range requests), 24 bit and high sample rates, files without a seek table. `LiveSeekProbeTests` can measure where a slice really starts.
3. **Song changes without a gap** from a song that began as a slice or without the precise option, with `GaplessDeviceTests` on the iPhone.
4. **Other formats.** M4A (AAC, Apple Lossless) carries its own index and didn't need the whole file in the one start seen (46 MB, 1.6 MB counted). MP3 files are small; they can keep the precise option at first.
5. **What the app shows meanwhile:** the scrubber and lyrics run on the coordinator's time (slice start plus the player's time), as for conversions; the buffered part of the bar; "Loading…" for the second or two after a scrub.

## 8. What stays as decided

- Seeks stay exact (Phase 19). No option here gives that up.
- The server gets no writes; a probe of its HLS answers (B) would be GET only and opt-in.
- Phase 27's rules for the stall watch, the listener check and the order in which songs are opened stay; A changes what an original's stream is, not when it is opened.

## 9. The user's answers (2026-11-15, a later session)

Three questions were asked in the conversation that wrote this file; the questions themselves are not in the documents. The answers, in the user's words:

- **Quality:** "high-quality AAC would be fine for cellular and such, but lossless would be nice to have when connected to wifi."
- **Library:** "Almost all of my library is FLAC."
- **How much may change:** "I would accept a few phases of rebuilding and regressions along the way for the best possible result."

What they settle: E alone is not the answer (lossless is wanted on Wi-Fi, also away from home); FLAC is the format to build for first, the others can follow; C is no longer ruled out by its size.

## 10. Where the conversation stands (2026-11-15): C proposed, then chosen by the user

**Chosen (2026-11-15), after the drawbacks of an engine of the app's own were laid out** (formats, system behaviour, dropouts, energy, memory, upkeep, the checks to repeat): **"I see, lets go with building our own playback engine beside the current one."** The user also asked for the work to be planned and run with agents, and for faster test runs. Nothing is built for the app before Phase 27 is approved and the first engine phase's file is reviewed; a muted proof on the Mac is in `build/engine-spike/` (not in Git). The proposal as it was made:

**Was the whole approach wrong?** No. One layer reached its limit: the part where Apple's player fetches the song from the network itself and the app shapes that from outside through the proxy. Read in the code on 2026-11-15:

- The coordinator talks to the player through one protocol with nine methods (`PlayerEngine.swift`); its tests run against a fake.
- `AVPlayer` types are named in 8 source files, one of them in the app target (`FinMusic/Composition/PlaybackFactory.swift`).
- `AVQueuePlayerEngine.swift` (721 lines) and `StreamProxy.swift` (1,515 lines) are what an engine of FinMusic's own would replace in the end. The coordinator, the queue, recovery, shuffle, the saved state, normalization values, lyrics, Now Playing and everything above them stay.

**Why C rather than A as the place to end up:**

- A makes starts and seeks fast for FLAC, but Apple's player still decides what is fetched and when, and every scrub into a part that hasn't arrived swaps the player's item.
- The iPhone findings that come from the player and the proxy stay with A: F27-1 (15 s to resume a converted song), F27-4 (stutter after a pause in the background), F27-6 (time that moves without sound), the listening socket that dies in a suspension, the whole-file read.
- What A needs most (range requests the app makes itself, finding the FLAC frame of a time) is what C needs too. Only A's virtual file for Apple's player would be thrown away.

**What C would be:**

1. The app fetches the song itself in ranges and keeps what has arrived, so a scrub back into a loaded part is immediate.
2. It reads the FLAC frames itself (§ 4, § 6): the sample at any byte is known.
3. It decodes with Apple's decoder (on the Mac the slice decoded sample for sample, § 6).
4. It plays through `AVSampleBufferAudioRenderer` with `AVSampleBufferRenderSynchronizer` (iOS 11 and later), on a timeline the app owns: the next song's samples follow the last one's, and a seek is a flush and a new start at a known sample.

**Checked in Apple's documentation (2026-11-15):** the renderer plays "compressed or uncompressed audio"; Apple's AirPlay page names these two classes for apps that "require control over I/O" and want enhanced buffering, and `AVPlayer` or `AVQueuePlayer` for the simple case. **Not checked:** whether the renderer takes FLAC packets as they are (decoding to PCM first avoids the question); its behaviour on iOS 18.5 in the background, on the Lock Screen, over AirPlay and through an interruption; energy use; and which of its methods to use with a deployment target of iOS 18.0 (the pages for the current SDK mark `enqueue(_:)`, `flush()` and `requestMediaDataWhenReady(on:using:)` as deprecated). Audio File Stream Services doesn't list FLAC among its types, so the frame reader is the app's own. `AVAudioEngine` is the other possible output; Apple's AirPlay page doesn't mention it.

**Proposed order (three phases, numbered at Phase 27's approval):**

1. **Proof on the iPhone.** One streamed FLAC through the new path, reachable only from a test or a hidden switch; the app plays as before. Measured at home and over the tailnet: seconds to the first sound, seconds after a scrub into a part that hasn't arrived, the seek's error in samples, the gap between two songs; then the Lock Screen, the background, AirPlay, a phone call. If the output fails at something basic, the phase turns to A with the same fetch and frame code.
2. **The engine for streamed FLAC**, as a second `PlayerEngine` behind a switch in Settings, the current engine the default.
3. **The rest:** converted songs, downloads, MP3 and M4A through it; the default; then the proxy and `AVQueuePlayerEngine` removed once the iPhone checks of gapless, AirPlay, the Lock Screen, interruptions, recovery and normalization are repeated.

**Quality, from the first answer:** cellular stays a converted song (it starts in 1 to 2 s and seeks exactly today); Wi-Fi stays lossless, away from home too. R27-28 (a quality of its own for remote addresses on Wi-Fi) becomes an optional setting, not the fix.

## 11. The whole path tried on the Mac (2026-11-15, an agent's spike; muted, loopback only)

Files in `build/engine-spike/` (not in Git): `run_all.sh` runs all of it in about 7 minutes; results in `results/`. A Swift program fetches a FLAC by range from a local server that limits the rate, reads the frames itself, decodes with `AudioConverter` and plays, muted, through `AVSampleBufferAudioRenderer` and `AVSampleBufferRenderSynchronizer`. The test files' samples say where they are in the song, so "which sample is this" is read from the audio itself. The Mac was loaded by other projects; times repeated within about 10 ms over three passes.

| Measured, three passes each | 24 Mbit/s | 3 Mbit/s |
|---|---|---|
| Song picked to the clock moving | 110 to 136 ms | 152 to 163 ms |
| Bytes fetched by then | 344 to 410 kB | 57 to 66 kB |
| The same with a 3 MB picture before the audio (the picture not fetched) | 134 to 140 ms | 179 to 198 ms |
| Seek to 150 s with only the start arrived | 192 to 199 ms | 311 to 329 ms |
| Bytes fetched for that seek; guesses | about 500 kB; 3 | about 100 kB; 3 |
| The sample it resumed at against the one asked | 0 off | 0 off |
| Seek back into a part that had arrived | about 130 ms, no request | about 130 ms, no request |

- **About 110 to 130 ms of every start and seek is the output itself on this Mac.** Loopback has no round trip: with 40 ms added before each answer the seek to 150 s took 247 ms and 338 ms. A real connection adds its set-up and one round trip per request.
- **Exact seeks:** 200 further seeks over five files (16 bit and 24 bit, varying block sizes, a 3 MB picture, a tag before `fLaC`; the first sample, block edges, the last sample): every one on the asked sample, with 2 s of audio identical to a reference decode.
- **Two songs in a row:** the second starts on the tick after the first's last sample, also from 44.1 kHz 16 bit to 96 kHz 24 bit on the same timeline; no flush, no error. Proven for timestamps and the clock; what the speaker does at the join wasn't heard or recorded.
- **Decoding:** `AudioConverter` decodes FLAC frames given the frame count per packet as the largest block size (0 fails). The renderer also takes FLAC frames as they are, but only with the whole `dfLa` box as the format's cookie, and what it decoded can't be read back; decoding first is the way that could be verified.
- **Traps found:**
  - The synchronizer's clock is not the audio: it runs on past the end of what was enqueued (8.8 s past it after 14 s on a link too slow for the song) with no error and no notification. The engine has to know where its audio ends and stop the clock itself.
  - A frame header's own checksum isn't enough: up to 14 false frame starts in 40 seeks passed it and were caught by the frame's second checksum and the sample numbers that have to follow on.
  - The renderer keeps only about 1 s of audio; how much has arrived has to be counted in the fetched bytes.
  - `currentTime()` returns the new time right after a start is asked for, before anything plays.
  - One start of about 20 took 4.1 s on loopback, before the first answer; not seen again, cause unknown.
- **In the installed SDK (Xcode 27.1):** the renderer's classic calls (`enqueue`, `flush`, `requestMediaDataWhenReady`, the automatic-flush notification) are deprecated for Swift only from iOS 27; their replacement exists only from iOS 27. With a deployment target of iOS 18.0 the classic calls compile without warnings. The renderer is not `Sendable`, the synchronizer is. `.longFormAudio`, which the app already sets, allows the playback category with no options.
- **Correction to § 10:** on macOS 27.2 Audio File Stream Services does parse FLAC. It still can't replace a reader of the app's own: it never delivers the last packet and never says which sample a packet is.
- **Only the iPhone can say:** whether `AudioConverter` decodes FLAC on iOS 18.5 (the SDK has no availability note; Apple's player plays FLAC there today), the start latency there, the background and the Lock Screen, AirPlay and Bluetooth with their automatic flushes, interruptions, a change of the hardware's sample rate between songs, energy, real connections and the user's own files.

## 12. The engine proof on the iPhone (Phase 33, 2026-11-19)

The way chosen in § 10 (C: FinMusic's own engine) was measured on the iPhone 15 Pro (iOS 18.5) with the user's own FLAC files, through the debug-only Engine Proof screen. The numbers come from four Diagnostics exports read with scripts that print only numbers and enum words. "To sound" runs from the tap (or the end of the scrub) to the moment the output's clock is seen moving with audio enqueued.

| What | Home | Over the tailnet (Wi-Fi) | Pass line | |
|---|---|---|---|---|
| Pick to sound (one song, 37 MB, 1.8 MB picture; final build) | 8.006, 0.613, 0.540, 0.563, 0.708 s: median **0.613 s** | 0.571, 0.655, 0.674, 0.487, 0.522 s: median **0.571 s** | ≤ 2 s median | pass |
| Scrub into a part not yet arrived | 0.850, 1.114, 1.129, 1.339, 2.126 s: median **1.129 s** | 3.862, 2.590, 2.079, 2.641, 4.561 s: median **2.641 s** | ≤ 2 s median | home pass; tailnet **missed** |
| Scrub into an arrived part | 0.191 to 0.420 s (10 scrubs), 0 requests | the same | no request, ≤ 0.5 s | pass |
| Where a seek lands | 56 of 56 exact (all four exports, each start and scrub once): landing frame + dropped = asked; first buffer tick = origin + asked × ticks per sample | | the asked sample | pass |
| Two songs in a row | both joins on the tick after the first song's last sample | | the next sample | pass |

What these numbers show:
- **The first start of a session was slow.** It took 8.006 s: the server took 7.5 s to send the first 64 kB of audio. The next starts of the same song took about 0.6 s.
- **Starts before the final build:**
  - With the fill held during the open: 3 requests, 2.2 and 4.2 s.
  - With the fill on but a picture under 2 MiB read through: median 7.8 to 9.4 s.
  - The final build jumps over the picture: 2 requests.
- **The tailnet's scrubs** are mostly the server's first answer to a new request, 1.3 to 2.1 s. On another evening over the tailnet the server sent about 100 kB/s, less than the song's own 123 kB/s, and even plain playback stalled.

The checks that have no number:
- **Screen locked:** played on, about 9 minutes logged before the alarm.
- **A call or an alarm:**
  - In the first run, after the second timer, Play gave no sound: the renderer had flushed itself while paused, and its clock didn't move. The cause is unknown.
  - With the rebuild in place, two later runs passed, one of them with the app in the background for 67 s. The flush didn't recur, so the rebuild itself hasn't run on the iPhone.
- **AirPlay and Bluetooth:** play and scrub, by the user's report.
- **Headphones pulled:** the route is lost and the proof pauses; no sound from the speaker.

Not measured (no pass line):
- the CPU share next to the current engine;
- two songs of different sample rates in a row.

The app's own player is unchanged: it reads the whole original before it plays, 18 to 53 s in the same exports.

## 13. The own engine behind the app's player on the iPhone (Phase 34, 2026-11-20 to 21)

With the switch Fast Start for Originals (Beta) on, the app's own player played streamed FLAC originals through the engine (`docs/ARCHITECTURE.md` › Phase 34). Three iPhone runs on the iPhone 15 Pro (iOS 18.5), read from Diagnostics exports with scripts that print numbers and fixed words only. "To sound" here runs from the coordinator's load (or the engine's seek) to the player's `playing`.

| What | Home | Over the tailnet | Pass line | |
|---|---|---|---|---|
| Pick to sound | 22 starts: median **0.70 s**; 20 of them 0.49 to 1.93 s, two in a nearly stalled network minute (17.47, 12.74 s) | 10 starts: median **3.00 s** (0.51 to 14.21 s) | ≤ 2 s median | home pass; tailnet **missed** |
| Scrub into a part not yet arrived | 9 scrubs (run 1 only): median **0.73 s** (0.47 to 3.16 s) | 5 scrubs: median **5.84 s** (1.58 to 5.90 s) | ≤ 2 s median at home | home pass; tailnet recorded |
| Scrub into an arrived part | 0.07 to 0.12 s (6 scrubs) | | no request, ≤ 0.5 s | pass |

What these numbers show:
- **Against the proof (§ 12):** starts at home are about the same (0.61 s there); scrubs into parts not yet arrived at home are faster (1.13 s there), from one run only. The app's player with the switch off still reads a whole original first (61 s for a 31 MB file in run 2).
- **The tailnet:** a song's first request often answers in 0.3 to 0.4 s, but its second request, at the offset after the file's picture, waited 2 to 15 s or failed, in all three runs. A seek's request waited about 5 s for its first byte. On one evening the link brought about 94 KB/s, less than the song's rate, and a scrub near the end stalled twice. Not proven to be the server; the user chose to record and leave it (decision 6).
- **Two engine defects were found by the runs and fixed:**
  - after a rate change the synchronizer's clock read an older, farther time for a moment (its header documents the asynchronous timebase update): starts stalled at once and AirPods' Pause and Play flapped about 200 times; the output now counts its own clock (increment 7), and run 2 logged 0 reads set aside in 18 starts, the clock believed after 0 to 681 ms;
  - on a nearly stalled network the next song's open shared the current song's start, and the coordinator's reload began again from byte 0: the next song now waits until the current one is safe, and a reload goes on from the cached bytes (increment 8).
- **Not exercised on the iPhone:** the stuck-clock watchdog and `recover()` (no such line in any export); a call.

Not measured: the CPU share next to the current engine; two songs of different sample rates in a row.

## 14. Every song through the own engine, and the default (Phase 35, 2026-11-21 to 25)

Phase 35 gave the engine readers for every container the app streams directly and for downloads, and a source for converted songs, then made it the default (`docs/ARCHITECTURE.md` › "Since Phase 35"; `phases/35-engine-everywhere.md`):
- **Readers:** FLAC keeps Phase 33's own reader; WAV, AIFF and CAF with PCM are read directly; MP3, ADTS AAC, the MP4 family (M4A, M4B, MP4, MOV through a rewrite of its header) and CAF with Apple Lossless or AAC go through Apple's stream parser (`AudioFileStream`) and `AudioConverter`, with the encoder delay and padding from the file (the LAME/Xing tag, `iTunSMPB`, the edit list or the packet table).
- **Downloads** are read from the file by the same readers, with no fetcher.
- **Converted songs** (the server's progressive ADTS AAC, no length, no ranges) are fetched once from the start and kept as they arrive: a scrub into what arrived plays in place, one beyond it is a new conversion from there; a cut is a failure (never an end); after a long pause a dead transfer is continued in place by a new conversion joined after the last whole frame (6b), and a reopen in a song's last 10 s starts 10 s before the end (the server answers any start in the last 5 s with the last 5.056 s).
- **The default:** since the router increment every song the engine reads goes to it, on every network; the switch Fast Start for Originals (Beta) is gone. The queue engine and the proxy stay, unused but for what the engine refuses (downloads with more than 2 channels or an unsupported codec, a container without a reader), until Phase 36 removes them.

**iPhone run 1** (iPhone 15 Pro, iOS 18.5, 2026-11-25, the build before the router increment, the switch on; read with `scripts/pass_lines.py`):

| What | Run 1 | Pass line | |
|---|---|---|---|
| Pick to sound, streamed original | FLAC: 8, median **0.28 s** (0.10 to 0.55); MP3: 15, median **0.42 s** (0.15 to 1.22) | ≤ 2 s median at home | pass |
| Pick to sound, converted | 0.41 s at home (1 start), 1.08 s on cellular | ≤ 2 s median of 5 at home | too few at home |
| Pick to sound, download | 0.10 s (FLAC), 0.15 s (MP3) | ≤ 0.5 s | pass |
| Scrub into a part not yet arrived | FLAC: 4, median **0.22 s** (0.16 to 0.28); converted reopens: 7, median 0.44 s | ≤ 2 s median at home | pass |
| Scrub into an arrived part | 78, median 0.10 s, no request (one of 1.06 s at an AirPlay connection) | no request, ≤ 0.5 s | pass but one |

Against Phase 34 (§ 13): FLAC starts at home 0.28 s against 0.70 s, scrubs into parts not yet arrived 0.22 s against 0.73 s (the 64 KiB floor of the first sound removed in increment 3). 6 joins heard clean; 0 stalls and 0 failures; F27-1 (Play after 25 minutes) played at once, the song having arrived whole, so 6b's continuation didn't run on the iPhone (the user chose not to force it). Not yet measured on the iPhone: run 2 (`docs/DEVICE_TEST_GUIDE.md` § 8): five converted starts at home, F27-6, the bad network, an original on cellular, the system checks not reported in run 1, two sample rates in a row. Not run over the tailnet in this phase.

## 15. One engine (Phase 36, 2026-11-26 to 27)

Phase 36 removed the previous player, the stream proxy and the router, so every song plays through the own engine (`docs/ARCHITECTURE.md` › "Phase 36: one engine"; `phases/36-engine-only.md`). What changed for starts and scrubs:
- **Every kind of song is on the engine,** also offline: a song with no container is read as FLAC and comes back converted if it isn't one, an unsupported format is converted online and waits offline (never a skip), downloads in other codecs and with 3 to 8 channels are read too. The start and scrub rules of § 13 and § 14 are unchanged: a start waits for 0.5 s of audio, a scrub inside what arrived makes no request, a scrub into a converted song's arrived part is made in place.
- **The coordinator's look-ahead hold is gone,** so the next song comes with the current one in one call; the engine still opens it only once the current song is safe. `EngineLookAheadTests` ran before and after the removal (3 of 3 and 5 of 5), and 3 of its 4 tests failed when the engine was made to answer like the old player.
- **The slow-link start** (decision 5): on a link slower than the song, a start, a scrub and a resume wait until the arrived audio lasts 10 s at 0.9 × the measured rate, at most 8 s longer than before (rate taken over the last 2 s). Scenario tests with the paced test server (real seconds; before the rule → with it):

| Link | Start and stalls before | With the rule |
|---|---|---|
| slowLink | start 11.05 s, a stall 0.52 s in | start 14.4 to 15.5 s; no stall in 11 runs (6 of another 13 runs had one of 0.00 to 0.04 s near the song's end) |
| cellular (Phase 35 run 2's link) | start 3.92 s, a stall 0.33 s in, 13.27 s of waits | start 11.8 to 12.1 s (`capped`), one stall at song 3.65 to 3.97 s, 4.5 to 6.1 s of waits |
| nearlyStalled | start 22.29 s | start 29.0 to 29.5 s (`capped`): this link can't keep up |
| home, tailnet (test scale) | 0.094 s, 1.177 s | 0.095 s, 1.143 s: unchanged within noise |

- **The AAC 128 fallback** (decision 6): from the third try on, a song whose tries all failed on the connection (every failure `.network`, the server's address check answered, the phone online, none from a download) is asked as AAC 128, for that song only, with the line "Lower quality · slow connection" in the big player. Tests only so far (`ConnectionFallbackTests`, `EngineConnectionFallbackTests`: a cut at 0 bytes and a stall, then AAC 128 plays).

**iPhone run 1** (the user's iPhone, 2026-11-27, 19:12 to 19:40 UTC, 28 minutes, the one-engine build `1a5a5f2`; read with `scripts/pass_lines.py`; numbers from `phases/36-engine-only.md` › "iPhone run 1"). The user's report: "All wifi checks pass. cellular pass. Bad network defer for another phase. Cellular tests took around 10-20 seconds for FLAC original." The server had moved, so on Wi-Fi the app reached it through the address the log calls `tailscale` (Phase 35's home numbers were on the local address).

| What | Run 1 | Pass line | |
|---|---|---|---|
| Pick to sound, streamed FLAC, Wi-Fi | 6.38 s (the first pick after the first launch from Xcode), 1.34, 1.68 s, and 1.30 s for a song opened ahead and then picked; a reopen at its position after the network returned, 0.92 s | ≤ 2 s median at home (not measured at home) | recorded; pass (the user) |
| Pick to sound, download | FLAC 0.10 s | ≤ 0.5 s | pass |
| Scrub into an arrived part | 6, 0.03 to 0.15 s, no request; two Lock Screen scrubs 0.13 and 0.15 s | no request, ≤ 0.5 s | pass |
| Scrub into a part not yet arrived, Wi-Fi | two in a row: the last request got no answer for 15 s, the song failed as `network` and was reopened at its position | | recorded |
| Joins | 5 (FLAC to download, download to MP3, three FLAC to FLAC), heard clean; one stall of 8.98 s, 2 s after the join into the MP3 | | pass (the user); the stall is R36-2 |
| Cellular, an original (slow-link start) | pick **11.01 s**, then 20 s of playing with no stall; scrub ahead **17.17 s**, 4 new requests, no stall in the next 66 s | no stall at once, times recorded | pass |
| Offline, a streamed song | `network down`, `network up` 5 s later, the song played again by itself 0.92 s after | waits, plays when the network returns | pass |
| Totals | 6 starts, 7 scrubs, 5 joins, 1 stall, 2 `network` failures, 0 engine failures, 0 refusals, 0 fallbacks | | |

What these numbers show:
- **The cellular waits were request answers, not the margin rule.** The rule waited 0.00 s both times (`margin unknown`: the rate wasn't known yet). The pick waited 9.66 s for one answer; the scrub's three searches 5.99, 5.46 and 4.76 s. Phase 35 run 2 had a start at 2.48 s followed by a 9.93 s stall at once, and a scrub ahead at 12.65 s: now no stall within 10 s of a start or scrub with `margin unknown` (0 of 9), at a later first sound.
- **R36-2 (the user: "Record, later phase"):** after the engine stops a request to read elsewhere in the file (a header jump, a scrub, the fill held), the next request's answer was late: 4.76 to 9.66 s four times on cellular, 7.85, 13.20 and 12.56 s on Wi-Fi, once none for 15 s, once 5.5 s for the first 100 KB. That explains the 6.38 s start, the 8.98 s stall and both cellular waits. A request after a finished request, or the first on a connection, never was slow (14 requests, all within 1.12 s); 18 other requests after a stopped one on Wi-Fi took 0.09 to 0.91 s. The cause is a guess (the shared HTTP/2 connection still busy with the stopped request); the log has no connection word. Nothing was changed.
- **iPhone run 1b** (the same day, 20:00 to 20:05 UTC, Wi-Fi, the same build; `phases/36-engine-only.md` › "iPhone run 1b"): a converted song (AAC 256) started after **0.78 s**; four scrubs were reopens of 0.54 to 0.61 s and two were in place (0.09, 0.12 s); two joins with converted songs, heard clean; a streamed MP3 at 48 kHz 0.91 s; a downloaded FLAC with the network down 0.10 s. No stall, no failure.
- **R36-3 (the user: "Record as a candidate"):** two of those reopens were scrubs back to 0:00. A reopen holds only the conversion from its target on, so the beginning, which had arrived before, was asked again (about 0.5 s). By Phase 35's rule.
- **Not measured on the iPhone in Phase 36:** a WAV and a join between two sample rates (run 1b's export had neither; carried by the user into Phase 32's iPhone run), F27-6, and **the bad network** (the AAC 128 fallback and its line), deferred by the user into Phase 32's iPhone run, so rule 4 of 2026-11-21 isn't met in Phase 36, by the user's choice.

## Sources

- Manet Music, App Store release notes: https://apps.apple.com/us/app/manet-music/id6470928235
- WWDC 2020, session 10158, lossless audio in HTTP Live Streaming: https://developer.apple.com/wwdc20/10158
- Apple, "What's new in HLS": https://developer.apple.com/streaming/Whats-new-HLS.pdf
- Apple, "Supporting AirPlay in your app": https://developer.apple.com/documentation/avfoundation/supporting-airplay-in-your-app (read 2026-11-15)
- Apple, `AVSampleBufferAudioRenderer`: https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorenderer (read 2026-11-15)
- Apple, Audio File Stream Services: https://developer.apple.com/documentation/audiotoolbox/audio-file-stream-services (read 2026-11-15)
