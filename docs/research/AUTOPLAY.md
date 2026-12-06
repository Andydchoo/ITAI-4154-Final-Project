# Autoplay of similar songs — research for Phase 38 (R32-1)

**Written on 2026-11-30 by the orchestrator (Claude Fable 5.2), research only. No code was changed, no test was run, and no request was sent to the user's server.** It answers the four groups of questions of `phases/38-autoplay.md`. Every server fact below is read from published source and is marked with where it was read; what the user's own server returns is **NOT VERIFIED** (§ 6 lists what a read-only probe would ask). Nothing here is decided: § 7 lists the decisions for the user.

## 1. Summary

- **The server has a request for this.** Jellyfin's "Instant Mix": `GET /Items/{itemId}/InstantMix` (and `/Songs/{itemId}/InstantMix`). It is read-only.
- **It is weaker than its name.** In the server's source it is: the seed song first, then up to 200 songs filtered by the seed's genres, in random order. Nothing else (artist, year, listening) is used. A seed without genres is an open question (§ 2.1).
- **The saved library alone can do about as well, offline,** from what it already holds: the album's genres, the album's artists, the year, favourites and the listening history. No schema change is needed for that.
- **Recommended source: a mix.** The app's own rule on the saved library decides the songs; the server's Instant Mix, when it answers in time, adds candidates the rule then ranks. Offline, the same rule runs over downloaded songs only. This keeps one behaviour in every network state and never waits on the network at the end of a song.
- **Cost:** one small `GET` per refill, off the playback path; no engine change; no library schema change (version 8 stays); one optional field in the saved queue, readable by older saved files and without a new snapshot version.

## 2. Sources of similar songs

### 2.1 The server's own request

**Read from the server's source** (`jellyfin/jellyfin`, branch `master`, on 2026-11-30: `Jellyfin.Api/Controllers/InstantMixController.cs`, `Emby.Server.Implementations/Library/MusicManager.cs`) **and the SDK's published source** (`jellyfin/jellyfin-sdk-swift`, branch `main`: `Sources/Paths/GetInstantMixFromSongAPI.swift`, `GetInstantMixFromItemAPI.swift`, `GetSimilarItemsAPI.swift`). The SDK is a reference only: none is installed in this project.

