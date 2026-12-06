# FinMusic — Personas and User Stories

**Written 2026-12-05, after the fact.** The project's requirements were first recorded as dated decisions in [`PRODUCT_REQUIREMENTS.md`](PRODUCT_REQUIREMENTS.md), not as personas and stories. This document restates those requirements from the users' side. The four personas were chosen by the author; the stories were drafted with Claude from the requirements that already existed, and each one names the requirement and the phase it comes from. No story here adds a requirement.

The **Status** column says what the project's record says, in the words of [`RELEASE_NOTES.md`](RELEASE_NOTES.md) and [`PROGRESS.md`](PROGRESS.md):

- **Built, checked on iPhone** — approved after the author's check on the device.
- **Built** — implemented and tested on the Mac and simulator; the iPhone check is open or partial.
- **Not built** — out of scope, blocked, or planned.

---

## Personas

The personas are fictional. They stand for kinds of users, not for real people.

### P1 — Sam, the self-hoster

- **Who:** runs a Jellyfin server at home with a large lossless library collected over years. Reaches it on the home network and, away from home, over Tailscale or HTTPS. Technical; knows what an IP address and a certificate are.
- **Goals:** a music player that feels as good as a commercial one, with the music they own. Playback that never does something surprising. Music that works on a plane.
- **Frustrations:** clients that stall when the phone changes networks, that silently skip songs, that lose the queue, or that send a password to whatever answers at an address.
- **What matters most:** correct playback, offline music, several addresses per server, security of the token.

This persona is the author's own situation, and the project's primary one ("Personal installation first").

### P2 — Riley, the feature-seeker

- **Who:** already uses a Jellyfin music client and finds it thin next to the streaming services they left. Listens for hours a day, mostly on shuffle and playlists.
- **Goals:** the comforts of a streaming app on their own library: lyrics that follow the song, music that continues when the queue ends, a Home screen that knows their habits, controls on the Lock Screen and in widgets.
- **Frustrations:** shuffle that plays the same artist three times in a row; search that fails on one typo; silence when an album ends.
- **What matters most:** lyrics, Smart Shuffle, autoplay, smart playlists, search, widgets.

### P3 — Casey, the customizer

- **Who:** cares how their tools look and behave, and changes the defaults of every app they install. Has a limited cellular plan and a phone that is always nearly full.
- **Goals:** an app that matches their taste, and control over what it does with data and storage.
- **Frustrations:** one fixed look; one quality setting for every situation; an app that fills the phone without asking.
- **What matters most:** appearance and accent color, grid sizes, separate quality settings, storage limits, switches for the automatic features.

### P4 — Jordan, the beginner

- **Who:** was given an account on a friend's or family member's Jellyfin server. Has never run a server and doesn't want to. Was sent an address, a user name and a password.
- **Goals:** sign in once and listen to music.
- **Frustrations:** being asked about ports, protocols or codecs; error messages in technical language; an app that needs setting up before it plays anything.
- **What matters most:** a simple sign-in, sensible defaults, plain words when something is wrong.

---

## User stories

Format: *As \<persona\>, I want \<capability\>, so that \<benefit\>.* Acceptance notes are the project's own rules for that requirement.

### Servers and sign-in

