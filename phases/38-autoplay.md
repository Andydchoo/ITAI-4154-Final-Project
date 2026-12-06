# Phase 38 — Autoplay of similar songs when the queue ends (R32-1)

**Phase status: `IN_PROGRESS` since 2026-11-30. The plan below was approved by the user on 2026-11-30: asked "Do you approve the Phase 38 plan in phases/38-autoplay.md?", with the seven points Claude decided itself listed, the user replied "approve the plan". The increments follow.**

**History of this file:** an outline written by Claude on 2026-11-28; the user approved the outline with eight corrections on 2026-11-30; the research is `docs/research/AUTOPLAY.md` (2026-11-30); this file was rewritten from the user's answers the same day. The outline as it was: `git show phase-39-approved:phases/38-autoplay.md`.

## Goal

When the user's own queue runs out with Repeat off, the app goes on with songs that fit the last song the user chose, as the popular streaming apps do. The songs are picked by the app's own rule on the saved library, helped by the server's Instant Mix when it answers in time, so it also works offline with downloads.

## Origin

- **The user's words (2026-11-27, Phase 32, decision 8, a tap on a Home song tile):** "play the song, and it would be nice to have it autoplay similar songs like how all the other popular music streaming services do it so the user has a better experience. That was one major drawback to other music player apps not having that feature. We might need to put it in another phase with all the research, analyzing, planning, and building that may potentially be needed for such a feature."
- Asked how to handle it, the user chose **"A phase of its own (Recommended)"**.
- **iPhone run 1 of Phase 32 (2026-11-28), step 7:** "I am still expecting us to have suggestions play in the queue after tapping on either of those section's songs."

## The user's review of the outline (2026-11-30)

Asked "Do you approve the Phase 38 outline with my eight proposed corrections, so the research can start?", the user chose **"Approve with corrections (Recommended)"**. The corrections:

