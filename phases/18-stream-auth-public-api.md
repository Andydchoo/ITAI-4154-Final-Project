# Phase 18 — Stream authentication through a public API

## Goal
Stop using the undocumented `AVURLAssetHTTPHeaderFieldsKey` for streams (O8a in `docs/research/PUBLIC_RELEASE.md`; App Review 2.5.1 risk, G8/N10) without losing what Phase 04–13 verified: gapless playback, seeking, recovery, normalization and redaction. This is the riskiest phase of roadmap 3.

## Where the key is used (code read 2026-10-30 at `phase-16-approved`)
- `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Playback/AVQueuePlayerEngine.swift:80` (the key) and `:214` (the asset options).
- `Playback/StreamSource.swift:24`: the headers are kept only in memory, never persisted.
- Live probe tests: `LivePlaybackProbeTests.swift:572`, `:596`; `LiveSeekProbeTests.swift:87`.
- Downloads use `URLSession` with the `Authorization` header and don't change.

## Decisions asked at the start (with options; the user's choice, roadmap 3)
**Measure first, then present the options with their measured cost.** Don't choose alone. Candidates:
- **`AVAssetResourceLoaderDelegate`** with a custom URL scheme. The delegate fetches byte ranges with `URLSession` and the `Authorization` header and answers content-information and data requests.
- Any other **public** mechanism that the phase verifies in Apple's documentation or the SDK headers. Record the source.
- A token in the URL query. This is public API, but it contradicts the Phase 02/04 rule "URLs carry no token" (`docs/ARCHITECTURE.md`). Present it only as an explicit change to that rule, never as a default.

Measure for each candidate, on the simulator and on the iPhone where needed:
- start-up time;
- gapless gaps with `GaplessMeter` / `scripts/gapless.sh` (WAV, ALAC, AAC, FLAC original, MP3);
- seeking, including the FLAC overrun guard;
- memory and CPU while streaming.

## Scope
- Replace the asset option in the engine behind the existing boundary. `StreamSource` keeps the headers in memory only. The token is never written to a URL, log, disk, `URLCache` or UI.
- Keep, and re-check:
  - the short `AVQueuePlayer` look-ahead window and gapless pre-buffering;
  - the FLAC seek-end overrun guard;
  - recovery with retries and backoff, failover to an alternate **verified** endpoint, and the local complete-file fallback;
  - normalization through the audio mix;
  - transcoded streams (cellular AAC 128), streaming quality settings and the playback event log;
  - lock-screen and remote commands;
  - AirPlay audio (the player disables external video playback, so the receiver still gets audio from the iPhone).
- Every request the loader makes goes through `NetworkLog` and the shared `Redactor`. No on-disk cache for authenticated responses.
- Update the live probe tests only if needed to compare the old and new paths. They stay read-only and opt-in.
- Update `docs/ARCHITECTURE.md` ("Streaming auth", "Verified in Phase 04", Gapless measurement) with the new path and the measurements.

## Acceptance and actual verification
- No `AVURLAssetHTTPHeaderFieldsKey` left in `Sources/` (grep). Any left in live probe tests are only for comparison and documented.
- Package tests (mocked transport) cover:
  - range requests;
  - the content-information response (content type, length, byte-range support);
  - cancellation;
  - 401/403 and network errors mapped to the existing recovery;
  - endpoint failover;
  - redaction of every logged request.
- Gapless measurements are no worse than the Phase 04/13 table, or any difference is presented to the user and accepted. `scripts/gapless.sh` passes on the simulator; the iPhone run is the user's if it needs the device.
- Opt-in read-only live checks (`scripts/test-live.sh`, test account, GET only): direct FLAC, an AAC transcode and a seek.
- `scripts/test.sh`, `scripts/build.sh` and the iPhone build pass.

## Manual user validation
- On the iPhone (re-sign first if the profile expired):
  - play an album gaplessly, over Wi-Fi and over cellular through Tailscale HTTPS;
  - seek near the end of a FLAC song;
  - turn Wi-Fi off mid-song, then back on (recovery, no auto-skip);
  - switch between the LAN and Tailscale addresses;
  - normalization on and off;
  - lock-screen controls;
  - AirPlay to a speaker if available;
  - export Diagnostics and check that no token appears.

## Out of scope
Downloads and artwork requests (they already use `URLSession` headers). New streaming formats or quality options. Caching streams to disk beyond today's behavior. Any change to the server.
