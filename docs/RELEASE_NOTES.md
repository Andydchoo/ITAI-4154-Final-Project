# FinMusic 1.0 (1): release notes (DRAFT, personal release)

**Status:** draft written in Phase 09 (2026-10-27), updated for round 2 the same day. FinMusic is a personal build, installed from Xcode with a free personal team. Nothing is published, and there's no App Store or TestFlight submission. Version numbers are the project's current `MARKETING_VERSION` 1.0 and `CURRENT_PROJECT_VERSION` 1.

## What FinMusic is

A native iPhone music player for your own Jellyfin server (Jellyfin 10.9 or later; tested on 12.1.0). It runs on iOS 18.0 and later, in portrait only.

## Features

**Servers and accounts**
- Several servers, one account each, with separate tokens, libraries, downloads and history.
- Several addresses per server (home network, Tailscale, HTTPS). FinMusic uses an address only after it answers with the same server ID, and switches between addresses when the network changes.
- On a server's screen, Automatic is the first choice under Addresses; tapping an address makes FinMusic always connect through it. A banner says which address is in use when the app opens and when it changes. If the chosen address doesn't answer, another one stands in and FinMusic says so. Deleting an address asks first.
- Sign-in tokens are kept in the iPhone's Keychain, only on this device.

**Library and search**
- The whole music library is saved on the iPhone and shows at once. It updates when the app opens and when you pull down to refresh.
- Browse by Artists, Albums, Songs, Playlists, Genres and Recently Added.
- Sort Songs by Title, Artist, Album, Length or Date Added, ascending or descending. FinMusic remembers your choice.
- Sort Artists, Albums and Playlists from A to Z or Z to A (Phase 32). Each list starts A to Z when FinMusic is opened. In Playlists only "On Your Server" follows it; the Smart Playlists keep their order.
- Search as you type, with recent searches (Phase 16):
  - finds names with a typo, and ignores accents, punctuation and spaces ("acdc"); a name written as one word is also found when you type it with a space;
  - also searches album artists, composers, album genres and the lyrics of songs you've played (LRCLIB lyrics only while that setting is on);
  - a Top Hit, a line saying why a result matched where it isn't obvious, and suggestions from your recent searches while you type.
- Search, Phase 32:
  - if the last word you're typing finds nothing, the results of the words before it stay, under "Showing results for", instead of "No Results";
  - a name of three letters is found with one wrong letter, after the other results;
  - a name in another script is also found by typing it in Latin letters (Japanese, Korean, Cyrillic, Greek and others), from the server's sort name and from a reading FinMusic makes on the iPhone. The reading is a guess from the script: a Japanese name in kanji can be read wrongly, a Korean family name comes out as "gim" rather than "Kim", and a spelling an artist chose for themselves can't be found;
  - the first launch after this update rebuilds the search index on the iPhone; nothing is requested from the server.

**Playback**
- Background audio, with Lock Screen, Control Center, Bluetooth and AirPlay controls.
- Gapless playback where the format allows it.
- Volume normalization from the server's loudness analysis.
- Automatic recovery from network drops: retries and other verified addresses. Songs are never skipped silently.
- Coming back online (e.g. after Airplane Mode), a song that was still connecting is opened again on the network you're now on, instead of waiting for a timeout.
- The queue and position are kept across restarts.
- Smart Shuffle spreads artists and albums and avoids recent repeats.
- Autoplay of similar songs (Phase 38; built and tested on the Mac and the simulator, **the iPhone run is open**):
  - When your queue is about to end and Repeat is off, FinMusic adds up to 10 songs that fit the last song you chose, and goes on adding while you listen. It works after a single song, an album, a playlist or a Home shelf.
  - The songs come from your own library: the same album artists, the same genres, the same decade, with your favourites and often-finished songs preferred. When your server answers within 3 seconds, its Instant Mix adds suggestions. Nothing is asked of any other service.
  - Never added: a song already in the queue, a song you heard or skipped in the last 2 hours, a song you skipped three times and never finished, and a song longer than 15 minutes.
  - Offline, only downloaded songs are added.
  - Up Next lists them under "Autoplay", after your own songs, with a switch. Settings › Playback has the same switch, "Autoplay Similar Songs", on by default. Switching it off removes the autoplayed songs that haven't played.
  - Add to Queue puts your song before the autoplayed ones. Clear removes your own upcoming songs and leaves the autoplayed ones.
  - With Repeat on, autoplay is paused and its songs are removed. Shuffle shuffles your own songs only.
  - Autoplayed songs count like any others for Recently Played, Smart Playlists and your server's play counts.
  - How fitting the picks are depends on your library's genre and artist tags; FinMusic doesn't analyse the sound.
- Two AAC songs of the library, whose container the server names `mov,mp4,m4a,3gp,3g2,mj2`, now play as the original instead of converted (Phase 32; tested, the iPhone check is open).