1. No Jellyfin Swift SDK is installed; a similar-songs request is a new method on the app's own client.
2. The queue only ends with Repeat off, so autoplay can only happen then.
3. The engine holds the current song and the next two; the first autoplayed song has to be queued ahead of the end, not at it. (The research's review made this exact: before the last song ends, with a margin.)
4. Only Search plays one song alone today; a Home tile queues its shelf and a list row queues the list.
5. The saved library has genres per album only, and a song row has no artist ID.
6. The app has no "dislike"; it knows favourites and skips.
7. Nothing marks where a queue entry came from; the queue needs a mark for autoplayed songs.
8. Today playback stops at the end of the queue, paused on the last song at 0:00, and the Lock Screen's next-track button is disabled there.

**Agents:** asked "Which agent scheme should Phase 38 use?", the user chose **"Lean + Opus for the queue (Recommended)"**: Sonnet 5.5 high for pieces, documents and reviews; Haiku 5.5 for chores and web fetches; the orchestrator (Fable 5.2) for the research document and small edits; Opus 5.5 writes and reviews only the queue pieces that feed the gapless look-ahead (increments 1 and 3 below).

## The user's answers (2026-11-30)

| # | Question | The user's answer |
|---|---|---|
| S | Where should autoplayed songs come from? | **"Mix: library rule + server (Recommended)"** |
| 1 | When should autoplay start? | **"After any queue ends (Recommended)"** |
| 2 | A setting and its default | **"A switch, on by default (Recommended)"** |
| 3 | The queue screen | **"Own section + switch (Recommended)"** |
| 4 | How many songs, and when more | **"10, refill at 2 left (Recommended)"** |
| 5 | Never added (any number) | **"Heard in the last 2 hours (Recommended)", "Songs you often skip (Recommended)", "Songs longer than 15 minutes"**. Not chosen: "More than 2 per album per batch" |
| 6 | Offline and on cellular | **"Offline: downloads; cellular: normal (Recommended)"** |
| 7 | Repeat and Shuffle | **"Repeat pauses it; Shuffle leaves it (Recommended)"** |
| 8 | Do autoplayed songs count for the history | **"Count like any song (Recommended)"** |
| 9 | The Lock Screen's next-track button | **"Skip into autoplay (Recommended)"** |
| 10 | The last song ends before a batch is queued | **"Start when ready, within 5 s (Recommended)"** |
| P | A read-only probe of the server | **"Ask me again later (Recommended)"**, then **"Decide when the plan is reviewed (Recommended)"**, then before increment 4 (2026-12-03): **"No probe"** |

## Behaviour (from the answers)

1. **When.** Autoplay is active when its switch is on and Repeat is off. It doesn't matter how the queue was started (Search, a Home shelf, an album, a playlist, the song list, Downloads).
2. **The seed** is the last song of the queue that is the user's own (not autoplayed).
3. **A batch** is up to 10 songs. One is added when two or fewer songs remain after the current one, and again each time that is so. It goes on until the user stops it.
4. **Never added:** a song already in the queue; a song with a listen in the last 2 hours; a song with at least three short skips and no finished listen in the listening history; a song longer than 15 minutes. There is no limit per album.
5. **Source.** The app's rule ranks songs of the saved library: songs of albums that share a genre with the seed's album, other songs of the seed's album artists, the same decade as a weak tie-break, favourites and often-finished songs raised. When the network is available the server's Instant Mix for the seed adds candidates (those the saved library holds); the same rule ranks all of them.
6. **Offline** (no network path): only songs with a downloaded file, and no server request. **On cellular:** as on Wi-Fi; songs stream at the cellular quality.
7. **Repeat all or one:** nothing is added and the autoplayed songs are removed, the heard ones too, so a wrap never replays them (increment 1, decided by Claude and told to the user); an autoplayed song that is playing then stays and becomes an ordinary entry. Back on Repeat off, autoplay resumes. **Shuffle** shuffles only the user's own songs; autoplayed songs stay after them, in their order.
8. **History.** An autoplayed song counts like any other: Recently Played, Smart Playlists, Smart Cache and the play report to the server, unchanged. Nothing is stored in the history about its origin.
9. **The queue screen.** Up Next shows the user's songs, then a section "Autoplay" with the autoplayed songs and a switch in its heading (the same setting as in Settings). Switching it off removes the upcoming autoplayed songs. They can be removed, reordered among themselves, and tapped like any entry.
10. **The Lock Screen's next-track button** on the user's last song is enabled once an autoplayed song is queued, and goes to it. With autoplay off, or while no autoplayed song is queued yet, it is disabled as today.
11. **A late batch.** If the last song ends and no autoplayed song is queued while a batch is still being picked, playback shows Loading and starts the first song when the batch arrives. After 5 seconds without one it stops as today.

### Decided by Claude, for the user's review with this plan

- **The server's answer gets 3 seconds.** After that the batch is made from the saved library alone. A later answer is dropped.
- **Add to Queue puts the user's song before the autoplayed songs,** not after them (today it appends at the very end). Play Next is unchanged.
- **Fewer than 10 fitting songs:** what there is gets added. With none, autoplay ends for this queue and playback stops as today (one log line).
- **A song on its own batch stays:** a batch already queued isn't replaced when the network state changes; only the next batch follows the new state.
- **Texts:** Settings › Playback: "Autoplay Similar Songs", with the footer "When your queue ends, similar songs from your library keep playing." Up Next: the heading "Autoplay". New accessibility identifiers: `autoplayToggle` (Settings), `upNextAutoplayToggle`, `upNextAutoplayHeader`. No existing identifier, label or launch argument changes.
- **The saved playback state keeps version 1;** the queue gains one optional field. The library schema stays at version 8.
- **Not built:** "played together" from the history; a per-album limit; a cellular switch; any use of `GET /Items/{id}/Similar`.

## API gotchas (read before the code that relies on them)

Jellyfin's Instant Mix, read on 2026-11-30 from the server's source (`jellyfin/jellyfin`, `master`: `Jellyfin.Api/Controllers/InstantMixController.cs`, `Emby.Server.Implementations/Library/MusicManager.cs`) and the SDK's published source (`jellyfin/jellyfin-sdk-swift`, `main`: `Sources/Paths/GetInstantMixFromItemAPI.swift`). Details: `docs/research/AUTOPLAY.md` § 2.1.

1. **The route is `GET Items/{itemId}/InstantMix`,** query names `userId` and `limit` in that spelling. It needs only the signed-in user.
2. **The first item of the answer is the seed song itself.** It must be dropped.
3. **The order is random per request** and at most 200 songs are drawn before `limit` cuts. Two requests return different songs, and a refill can return songs already queued: the app removes duplicates.
4. **`TotalRecordCount` is the count before the cut** and includes the seed. It is not a page count; there is no paging.
5. **An unknown or inaccessible seed is a `404`,** not an empty list. It must end as "no server candidates", not as an error the user sees.
6. **Only genres are used, and they are the song's genres on the server.** The app knows genres per album. A song the server returns is looked up in the saved library by ID (`LibraryReader.tracks(ids:)`, which returns a dictionary and leaves out removed songs); one the library doesn't hold is left out.
7. **NOT VERIFIED:** what a seed without genres returns (nothing, or random songs); whether several genres mean any or all; whether the user's server version behaves as `master`. The plan depends on none of them: an empty or odd answer only means fewer server candidates.

From the app's own code (`docs/research/AUTOPLAY.md` § 4):

8. **An append reaches the engine only while a song is loaded.** After `reachedEnd()` the coordinator has no slots, and `refreshWindow` does nothing: a batch that arrives then must start playback itself.
9. **The engine refuses a new next song once its output is already in another song.** A batch that arrives in a song's last moments may join with a gap; that is accepted and logged, not worked around in the engine.
10. **Shuffle on reshuffles every entry that isn't an upcoming hand-queued one, and Repeat all wraps over every entry.** Both must leave autoplayed entries out.
11. **Every `await` in the coordinator's refill is followed by a check** that the account, the queue's generation and the seed are still the ones the refill started for.

## Increments (after the plan's approval; tests first, each failing against the unchanged code)

Before increment 1: `scripts/test-fast.sh` once as the baseline.

| # | Piece | Written and reviewed by |
|---|---|---|
| 1 | **The queue's mark.** `PlaybackQueue` gains the set of autoplayed entry IDs (optional in the saved form), an append for a batch, removal of the upcoming autoplayed entries, Add to Queue before them, Shuffle on and off and the Repeat-all cycle leaving them out and last. Pure value-type tests, and a saved-form test (an old file loads; a new file round-trips) | Opus 5.5; reviewed by Opus 5.5 on the diff, with mutation checks |
| 2 | **The library rule.** A pure ranking function in the style of `ListeningInsights` (fixed inputs, no clock or randomness of its own) and the reader queries for candidates: songs of albums sharing a genre with the seed's album, songs of the seed's album artists; the four "never added" filters; the downloaded-only filter | Sonnet 5.5 high; reviewed by Sonnet 5.5 high |
| 3 | **The coordinator.** A provider the app injects (seed, what to leave out, downloaded-only → songs). The trigger (switch on, Repeat off, two or fewer left); state checked after the `await`; the late batch (Loading, 5 s); Repeat and the switch removing upcoming autoplayed songs; `canSkipForward`; log lines (`autoplay …`: source words, counts, milliseconds). Tests with the mock engine, including a batch that arrives after the queue was replaced, after the account changed, and after the end was reached | Opus 5.5; reviewed by Opus 5.5 |
| 4 | **The server's candidates.** `instantMix(seedID:limit:)` on the app's client (`Items/{id}/InstantMix`), the 3-second deadline, the merge into the provider. Mock-server tests, and hostile ones on the loopback server: a slow first byte, a stall, a dropped connection, a `404`, an empty list, a list of unknown IDs. Every logged URL through the redactor | Sonnet 5.5 high; reviewed by Sonnet 5.5 high |
| 5 | **The screens.** The Settings switch (`AppPreferences`, default on, old saved preferences load as on); the Up Next section with its heading and switch. Simulator screenshots at the standard and the largest text size, sent to the user; one UI test (asked before it runs) | Sonnet 5.5 high; reviewed by Sonnet 5.5 high |
| 6 | **The report and the documents.** An autoplay table in `scripts/pass_lines.py` with its script tests; `docs/ARCHITECTURE.md`, `docs/RELEASE_NOTES.md`, `docs/DEVICE_TEST_GUIDE.md`; the iPhone list in the Test Checklist with a new id | Sonnet 5.5 high for the script; the orchestrator for the documents |

**The probe** (`docs/research/AUTOPLAY.md` § 6: `GET Items/{id}/InstantMix` for a few songs, numbers only into `build/phase38/`) is asked once more before increment 4, by the user's answer. It is read-only and the plan doesn't depend on it.

## Acceptance checks

Automated (package tests unless said otherwise):

1. With the switch on and Repeat off, a queue of one song gets a batch at once; a queue of twelve gets it when two songs remain after the current one, and not earlier.
2. A batch holds at most 10 songs, none already in the queue, none heard in the last 2 hours, none with three short skips and no finished listen, none longer than 15 minutes.
3. A second batch is added when two or fewer autoplayed songs remain; its seed is still the user's last own song.
4. With the switch off, or Repeat all or one, nothing is added. Turning either on while autoplayed songs are upcoming removes them; the current song keeps playing.
5. Shuffle on and off leave autoplayed entries after the user's songs, in their order. A Repeat-all shuffle cycle never contains one.
6. Add to Queue places the song before the autoplayed entries; Play Next right after the current song.
7. The engine's window after a batch holds the first autoplayed song as the next item while the user's last song is current (the mock engine's `setItems`).
8. A batch that arrives after the queue was replaced, the account changed or the server was removed changes nothing.
9. The last song ends while a batch is pending: the status is Loading; the batch's first song starts when it arrives; after 5 seconds without one the state is what the end of the queue is today.
10. Offline: no server request is made and every added song has a local file. With no downloaded candidate nothing is added.
11. The server's answer: the seed is dropped, unknown IDs are left out, duplicates are removed; a slow, stalled, dropped, `404` or empty answer gives a batch from the library alone within the 3-second deadline plus the rule's time; no error is shown.
12. A saved queue from before this phase loads; a queue with autoplayed entries survives a save and a load with its marks; `PlaybackSnapshot.currentVersion` is 1 and the schema version is 8.
13. `canSkipForward` is true on the user's last song once an autoplayed song is queued, false with autoplay off.
14. An autoplayed song that finishes produces the same `ListenEvent` as any other.
15. The playback log has the `autoplay` lines (numbers and fixed words only), and `scripts/pass_lines.py` prints their table; its script tests pass.
16. UI (one test, asked first): the Settings switch exists and is on at first launch; Up Next shows the "Autoplay" section under the user's songs; its switch removes the section's songs.
17. `scripts/test-fast.sh` per piece; at the end, asked first, the full `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/test.sh` once; `scripts/build.sh`, the signed iPhone build and the Release check with 0 warnings.

On the iPhone (a short list in the Test Checklist, written at the end; simulator screenshots first). Likely steps:

- A song from Search plays, similar songs follow, and the join is heard without a stop.
- An album's last song is followed by songs that fit it.
- Up Next shows the Autoplay section; the switch removes it.
- The Lock Screen's next button goes into autoplay.
- Airplane Mode with downloads: only downloaded songs follow.
- One run on a bad network (Network Link Conditioner): autoplay still follows, from the library alone if the server is slow.
- Whether the picked songs feel fitting for the user's library (a judgment only the user can make).

## Restrictions

- No code before the user approves this plan. Only Phase 38; Phase 37 is not started.
- No request to an outside service. Claude sends no writes to the user's server; the probe is read-only, opt-in and asked first.
- The engine is not changed apart from what the queue hands it. F32-1, F32-2, R36-2, R36-3 and F27-6 are not part of this phase.
- The schema stays at version 8 and no shipped migration is edited.
- Made-up names in tests and documents; nothing from the user's library in committed files.
- The Test Checklist stays Debug-only.

## Out of scope (until the user says otherwise)

- Recommendations on Home beyond what exists; radio stations by genre or artist as their own screens; starting a mix from a song's menu.
- "Played together" from the listening history; similarity from the audio itself.
- R32-2, R32-3, F32-1, F32-2, the server screens (Phase 37).
