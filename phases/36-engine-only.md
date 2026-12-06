# Phase 36 — Playback engine, part 4: one engine; the previous player and the stream proxy removed

**Phase status (2026-11-27, late afternoon): `APPROVED`** by the user ("APPROVE PHASE 36"; tag `phase-36-approved`). The next phase is Phase 32, by the user's choice. Before that, **(2026-11-27, afternoon): `AWAITING_USER_VALIDATION`** — every increment committed, iPhone runs 1 and 1b recorded ("The pass lines after runs 1 and 1b"), the real-renderer suite and the app's tests passed (`docs/PROGRESS.md` › Phase 36 › "The end gate's runs"). The bad network, a WAV and the join between two sample rates are carried into Phase 32's iPhone run by the user; F27-6 stays NOT VERIFIED.

**Status of this file:** written by Claude on 2026-11-25 (late evening), at Phase 35's approval ("approve phase 35"). **Approved by the user with corrections C1 to C8 on 2026-11-26** ("Approve with corrections (Recommended)"; "The user's answers" at the end). The text below is kept as written then. The review, its start decisions and the agents come before any code. Where the user's answers at the start differ from this text, the answers hold; they will be recorded under "The user's answers" at the end of this file.

## Goal
FinMusic plays every song through its own engine (`OwnPlayerEngine` on `EngineOutput`) and nothing else. The previous player (`AVQueuePlayerEngine`), the stream proxy (`StreamProxy`), their tests, and the coordinator's rules that only Apple's player needed are removed. Before the removal, everything the previous player still plays gets a home in the own engine. Phase 35 also carried over two items:
- the channel layout for files with more than 2 channels;
- a start that waits longer when audio arrives slower than it plays.

The user's target stays the one of phases 33 to 35: a pick and a scrub sound within 1 to 2 s, also before the song has fully arrived, with gapless joins, the Lock Screen and the system behaviour of today.

## Origin and what Phase 35 established
- **The plan:**
  - `docs/ROADMAP.md` row 36.
  - Phase 35's start decision 1: "Removal in Phase 36". The removal comes after the user has played with the new default for a while.
  - Phase 35's decision 6: the switch is removed, and the previous player is kept unused for Phase 36.
- **Since Phase 35's router increment,** every song the own engine reads goes to it, on every network (`RoutingPlayerEngine.route(for:networkAccess:)`; `docs/ARCHITECTURE.md` › Phase 35).
- **What the previous player still plays** (the queue reasons in `RoutingPlayerEngine.QueueReason`):
  - **A download the own engine can't read:** AAC or Apple Lossless with more than 2 channels (`EngineAudioFileReader` refuses it as `unsupportedEncoding`), ADPCM WAV, and other codecs. The user's answer was "Old player until Phase 36".
  - **A streamed container with no reader** (`.queue(.notFLAC)`).
  - **A streamed song while offline** (`.queue(.offline)`).
  - **A source that is neither HTTP(S) nor a download.**
  - A codec the own engine can't decode, inside a container it reads, already fails its first open and comes back as a converted song (the user's "Keep as is"). The previous player isn't involved there.
- **Measured on the iPhone 15 Pro (iOS 18.5) in Phase 35** (`docs/PROGRESS.md` › Phase 35; `phases/35-engine-everywhere.md` › "iPhone run 1" and "iPhone run 2"):
  - **Starts:** streamed FLAC median 0.28 s, MP3 0.42 s, downloads 0.10 to 0.15 s, converted songs at home 0.30 to 0.77 s.
  - **Scrubs:** into parts not yet arrived 0.22 s; into arrived parts about 0.10 s; converted reopens 0.44 s.
  - Joins heard clean; F27-1 after 25 minutes.
  - **Run 2, on bad links:**
    - **A cellular original over the tailnet:** sound at 2.48 s, then a 9.93 s stall at once. About 40 KB/s arrived against the 113 KB/s the song needs. A scrub far ahead took 12.65 s.
    - **On "very bad network":** a converted song's first sound came at 23.68 s, followed by stalls. The original never started: five tries got 0 bytes each (−1001), then it gave up with a message.
