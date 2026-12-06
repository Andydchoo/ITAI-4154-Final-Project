# Phase 05 — Offline downloads, Smart Cache and audio quality

## Goal
Reliable offline playback and bounded intelligent auto-storage without jeopardizing manually pinned tracks.

## Scope
- Manual song/album/playlist downloads; queue/progress/retries, safe atomic file commits, metadata association, on-device file existence validation.
- Storage layout per `docs/ARCHITECTURE.md`: `Library/Application Support/JellyfinMusic/Pinned/` and `.../SmartCache/` (never `Library/Caches/`). Set `isExcludedFromBackup = true` on both roots at creation and at every launch. Use `completeUntilFirstUserAuthentication` file protection. File names are `<serverId>/<itemId>.<ext>`, never server-provided names. The database stores relative paths only.
- Launch-time reconciliation: a DB entry whose file is missing becomes not-downloaded/retryable. Orphan files are deleted only from SmartCache, never from Pinned.
- Transcoded downloads request a **single-file** audio container (e.g. AAC in M4A/MP4 via the progressive stream endpoint), never an HLS `.m3u8` playlist. Progressive transcodes may have no `Content-Length`, so verify integrity by opening the file with AVFoundation (it plays, duration roughly matches `RunTimeTicks`, seeking works offline) rather than by byte size alone.
- Persist download states across relaunch; use supported background transfer APIs but document iOS scheduling limits. Offline player resolves local files without server.
- Downloads tab sections Albums, Playlists, Songs, Smart Cache plus storage/progress.
- Smart Cache decision engine based on meaningful listens, repeated plays within a window, favorites, skip behavior; default 2 GB limit, Wi-Fi-only automatic requests, per-user off switch, deterministic scoring/tests, LRU/usefulness eviction without touching pinned files.
- Quality preferences: original/lossless Wi-Fi streaming and manual downloads when compatible, cellular 128 kbps AAC, auto-cache 256 kbps AAC; validate Jellyfin's actual transcoding support/outputs and offline codecs.
- Separate artwork (500 MB default) and audio cache accounting.

## Acceptance and actual verification
- Mock tests for interrupted transfers, resume/retry behavior, cache eviction invariants, pinned download protection, threshold selection, quality selection, per-server isolation and no-network playback, relative-path resolution after a simulated container-path change, reconciliation of missing/orphan files, rejection of HLS responses for downloads, file-name sanitization.
- Build/tests pass; manual offline test with airplane mode mandatory for real verification.

## Manual user validation
- Download a song/album/playlist, force app relaunch, enable airplane mode, play tracks, remove downloads deliberately, disable auto-cache and confirm it stops creating new auto-files without deleting current ones; check storage/progress and cache eviction never removes pinned music.

## Out of scope
Full smart playlists/history recommendations, external lyrics/metadata.