| ID | Story | Acceptance notes | Source | Status |
|---|---|---|---|---|
| US-01 | As **Jordan**, I want to sign in with just the address, user name and password I was given, so that I can start listening without learning about servers. | The app finds the server at the address, says in plain words when it can't, and refuses a server that is too old with an "update Jellyfin" message | Requirements › Jellyfin servers; Phase 02 | Built, checked on iPhone |
| US-02 | As **Sam**, I want to give one server several addresses (home network, Tailscale, HTTPS) and have the app pick the one that works, so that music keeps playing when I leave the house. | Automatic order: local network, then Tailscale, then the internet. The app switches when the network changes | Requirements › Jellyfin servers; Phases 02, 30 | Built, checked on iPhone |
| US-03 | As **Sam**, I want the app to check that an address really is my server before it sends my sign-in, so that my token never goes to the wrong machine. | Nothing authenticated is sent until the address returns the same server ID; plain HTTP only where I allowed it, and only to private addresses | Architecture › Networking; Phase 02 | Built, checked on iPhone |
| US-04 | As **Casey**, I want to choose which address a server connects through, so that I can force Tailscale even at home. | "Connect Via" per server; a banner says which address is in use; if my choice doesn't answer, another stands in and the app says so | Requirements › Jellyfin servers; Phase 30 | Built, checked on iPhone |
| US-05 | As **Sam**, I want to use several servers, each with its own library, downloads and history, so that my server and a friend's don't mix. | One account per server; every stored record belongs to one server and account | Requirements › Jellyfin servers; Phase 02 | Built, checked on iPhone |
| US-06 | As **Jordan**, I want Sign Out and Remove Server to say what each one keeps or deletes, so that I don't lose my downloads by accident. | Sign Out keeps the library, downloads and history on the phone; Remove Server deletes them | Phase 09 | Built, checked on iPhone |
| US-07 | As **Jordan**, I want to add or edit a server's details after the first sign-in without starting over. | — | Phase 37 | Not built (planned) |

### Library and search

| ID | Story | Acceptance notes | Source | Status |
|---|---|---|---|---|
| US-08 | As **Jordan**, I want my music to be there the moment I open the app, so that I never look at a loading screen. | The library is stored on the phone and shown at once; it updates on launch and on pull-to-refresh | Requirements › Library; Phase 03 | Built, checked on iPhone |
| US-09 | As **Riley**, I want to browse by artists, albums, songs, playlists, genres and recently added, so that I can find music the way I think of it. | Six ways to browse; sort menus that remember the Songs order | Requirements › Library; Phases 03, 32 | Built, checked on iPhone (Phase 32 sort menus: Built) |
| US-10 | As **Riley**, I want search to find what I meant even with a typo or missing accent, so that I don't have to type names exactly. | Results as I type; typo-tolerant; ignores accents, punctuation and spaces; a line says why a result matched | Requirements › Advanced search; Phase 16 | Built, checked on iPhone |
| US-11 | As **Riley**, I want to find a Japanese or Korean artist by typing the name in Latin letters, so that I don't need another keyboard. | Readings are made on the phone, with no request to any service; known limits (kanji readings can be wrong) are stated | Requirements › Search by Latin spelling; Phase 32 | Built |
| US-12 | As **Riley**, I want to search for a song by a line of its lyrics. | Covers the lyrics of songs I have played | Phase 16 | Built, checked on iPhone |

### Playback

| ID | Story | Acceptance notes | Source | Status |
|---|---|---|---|---|
| US-13 | As **Sam**, I want a song to start within one to two seconds of my tap, and again after I scrub, so that the app feels good to use. | Target set by the author on 2026-11-15; judged from a pass-line table built from the iPhone's diagnostics export | Phases 33–36; `research/FAST_START.md` | Built, checked on iPhone |
| US-14 | As **Sam**, I want albums to play without gaps between songs, so that live and classical albums sound right. | Gapless for FLAC, ALAC, AAC and WAV; the MP3 limits are documented | Requirements › Playback; Phases 04, 13, 34–36 | Built, checked on iPhone |
| US-15 | As **Sam**, I want playback to recover by itself when the network drops, and never skip a song silently, so that I can trust what I hear. | Retries, then other verified addresses, then pause with a status. No automatic skip | Requirements › Playback; Phase 04 | Built, checked on iPhone |
| US-16 | As **Jordan**, I want music to keep playing when I lock the phone, with controls on the Lock Screen and my headphones, so that it behaves like any music app. | Background audio; Lock Screen, Control Center, Bluetooth and AirPlay controls; interruptions handled | Requirements › Playback; Phases 04, 10 | Built, checked on iPhone |
| US-17 | As **Sam**, I want my queue and position to be there after I close the app, so that I can pick up where I stopped. | Queue order and position survive a restart | Reliability invariant 3; Phase 04 | Built, checked on iPhone |
| US-18 | As **Riley**, I want shuffle to spread artists and albums and avoid songs I just heard, so that it feels varied. | No repeat until the cycle ends; my own Up Next entries keep their place | Requirements › Smart Shuffle; Phase 06 | Built, checked on iPhone |
| US-19 | As **Riley**, I want similar songs to follow when my queue ends, so that the music doesn't stop. | From my own library; never a song already queued or heard in the last two hours; offline, only downloaded songs | Phase 38; `research/AUTOPLAY.md` | Built (iPhone run open) |
| US-20 | As **Casey**, I want to turn autoplay off and see which songs it added, so that it never surprises me. | A switch in Settings and in Up Next; autoplayed songs are listed under their own heading | Phase 38 | Built (iPhone run open) |
| US-21 | As **Sam**, I want every song at a similar loudness, so that I don't reach for the volume between albums. | Uses the server's loudness value; on/off setting | Requirements › Playback; Phase 04 | Built, checked on iPhone |
| US-22 | As **Riley**, I want to edit Up Next: reorder, remove, add next. | Editable queue on Now Playing | Requirements › Navigation; Phase 04 | Built, checked on iPhone |

