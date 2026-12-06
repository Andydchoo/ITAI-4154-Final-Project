# Phase 07 — Apple Music-inspired UI polish, lyrics and missing metadata

## Goal
Elevate visual quality while retaining native accessibility and respecting provider rights.

## Scope
- Polish mini-player/full-screen gestures and transitions, dynamic artwork-color backgrounds, scalable artwork sizes, light/dark/system settings, accent colors and reduce-motion behavior.
- Locally cached appropriately sized artwork, lazy-loaded grids, 500 MB configurable art cache and pinned album-cover support.
- Timestamped synchronized lyrics with scroll/highlight/tap-to-seek, plain-text fallback, missing/unsynced states.
- First, check what the Jellyfin server already supplies (its lyrics endpoint and server-side lyrics/image provider plugins such as LrcLib and MusicBrainz). Recommend server-side configuration to the user where it covers the gap, since that adds no client privacy surface.
- Optional client-side external providers, evaluated in this order: **LRCLIB** (lyrics) and **MusicBrainz / Cover Art Archive** (artwork). They are **opt-in and off by default**, used **only after** checking their current API and legal/licensing terms, supported access methods, attribution rules and any API-key handling. Requirements: an identifying User-Agent, respect for published rate limits (MusicBrainz: about 1 request/second), a settings disclosure that track/artist names are sent to a third party, caching of results, and a licensing note before any public release (Cover Art Archive images aren't all freely licensed). These providers must fail gracefully and never block offline playback.
- Consistent dynamic type, reduced transparency/motion behavior, VoiceOver and touch targets.

## Acceptance and actual verification
- Automated tests for timestamp parsing/seeking, preference persistence, caching/eviction and provider fallback; simulator screenshot review on multiple device sizes and accessibility settings.
- Do not claim 1:1 Apple UI copy or integrate proprietary Apple assets.

## Manual user validation
- Compare player/navigation consistency, toggle light/dark/accent and reduce motion, follow/tap synchronized lyrics, test album with missing lyrics/artwork and offline artwork display; confirm UI is comfortable on iPhone 15 Pro.

## Out of scope
CarPlay, paywalled content scraping, unlicensed external media services.
