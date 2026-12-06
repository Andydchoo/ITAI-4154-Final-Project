# Phase 04 — Reliable streaming and core Now Playing

## Goal
Play actual Jellyfin tracks continuously and safely, including background/remote controls and deterministic recovery.

## Scope
- AVFoundation playback abstraction, direct-compatible streaming and safe Jellyfin transcode fallback with verified format/URL handling.
- `@MainActor` playback coordinator owns the app's queue model. `AVQueuePlayer` holds only the current item plus the next 1–2 pre-enqueued items, refilled from that model after skips, reorders and repeat changes.
- Stream auth via `AVURLAssetHTTPHeaderFieldsKey`. Test AirPlay: if the receiver can't authenticate with headers, use a token-in-URL fallback for external playback only, and never log, persist or display that URL unredacted.
- Confirm locked-screen playback works with Keychain `AfterFirstUnlockThisDeviceOnly` tokens and `completeUntilFirstUserAuthentication` file protection.
- Play/pause/seek/skip, repeat modes, editable queue and persisted queue/position; no Smart Shuffle algorithm until Phase 06 (ordinary queue permitted).
- Mini-player and functional basic full-screen Now Playing, album art, seek/volume/output picker, `…` navigation placeholders where downstream feature not ready.
- Background audio, audio interruptions, Control Center/Lock Screen metadata and controls, Bluetooth and AirPlay route changes.
- Automatic retries/backoff, network failover only to verified aliases, fallback to valid downloaded local file where available in later phase. Preserve queue, do not auto-skip unavailable track.
- Investigate and test gapless transitions with `AVQueuePlayer` pre-enqueuing. Measure and record the gap per format/source (e.g. local ALAC/FLAC/AAC vs streamed direct play vs streamed transcode). Sample-accurate gapless (e.g. AVAudioEngine scheduling) is a possible later upgrade, not a Phase 04 promise.
- Volume normalization: use Jellyfin's per-item `NormalizationGain` (dB, server LUFS analysis, 10.9+) when present. Linear factor `10^(dB/20)`, attenuation only, since AVPlayer volume can't exceed 1.0. Include a toggle. Persist the gain with queue/download metadata so it works offline, and check whether it applies over AirPlay. If metadata is missing or the result can't be verified, document the limitation and carry it forward to hardening instead of pretending success.

## Acceptance and actual verification
- Unit tests for queue mutations/persistence, repeat, recovery state transitions, progress calculations, endpoint fallback identity rules, look-ahead window refill after queue edits, normalization dB→linear clamping, stream-URL redaction.
- Real streaming tested or clearly marked not verified; simulator build/tests pass. Document observed gapless/normalization coverage.

## Manual user validation
- Real iPhone: play through screen lock, background app, Control Center/earbuds, seek/skip, lose/recover network, switch Wi-Fi/cellular where feasible, close/reopen player and confirm queue/position. Check artwork and route changes.

## Out of scope
Offline download jobs, Smart Shuffle, playlist editing, advanced visuals/lyrics.