### Offline and storage

| ID | Story | Acceptance notes | Source | Status |
|---|---|---|---|---|
| US-23 | As **Sam**, I want to download albums, playlists and songs and know they will never be removed behind my back, so that I can rely on them offline. | Manual downloads are never evicted automatically; they play with no contact to the server | Requirements › Downloads; invariant 1; Phase 05 | Built, checked on iPhone |
| US-24 | As **Jordan**, I want the songs I play most to work offline without my doing anything, so that the subway doesn't stop my music. | Smart Cache keeps often-played songs (three whole listens in 14 days, or one for a favorite), on Wi-Fi only by default | Requirements › Smart Cache; Phases 05, 29 | Built, checked on iPhone |
| US-25 | As **Casey**, I want to set how much space Smart Cache may use, switch it off, and clear it, so that the app doesn't fill my phone. | 2 GB by default, configurable; switching it off deletes nothing; "Clear Smart Cache" asks first | Requirements › Smart Cache; Phases 05, 29 | Built, checked on iPhone |
| US-26 | As **Casey**, I want to select several downloads and remove them in one step, seeing how much space I get back. | One selection across albums, playlists, songs and cached songs; one confirmation with the count and the space | Requirements › Removing from the device; Phase 29 | Built, checked on iPhone |
| US-27 | As **Casey**, I want separate quality settings for Wi-Fi, cellular, downloads and Smart Cache, so that I get lossless at home and save data outside. | Four independent settings with the documented defaults | Requirements › Audio quality; Phase 05 | Built, checked on iPhone |
| US-28 | As **Sam**, I want a button that shuffles everything I can play offline. | "Shuffle Downloaded" on Home; hidden when nothing is downloaded | Requirements › Home; Phase 32 | Built |
| US-29 | As **Sam**, I want downloads to continue while the app is in the background. | — | Phase 05; open issue F27-2 | Built, **with a known failure**: on the home-network address, downloads stop in the background |

### Personal

| ID | Story | Acceptance notes | Source | Status |
|---|---|---|---|---|
| US-30 | As **Riley**, I want to mark favorites and edit my playlists on the phone, also when offline, so that I can organize music anywhere. | Offline edits are synced later; a conflict is shown to me, never silently overwritten | Requirements › Playlists; Phase 06 | Built, checked on iPhone (live playlist writes not verified: no test account) |
| US-31 | As **Riley**, I want a Home screen with what I played recently, what I play a lot and what is new, so that I can start listening in one tap. | Recently Played, Smart Playlists, Heavy Rotation, Recently Added, Favorite Songs, Recommended for You; computed on the phone | Requirements › Home; Phases 06, 32 | Built, checked on iPhone (Phase 32 changes: Built) |
| US-32 | As **Riley**, I want playlists that build themselves (Most Played, On Repeat, Forgotten Favorites). | Local smart playlists, clearly separate from the server's playlists | Requirements › Smart Playlists; Phase 06 | Built, checked on iPhone |
| US-33 | As **Sam**, I want my plays reported to my server without double counts, so that its statistics stay right. | Offline plays are queued and sent later | Requirements › Listening statistics; Phase 06 | Built, checked on iPhone |

