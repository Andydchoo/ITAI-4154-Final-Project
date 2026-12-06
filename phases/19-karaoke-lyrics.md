# Phase 19 — Karaoke-style lyrics (P12-3)

## Goal
Letters light up as the words are sung, like Apple Music and YouTube Music (P12-3, recorded by the user on 2026-10-27). The user's server has **line-timed lyrics only** (0 of 40 sampled have word timings). Word-timed lyrics already sweep (Phase 07).

## Decisions asked at the start (with options; the user's choice, roadmap 3)
- **Timing method.** The Phase 07 round-2 decision was **"Real timings only"**: the even word estimate was removed. Changing that decision needs the user's explicit choice. Present options with a short preview, for example:
  - a fill that sweeps across the whole current line over the line's real duration (uses only real line timings and claims nothing per word);
  - estimated word timings inside each line, for example weighted by characters or syllables, and marked as estimated;
  - keep real timings only and improve only the word-timed presentation;
  - another method the user describes.
- **Where it applies:** server lyrics, LRCLIB lyrics (only while that setting is on), or both. Also whether Settings gets a switch.
- **Reduce Motion:** what replaces the sweep, for example a line highlight only.

Before presenting the options, check whether any lyrics source in use returns word timings, for example enhanced LRC word tags or the server's lyrics model, from the SDK `Entities` and a read-only live probe. Don't invent fields.

## Scope
- The timing logic lives in the package, with deterministic, unit-tested mapping from playback time to the fill position. The view only renders it.
- Smooth rendering at the display's frame rate, synced to the player clock. Seeking, pausing and tapping a line to seek stay correct.
- No new server requests. Cached and offline lyrics work the same way.
- Accessibility: VoiceOver reads whole lines; Dynamic Type; follow Reduce Motion as chosen.
- Update `docs/PRODUCT_REQUIREMENTS.md` (lyrics) and `docs/ARCHITECTURE.md` (Phase 07 lyrics) with the chosen method and any change to "Real timings only".

## Acceptance and actual verification
- Package tests cover:
  - the fill position at line start, middle and end;
  - lines with zero or very short duration;
  - the last line;
  - seeking backwards and forwards;
  - the chosen estimate, if any;
  - word-timed lyrics unchanged.
- A UI test shows synced lyrics with the karaoke style, using mock lyrics.
- CPU while the lyrics are on screen is measured on the simulator and compared with the Phase 07/13 numbers.
- `scripts/test.sh`, `scripts/build.sh` and the iPhone build pass.

## Manual user validation
- On the iPhone:
  - a song with synced line lyrics: the sweep matches the singing well enough for the user;
  - seek, pause, tap a line;
  - Reduce Motion on;
  - a song with plain lyrics only (no sweep);
  - offline with cached lyrics;
  - lyrics left open for several minutes (smoothness, warmth).

## Out of scope
Generating word timings with speech recognition or any external service. New lyrics providers. Lyrics in CarPlay (G5) or widgets. Editing lyrics.
