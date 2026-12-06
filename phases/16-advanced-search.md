# Phase 16 — Advanced search: typo tolerance, more fields, smarter history

## Goal
Make Search find what the user means when they mistype, search more of the metadata (including cached lyrics), and suggest from history as they type. It must stay as fast as the current FTS5 search on a 50k-song library.

## Scope (user's choice on 2026-10-27; filters were not chosen)
- **Typo-tolerant matching:**
  - Keep the FTS5 prefix search (`unicode61 remove_diacritics 2`) as the first pass.
  - When it returns few or no results, fall back to a fuzzy pass, for example an FTS5 trigram index or a bounded edit-distance re-rank over candidate terms. Choose by measurement with the existing benchmark (`scripts/benchmark.sh`, 50k songs) and present the options and their measured cost to the user before committing.
  - Punctuation- and diacritics-insensitive. Rank exact and prefix matches above fuzzy ones.
- **More fields:**
  - Album artist, genre names and composer, but only if the library sync already stores them or can get them from the verified Phase 03 endpoints. Check the SDK `Paths`/`Entities` and a read-only live probe; don't invent fields.
  - Cached lyrics text: only lyrics already in `LyricsCache` (songs played before or downloaded with lyrics). Ask the user how lyric matches are shown, and whether LRCLIB results count (they are third-party text).
  - Show why a result matched (for example "Lyrics: …") where it isn't obvious.
- **Search history upgrades:**
  - Suggestions from recent searches as the user types, and top results ("Top Hit") above the sections.
  - Keep per-account scoping, single delete and Clear All.
- Schema changes are append-only migrations (`LibrarySchema.migrations`). A new index is built without forcing a full server sync where possible. Measure migration time on the 50k benchmark.
- Product requirements: the "basic search only" line in `docs/PRODUCT_REQUIREMENTS.md` was replaced on 2026-10-27 by this approved scope. Ask any further UX questions with options.

## Acceptance and actual verification
- Package tests for:
  - fuzzy matching, including typos, transpositions, diacritics and punctuation;
  - ranking order;
  - field coverage;
  - lyrics matching against cached lyrics only;
  - suggestions;
  - per-account isolation;
  - migration from the current schema.
- Benchmark (simulator, Release, 50k songs): search p95 within one frame (≤ 16 ms) for prefix queries, a recorded and user-accepted budget for fuzzy fallbacks, and migration/index build time recorded. No regression in sync time beyond what the user accepts.
- `scripts/test.sh`, `scripts/build.sh` and the iPhone build pass. A UI test covers a typo search and a suggestion.

## Manual user validation
- On the iPhone:
  - mistyped artist, album and song names;
  - a phrase from a song's cached lyrics;
  - a genre or album-artist search;
  - suggestions from recent searches;
  - Clear All;
  - typing speed on the full library.

## Out of scope
Filters and scope chips (not chosen), server-side search, external search providers, Siri/Spotlight indexing, voice search.