### Look, lyrics and system

| ID | Story | Acceptance notes | Source | Status |
|---|---|---|---|---|
| US-34 | As **Casey**, I want to choose light or dark, an accent color and the size of album covers in grids, so that the app looks the way I like. | Light, Dark or Automatic; accent colors; Album Grid Size | Requirements › Navigation and presentation; Phases 07, 12 | Built, checked on iPhone |
| US-35 | As **Casey**, I want to switch off the animated cover-colored background, so that the screen is calmer. | A setting for cover colors; Reduce Motion is respected | Phases 07, 09 | Built, checked on iPhone |
| US-36 | As **Riley**, I want lyrics that follow the song and let me tap a line to jump there. | Synced lyrics with the current line highlighted; plain lyrics as a fallback | Requirements › Lyrics; Phases 07, 19 | Built, checked on iPhone |
| US-37 | As **Casey**, I want to decide whether the app may ask an outside service for missing lyrics. | The LRCLIB lookup is off by default | Requirements › External services; Phase 07 | Built, checked on iPhone |
| US-38 | As **Riley**, I want widgets on the Home Screen and Lock Screen that show the song and let me pause. | Small and medium Home Screen widgets, Lock Screen widgets; widgets never hold my sign-in | Requirements › iOS integrations; Phase 08 | Built, checked on iPhone |
| US-39 | As **Jordan**, I want the app to work with larger text and VoiceOver. | Text meets WCAG AA contrast; layouts hold at large text sizes up to the documented limits | Phase 09 | Built, checked on iPhone (one VoiceOver label not verified) |
| US-40 | As **Sam**, I want to control playback from my car's screen. | CarPlay | Phases 14, 20, 21 | Not built (blocked: needs a paid developer membership and Apple's entitlement) |

### Privacy and trust

| ID | Story | Acceptance notes | Source | Status |
|---|---|---|---|---|
| US-41 | As **Sam**, I want no tracking, analytics or ads, so that my listening stays mine. | No third-party SDK; a privacy manifest is included | Requirements › Diagnostics; Phase 09 | Built, checked on iPhone |
| US-42 | As **Jordan**, I want to be able to send a problem report that contains nothing private. | The Diagnostics file replaces addresses, names, IDs, paths and tokens; I read and share it myself | Phase 09 | Built, checked on iPhone |
| US-43 | As **Casey**, I want crash reports to be saved only if I turn that on, and deleted when I turn it off. | Off by default; turning it off deletes the saved reports | Phase 09 | Built, checked on iPhone |

---

## Coverage

| Persona | Stories |
|---|---|
| P1 Sam, the self-hoster | US-02, 03, 05, 13, 14, 15, 17, 21, 23, 28, 29, 33, 40, 41 |
| P2 Riley, the feature-seeker | US-09, 10, 11, 12, 18, 19, 22, 30, 31, 32, 36, 38 |
| P3 Casey, the customizer | US-04, 20, 25, 26, 27, 34, 35, 37, 43 |
| P4 Jordan, the beginner | US-01, 06, 07, 08, 16, 24, 39, 42 |

## What the personas show that the requirements didn't

Writing the stories after the build points at gaps a persona-first plan might have caught earlier:

- **Jordan is the least served.** The app was built for its author first. Adding and editing a server after sign-in (US-07) is still planned, and the requirements contain nothing written for a first-time user: no first-run guidance was ever specified.
- **Casey's requests that were declined.** A separate streaming quality for remote addresses on Wi-Fi (R27-28) was considered and not built. EQ, crossfade and a sleep timer are out of scope.
- **Riley's limit.** Autoplay picks by tags (artists, genres, decade), not by how the music sounds, so its quality depends on how well the library is tagged.
