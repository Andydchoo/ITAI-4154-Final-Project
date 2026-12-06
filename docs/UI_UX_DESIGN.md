# FinMusic — UI and UX Design

**Written 2026-12-06, after the fact.** FinMusic's interface was not drawn before it was built. It was specified in words, built by the AI, and then changed from what the author saw on the simulator and felt on the iPhone. This document describes that process honestly: the references, the principles, the structure that was planned up front, and the decisions that came out of iteration. The sources, method and principles come from an interview with the author on 2026-12-06 (at the end); the decisions are quoted from the project record.

Screens: [`screenshots/app/`](../screenshots/README.md).

---

## 1. References

| Source | What was taken from it |
|---|---|
| **Apple Music** | The structure and feel: a tab bar, a mini-player that stays above the tabs and expands into a full-screen Now Playing, large cover art, backgrounds colored from the cover. The requirements say "Apple Music-inspired … not copied branding, icons, screenshots, or proprietary assets" |
| **Manet** (another Jellyfin client) | The benchmark for how playback should feel. The author, 2026-11-15: "When i pick a song on Manet, it plays within the first 1-2 seconds, then when i scrub it plays within the next 1-2 seconds again … I want an experience like that where it feels good to use and im not having to wait so long ever." |
| **Other clients' flaws** | What to avoid: stalls when the network changes, songs skipped without a word, a lost queue, search that fails on one typo |
| **The author's own taste** | A compact interface, and the many small corrections in § 5 |

## 2. Principles

The four the author applied when judging a screen:

1. **Compact.** More content on screen; smaller controls and tiles; short notes. Nothing oversized.
2. **Native iOS feel.** Standard gestures, system controls, light and dark appearance, Dynamic Type, so the app behaves like one of Apple's.
3. **Few taps to music.** Playing something takes one or two taps from anywhere: the mini-player is always present, Home has Shuffle buttons at the top, a tap on a song tile plays it and queues the rest of its shelf.
4. **Customizable.** Appearance, accent color, grid size, the cover-colored background, quality per network and the automatic features are settings, not fixed choices.

## 3. The structure planned up front

Decided in the planning conversation and the requirements, before any code:

```
┌──────────────────────────────────────────────┐
│  Home │ Library │ Downloads │ Search         │  four tabs
├──────────────────────────────────────────────┤
│  mini-player (always above the tab bar)      │  tap → full-screen Now Playing
└──────────────────────────────────────────────┘
```

| Screen | Purpose | Main contents |
|---|---|---|
| **Home** | Start listening in one tap | Shuffle All and Shuffle Downloaded; Recently Played; Smart Playlists; Heavy Rotation; Recently Added; Favorite Songs; Recommended for You |
| **Library** | Find music the way the user thinks of it | Artists, Albums, Songs, Playlists, Genres, Recently Added; sort menus; album and artist pages |
| **Downloads** | See and manage what is on the phone | Downloaded albums, playlists and songs; Smart Cache; storage use; progress; multi-select removal |
| **Search** | Find anything | Results as you type, a Top Hit, recent searches, suggestions |
| **Now Playing** | Control what is playing | Cover, title and artist, progress, transport, volume, shuffle and repeat, AirPlay, favorite, lyrics, Up Next, the "…" menu |
| **Settings** | Change behaviour | Servers and addresses, appearance, playback, quality, Smart Cache, privacy and diagnostics |

Fixed decisions: **portrait only** (author, 2026-10-21); settings reached from a toolbar control, not a fifth tab; every list has an empty state and an error state.

## 4. How screens were designed

No mockup tool was used. The loop, with each step the author named in the interview:

1. **Described in words.** The author says what a screen should contain and do; the phase file records it as scope and acceptance criteria.
2. **Options from the AI.** Where a choice is open, the AI asks with alternatives and the author picks one. The AI asked 289 questions with options across the project, on design and on everything else; the answers that became decisions are recorded with their date in the requirements.
3. **Simulator screenshots first.** The AI sends screenshots of the changed screens before anything is installed, so obvious problems are caught without an iPhone run. This step was added during the project at the author's request.
4. **Judged on the iPhone.** The author uses the build and reports what feels wrong. The design changes from that report, and the change is re-checked.