| What | Finding | Source |
|---|---|---|
| Routes | `GET Songs/{itemId}/InstantMix`; `GET Items/{itemId}/InstantMix` (dispatches on the item's type); also `Albums/…`, `Artists/…`, `Playlists/…`. The `MusicGenres/…` forms are marked obsolete | controller; the SDK builds `"/Songs/\(itemID)/InstantMix"` and `"/Items/\(itemID)/InstantMix"` |
| Authorization | `[Authorize]`: the normal signed-in user, no admin right | controller |
| Query names | `userId`, `limit`, `fields`, `enableImages`, `enableUserData`, `imageTypeLimit`, `enableImageTypes`; all optional | controller and SDK agree |
| Answer | the same list shape as `/Items` (`Items`, `TotalRecordCount`), which the app already decodes (`ItemsResponseDTO`) | controller; `JellyfinLibraryClient.fetch` |
| Unknown seed | `404` | controller |
| For a song | the seed itself first, then the genre result without the seed | `MusicManager.GetInstantMixFromSong` |
| How songs are chosen | songs filtered by the genre IDs built from the seed's genres; at most 200; `OrderBy` random. Whether several genres mean any of them or all of them is decided in the repository code, which was not read | `MusicManager.GetInstantMixFromGenreIds` |
| `limit` | cut in the controller after the 200 are drawn; `TotalRecordCount` is the count before the cut | controller, `GetResult` |
| What is not used | artist, album, year, play counts, favourites | `MusicManager` (nothing but genres appears) |

**Consequences for the app:**
- The first item is the seed: it must be dropped.
- Two calls give two different random draws, so a refill can return songs already queued: the app removes duplicates itself.
- The genres are the **song's** genres on the server. The app saves genres per album only (`album_genre`), so the server may know a song's genre where the app knows only its album's.
- The answer is only a list of IDs for the app's purpose. The songs should be looked up in the saved library by ID (`LibraryReader.tracks(ids:)`, in `Personal/PersonalStore.swift`; it returns a dictionary without removed songs, so the caller keeps the order), so every queued song has the app's own fields (normalization gain, container) and a song the library doesn't hold is left out. No `fields` are needed then.

**Not found in the source that was read (open, § 6):**
- A seed with no genres: `GetInstantMixFromGenreIds` is called with an empty list, and the file doesn't show whether the query then returns nothing or 200 random songs.
- Whether the release the user's server runs behaves as `master` does. `JellyfinLibraryClient.swift` records the version its endpoints were checked against; the Instant Mix routes were not among them.

**`GET /Items/{itemId}/Similar` is not a fit.** It exists (`LibraryController.GetSimilarItems`; routes for items, albums, artists, shows, movies, trailers), but its logic is in a similar-items manager that was not read, and it has no song route. What it returns for a song seed is not known. It is not proposed.

### 2.2 The saved library and the listening history alone

What the app holds per account today (schema version 8), read in `Storage/LibrarySchema.swift` and `Personal/`:

| Signal | Where | Note |
|---|---|---|
| The album's genres | `album_genre(album_id, genre_id)`, indexed by genre | per album, not per song |
| The album's artists | `album.artist_ids`, `album_artist` | a song row has only names (`artist_name`, `album_artist`, `composer`) |
| Year | `track.year`, `album.year` | a decade is derived |
| Favourites | `favorite` | |
| Listens and skips | `listen_event(track_id, kind, at)`, read as `ListenEvent`; `ListeningInsights` already scores songs and albums from it | "played together" can be derived from times, but is not today |
| Downloaded or not | the downloads tables; `LocalFileResolver.localFile(for:in:)` | |
| Dislikes | **do not exist** | skips are the nearest thing |

A local rule in the style of `ListeningInsights` (pure functions, fixed seeds in tests) can rank candidates for a seed song:
- songs of albums that share a genre with the seed's album;
- other songs of the seed's album artists;
- songs of the same decade as a weak tie-break;
- favourites and often-finished songs raised, often-skipped songs lowered, songs heard in the last hours placed last or left out;
- no more than a few songs per album and per artist in a row, so the mix doesn't become one album.

**How good it can be:** as good as the genre tags. With careful tags it is close to what the server does, plus artist and listening signals the server ignores. With few or broad genres both this and the server's mix are close to random within a large group. Neither is the audio-based similarity of the big services; nothing in the app or the server analyses sound, and no outside service may be asked.

**"Played together" from the history** (songs that often follow each other) would be the first personal signal, but it needs enough history to mean anything and a rule of its own. It is proposed as **not in the first version**; nothing in the schema blocks adding it later.

### 2.3 A mix that also works offline

Proposed shape (to be decided, § 7):
1. Candidates from the saved library by the local rule: always available, in milliseconds, off the main actor.
2. When the server is reachable, one Instant Mix request for the seed adds its IDs as further candidates (those the library holds). The same local rule ranks the union.
3. Offline, or when the user chooses downloaded songs only: the candidates are filtered to songs with a local file.
4. If the server doesn't answer by a short deadline, the local result is used as it is. Playback never waits for the server at the end of a song.

This gives one predictable behaviour and makes the server a bonus instead of a dependency. The alternative "server only" is simpler to write but stops working offline, on a slow link, and for a seed without genres.

## 3. How the popular apps behave (in words; nothing copied)

- **Spotify.** Read from its help page "Autoplay" on 2026-11-30: when an album, a playlist or a selection of songs ends, similar songs follow so the music doesn't stop; it is a switch named Autoplay under the playback settings. The page doesn't state the default, how the songs are shown, or what Repeat and Shuffle do with it.
- **Apple Music and YouTube Music.** Their help pages could not be reached in a form that covers autoplay, so the following is **from general knowledge, not checked against a page**:
  - Apple Music has an Autoplay button (an infinity sign) in the Playing Next list. While it is on, the songs it adds are listed under the user's own queue with a heading of their own; switching it off removes them. It is not active while Repeat is on.
  - YouTube Music starts a "radio" of related songs from a single picked song, shows it in the Up Next list, and has an Autoplay switch there.
- **What they share:** autoplay starts only when the user's own queue has run out; the added songs are visibly apart from what the user queued; one control switches it off, close to the queue; the user's own additions always play before the autoplayed ones; a skip just goes to the next autoplayed song.

## 4. What the app does today (read 2026-11-30)

- **Picks.** `PlaybackCoordinator.play(_:startAt:from:)` replaces the queue. Search plays the one song (`SearchView.swift:222`). A Home song tile queues its whole shelf from the tapped song (`HomeSongShelf.swift:154`). A row of an album, a playlist or the song list queues that list (`PlayerViews.swift:831`).
- **The end of the queue.** `PlaybackQueue.index(after:manual:)`:
  - **Repeat off:** nothing follows. `reachedEnd()` stops: paused on the last song at 0:00. `next()` does nothing, `canSkipForward` is false, and the Lock Screen's next-track button is disabled (`PlaybackSystem.swift:219`).
  - **Repeat all:** wraps to the first song; with Shuffle a new shuffled cycle is appended on the last song.
  - **Repeat one:** the song repeats by itself; a manual skip moves on and wraps.
  - So **the queue only ever ends with Repeat off.**
- **The look-ahead.** The engine holds the current song and the next two (`lookAhead = 2`, `queue.window(lookAhead:)`), recomputed after every queue edit (`editQueue` → `refreshWindow`). A song appended to the queue while an earlier one plays, the last one included, is therefore handed to the engine as its next song **with no engine change** (`openWindow` keeps the current slot and `OwnPlayerEngine.setItems` doesn't reload it). The limits, from the code:
  - It must be queued **before the last song ends, with a margin:** the engine refuses a new next song once its output is already in another song, and the next song needs time to open.
  - After a failed look-ahead (`lookAheadSuspended`) nothing is opened ahead; the next song then opens when the current one ends, with a gap.
  - With no connection and no local file the next song isn't opened ahead either.
  - **After the end was reached** (`reachedEnd()`: no slots), an append neither opens nor resumes anything. A late autoplay answer must then start playback itself, or not at all (a plan decision).
- **Hand-queued songs.** `manualEntryIDs` marks Play Next and Add to Queue entries; Shuffle on gathers the upcoming ones right after the current song, in their order, and shuffles every other entry (earlier ones included). Nothing marks any other origin.
- **Listens.** `ListenTracker.finish` makes a `ListenEvent` in two cases only: a meaningful listen (heard for at least the smaller of half the song and 240 s, and at least 10 s) and a short skip (skipped by the user under 30 s). The events go to `listen_event` (`onListen` → `PersonalModel.record`), which Recently Played, Smart Playlists and the insights read, and to Smart Cache. Only a meaningful listen is also queued as a play report to the server. Nothing tells an autoplayed song from a picked one.
- **The saved queue.** `PlaybackSnapshot` (version 1) holds the whole `PlaybackQueue` with each song's fields, saved after every change. The queue's decoder reads later-added fields with `decodeIfPresent`.
- **Network state.** The coordinator knows `isNetworkAvailable`, the stream quality for the network type, and which songs have a local file.
- **Settings.** Settings › Playback has one switch (Volume Normalization); app preferences are one saved `AppPreferences` value.

## 5. What it costs

### 5.1 Requests and their timing against the look-ahead

- **One `GET` per refill,** through `JellyfinAPI.get` on the verified address, like every library request. It is not on the playback path: playback neither starts nor continues because of it.
- **When to ask.** The first autoplayed song has to be queued before the user's last song ends, with a margin (§ 4), or the join has a gap and, worse, playback stops at the end. So the refill starts when few songs of the user's own remain (proposed: when the entries after the current one drop to the look-ahead's two or fewer), not at the end.
- **The single picked song** (Search) is the hard case: the refill starts at the pick and has the song's length to finish. The local rule answers in milliseconds, so there is always something queued almost at once; the server's candidates join if they arrive before the deadline.
- **A late or failed answer** changes nothing that is already queued. A hostile-network test set (slow first byte, a stall, a dropped connection, a `404`, an empty list) belongs to the piece.
- **Refills.** Each one adds a fixed number of songs when the autoplayed songs left drop to the same threshold; the seed moves along (§ 7, decision 4).
- **Data.** The answer for a few dozen songs without extra fields is a few tens of kilobytes. The songs themselves stream at the quality the network type already sets; offline and cellular behaviour is decision 6.
- **Logging.** New playback-log lines with numbers and fixed words only (a refill's source, count, milliseconds, and why it ended), and a table in `scripts/pass_lines.py`. Nothing with a song's name.

### 5.2 Schema

**No migration is needed for the proposed first version.** Genre, artist, year, favourites, listens and downloads are all in version 8, with the indexes the queries need (`album_genre_genre`, `track_album`, `listen_event_track`). A version 9 would only come up for something not proposed here (per-song genres from the server, or a saved table of song pairs), and only if the user chooses it.

### 5.3 The saved queue across a relaunch

- The queue needs to know which entries were autoplayed (to show them apart, to keep them out of Shuffle and Repeat, to remove them when autoplay is switched off, and for decision 8). The natural form is a set beside `manualEntryIDs`, saved only when not empty and read with `decodeIfPresent`.
- **Older saved queues still load** (the field is absent). **`PlaybackSnapshot.currentVersion` can stay 1:** the file's shape only gains an optional field. A build older than this phase that reads a newer file ignores the field, shows the songs as ordinary ones, and drops the marks for good at its first save. That only matters when an older build is installed over a newer one.
- After a relaunch the autoplayed songs are still in the queue and still marked; the next refill is triggered as before. Whether the seed is saved or derived again from the last own song is a plan detail.

### 5.4 Other interactions found in the code

- **Shuffle on** reshuffles every entry that isn't hand-queued, and **Repeat all** wraps over every entry. Without a rule, autoplayed songs would be mixed into the user's songs or repeated with them. Decision 7 settles it.
- **Play Next / Add to Queue while autoplayed songs are queued:** Add to Queue appends at the very end today, which would be after the autoplayed songs. The apps in § 3 play the user's additions first. Proposed: the user's songs go before the autoplayed ones.
- **`play(...)` with a new pick** replaces the queue and so removes autoplayed songs; a refill still in flight for the old queue must be dropped (a generation check after the `await`).
- **Account change, server removed, sign-out:** the refill is tied to the account scope and dropped with it.

## 6. Open questions a read-only probe could answer (only if the user allows it)

A probe would send only these `GET` requests, with the credentials from the environment as `scripts/test-live.sh` does, and write **numbers only** to a file under `build/phase38/` (no names, titles or IDs printed or committed):
1. `Items/{id}/InstantMix?userId=…&limit=50` for a few seed songs picked by position from the saved test list, not by name: the status, the time to answer, the count, `TotalRecordCount`, whether the first item is the seed.
2. The same for a seed song without genres, if one exists: whether the answer is empty or random.
3. The same request twice: how many songs the two answers share (is the draw random per call).
4. Of the returned IDs, how many are songs (`Type` `Audio`).

Without a probe these stay **NOT VERIFIED** until an iPhone run, and the plan must not depend on any of them: the mix of § 2.3 doesn't.

## 7. Decisions for the user

Asked one by one with options and a recommendation; the answers are recorded in `phases/38-autoplay.md` under "The user's answers".
1. When autoplay starts: after a single picked song only, or after any queue ends.
2. A setting and its default.
3. A control in the queue screen, and how autoplayed songs are shown there.
4. How many songs are added at a time, and when more are fetched.
5. What is never added.
6. Offline and on cellular.
7. Repeat and Shuffle together with it.
8. Whether autoplayed songs count for the listening history, Smart Playlists and Recently Played.
9. The Lock Screen's next-track button at the end of the user's queue.
Also to settle with them: the source (§ 2.3 or server only or local only), and whether a probe (§ 6) is run.