**Downloads and Smart Cache**
- Download albums, playlists or single songs. Your downloads are never removed automatically.
- Smart Cache (2 GB by default, Wi-Fi only) keeps songs you play often, so they also work offline.
- Separate audio quality settings for Wi-Fi, cellular, downloads and Smart Cache.
- The big player's "…" menu has Download, or Remove Download, for the song that is playing (Phase 32).

**Personal**
- Favorites and full playlist editing, including changes made offline and synced later. Conflicts are shown to you, never silently overwritten.
- Listening history kept on the iPhone, with play reports to Jellyfin.
- Home: Recently Played, Heavy Rotation, Recently Added, Favorites, recommendations and Smart Playlists.
- Home, Phase 32:
  - two small buttons at the top, "Shuffle All" and "Shuffle Downloaded" (your downloads and Smart Cache songs; it needs no connection and is hidden when nothing is downloaded);
  - "Recently Played" and "Recommended for You" show songs, not albums: a tap plays the song and the shelf follows, a long press shows the song menu;
  - "Smart Playlists" sits under "Recently Played".

**Look and lyrics**
- Light, Dark or Automatic appearance, with accent colors and album grid sizes.
- Now Playing in colors taken from the cover, with Reduce Motion support.
- Synced lyrics: follow along and tap a line to seek. Plain lyrics are also shown.
- Optional LRCLIB lookup for missing lyrics. It's off by default and needs a contact address in the build.