One limit shaped step 3: the simulator runs a newer iOS with a different visual design than the author's iPhone (iOS 18.5). A screenshot shows layout and content correctly but not the final look, so step 4 could never be skipped.

## 5. Decisions that came from iteration

The interface area that took the most rounds was **Now Playing and the mini-player**.

| Area | First version | The author's feedback | Result |
|---|---|---|---|
| Mini-player progress bar (Phase 12) | A 2 pt capsule, inset from both edges | "i want it to be thicker, and extend all the way through the mini player with no gap between the colored bar and the edges" | A 3 pt bar along the whole bottom edge, on a faint track |
| Mini-player shape (Phase 12) | Strongly rounded corners | Too round | Less round corners |
| Song rows (Phase 12) | Durations at their natural width | In a downloaded album, the download mark of a 13:13 song sat left of the others | Every duration takes a fixed width, so the icons line up |
| Now Playing volume bar and artist line (Phase 10) | As first built | Two faults found in the first iPhone round | Fixed and re-checked in the same phase |
| Home buttons and tiles (Phase 32) | Large Shuffle buttons; large tiles | "way too huge"; the smaller size tried next was "a bit *too* small now" | Two small buttons; 2.5 tiles across, settled after two iPhone runs |
| Sort direction (Phase 32) | Remembered across launches | "it doesnt need to survive closing the app. It should just default to A-Z" | Each launch starts A to Z; Songs keeps its remembered order |
| Lyrics (Phase 19) | An even sweep across each line | "It just looks like a steady pace going through each line" | Whole lines light up; only lyrics with real word timings sweep word by word |
| Lyrics touch (Phase 27) | A tap on a line seeks | A touch meant to scroll was taken for a tap | Scrolling is no longer read as a tap |
| Server address rows (Phase 27) | Lock icons and words for encryption | "No locks, no words" | Plain rows; VoiceOver still says it; the warning appears when an HTTP address is added |
| Settings notes (Phase 27) | Explanatory paragraphs | Too long | Shorter notes; two lines for Smart Cache |

Two patterns recur in the table. The AI's first version tends to be too large and too wordy for this author, and it cannot judge feel. Both were only corrected on the device.

## 6. Design decisions and their reasons

| Decision | Reason |
|---|---|
| Four tabs with a persistent mini-player | Familiar from Apple Music; the player is one tap away from anywhere |
| Portrait only | A music player is used one-handed; no second layout to design and test |
| Colors taken from the cover, with a switch to turn it off | Gives each album its own look; some users want a calmer screen, and Reduce Motion must be respected |
| Light, dark or automatic, with accent colors | Customization; contrast was adjusted so light mode meets WCAG AA |
| Home shows songs, not albums, in Recently Played and Recommended | One tap plays a song and the shelf follows as the queue |
| Smart Cache is described in two lines on the Downloads tab | The feature is automatic; the user needs to know only that it exists and how to limit it |
| Errors say what happened and what to do, in plain words | The beginner persona cannot act on a network error code |
| No onboarding screens | The first screen is the sign-in form. This is also a gap: see the personas document |

## 7. Accessibility

Handled as part of design in Phase 09: an Xcode accessibility audit of seven screens (81 findings on the first run, worked through), WCAG AA contrast in light mode, Dynamic Type up to documented limits, Reduce Motion, VoiceOver labels. Details are in [`NON_FUNCTIONAL_REQUIREMENTS.md`](NON_FUNCTIONAL_REQUIREMENTS.md) § 7.

## 8. The website

The project's website was designed separately in Phase 31, on a side branch. Its design log, including the direction chosen ("screenshot-led") and the author's review, is [`PHASE-31-LOG.md`](PHASE-31-LOG.md).

---

## The interview (2026-12-06)

Asked by Claude with fixed options; the author's selections are given as chosen.

| Question | Answer |
|---|---|
| Where did FinMusic's look and behaviour come from? | Apple Music; Manet; other clients' flaws; my own taste |
| How did you plan and decide the screens? | Described in words; chose from options; simulator screenshots; judged on the iPhone |
| Which principles guided your UI decisions? | Compact; native iOS feel; few taps to music; customizable |
| Which part of the interface took the most back-and-forth? | Now Playing and mini-player |