- **Left NOT VERIFIED at Phase 35's approval:**
  - The Volume Normalization toggle mid-song heard at once. The fix is built and committed, but the user's approval didn't report this check.
  - Two songs of different sample rates in a row. The simulator's mixed-rate join test passes.
  - F27-6, a look-ahead song kept across a suspension of an hour.
  - The full `scripts/test.sh` on the volume fix (the user's "Not needed"). The last full run was on the router build.

## Decisions asked at the start (with options; the recommendation first)
0. **When to start:**
   - (a) Now, if the user has heard no problem with the new default since Phase 35. Any problem heard is fixed first as its own increment.
   - (b) After more listening.
1. **More than 2 channels** (AAC or Apple Lossless, 5.1 and similar):
   - (a) The own engine carries the file's channel layout (`kAudioFileStreamProperty_ChannelLayout`, the `chan` box or chunk) into the renderer's format description and plays the file. The API gotchas are read first.
   - (b) Such files are converted by the server when online. Offline they fail with a message.
2. **Downloads with a codec the own engine doesn't decode** (ADPCM WAV and others):
   - (a) Decoded through Apple's `AudioConverter` where its documentation lists the format (to be checked first). Otherwise, when online, the server's converted song plays instead; offline, the download fails with a message. Never a skip.
   - (b) Always the converted song when online, and a failure with a message offline.
3. **A streamed container with no reader** (`.queue(.notFLAC)`):
   - (a) Asked from the server as a converted song, the same path as a codec the own engine can't decode.
   - (b) A failure with a message.
4. **A streamed song while offline:**
   - (a) The own engine fails it with the same offline failure and message the previous player gives (checked first).
   - (b) Skipped to the next downloaded song.
5. **The slow-link start** (run 2):
   - (a) In this phase. When bytes arrive slower than the song plays, the start waits for a margin set from the measured rate, so it doesn't stall at once. The margin is proven with the `slowLink` and `nearlyStalled` scenario profiles, then measured on the iPhone on cellular and on a bad network.
   - (b) Recorded again and left for a later phase.
6. **An original that gets no bytes after its retries** (run 2's "very bad network"):
   - (a) Kept as now: five tries, then the give-up with its message.
   - (b) The app falls back to a converted song once, at a lower bitrate, and says so.
7. **`RoutingPlayerEngine`:**
   - (a) Removed. The composition hands `OwnPlayerEngine` to the coordinator, and the `PlayerEngine` protocol stays as the test seam.
   - (b) Kept as a one-engine pass-through.
8. **The coordinator's rules shaped by Apple's player** (`holdLookAhead`, the end guard, `keepsNextItemsFromCompeting`; `docs/research/ENGINE_PARITY.md` § 8):
   - (a) Removed where only the previous player needed them. Each removal comes with a test proving the own engine's behaviour unchanged.
   - (b) Kept.
9. **The tests that use the previous player or the proxy:**
   - The package tests: `AVQueuePlayerEngineTests`, the `StreamProxy*` suites, `PlayPauseStateTests`, `LiveStreamProxyTests`, `LivePlaybackProbeTests` and `LiveSeekProbeTests`.
   - The app tests: `GaplessDeviceTests`, `TranscodeStreamDeviceTests`, `LiveDownloadTests` and `LiveArtworkTests`.
   - **Options:**
     - (a) A test that checks something still true is rewritten for the own engine, such as the gapless and transcode device tests and the play/pause state. The rest are deleted with the code.
     - (b) All deleted with the code.
10. **The debug-only Engine Proof screen** (Settings › Privacy & Diagnostics, Debug builds):
    - (a) Kept as a measuring tool.
    - (b) Removed, with its cache folder.
11. **The old queue-reason words in exports:**
    - (a) `scripts/pass_lines.py` keeps reading older exports, and the enum goes with the router.
    - (b) Both kept.

## Scope
1. **A home for every source the previous player plays** (decisions 1 to 4), each with its API gotchas read first, generated test audio, and log lines (numbers, enum words and item tags only).
2. **The slow-link start** (decisions 5 and 6), if chosen for this phase, with scenario tests under the slow-network profiles and log lines for the margin.
3. **The removal:**
   - `StreamProxy`, `AVQueuePlayerEngine`, and the router as decided;
   - their tests, as decision 9 says;
   - the coordinator rules, as decision 8 says;
   - the proxy's start, its listener checks on a scene coming forward and its cache folder in the app (`FinMusic/Composition/PlaybackFactory.swift`, `AppSession`);
   - the proxy-only helpers in `StreamSource.swift`, `ADTSFrames.swift`, `GaplessMeter.swift` and `scripts/test-fast.sh`, where nothing else uses them.

   No file name from server text. Storage paths stay relative to a known base. A cache folder that is no longer used is emptied once at launch, with a test.
4. **The carried checks:** the Volume Normalization toggle mid-song, two sample rates in a row, and F27-6, on the iPhone.
5. **Documents:** `docs/ARCHITECTURE.md` (the playback chapter rewritten for one engine), `docs/research/ENGINE_PARITY.md`, `docs/research/FAST_START.md`, `docs/DEVICE_TEST_GUIDE.md` and `docs/PROGRESS.md`.

## Pass lines (on the iPhone, through the app's player)
| What | Pass line |
|---|---|
| The code | No reference to `StreamProxy` or `AVQueuePlayerEngine` is left in `FinMusic/`, `Packages/` or `scripts/` (except older-export words in the script if decision 11 is (a)). The simulator, signed device and Release builds have 0 warnings. |
| Every kind of song | Streamed FLAC, MP3 and M4A originals, converted songs, and downloads of every kind in the library start and scrub within Phase 35's numbers. A file with more than 2 channels and an unsupported-codec download behave as decided, and are checked with generated files where the library has none. |
| Joins | Gapless between kinds (FLAC → MP3 → AAC download → converted), heard with no gap, tick or repeat. Two sample rates in a row join cleanly (carried). |
| The system | The Lock Screen and remote buttons, 10 minutes locked, an alarm or a call, AirPlay or Bluetooth, and headphones pulled behave as in Phase 35 run 2. |
| Volume Normalization | Toggled mid-song, the level changes at once (carried). |
| Offline | A streamed song while offline behaves as decision 4 says; downloads play. |
| The slow-link start (if decision 5 is (a)) | On cellular or a bad-network profile, a start doesn't stall at once. Its first-sound time and stalls are recorded beside run 2's numbers. |
| F27-6 | A look-ahead song kept across a long suspension plays its join (carried). |

## How the work is divided (the lean scheme the user chose on 2026-11-25)
| Work | Who |
|---|---|
| The removal, the tests rewritten or deleted, the documents | the session itself |
| The channel layout, the codec decisions and the slow-link start (engine work) | an author agent, Opus 5.5, high effort |
| Review of each piece, on its diff only | Sonnet 5.5 high for a small piece; Opus 5.5 high for an engine piece. Fixes are re-checked only |

`scripts/test-fast.sh` runs once per piece. The opt-in real-renderer suite and the full `scripts/test.sh` run once each at the phase's end, after asking.

## Rules for this phase
- The rules of phases 33 to 35 stay:
  - Swift 6 language mode; `@MainActor` for UI models, the coordinator and the engines; the output stays an actor on its serial executor.
  - No `@unchecked Sendable` or `nonisolated(unsafe)`; state is re-checked after every `await`.
  - Tokens only in the `Authorization` header; redirects refused; every logged URL through the redactor; log lines with numbers, enum words and item tags only.
  - Generated test audio; no song text in committed files.
- The process rules of 2026-11-21 (`docs/WORKFLOW.md`): API gotchas first, hostile network tests, log lines and the export-to-table script with each piece, and an iPhone run on a bad network.
- The removal comes last, after every source the previous player plays has a tested home. A failure is never a skip.
- Never hand-edit `project.pbxproj`. If a file the app target lists has to go, that is a GUI step for the user, with exact instructions (the app target uses synchronized folders, so files deleted inside them normally need none). Never push.

## Acceptance and actual verification
- The package and app tests are green, including the scenario tests under the slow-network profiles. The real-renderer suite is run once, after asking.
- The simulator, signed device and Release builds have 0 warnings.
- The pass-line table is filled from the user's iPhone runs (one of them on a bad network) and a Diagnostics export read with `scripts/pass_lines.py`.
- The documents are updated. Then the full `scripts/test.sh` runs once, after asking, and the phase is marked `AWAITING_USER_VALIDATION`.

## Manual user validation (iPhone, Product › Run)
Written from the built app at the end of the phase: the pass lines above, a bad-network run, and the carried checks (the normalization toggle, two sample rates, F27-6).

## Out of scope
- Phase 32's feature requests, including R35-1, a Download action in the big player's "…" menu, and R27-28, a separate quality over Tailscale.
- Phase 28's finishing part and Phase 31 (their own worktrees).
- CarPlay (Phase 21, `BLOCKED`).

## API gotchas (read before the code that relies on each)

### Read for increment 2 (the channel layout), 2026-11-26
Headers from the iOS 27.1 SDK (Xcode 27.1). Experiments on macOS 27.2 with generated tones (a tone per channel, its frequency naming the channel) in a scratch folder outside the repo; `ffmpeg` 9.0.2, `afconvert`, `afinfo` and `AVAudioFile`; `flac` isn't installed. **The iPhone must confirm every decoder and renderer finding below.**
- **The layout is optional and copied.** `CMFormatDescription.h`, `CMAudioFormatDescriptionCreate`: "the channel layout is optional"; "The ASBD, magic cookie, channel layout, and extensions are all copied"; `layoutSize`: "0 if layout is NULL". `CMAudioFormatDescriptionGetChannelLayout` "will return NULL if one does not exist".
- **The struct has a variable length.** `CoreAudioBaseTypes.h`: `mChannelDescriptions[1]` is "a variable length array of mNumberChannelDescriptions elements". A tag or a bitmap needs none (the struct's own 32 bytes, as the mono and stereo tags had); descriptions need 12 + 20 bytes each.
- **The count of a tag** is its low 16 bits (`AudioChannelLayoutTag_GetNumberOfChannels`), "except for kAudioChannelLayoutTag_UseChannelDescriptions and kAudioChannelLayoutTag_UseChannelBitmap". `DiscreteInOrder` and `Unknown` "need to be ORed with the actual number of channels".
- **A layout from a file is untrusted.** `AudioFormat.h`, `kAudioFormatProperty_ValidateChannelLayout`: "useful if the layout has come from an untrusted source such as a file"; `kAudioFormatProperty_NumberOfChannelsForLayout` gives its channels. Both are the check before any layout reaches the renderer.
- **Never `kAudioChannelLayoutTag_Unknown`.** Experiment (muted `AVSampleBufferAudioRenderer`, 1 s of 6-channel 16-bit PCM, rate 1): with `Unknown | 6` the status stayed `rendering`, no error, but the synchronizer's clock read 0.00 for 1.6 s. With no layout, `MPEG_5_1_A`, `AAC_5_1`, bitmap 0x3F, six descriptions, `DiscreteInOrder | 6`, a stereo tag on six channels, `WAVE_7_1` on eight and no layout on eight: rendering, no error, the clock moving, no automatic flush, no output-configuration change.
- **Joins of other channel counts.** Experiment: one renderer given stereo, then 5.1, then stereo (each buffer its own format description), and the same with 6 channels and no layout: rendering, the clock moving through all 3 s, no flush, no configuration change.
- **What is heard is not known from the Mac.** The experiment was muted on a stereo Mac output; whether 6 channels with no layout and with a layout are downmixed the same is for the iPhone (speaker, headphones, AirPods).
- **Spatial audio.** `AVSampleBufferAudioRenderer.h`, `allowedAudioSpatializationFormats`: the default "AVAudioSpatializationFormatMultichannel" means the renderer "will attempt to spatialize any decodable multichannel layout". A 5.1 song with its layout may be spatialized on headphones; stereo and mono are not by default.
- **Apple's FLAC converter gives the file's order.** Experiment: 3 to 8 channels, decoded with `AudioConverter` (as `FLACDecoder` does): every channel in its file position. Its `kAudioConverterOutputChannelLayout` (`AudioConverter.h`: "The property value is an AudioChannelLayout"): 3 `MPEG_3_0_A` (L R C), 4 `WAVE_4_0_B` (L R Rls Rrs), 5 `MPEG_5_0_A` (L R C Ls Rs), 6 `MPEG_5_1_A` (L R C LFE Ls Rs), 7 `WAVE_6_1` (L R C LFE Cs Ls Rs), 8 `WAVE_7_1` (L R C LFE Rls Rrs Ls Rs). That is FLAC's channel assignment (RFC 9639, from memory of the spec), and Apple's file reading of a FLAC without a channel-mask comment names the same (experiment: hand-built FLAC of 3 to 8 channels, `AVAudioFile`).
- **A FLAC may carry a WAV channel mask in a comment.** Experiment: `ffmpeg` 9.0.2 writes the Vorbis comment `WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x…` in the VORBIS_COMMENT block whenever its layout isn't FLAC's default (`-ac N` on raw PCM: 3 channels 0xb, 4 channels 0x107, 5 channels 0x37, 6 channels 0x3f; none for 8, or with `-ch_layout 3.0`), and Apple's FLAC encoder writes one too (0x60f for L R C LFE Ls Rs). Apple's reading honours it (`afinfo`: 0xb "2.1 (L R LFE)", 0x107 "L R C Cs", 0x3f "L R C LFE Rls Rrs"), so the back pair's Rls Rrs seen earlier for `ffmpeg`'s 5.1 FLAC came from its comment. The FLAC walk reads that one comment (a block of at most 16 KiB, between heads it reads anyway) and the reader takes the mask by the WAV rules; a comment block it skips (over 16 KiB) may hold a mask, so a file of 3 to 8 channels then gets no layout (the user's rule for a layout that can't be known); one read without the tag, or no comment block, gets FLAC's default order.
- **Apple's AAC and Apple Lossless decoders give the codec's order, and say so.** Experiment: 5.1 AAC (ADTS, M4A, CAF) and 5.1 Apple Lossless (M4A, CAF) decode as C L R Ls Rs LFE, and the converter's output layout is `AAC_5_1` (`MPEG_5_1_D`), read after the cookie. 7.1 AAC: `AAC_7_1` or `AAC_7_1_B` as written. In every case measured, the converter's output layout matched where each tone came out.
- **A `chan` chunk can disagree with the decoder.** Experiment: `afconvert` wrote a 5.1 Apple Lossless CAF whose `chan` says the source's L R C LFE Rls Rrs while the decoder gives C L R Ls Rs LFE; `AVAudioFile` wrote one whose data is in its buffer's order with `chan` saying that order (`MPEG_5_1_A`), while the decoder again says `AAC_5_1`. `AVAudioFile`'s reading follows the `chan` chunk. So for compressed formats the reader carries the converter's layout, not the file's `chan` box or chunk.
- **Apple's parser doesn't report an MP4's layout.** Experiment: `kAudioFileStreamProperty_ChannelLayout` (`AudioFileStream.h`: "An AudioChannelLayout struct") answered for ADTS, CAF and AIFF but not for M4A (`AudioFile` did); the format list item's `mChannelLayoutTag` did (`AAC_5_1`). Another reason to ask the converter.
- **ADTS with channel configuration 0.** Experiment: `ffmpeg` writes a program config element for layouts AAC has no number for; Apple's parser and converter read it (quad: `Quadraphonic`; hexagonal: `AAC_6_0`), but for `ffmpeg`'s 2.1 the converter says 3.0 (C L R) and `AVAudioFile` refuses the file. Not measured through the reader.
- **ffmpeg's M4A isn't parsed straight through.** Experiment: `AudioFileStreamParseBytes` on `ffmpeg`'s M4A (its `moov` after `mdat`) failed with `'optm'`; the reader already gives the parser `moov` first (Phase 35, 5b).
- **WAV's channel mask.** From memory of Microsoft's `WAVEFORMATEXTENSIBLE`: `dwChannelMask` at byte 20 of the extension's `fmt `; the channels are the set bits' speakers in bit order; bits 0 to 17 are `SPEAKER_FRONT_LEFT` to `SPEAKER_TOP_BACK_RIGHT`, the top bit `SPEAKER_ALL`. Experiment (`afinfo`, `AVAudioFile`): Apple names the back pair (0x10, 0x20) Rls Rrs and the side pair (0x200, 0x400) Ls Rs (0x3F → `WAVE_5_1_B`, 0x60F → `MPEG_5_1_A`, 0x63F → `WAVE_7_1`). A mask with more bits than channels takes the first ones; one with fewer gives the rest no speaker (0x7 on 6 channels: "L R C _ _ _"); a mask of 0 or format tag 1 gives no layout (`afinfo`), and `AVAudioFile` then says `DiscreteInOrder`. `CoreAudioBaseTypes.h` relates the bitmap bits to WAVE's only in comments (`kAudioChannelBit_CenterSurround`: "WAVE: Back Center").
- **AIFF and CAF.** `CAFFile.h`: "'chan' Optional chunk. struct AudioChannelLayout as defined in CoreAudioTypes.h" (big endian, as all of CAF). Experiment: Apple's AIFF writer puts the same struct in a `CHAN` chunk; without `CHAN` or `chan`, Apple's reading gives no layout for 3 to 8 channels: no default order is applied (AIFF-C's own defaults, from memory of the spec, are odd ones no tool follows).
- **`AVAudioFile` writes 6-channel FLAC, AAC (M4A, CAF, ADTS), Apple Lossless (M4A, CAF), WAV, AIFF and CAF** when its settings carry `AVChannelLayoutKey`; `afconvert` refuses 6-channel AAC without `-l` (`'!dat'`). `AVAudioFile` doesn't remap the buffer's channels into the codec's order (`afconvert` does). `AVAudioFormat(standardFormatWithSampleRate:channels: 6)` is nil: more than two channels need a layout.

### Read for increment 3 (Apple's decoder for other codecs), 2026-11-26
Headers from the iOS 27.1 SDK (Xcode 27.1). Experiments on macOS 27.2 in a scratch folder outside the repo, with generated tones (`ffmpeg` 9.0.2's `sine`, re-encoded by `afconvert`, `ffmpeg` and `AVAudioFile`) and hand-built files of seeded random blocks; Apple's own reading (`AudioFile`, `AVAudioFile`, `afinfo`) is the reference. Decoding as `EngineAudioPacketDecoder` does: `AudioConverterNew` to 16-bit integers, `AudioConverterFillComplexBuffer` fed one packet, or 16, per call in the experiments (the reader itself gives about 4,096 samples a call: up to 4,096 µ-law or A-law packets, 64 IMA4, 4 Microsoft ADPCM of 1,012 samples, 12 GSM). **The iPhone must confirm every decoder finding below.**
- **Which formats a converter decodes is a property, not a list in the header.** `AudioFormat.h`, `kAudioFormatProperty_DecodeFormatIDs`: "Returns an array of UInt32 format IDs for formats that are valid input formats for a converter." `CoreAudioBaseTypes.h` names `kAudioFormatULaw` ("µLaw 2:1"), `kAudioFormatALaw` ("aLaw 2:1"), `kAudioFormatAppleIMA4` ("Apples implementation of IMA 4:1 ADPCM"), `kAudioFormatDVIIntelIMA` (`0x6D730011`, "DVI/Intel IMA ADPCM - ACM code 17"), `kAudioFormatMicrosoftGSM` (`0x6D730031`, "Microsoft GSM 6.10 - ACM code 49"), `kAudioFormatMACE3`/`MACE6`, `kAudioFormatMPEGLayer3`; it has **no constant for Microsoft ADPCM**. Experiment: Apple's WAV reading gives every WAV codec the ID `'ms'` << 16 | the format tag (`afinfo`: "ms.."), so Microsoft ADPCM is `0x6D730002`.
- **What the Mac decodes.** Experiment, `kAudioFormatProperty_DecodeFormatIDs` on macOS 27.2: `.mp1 .mp2 .mp3 aac aace aacf aacg aach aacl aacp ac-3 alac alaw apac dvi8 ec-3 flac ilbc ima4 lpcm 0x6D730002 0x6D730011 0x6D730031 opus` and the `p…`/`q…`/`z…` variants, `samr sawb ulaw usac vorb`. **Not** `MAC3`, `MAC6`, `QDMC`, `QDM2` (`AudioConverterNew` answers `'fmt?'`), nor `0x6D730055` (MP3 in WAV). Whether the iPhone lists the same is not known.
- **Apple's encoders are fewer.** Experiment, `kAudioFormatProperty_EncodeFormatIDs`: `ulaw`, `alaw` and `ima4` among them, but not `0x6D730002`, `0x6D730011` or `0x6D730031` (`afconvert -d 'ms\x00\x11'` fails `'fmt?'`). So Apple writes µ-law and A-law in WAV, AIFC and CAF (`AVAudioFile` too, 6 channels with `AVChannelLayoutKey`: a WAV of format tag `0xFFFE` with subformat 7 and mask `0x60F`) and IMA4 in AIFC and CAF; Microsoft and DVI ADPCM WAVs come from `ffmpeg` (`adpcm_ms`, `adpcm_ima_wav`, mono and stereo only); no tool here writes GSM 6.10 (`ffmpeg` has no GSM encoder), so GSM was measured on hand-built frames of random bytes.
- **The channels each decoder takes.** Experiment, `AudioConverterNew` with 1, 2, 3, 6 and 8 channels: µ-law and A-law all of them; IMA4, DVI ADPCM and Microsoft ADPCM 1 and 2 (3 and more `'fmt?'`); GSM 6.10 mono only. Apple's file reading refuses a 6-channel DVI or Microsoft ADPCM WAV (`AudioFileOpenURL` fails) and `afconvert` won't write 6-channel IMA4.
- **The packet shape the converter checks, and what it doesn't.** `AudioFormat.h`, `kAudioFormatProperty_FormatInfo`: the ASBD is "filled out as much as possible". Experiment: Apple's reading builds IMA4 as 34 bytes and 64 frames a channel; µ-law and A-law as 1 byte a sample, 1 frame a packet; DVI ADPCM as the `fmt ` block align and the extension's samples per block (1024 bytes: 1017 stereo, 2041 mono, `(blockAlign / channels − 4) × 2 + 1`); Microsoft ADPCM likewise (1012 stereo, 2036 mono, `(blockAlign / channels − 7) × 2 + 2`); GSM 6.10 as 65 bytes and 320 frames. `AudioConverterNew` refuses frames per packet that don't fit the block (`'fmt?'`, e.g. 1000 for a 1024-byte DVI block) and DVI blocks over 2048 bytes, but takes a DVI ASBD with 0 bytes per packet and an IMA4 one of 70 bytes for 2 channels: the reader checks the bytes per packet itself. Apple's WAV reading refuses samples per block that disagree with the block align, a block align of 0 or 65535, and samples per block of 65535 (`AudioFileOpenURL` fails).
- **The magic cookie.** `AudioConverter.h`, `kAudioConverterDecompressionMagicCookie`: "Required by some formats in order to decompress the input data." Experiment: Apple's WAV reading gives DVI and Microsoft ADPCM a cookie (`kAudioFilePropertyMagicCookieData`) of three atoms: `frma` (12 bytes, the format ID), an atom of the format ID holding the `fmt ` chunk's body as it is (`WAVEFORMATEX` with `cbSize` and the extension: samples per block, and Microsoft's coefficient count and table), and an 8-byte terminator (size 8, type 0); none for µ-law, A-law, IMA4, GSM, or a CAF without a `kuki` chunk. Without a cookie the decoders give the same samples for `ffmpeg`'s files (they use the standard table); a Microsoft ADPCM file with a changed coefficient pair decodes as Apple's reading only with the cookie (without it up to 2480 LSB off).
- **A damaged coefficient table.** Experiment: with the cookie, a table of 0 coefficients, or a `cbSize` of 2 (no table), makes the first decode call fail with `'bada'` (`AVAudioFile` gives 0 samples); 300 coefficients, or 255 and 256 in a `cbSize` that holds them, Apple's reading refuses; 1 to 32 decode. The walk refuses fewer than 1 coefficient, a table its `cbSize` doesn't hold, and a Microsoft ADPCM `fmt ` without one.
- **No decoder delay, whole packets out.** Experiment: every codec above gives exactly the packet's frames on every call, the first one too, and 0 on the end-of-stream call; 16 packets in one call give 16 packets' frames. `kAudioConverterPrimeInfo` is 0 leading and 0 trailing for the ADPCM codecs and not supported (`'prop'`) for µ-law and A-law. Every decode equals `AVAudioFile`'s sample for sample (stereo and mono, 8 and 44.1 kHz, 6-channel µ-law and A-law).
- **Damage.** `AudioConverter.h` says nothing of damaged packets. Experiment: a Microsoft ADPCM block whose predictor index is beyond the table makes that call fail with `'bada'` (`AVAudioFile` stops there); an IMA step index of 200 decodes (clamped, as Apple's reading); random bytes are valid µ-law, A-law, IMA and GSM. So frame counts never show damage here: a failing call does, and that is a failure step.
- **Seeks: some packets depend on the ones before.** `AudioFormat.h`, `kAudioFormatProperty_FormatEmploysDependentPackets`: "zero means that all packets in streams of the specified format are independently decodable"; it answers 0 for every codec above. Experiment: µ-law, A-law, DVI and Microsoft ADPCM decoded from any packet after a reset equal the continuous decode exactly. **IMA4 doesn't:** after a reset its samples differ from the continuous decode by up to 127 LSB to the end of the song, with 0 to 128 packets of pre-roll alike; `AVAudioFile`'s own seek (`framePosition`) differs the same way and equals a reset decode from the target's packet with no pre-roll, sample for sample. GSM 6.10 differs after a reset too. Experiment (hand-built WAVs of seeded random GSM frames; no GSM encoder on the Mac, so real speech is not measured): the target packet's RMS difference from Apple's continuous read, averaged over 187 and 47 targets, about 14,400 and 15,300 with no pre-roll, 2,250 and 2,540 with 1 packet, 410 and 90 with 2, 110 and 40 with 3 (the reviewer's maxima in packet 10, 50 and 120: 54,888 / 1,984 / 48, 65,528 / 20,872 / 1,040, 43,216 / 200 / 160 for 0, 1, 2 packets); never exact with 0 or 1. The reader takes 2 (the user's answer at increment 3's review).
- **Totals.** Experiment, Apple's reading: a WAV's codec total is its whole blocks times the samples per block, and the `fact` chunk is ignored (`ffmpeg`'s `fact` says 88,337 where `AVAudioFile` gives 88,479, the padding of the last block played; a `fact` of 5,000 or 10,000,000 changes nothing). A part block at the end (a `data` size that isn't whole blocks, or a file cut mid-block) is dropped. AIFC's `COMM` frame count holds **packets** for IMA4 (Apple's and `ffmpeg`'s writers: 1,381 for 88,384 frames; `AVAudioFile` gives 1381 × 64), frames for µ-law and A-law (one frame a packet). CAF's `pakt` gives the valid frames for these codecs too (`packets 0`; IMA4 88,337 valid + 47 remainder; Microsoft ADPCM 88,337 + 719), and `AVAudioFile` honours it; Apple's writer puts it before `data`, `ffmpeg` after. Apple's µ-law CAF has no `pakt`.
- **Layouts.** `AudioConverter.h`, `kAudioConverterOutputChannelLayout`. Experiment: the ADPCM decoders say mono or stereo; the µ-law and A-law ones answer nothing (`'fmt?'` to the property's size), also for 6 channels, so the header's layout (WAV mask, `CHAN`, `chan`) is all there is, and Apple's reading follows it (`afinfo`: 5.1 for all three containers).
- **MP3 in a WAV** (`ffmpeg -c:a libmp3lame`, format tag `0x55`): Apple's reading refuses it (`AudioFileOpenURL` fails) and `AudioConverterNew` refuses `0x6D730055`.
- **`AVAudioFile`'s length and its reads can disagree.** Experiment: for `ffmpeg`'s Microsoft ADPCM CAF its `length` is the `pakt`'s 88,337 but reading to that length gives 89,056 samples (the last packet whole); for IMA4 CAF both are 88,337. A `pakt` claiming one valid frame more than the packets hold gives a `length` of 89,057 and a read that fails with `eofErr` (−39) after 89,056. So the tests compare the first `total` samples, and read to the first failure. A `pakt` priming (hand-built, 300 and 500 frames): for IMA4 `AVAudioFile` honours it in its length and its reads (the first sample read is the 301st); for DVI ADPCM in a CAF its length honours it but its reads begin at the file's first sample, the priming not dropped.

### Read for increment 4 (the slow-link start), 2026-11-26
Headers from the iOS 27.1 SDK (Xcode 27.1, `xcrun --sdk iphoneos --show-sdk-path`). Experiments on macOS 27.2 over loopback only (a scratch `NWListener` server sending a status line, then paced chunks; an ephemeral `URLSession` with a data delegate on a serial queue, as `RangeFetcher` and `ProgressiveFetcher` have), the Mac loaded (load average 3 to 25). **Loopback has no round trip, no loss and no congestion control at work: how cellular delivers is for the iPhone.**
- **A delivery has no promised size or time.** `NSURLSession.h`, `URLSession:dataTask:didReceiveData:`: "Tells the delegate that data is available for the delegate to consume", and the data "may be discontiguous"; nothing on batching, a minimum, a maximum or a delay. `countOfBytesReceived` is a task property with no update rate stated. So a rate can only be measured from what has arrived and when the engine looked.
- **Paced bytes come as they are sent; fast bytes come in large lumps.** Experiment: 1,000 B every 10 ms gave 100 deliveries of exactly 1,000 B; 200 B every 10 ms gave 200 B each (a few of 400 to 600 B); 100 B every 1 ms came as 495 deliveries, 100 to 600 B. A body sent as fast as loopback goes (4 MB) came in 10 deliveries of up to 638,976 B (median 492,040 B): one delivery can hold several seconds of a FLAC song, so a rate taken over the first lump, or over a few milliseconds, means nothing. 40,000 B once a second came as one 40,000-B delivery a second: a window shorter than the gap between lumps sees either nothing or a burst. The engine's rate is therefore taken over a window of song seconds (at least 0.5 s, up to the last 2 s), from the first look at which the arrived audio grew, not counting that first lump's bytes.
- **The first data comes with the status line when the server sends them together.** Experiment: status and first data within 0.1 ms of each other, also after a 300 ms first-byte delay. The time to the first byte (the server's, or the tailnet's up to 14 s in Phase 34) is not part of the rate: a rate counted from the request would make a fast link with a slow first byte look slow, so the engine's rate starts at the first growth after the start position is placed.
- **A paced sender is at most as fast as asked.** Experiment: asked 100,000 B/s and 20,000 B/s in 10 ms steps, got 85,000 to 88,000 and 17,500 B/s first to last (`DispatchQueue.asyncAfter` fires late on a loaded Mac, as increment 1 of Phase 35 found). The scenario tests' links are a little slower than their profiles say, never faster; a test's bound on a measured rate needs room.
- **The idle timer.** `NSURLSession.h`, `timeoutIntervalForRequest`: the timer "is reset whenever new data arrives" (Phase 35's finding, still the header's text). A start that waits for a margin while bytes trickle in never times out the request; the coordinator's stall watch likewise counts from the last data (`PlayerEngine.lastDataAt`, 20 s), so a song waiting for its margin isn't failed while bytes arrive. A wait for a margin is capped far below both (15 s and 20 s).
- **The clock for the measure.** `_Concurrency.swiftmodule/arm64e-apple-ios.swiftdoc` (the documentation beside the interface, which itself has no comments): `ContinuousClock` is "A clock that measures time that always increments and does not stop incrementing while the system is asleep."; `SuspendingClock` one that "always increments but stops incrementing while the system is asleep." `mach_time.h`: `mach_continuous_time` is "like mach_absolute_time, but advances during sleep". The engine's waits, `lastDataAt` and its rate all use `ContinuousClock`; a phone asleep in the middle of a wait (not seen while audio plays) would count as time without arrivals, so the rate would look lower and the cap would end the wait. Not measured. (Corrected at the review of increment 4: the first text quoted SE-0329 from memory and said the interface had no documentation.)
- **The cap is seen late, never early.** The same `.swiftdoc`, `sleep(until:tolerance:)`: "If no tolerance is specified then the system may adjust the deadline to coalesce CPU wake-ups", and the tolerance is "a leeway around the deadline"; the output's watch sleeps to a deadline `arrivalPoll` (25 ms) ahead, without a tolerance, while a start waits. A wake-up may so come early or late, but the cap can't be met early: the planner compares the seconds waited, counted from `ContinuousClock.now` at each look, with the cap (`waited >= cap`). A look that comes early only waits again. So the cap is seen at most about one poll after it passes, plus the lateness of a loaded Mac's timers (Phase 35), and the wait in a log line can be a little over the cap. (Corrected at the review of increment 4: the first text said the header says nothing more and put the reason in the sleep's contract.)
- **What isn't known:** how iOS batches deliveries on cellular and Wi-Fi (Apple's headers say nothing; the run 2 figure of about 40 KB/s was the first second only, and a TCP link speeds up after its first round trips, so the first second's rate can understate the rest). Measured on the iPhone with the new log lines.

## iPhone run 1 (2026-11-27, 19:12 to 19:40 UTC, the one-engine build `1a5a5f2`)
From the user's report ("All wifi checks pass. cellular pass. Bad network defer for another phase. Cellular tests took around 10-20 seconds for FLAC original."), the user's answers to the follow-up questions (below, "iPhone run 1, 2026-11-27") and `diagnostics/FinMusic-Diagnostics-20261127T194038Z.txt`, read with `scripts/pass_lines.py` (`build/phase36/pass-lines-run1.txt`, `…-run1-events.txt`; the hours before the run in `…-before-run1.txt`) and `build/phase33/tools/log_lines.py`.

- **The window.** The export's playback log starts on 2026-11-26 at 21:28 UTC. Until 19:12 UTC on the 27th it is the previous build (a `proxy listener` line at 23:02:58): 13 converted starts of 0.65 to 2.58 s (median 1.31 s), 19 joins, no stall, one `failed ahead` after a request without a byte for 59 minutes while the app was suspended. The one-engine build was launched at 19:12:02 and 19:15:34 (`1a5a5f2` was committed at 19:02 UTC); no `proxy` line follows. The run is those 28 minutes.
- **The address.** The server moved (2026-11-27), and on Wi-Fi the app now reaches it through the address the log calls `tailscale` (the word `tailnet` in the table from 19:24:18; `?` before, as the address is logged only when it is checked). Phase 35's home numbers were measured on the local address.

| What | Run 1 |
|---|---|
| The code | Met at increment 6 (no reference left; 0 warnings in the simulator, signed device and Release builds) |
| Every kind of song: streamed originals | FLAC, 4 picks on Wi-Fi: **6.38 s** (the first pick after the first launch from Xcode: the two requests were answered after 0.64 and 0.18 s, then about 100 KB took 5.5 s), 1.34, 1.68 s, and 1.30 s for a song opened ahead and then picked; a reopen at its position after the network returned, 0.92 s. MP3: one, entered by a join (no pick). **Pass** (the user); the starts are 1 to 2 s through the new address, against 0.26 to 0.86 s on the local address in Phase 35. **WAV: not in the export** (run 1b) |
| Every kind of song: converted | **Not in the export on this build** (run 1b). On the previous build, the hours before: 13 starts, median 1.31 s |
| Every kind of song: downloads | FLAC: one pick, 0.10 s, and one scrub, 0.10 s, no request. A downloaded MP3 was opened ahead and not played. **Pass** (the user) |
| Scrubs | Into an arrived part: 6, 0.03 to 0.15 s, no request. Into a part not yet arrived on Wi-Fi: two in a row at 19:23:41 and :42 (to 140.8 s, then 163.0 s of 172.2 s) whose last request got no answer for 15 s; the song failed as `network` at 20 s and was reopened at its position (see "After a stopped request") |
| Joins | 5: streamed FLAC → downloaded FLAC, downloaded FLAC → streamed MP3, and three streamed FLAC → streamed FLAC. **Pass** (the user heard no gap). One stall 2 s after the join into the MP3, for 8.98 s: the MP3 was opened 2 s before the join (the user had scrubbed to the downloaded song's last seconds) and its next two requests were answered after 13.2 and 12.6 s. No join into or out of a converted song on this build (run 1b) |
| Two sample rates in a row | **NOT VERIFIED** (carried again; every song in the export is 44.1 kHz). The real-renderer suite's `join-rates` covers it on the simulator |
| The system | Lock Screen scrubs: 2, 0.13 and 0.15 s. In the background from about 19:28:30 to 19:38:00 through two joins: **pass** by the log. Pause and Play: 7 times. An alarm or a call: **pass** (the user). AirPods, Bluetooth or AirPlay: **pass** (the user; two automatic flushes in the log). **Headphones pulled: NOT VERIFIED on this build** (the user) |
| Volume Normalization | **Pass** (the user: toggled mid-song, the level changed at once; in Phase 35 run 2 it came 2 to 3 s late) |
| Offline | A streamed song: two `network` failures, `network down` 19:24:13, `network up` 19:24:18, and the song played again by itself at its position 0.92 s later: **pass** by the log. **A downloaded song in Airplane Mode and the line "Offline · not downloaded": NOT VERIFIED on this build** (the user) |
| The slow-link start (cellular, Original) | One pick: **11.01 s**, then 20 s of playing with no stall (the bytes arrived at about 145 KB/s against the song's 125). One scrub ahead: **17.17 s**, 4 new requests, no stall in the 66 s to the export. The margin rule waited **0.00 s** both times (`margin unknown`: the rate wasn't known yet). The waits were request answers: 9.66 s at the start, 5.99, 5.46 and 4.76 s in the scrub (see "After a stopped request"). No scrub back and no join on cellular. **Pass** by the pass line (no stall at once; the times recorded) and by the user ("cellular pass"). Run 2 of Phase 35: 2.48 s, then a 9.93 s stall at once; a scrub ahead 12.65 s. Stalls within 10 s of a start or scrub with `margin unknown`: 0 of 9 |
| The AAC 128 fallback (a bad network) | **NOT VERIFIED on the iPhone: deferred by the user** ("Bad network defer for another phase"), carried into Phase 32's iPhone run. Connection fallbacks in the export: 0 chosen. Rule 4 of 2026-11-21 (an iPhone run on a bad network in each phase with network pass lines) is not met in this phase, by the user's choice |
| F27-6 | **NOT VERIFIED** (carried again; the run was 28 minutes) |
| A file with more than 2 channels, an unsupported-codec download | Not run on the iPhone (the library has none); checked with generated files in the tests of increments 2 and 3 |

Totals for the window: 6 starts, 7 scrubs, 5 joins, 1 stall, 2 failures (`network`), 0 engine failures, 0 recoveries, 0 unsupported-format refusals, 23 songs opened (17 streamed FLAC, 1 streamed MP3, 3 downloaded FLAC, 2 downloaded MP3).

### After a stopped request, the next one's answer is late (R36-2, recorded for a later phase)
The engine asks for a song "from here to the end" and stops that request when it needs bytes elsewhere (the jump over a large block in a FLAC's header, a scrub, the look-ahead's fill held). In this run the request **after a stopped one** was slow eight times and one more got no answer; a request after a finished one, or the first on a connection, never was:

| When (UTC) | Network | After | The next request |
|---|---|---|---|
| 19:15:04 | Wi-Fi | #1 stopped at 10 KB (header jump) | answered in 0.18 s, then about 100 KB in 5.5 s (the 6.38 s start) |
| 19:21:28 | Wi-Fi | #1 stopped (fill held), a song opened ahead | answered after 7.85 s (nothing heard: the song wasn't playing yet) |
| 19:23:42 | Wi-Fi | #3 stopped after 2.26 MB in 4.6 s, #4 stopped with 0 bytes (two scrubs) | no answer for 15 s (the `network` failure) |
| 19:24:29, 19:24:43 | Wi-Fi, 11 s after the network returned | #1 and #2 stopped (fill held) | answered after 13.20 s and 12.56 s (the 8.98 s stall) |
| 19:38:45 | cellular | #1 stopped at 11 KB (header jump of 500 KB) | 9.66 s (the 11.01 s start) |
| 19:39:15 to 19:39:27 | cellular | #2, #3, #4 stopped (the scrub's search) | 5.99, 5.46, 4.76 s (the 17.17 s scrub) |
| 19:39:32, 19:39:38 | cellular | #5 and #6 **finished** | 0.13 s each |
| the rest of the run | Wi-Fi | stopped (fill held, header jump, scrubs) | 0.09 to 0.91 s, 18 times (counted in the log's order, both open songs together) |
| the whole run | both | a finished request, or none (14 requests) | 0.08 to 1.12 s |

- **Not proven.** The log has no protocol or connection word per request. A guess that fits: the stopped request's bytes, or its flow-control credit, still occupy the shared HTTP/2 connection, so the next answer waits behind them; it shows when the link is slow (cellular, or the tailnet just after it reconnects). Phase 27's R29-B finding 2 (requests on a reused HTTP/2 connection without an answer, on cellular over the tailnet, while skipping) and Phase 35 run 2's scrub into a song's last seconds (15 s without a byte) look the same.
- **The user's answer:** "Record, later phase (Recommended)". Candidate **R36-2**: first log each request's protocol and whether its connection was new or reused, then, for example, a fresh connection after a stopped request, fewer stops (reading through a short jump), or bounded ranges.

- **Where the stops at a start come from** (read in `RangeFetcher` for this record): a read up to 2 MiB ahead of the running request is served by it (`Options.reachAhead`), but the header probe's jump over a picture gives a reach of its own (`read(_:reachAhead:)`), and a song opened ahead ends its request when its fill is held. Those are the two stops each start makes.

## iPhone run 1b (2026-11-27, 20:00 to 20:05 UTC, the same build)
The user's report: "1 seemed to pass, although when i go to the very beginning of the song it almost seems like its not starting from the already downloaded part and reloading it. 2 pass 3 pass 4 headphone pull pass, airplane pass, different sample rate pass. 5 shared". The export: `diagnostics/FinMusic-Diagnostics-20261127T200545Z.txt` (`build/phase36/pass-lines-run1b.txt`, `…-run1b-events.txt`, the window from 19:40:39 UTC). On Wi-Fi through the address `tailscale`; Wi-Fi Streaming set to AAC 256 for steps 1 and 2.

| What | Run 1b |
|---|---|
| A converted song: first sound | one pick, **0.78 s**. **Pass** |
| A converted song: scrubs | 4 reopens (a new conversion from the target), 0.54 to 0.61 s: two ahead of what had arrived (to 94.8 s and 58.7 s) and **two back to 0:00** (the user's note, below). 2 in place, 0.09 and 0.12 s, once the song had arrived whole. **Pass** (each within 2 s) |
| Joins with a converted song | 2: downloaded FLAC → converted, converted → converted. **Pass** (the user). With the quality at AAC 256 the third song was converted too, so no join from a converted song into an original is in the export |
| A WAV | **NOT VERIFIED.** The export has no WAV: the song picked for step 3 is a streamed MP3 at 48 kHz by the server's word (0.91 s; 3 scrubs in place, 0.08 to 0.10 s). The user: pass. Carried into Phase 32's iPhone run by the user |
| Two sample rates in a row | **The join is NOT VERIFIED.** That 48 kHz song was picked after 44.1 kHz songs and played (a new start, not a join). The user: pass. The join is carried into Phase 32's iPhone run by the user |
| Headphones pulled | **Pass** (the user) |
| Offline | `network down` 20:04:52; a pick at 20:04:55 that waited; a downloaded FLAC picked at 20:05:00 played after 0.10 s; `network up` 20:05:40. **Pass** (the user and the export) |

Totals for the window: 3 starts, 11 scrubs (7 in place, 4 reopens), 2 joins, 0 stalls, 0 failures, 0 engine failures, 0 refusals, 0 fallbacks chosen.

### A scrub back before a reopened conversion's start asks the server again (R36-3, recorded for a later phase)
- **What the user saw, in the log:** the converted song started at 0:00 and 1.29 MB (about 40 s) had arrived when the user scrubbed to 94.8 s. That is beyond what had arrived, so the coordinator reopened the song there: a new conversion that begins at 94.8 s, and the first one's bytes were let go. The scrub back to 0:00 then lay before the held stream's start, so it was a reopen too (0.52 s). The same again: to 58.7 s (0.46 s), back to 0:00 (0.50 s). The last two scrubs were in place because the whole song had arrived by then.
- **By the rule of Phase 35** (`phases/35-engine-everywhere.md`, the decision "Fetched once from the start position and kept as they arrive; … a scrub beyond it is the coordinator's reopen at that position"). Nothing is wrong by the pass line (2 s).
- **The user's answer:** "Record as a candidate (Recommended)". Candidate **R36-3**: keep the part that already arrived across a reopen, so a scrub back into it needs no request.

## The pass lines after runs 1 and 1b (2026-11-27)
| What | Result |
|---|---|
| The code | **Met** (increment 6: no reference left; 0 warnings in the simulator, signed device and Release builds) |
| Every kind of song | **Met for what the library has, except WAV.** Streamed FLAC: 1.34 to 1.68 s through the server's new address (one of 6.38 s, R36-2). Streamed MP3: 0.91 s. Converted: 0.78 s; reopens 0.54 to 0.61 s. Downloaded FLAC: 0.10 s. Scrubs in place: 13, 0.03 to 0.15 s. **WAV: NOT VERIFIED on the iPhone**, carried into Phase 32's run. No M4A original in the library (its 2 AAC songs play converted, R36-1). More than 2 channels and the other codecs: generated files in the tests of increments 2 and 3 |
| Joins | **Met by ear** (the user): 7 joins, among streamed FLAC, downloaded FLAC, streamed MP3 and converted songs. One stall 2 s after a join (R36-2). **Two sample rates in a row: the join is NOT VERIFIED on the iPhone**, carried into Phase 32's run; the real-renderer suite covers it on the simulator |
| The system | **Met:** Lock Screen scrubs, about 9.5 minutes in the background through two joins (the export); an alarm or a call, AirPods or Bluetooth or AirPlay, headphones pulled (the user) |
| Volume Normalization | **Met** (the user: the level changed at once) |
| Offline | **Met:** a streamed song waited and played again by itself; a downloaded song played with the network down |
| The slow-link start | **Met on cellular** (no stall at once; 11.01 s and 17.17 s recorded beside Phase 35 run 2's 2.48 s with a 9.93 s stall). The waits were request answers (R36-2), not the margin rule. **No bad-network profile was run** |
| F27-6 | **NOT VERIFIED** (carried again; not run) |
| Acceptance: an iPhone run on a bad network (the AAC 128 fallback and its line) | **Not met in this phase, by the user's choice:** deferred, carried into Phase 32's iPhone run |

## The user's answers (2026-11-26, at the phase's start)

Asked with options, the recommendation first. The user chose the recommended option every time except decision 6, where they wrote their own answer.

- **State validated at the start (read-only, 2026-11-26, about 05:10 UTC):**
  - `main` was clean at `2aa914b`, the commit tagged `phase-35-approved`.
  - The Phase 28 worktree (`fde5adb`) and the Phase 31 worktree (`5d9231f`) were not touched.
  - Xcode was 27.1 (27A9275), and the iPhone 18 Pro Max simulator existed (shut down).
  - `scripts/test-fast.sh` ran 1266 tests in 128 suites, all passing after 35.447 seconds; the script's own test passed (`build/phase36/test-fast-00-baseline.log`, load about 6).
  - No difference from `docs/HANDOFF.md` § 2 and § 3.
- **0. When to start:** to "have you heard any problem with playback since Phase 35?" the user chose **"No problem, start now (Recommended)"**.
- **The file:** to "Do you approve phases/36-engine-only.md with my corrections C1 to C8?" the user chose **"Approve with corrections (Recommended)"**. The corrections, found by reading the code at the start, hold where they differ from the text above:
  - **C1. More than 2 channels already reach the own engine for FLAC, PCM and ADTS.**
    - `FLACStreamInfo` takes up to 8 channels, the PCM reader 1 to 8, and 5a's ADTS reader 1 to 8.
    - The renderer gets no channel layout for them: `EngineSampleBuffers.format` sets layout size 0 for more than 2 channels.
    - Only `EngineAudioFileReader` (MP4, CAF) refuses more than 2.
    - So decision 1 covers every reader. What Apple's renderer does with a format of more than 2 channels and no layout has never been checked.
  - **C2. The "converted online" fallback already exists.**
    - A download that fails as `.unsupportedFormat` sets `skipLocal` in the coordinator (`handleFailure`), and `RecoveryPolicy` retries at once as a converted song.
    - Offline, the coordinator shows "Waiting for network" (`waitForNetwork`), not a failure message.
    - So option (b) of decisions 1 and 2 needs only routing and tests. But without a decoder such a download no longer plays offline, against the invariant "completed download files work offline" (`docs/ARCHITECTURE.md` › "Reliability and safety invariants", 3).
  - **C3. `.queue(.notFLAC)` happens only for a song with no container in the library.**
    - The containers `DirectPlayPolicy.containers` streams directly are exactly those `EngineReaderKind.forContainer` reads.
    - `JellyfinStreamClient` converts any other container, and tries a song without one directly (`canPlayDirectly(nil)` is true).
  - **C4. A streamed song never opens offline today.**
    - `load` waits for the network when the current song isn't downloaded, and `handleFailure` does the same for a `.network` failure while offline.
    - Only look-ahead songs reach `.queue(.offline)`.
    - Option (b) of decision 4 (skip ahead) goes against the product rule "never skip an unavailable song".
  - **C5. Nothing needs a home for "a source that is neither HTTP(S) nor a download".**
    - No stream client in the app makes one: `JellyfinStreamClient` uses the verified alias's `http(s)`, and the sample library and downloads are `.local`.
    - Only tests make them (`GaplessMeter`, the queue engine's tests), so they go with the removal.
    - `.queue(.notDirect)` can't happen.
  - **C6. The proxy and the queue engine have no cache folder.**
    - `StreamProxy` keeps a song in memory, and `AVQueuePlayerEngine` writes no files.
    - The rule "a cache folder no longer used is emptied once at launch" applies only if the Engine Proof screen goes (decision 10: it stays).
    - `OwnEngine/` stays.
  - **C7. The removal list, corrected:**
    - `ADTSFrames.sampleRates` stays (`EngineFrameRun` uses it); `ADTSFrames.Index` and its tests go.
    - Added: `GaplessMeter` with `GaplessMeasurementTests`, the app's `GaplessDeviceTests` and `scripts/gapless.sh`; `PlaybackSystem.networkAccessForEngine` (only the router reads it); the `--skip StreamProxy` line in `scripts/test-fast.sh`; the comments that name the proxy (`FinMusicApp.swift`, `PlaybackFactory.swift`, `StreamSource.swift`, `PlayerEngine.swift`, `PlaybackCoordinator.swift`).
    - The pass line "no reference left" also covers `FinMusicTests/` and `FinMusicUITests/`.
  - **C8. Decision 8 is mostly the look-ahead hold.**
    - It means `holdLookAhead`, `releaseLookAhead`, `lookAheadSettle`, `lookAheadHeld` and the protocol method `keepsNextItemsFromCompeting(with:)`. The own engine always answers true, so the hold never holds its songs.
    - The "end guard" after a seek is inside `AVQueuePlayerEngine` and goes with it.
    - `appBecameActive`, `checkStreams`, `removeItems(keepingDownloadOf:)`, `rebuild` and the stall watch stay: the own engine uses them.
- **1. More than 2 channels:** **"Carry the layout (Recommended)"**.
  - Every reader passes the file's channel layout into the renderer's format description: FLAC's fixed order by channel count, WAV's channel mask, AIFF's default, the `chan` box or chunk, ADTS's channel configuration.
  - The MP4/CAF reader lifts its 2-channel bound.
  - The API gotchas are read first, and it is tested on the real renderer.
- **2. Downloads in a codec the own engine doesn't decode:** **"Apple's decoder first (Recommended)"**. They are decoded with `AudioConverter` for the formats its headers list (checked first). What it can't decode falls to C2's path: the converted song online, waiting for the network offline. Never a skip.
- **3. A streamed original with no container:** **"Converted song (Recommended)"**. It goes to the own engine, which fails it at once as `.unsupportedFormat` without a request. The coordinator's existing rule then retries it as a converted song. With a test.
  - **Corrected at increment 1 (2026-11-26):**
    - The session's description above was wrong in one point: the own engine reads a direct source with no container as FLAC (`OwnPlayerEngine.readerKind(for:)`, the rule from before Phase 35). Such a song costs one request for its first bytes and does not fail "at once without a request"; only a container with no reader does.
    - Asked "Which do you want?", the user chose **"Keep the FLAC try (Recommended)"**. A FLAC without a container plays as the original; anything else fails on its first bytes as `.unsupportedFormat` and comes back as the converted song. No engine change.
- **4. A streamed song while offline:** **"Same as today (Recommended)"**. It goes to the own engine, whose fetch fails as `.network`. The coordinator then does what it does now: "Waiting for network", resumed when the network returns. With a test.
- **5. The slow-link start:** **"In this phase (Recommended)"**. When bytes arrive slower than the song plays, the start waits for a margin set from the measured rate, so it doesn't stall at once. It is proven with the `slowLink` and `nearlyStalled` scenario profiles, then measured on the iPhone on cellular and on a bad network.
- **6. An original that gets no bytes after its retries.** The user's own words: "i think if we have a way to determine that it is the connection's problem then doing an attempt with the lowest quality automatically as a last resort would be nice for someone lazy." Two follow-up questions, asked with options:
  - **When:** **"After two tries"** (not the recommended "after the tries"). From the third try on, the song is asked for as the server's AAC 128 kbit/s conversion, the app's lowest quality. The remaining tries run at that quality; only if they fail too does the song give up, with today's message.
  - **The test for "the connection's problem":**
    - each try failed with a network error (a timeout, 0 bytes, or bytes slower than the song plays);
    - the server's address check still answered (server up, session valid);
    - the phone isn't offline (offline still waits for the network);
    - the song isn't already at AAC 128 and isn't a download.
  - **How long:** **"This song only (Recommended)"**. Only the song that failed plays at 128; the next song asks for the normal quality again. The player's status line says it plays at a lower quality because of the connection (wording asked at that increment), and the log records it with enum words only.
- **7. `RoutingPlayerEngine`:** **"Remove it (Recommended)"**. The composition hands `OwnPlayerEngine` to the coordinator, and the `PlayerEngine` protocol stays as the test seam. `PlaybackSystem.networkAccessForEngine` goes too.
- **8. The coordinator's rules shaped by Apple's player:** **"Remove them (Recommended)"**. They are removed where only the old player needed them (C8), each removal with a test proving the own engine's behaviour unchanged.
- **9. The tests:** **"Rewrite what's true (Recommended)"**.
  - Rewritten for the own engine: `PlayPauseStateTests` (the button and the player in step); `LiveDownloadTests` and `LiveArtworkTests` switched to the own engine.
  - Deleted with the code: `AVQueuePlayerEngineTests`, the `StreamProxy*` suites, `LiveStreamProxyTests`, `LivePlaybackProbeTests`, `LiveSeekProbeTests`, `GaplessMeter` with `GaplessMeasurementTests`, `GaplessDeviceTests` and `scripts/gapless.sh`, and `TranscodeStreamDeviceTests`. The real-renderer suite and the converted-song suites cover those tests.
- **10. The Engine Proof screen:** **"Keep it (Recommended)"**. It stays as a measuring tool, with its temporary folder.
- **11. The old queue-reason words:** **"Script keeps them (Recommended)"**. `scripts/pass_lines.py` still reads older exports, and its test keeps a line of each word. The `QueueReason` enum goes with the router.
- **Agents:** **"Confirm lean scheme (Recommended)"**.

  | Work | Who |
  |---|---|
  | Offline routing, the no-container case, the AAC 128 fallback, the router and coordinator rules, the removal, the tests, the documents | the session (Opus 5.5) |
  | The channel layout, Apple's decoder for the WAV codecs, the slow-link start (engine work) | one author agent, Opus 5.5, high effort |
  | One review per piece, on its diff only; fixes re-checked only | Sonnet 5.5 high for a small piece; Opus 5.5 high for an engine piece |

  Commit messages end with "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>".
- **Increment 2 (the channel layout), 2026-11-26:** three questions from the author's report, asked with options; the user chose the recommendation each time.
  - **3 to 8 channels with no known layout** (a WAV without a channel mask; an AIFF or CAF without a `CHAN`/`chan` chunk; a layout that fails Apple's check or names another count): **"No layout, as today (Recommended)"**. Nothing is attached, as in Apple's own file reading; it played on the Mac. `kAudioChannelLayoutTag_Unknown` is never sent (with it, the Mac's renderer clock never moved).
  - **AAC or Apple Lossless whose `chan` box or chunk disagrees with the decoder's order:** **"The decoder's (Recommended)"**. The layout is the one Apple's converter says it outputs.
  - **Spatial audio for multichannel songs:** **"Renderer default (Recommended)"**. FinMusic sets nothing, so a 5.1 or 7.1 song may be spatialized on headphones; mono and stereo stay as before.
  - **The review's MUST FIX** (an ffmpeg FLAC names its speakers in a `WAVEFORMATEXTENSIBLE_CHANNEL_MASK` comment, which Apple's file reading honours; the engine skipped it and attached FLAC's default order, e.g. a 2.1 file's LFE as a centre): asked "What should the fix do?", the user chose **"Read the tag's mask (Recommended)"**.
    - The header walk reads the first comment block (8 B to 16 KiB, every length checked) and the WAV mask table names the speakers.
    - A block over 16 KiB that the walk skips gives no layout for 3 to 8 channels: the session applied the user's rule "unknown → no layout" here.
- **Increment 3 (Apple's decoder for other codecs), 2026-11-26:** four questions from the author's report, asked with options before the review; the user chose the recommendation each time.
  - **A WAV `fact` count that disagrees with the data:** **"Trust fact (Recommended)"**. `fact` is used only when it ends inside the last block, so the encoder's padding is cut and the end and gapless joins are exact; otherwise the whole blocks count. Apple's own reading ignores `fact` and plays the padding.
  - **GSM 6.10:** **"Decode it (Recommended)"**. Starts and ends are exact; a seek's values are not verified on real speech (the Mac has no GSM encoder).
  - **A codec the Mac decodes that the iPhone might not:** **"Keep as is (Recommended)"**. A refusal of Apple's converter at the open takes C2's path; the iPhone run confirms each codec from the `codec …` and `unsupported format: …` log lines.
  - **Downloads the previous player plays that the own engine still won't** (a MOV with a version 2 sound description, fragmented MP4, a `moov` over 32 MiB, MP3, FLAC, AC-3, Opus and other codecs inside MP4 or CAF, RF64/BW64/RIFX WAV, a file cut before its header ends, more than 8 channels, and similar): **"Accept, count first (Recommended)"**. They play converted online and wait for the network offline. Before increment 6 the session counts which of them the user's library has (read-only, asked first), and the user decides then.
  - **After the review (no MUST FIX; four SHOULD FIX, five NITs):** asked how a GSM 6.10 seek should settle (1 packet of pre-roll was built; the reviewer measured it far off straight playback on random frames, 2 packets close), the user chose **"2 packets (Recommended)"**. Asked which findings to fix, **"All of them (Recommended)"**: the GSM pre-roll with a test that bounds it, a CAF with priming tested, a test check that could never fail replaced (also in `EngineHomesTests`), a large `kuki` no longer refusing a PCM CAF, and the NITs (refusals counted once per song in `scripts/pass_lines.py`, a CAF refusal labelled `caf`, doc and dead-branch fixes).
- **Increment 4 (the slow-link start), 2026-11-27:** five questions from the author's report, asked with options before the review; the user chose the recommendation each time.
  - **The cap** (how much longer than today's rule a start or a resume may wait for its margin): **"8 s (Recommended)"**. On run 2's cellular link (a scenario profile at 40/113 of the song's rate) about 4 s of playing before the first stall, against 0.3 s before.
  - **The horizon** (how long the arrived audio should last at the measured rate): **"10 s (Recommended)"**, or to the song's end if that comes sooner.
  - **A song whose link can never keep up:** **"Wait up to the cap (Recommended)"**, then start and stall later.
  - **The resume after a stall:** **"Same margin rule (Recommended)"**.
  - **The rate window:** **"2 s (Recommended)"**. A link that speeds up after its first second starts up to about a second later than with 1 s.
  - **After the review (no MUST FIX; two SHOULD FIX, five NITs, one question):** asked about a slow link whose first lump alone meets the 0.5 s rule (the rate not yet known, so the start goes as before), the user chose **"Keep, read the iPhone (Recommended)"**: the iPhone runs show it in `scripts/pass_lines.py`'s row of stalls within 10 s of a start with margin `unknown`. Asked whether the margin should leave headroom, **"0.9 × the rate (Recommended)"**: the margin is planned with 90 % of the measured rate when that rate is below 1 (fast links unchanged). Asked which findings to fix, **"All of them (Recommended)"**: a scenario test that was flaky under load asserts what the rule promises; a test pins that the app's player has the rule on; the NITs (a misplaced doc comment, the `ContinuousClock` gotcha cited from the SDK's `.swiftdoc`, a test bound that passed without the rule, the meter's restart on a refill or recovery documented and tested, duplicated restart code).
- **Increment 5 (the AAC 128 fallback) and the library count, 2026-11-27:** asked with options at the start of the Fable 5.2 orchestrator's session, after the state was validated; the user chose the recommendation each time.
  - **Start, and three tests that missed in the first quick run** (`aNextSongReplacedWhileTheCurrentOneStallsFollowsIt`, `aRecoveryDuringAStallStartsFromTheClockOnceTheBytesArrive`, `aLinkTheMarginCoversPlaysWithoutAnEarlyStall`; each passed alone 3 of 3 and in a second full run): **"Start, record the three (Recommended)"**. They join the list of load-dependent tests; no test or code is changed for them. An Opus 5.5 high agent writes increment 5 and a Sonnet 5.5 high agent reviews its diff.
  - **The status line's wording:** **"Lower quality · slow connection (Recommended)"**.
  - **Where it shows:** **"Big player, whole song (Recommended)"**. The line shows in the big player for as long as that song plays at AAC 128; the small player keeps the artist name.
  - **How the library's unreadable kinds are counted** (the answer "Accept, count first" of increment 3): **"Read-only live probe (Recommended)"**. An opt-in test through `scripts/test-live.sh` with the test account from the environment: GET requests only, printing only counts per container, codec and channel count. It can't see a fragmented MP4 or an oversized header; those stay uncounted. It runs after increment 5.
  - **Six questions from the author's report of increment 5,** asked with options before the review; the user chose the recommendation, which is what was built, each time.
    - **Which try is the first at AAC 128:** **"The second retry (Recommended)"**. The first open is try 1, one retry runs at the normal quality, and the song falls back at "Reconnecting… (2 of 5)". That retry is also the first that checks the server's addresses again. A song so gets 2 tries at the normal quality and 4 at AAC 128.
    - **"Try Again" after the give-up:** **"Stay at AAC 128 (Recommended)"**.
    - **The network changes or returns while a song is at AAC 128:** **"Stay at AAC 128 (Recommended)"**. The song finishes at AAC 128; the next song asks for the normal quality.
    - **A song that plays a moment and fails again:** **"From its last sound (Recommended)"**. The failed tries are counted from the song's last sound, as the retry counter is.
    - **The address check answers but moves to another address on that try:** **"AAC 128 anyway (Recommended)"**.
    - **The big player's lines:** **"Only the new line (Recommended)"**. "Lower quality · slow connection" replaces "Converted to AAC … kbps by your server" for that song.
    - Following from the earlier answers, not asked again: a pause, a scrub or coming back to the app keeps the song at AAC 128 with its line; a cellular setting of AAC 256 falls back to AAC 128 too; while the fallback try opens, "Reconnecting…" and "Loading…" keep showing.
  - **After the review (one MUST FIX, six SHOULD FIX, notes, three questions):** asked with options; the user chose the recommendation each time.
    - **Which findings to fix:** **"All of them (Recommended)"**: the lower-quality state cleared on a sign-out and an account switch (with three older per-song flags that leaked the same way), the missing tests, the `#expect` rule, and the new line's text size.
    - **A song at AAC 128 whose download finishes while it is current:** **"The downloaded file (Recommended)"**. The next reopen plays the file at full quality and the line disappears. (Built first as "stays at AAC 128".)
    - **The same song started again from its beginning:** **"Normal quality (as built) (Recommended)"**.
    - **After a relaunch:** **"Normal quality (as built) (Recommended)"**. The state isn't saved.
- **The library count and increment 6, 2026-11-27:**
  - **Before the probe ran,** shown what it sends and prints and asked "Run the read-only library format probe against your server now?", the user answered that the server had moved to another address, reachable with the same test account, and gave it. The session ran the probe once at that address (given for that run only, written to no file) and didn't change `.env.test`.
  - **The count** (`docs/PROGRESS.md` › Phase 36 › "The library's formats counted"): 980 songs, 970 read, 0 refused, 0 unknown, 10 converted (8 Ogg; 2 AAC songs under the server's MP4-family container word).
  - **Start increment 6:** **"Start the removal (Recommended)"**. An Opus 5.5 high agent does the removal in one piece and a Sonnet 5.5 high agent reviews its diff.
  - **The 2 AAC songs the app converts because of the server's container word `mov,mp4,m4a,3gp,3g2,mj2`:** **"Keep as is, note it (Recommended)"**. They stay converted, as before Phase 36; reading that word as MP4 is a candidate for Phase 32's list (R36-1).
  - **Four questions from the author's report of increment 6,** asked with options before the review; the user chose the recommendation each time.
    - **Four opt-in live tests in `LivePlaybackProbeTests` (a suite on the delete list) that don't involve the old player** (media fields, MP3 gapless tags, silence at album edges, artwork through the stream client): **"Keep the four (Recommended)"**. They move to `LiveMediaProbeTests`; the three tests that loaded streams through Apple's player are deleted.
    - **The old `PlayPauseStateTests` test about Apple's player reporting rate 0 for a moment:** **"Drop it (Recommended)"**.
    - **A source that is neither a server stream nor a download** (only tests make one): **"Fail as it does now (Recommended)"**. It fails cleanly, the coordinator retries and gives up with a message, never a skip; no new guard.
    - **Tooling:** **"1 and 2 as built, drop 3 (Recommended)"**. For new exports `scripts/pass_lines.py` counts a song as engine `own`; the retired `--with-proxy` option of `scripts/test-fast.sh` is an error; the checks for a removed log line, which could never fail, are removed from `EngineLookAheadTests`.
  - **After the review of increment 6 (no MUST FIX; five SHOULD FIX, all stale comments or document lines; notes; two questions):** asked with options; the user chose the recommendation each time.
    - **Which findings to fix:** **"All of them (Recommended)"**, including five MP3 test fixtures only the deleted gapless device tests loaded.
    - **An opt-in live test in `LiveDownloadProbeTests` that measures a seek with Apple's `AVPlayer`:** **"Delete that one test (Recommended)"**.
    - **A look-ahead song that fails and is opened again at its turn, with the real coordinator and the real engine together:** **"Add the test (Recommended)"**.
- **iPhone run 1, 2026-11-27** (the second Fable 5.2 orchestrator's session). The user's report: "All wifi checks pass. cellular pass. Bad network defer for another phase. Cellular tests took around 10-20 seconds for FLAC original." Seven questions, asked with options in two rounds; the user chose the recommendation where one was given.
  - **The export** (none was in `diagnostics/` yet): **"I'll share it now (Recommended)"**. `diagnostics/FinMusic-Diagnostics-20261127T194038Z.txt`.
  - **The 10 to 20 s on cellular** (asked before the export was read, with the session's guess that the slow-link rule was waiting): **"Accept, record it (Recommended)"**. The export showed the guess was wrong (the rule waited 0.00 s), so the session asked again with what the export shows:
  - **After a stopped request the next one's answer took 5 to 10 s on cellular:** **"Record, later phase (Recommended)"**. Candidate R36-2 ("iPhone run 1" › "After a stopped request"). The question said such answers took 0.1 to 0.7 s on Wi-Fi; read further, the export has slow cases on Wi-Fi too (five) (the table there), which the session told the user in its report.
  - **The bad-network check** (the AAC 128 fallback and its line, checklist steps 9 and 10): deferred by the user; asked which phase carries it, **"Phase 32's iPhone run (Recommended)"**. In Phase 36 it is NOT VERIFIED on the iPhone.
  - **"All Wi-Fi checks pass": which of the carried checks were run and passed** (several could be ticked; what is left unticked is NOT VERIFIED, not failed): the user ticked **"Volume Normalization"** only. Not ticked: two sample rates in a row, F27-6, and "All of step 5 and 6".
  - **Which of step 5 and 6 were done and worked** (asked after the export, which can't show them): the user ticked **"An alarm or a call"** and **"AirPods, Bluetooth, AirPlay"**. Not ticked: headphones pulled, a downloaded song while offline.
  - **A converted song and a WAV, which the export doesn't have on this build:** **"A short run 1b (Recommended)"**. The checklist is `docs/DEVICE_TEST_GUIDE.md` § 9 › "iPhone run 1b".
- **iPhone run 1b, 2026-11-27.** The user's report is quoted under "iPhone run 1b". Two questions, asked with options:
  - **The scrub back to a converted song's beginning that reloads:** **"Record as a candidate (Recommended)"**. Candidate R36-3.
  - **The WAV and the join between two sample rates, which the export doesn't have:** **"Carry to Phase 32's run"** (not the recommended "A 2-minute run 1c"). Both are NOT VERIFIED on the iPhone in Phase 36 and are in Phase 32's carried checks.
