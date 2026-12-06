# Phase 03 — Complete Jellyfin library, launch/manual sync and basic search

## Goal
Fast offline-capable browsing of metadata, with the agreed minimal search interface.

## Scope
- Local storage scoped to server/account, migrations/versioning and art thumbnail cache contract.
- Choose the store by benchmark (SwiftData vs Core Data vs GRDB/SQLite + FTS5, about 50k synthetic tracks): sync duration, as-you-type search latency, memory, and UI refresh after background writes on an iOS 18.x runtime or device. Record the numbers and decision in `docs/ARCHITECTURE.md`.
- Sync upserts run on a background context (`@ModelActor` / background `NSManagedObjectContext` / GRDB writer), batched, passing only IDs/DTOs across actors. The main actor never performs bulk writes.
- Never store absolute file paths. Any path column holds a path relative to a named base directory (see `docs/ARCHITECTURE.md` → Storage layout).
- Load local metadata instantly, then fetch changes on app launch; manual pull-to-refresh. No periodic/background sync.
- Browse Artists, Albums, Songs, Playlists, Genres, Recently Added. Implement robust pagination, empty states, missing metadata and partial failure handling.
- Search as user types across Songs/Albums/Artists/Playlists plus recent search history, individual deletion, clear-all. Keep search basic, no fuzzy algorithms or complex filters.
- Handle removed Jellyfin items without deleting user-pinned downloaded files; actual downloads come later.

## Acceptance and actual verification
- Unit/integration tests for pagination, item dedupe, changed/removed items, offline local metadata view, cross-account isolation and recent-search operations.
- Simulator build and tests pass; document timing baseline for a representative dataset and avoid main-thread blocking.

## Manual user validation
- Browse actual music library, add a new track server-side then reopen/refresh; disable network and verify previously loaded library still browses; search song/artist/album/playlist; clear recent searches.

## Out of scope
Streaming audio, personalization, smart caching, advanced search.
