# Phase 06 — Favorites, playlists, listening stats, Smart Shuffle and Home

## Goal
Full library interactions plus user-perceived variety and useful personalized sections.

## Scope
- Heart/favorite sync and `…` actions: Go to Artist, Go to Album, Add to Playlist.
- Jellyfin playlists: create/rename/delete/add/remove/reorder, retry supported offline edits safely, show conflicts rather than silent overwrite. Validate server operations/limits before implementation.
- Playlist entry move/remove calls use the entry's `PlaylistItemId`, not the song `ItemId`, because a playlist can contain the same song more than once. Fetch the playlist again after each successful mutation. Queued offline edits must re-resolve entry IDs against the current server state before replaying, and surface a conflict if they can't.
- Track local meaningful plays, skips, repeats, recency and play reporting to Jellyfin with duplicate prevention where supported.
- Smart Shuffle only: deterministic seed for tests, spread artist/album when possible, avoid repeats before cycle exhaustion, persist queue/order and preserve Up Next/manual overrides.
- Home Recently Played, Heavy Rotation, Recently Added, Favorites, personalized recommendations; local Smart Playlists incl. Most Played, On Repeat and Forgotten Favorites.
- Feed Smart Cache scoring with the collected history; keep local-only derived smart playlists clearly separate from server playlists.

## Acceptance and actual verification
- Unit tests for shuffle variety constraints on small/large/degenerate libraries, queue restore, plays vs skips, reconnection duplicate reporting, smart list derivation, playlist conflict behavior, multi-account separation.
- Live write testing on dedicated Jellyfin test account only after user authorizes it; never silently alter user's primary playlists.

## Manual user validation
- Favorite from player and verify Jellyfin state, add/reorder songs in test playlist, compare cross-device if applicable, shuffle library repeatedly and inspect artist spacing/queue persistence, view Heavy Rotation after listening, test offline edit reconciliation.

## Out of scope
External metadata provider lookups, widget UI, CarPlay.