**Widgets**
- Home Screen widgets (small and medium) and Lock Screen widgets with play/pause. The medium widget also has previous and next (they always start playing), and shows the playlist or album the song plays from, with its icon.
- Long names in widgets end with "…" (widgets can't scroll text).
- Links from the widgets open the right place, and only for the signed-in account.

**Privacy and diagnostics (Phase 09)**
- No tracking, analytics or ads, and no third-party SDK. A privacy manifest is included.
- **Save Crash Reports** (Settings › Privacy & Diagnostics) is off by default.
  - When it's on, crash and hang reports from iOS (MetricKit) are kept on the iPhone, starting from that moment.
  - Turning it off deletes them, after a short confirmation.
- **Diagnostics** shows a scrubbed file you can read and share yourself: the playback event log, the saved reports and recent app log lines. Addresses, names, IDs, file paths and tokens are replaced.
- Sign Out ends the session on the server and keeps the library, downloads and history on the iPhone. Remove Server deletes them.
- Rebuildable data and listening data are kept out of backups.
- Light mode: darker secondary text and accent color, so text meets WCAG AA contrast.

**Checked on the iPhone (iOS 18.5) in Phase 09:** crash reports arrive after a crash and are deleted when saving is turned off; the address matrix (home network over plain HTTP, Tailscale over HTTPS on cellular).

**Checked on the iPhone (iOS 18.5) in Phase 12:** launch states, appearance and accent, Album Grid Size, cover colors off, synced lyrics, the offline note, and the Diagnostics export (no private data found). After that check:
- durations take a fixed width, so song-row icons line up;
- the mini-player's progress bar is a 3 pt bar along its whole bottom edge;
- the mini-player's corners are less round.

**Engineering follow-ups (Phase 13):**
- A finished download no longer shows as "not downloaded" now and then. Two screen refreshes could finish in the wrong order, and the older one won.
- Library › Playlists shows your playlist edits (songs added or removed, a new name) at once, online or offline. A new playlist still appears once the server has created it.
- Downloaded MP3s with a LAME or Lavc encoder tag end at their true length, so the next song follows without the encoder's padding (about 25–40 ms of silence).

**Checked on the iPhone (iOS 18.5) in Phase 27 (2026-11-11 to 2026-11-14):** the iPhone checks left open by phases 16, 17, 18, 19, 22, 25, 26, 29 and 30, in three parts (76 steps), with 17 re-checks of the changes below. All passed except two background-download steps (see F27-2); one VoiceOver step wasn't run with VoiceOver and the four reading checks were skipped. VoiceOver, the largest text size and a fresh install passed. Changed in that phase, at the user's request:
- shorter notes in Settings, and a two-line Smart Cache note on the Downloads tab;
- Library › Playlists lists "On Your Server" first;
- the address choice described above (Automatic first, no lock icons on a server's address rows, "Connected" on the address in use, a confirmation before an address is deleted, Delete also on a long press), and clearer words when the chosen address isn't reachable, with a green dot before the line that says FinMusic is connected;
- the warning under "Allow Unencrypted Connection": "Only allow HTTP if this is a network you trust. Your password and session are sent without encryption.";
- lyrics: a touch that scrolls is no longer taken for a tap on a line;
- a song that fails while it is paused stays paused, instead of showing "Reconnecting…" until the next play;
- a song that is still arriving is no longer ended and fetched again after 20 s (a large original over a slow or remote connection);
- Play and Skip from the Lock Screen check the app's stream relay first, so a song resumed after a long pause in the background finds it working;
- an original-quality song that is streamed loads alone, and the songs after it once it plays, so the song you tapped doesn't share the connection with the next two.

**Internal, Phase 39 (2026-11-28; Debug builds only, so no change in a Release build):** a test checklist for iPhone runs.
- Settings › Privacy & Diagnostics › Test Checklist lists the steps of a run. Each step is marked Pass, Fail or Skip, with an optional note. The answers are kept on the iPhone and are removed by Clear Answers.
- When there are answers, the Diagnostics file starts with a "Test checklist" section. The redactor doesn't know song or artist names, so a note goes into the file as typed; the screen says so.
- A Release build has no Test Checklist screen and its Diagnostics file never has the section. The file is written, shown and shared as before. No change to playback, the library or the network.
- Not verified on the iPhone: the steps are in `docs/DEVICE_TEST_GUIDE.md` § 12.

## Known limitations and open issues

- **F27-1 (found on the iPhone, 2026-11-11):** resuming a converted song (every cellular stream by default) after the app was in the background for more than about 15 s can take about 15 s.
- **F27-4 (2026-11-13):** in one such case, after about four and a half minutes paused in the background, the song skipped about 31 s and then played in 5 s pieces to its end. Skipping to the next song ends it.
- **F27-2 (2026-11-11):** at home (the local-network address), downloads stop while FinMusic is in the background and go on when it is opened again. Over Tailscale on cellular they continue. The Downloads note still says "Downloads continue in the background…".
- **Slow starts after several quick skips on cellular over Tailscale (2026-11-13; R29-B finding 2):** requests went unanswered or took 19 to 28 s. Whether the server, the tailnet or the cellular link was slow isn't known.
- **F27-5 (2026-11-14):** an original file plays only once all of it has arrived. At home that takes 2 to 6 s; a 90 MB original over Tailscale on Wi-Fi took about 20 s. Away from home, FinMusic uses the Wi-Fi quality whenever the iPhone is on Wi-Fi, also when the server is reached over Tailscale. An early start for originals (playing while the rest arrives, with exact seeks on demand) is planned for the next playback phase.
- **F27-6 (2026-11-15):** once, after an hour paused in the background, a resumed song didn't play and the next one showed its time moving without sound. The stream relay is now checked on Play and Skip; whether that is all of it isn't known.
- F27-1, F27-2, F27-4, the slow starts and what remains of F27-5 and F27-6 aren't changed; they wait for a later phase.

- **Free personal team:** a build runs for 7 days, then must be installed again from Xcode. No TestFlight or App Store.
- **P08-B1:** once, a streamed (converted) song restarted its audio mid-song while the time kept running. It wasn't reproduced in four device tests. The playback event log records what's needed if it happens again.
- **MP3 gapless:**
  - Streamed MP3s still play the encoder's end padding, about 25–40 ms of silence between songs, when the file has a LAME or Lavc tag. Only downloads are trimmed.
  - MP3s without an encoder tag can't be trimmed at all, streamed or downloaded: the file doesn't say where the music ends.
  - On one untagged album, a downloaded transition measured either about −55 ms or +354 ms in different runs. The files there have 3.5–7.2 s of silence at every song change, so a gap of that size can't be heard on that album.
  - FLAC, ALAC, AAC and WAV are gapless.
- **Not verified on the iPhone:**
  - the Phase 39 test checklist on the iPhone (Debug builds only): the steps are in `docs/DEVICE_TEST_GUIDE.md` § 12;
  - the Phase 32 changes (the library's update, the new search rules and Latin spellings, the sort menus, Home, the player's Download, the two AAC songs as originals): the steps are in `docs/DEVICE_TEST_GUIDE.md` § 10;
  - what VoiceOver says on an album's download button while it downloads ("Downloading n of m"; Phase 27's C5 wasn't run with VoiceOver);
  - the last playback fix of Phase 27 (RC21: a streamed original loads alone, and song changes after it stay gapless);
  - how long a seek takes in a streamed original on a slow connection, in seconds (the step passed; no time was reported);
  - Phase 10's skipped items (Ogg, A3, A6 part 3) and Phase 13's battery and network steps (P13-2);
  - live playlist writes (no test account);
  - battery and network use: only short samples while streaming were taken. One of them used more CPU than the others, possibly because Smart Cache was filling at the same time (not confirmed);
- iOS decides when widgets refresh, so a widget can lag after the app is swiped away.
- The mini-player stops growing at the largest standard text size, and Now Playing at AX1. Both keep their layout usable.
- Not included: CarPlay, an Apple Watch app, EQ, crossfade and a sleep timer.
- **Before any public distribution:** see the cited research and ordered checklist in [`docs/research/PUBLIC_RELEASE.md`](research/PUBLIC_RELEASE.md) (Phase 15, 2026-10-29; research only, nothing submitted). In short:
  - replace the personal LRCLIB contact address (`FINMUSIC_PROVIDER_CONTACT`) with a project address, or ship without the lookup (undecided);
  - review the privacy manifest and App Store privacy details. The disk-space reason should be 85F4.1 (FinMusic only displays free space), not E174.1;
  - get a paid developer membership (US$99/year as an individual, read 2026-10-29);
  - add an app icon, in-app privacy policy, Terms of Use and support links, and a reviewer server.
