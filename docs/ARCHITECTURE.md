# JellyfinMusic — Technical Architecture (target; verified items marked)

## Platform and layers

- SwiftUI views and view models; async/await; testable state/event handling.
- Protocol-backed Jellyfin client/auth/session/server repositories. Evaluate the current [official Jellyfin Swift SDK](https://github.com/jellyfin/jellyfin-sdk-swift) for compatibility, maintenance, actual methods, music endpoints and errors. Fall back to typed URLSession adapter if justified, documenting reasons.
- Local database: choose SwiftData or Core Data after measuring expected metadata/query needs and migration support. Store *metadata* offline separately from media files.
- Keychain for tokens. Per-server/account scoping for every persistent record; verified server identity across multiple aliases.
- Playback coordinator with AVFoundation and MediaPlayer; separate queue state, network recovery policy, local file resolver and audio source selection. iOS background audio mode only when playback is implemented.
- Download manager with background-capable URLSession where appropriate, persistent job state/checkpointing, checksum or size verification where feasible, atomic local files, pinned vs evictable partitions; never rely on unlimited iOS background execution. (Built in Phase 05: see "Verified in Phase 05".)
- Listening history event log plus derived counters/smart scoring; offline event queue with idempotency where supported and safe reconciliation, avoiding silent duplicate plays.
- UI image loader: thumbnail sizing, bounded in-memory image cache, 500 MB disk LRU cache, pin download artwork appropriately.
- Lyrics/artwork: prefer what the Jellyfin server provides (including its server-side lyrics and image provider plugins). Optional client-side providers (LRCLIB, MusicBrainz / Cover Art Archive) are opt-in, off by default, and used only to fill gaps, with explicit licensing, rate-limit and privacy handling.
- WidgetKit extensions only at the widgets phase. The app writes a small `WidgetSnapshot.json` (plus thumbnail) to the App Group container only if the entitlement is available. Widgets never use the token or the network. (Built in Phase 08: see "Phase 08".)
- Playback queue model is owned by the app. The coordinator gives the player engine only a short look-ahead window (the current song plus the next two, `PlaybackCoordinator.lookAhead`); FinMusic's own engine (`OwnPlayerEngine`) holds the current song and the next one for gapless joins and ignores later items.

## Project layout (mandatory)

- `JellyfinMusic.xcodeproj` is created **once by the user** with the Xcode New Project wizard. Xcode 16+ creates synchronized folders by default (installed: Xcode 27.1). New Swift files added inside a synchronized folder need no `project.pbxproj` change. Claude never hand-edits `project.pbxproj`. Adding targets (e.g. the Phase 08 widget extension), capabilities or package references is a user GUI step, and Claude gives exact instructions for it.
- `JellyfinMusic/` (app target) is a thin shell: SwiftUI views, app/scene wiring, platform integrations (AVAudioSession, MediaPlayer, WidgetKit reload).
- `Packages/JellyfinMusicCore/` is a local Swift package with the domain models, Jellyfin API adapter, persistence, sync, queue/Smart Shuffle, cache scoring and redaction. Code that doesn't depend on iOS-only APIs is tested quickly with `swift test` on macOS. Start with one library target + one test target, and split only when it is justified and recorded here.
- `Config/Shared.xcconfig` (committed) plus a gitignored `Config/Local.xcconfig` for the personal team ID / bundle ID prefix.
- `scripts/` holds the build/test wrappers described in `docs/WORKFLOW.md`.
- Deployment target is iOS 18.0. The installed simulator SDK/runtimes are newer (iOS 27.x as of 2026-10-21). Guard any API newer than iOS 18 with `#available`, and remember that simulator visuals (iOS 26+ design) differ from the iOS 18.5 test iPhone.

### Verified in Phase 01 (2026-10-21)

- The app is named **FinMusic** (user decision): `FinMusic.xcodeproj` at the repo root, with synchronized folders `FinMusic/`, `FinMusicTests/` (Swift Testing, hosted unit tests) and `FinMusicUITests/` (XCTest UI). The shared scheme `FinMusic` lives in `xcshareddata`. The package keeps the name `JellyfinMusicCore` and is linked to the app target as a local package reference.
- `Config/Shared.xcconfig` is the *project-level* base configuration (Debug and Release). Build settings written into `project.pbxproj` by the Xcode wizard (project- or target-level) take precedence over it. They must be cleared or set in the GUI, then verified with `xcodebuild -showBuildSettings`.
- `DEVELOPMENT_TEAM` stays on the targets (not secret). `Config/Local.xcconfig` (gitignored) is a fallback.
- Dependency injection: `FinMusicApp` creates one `LibraryModel` (package, `@MainActor @Observable`) over a `LibraryClient` and passes it through `.environment(_:)`. Phase 01 always uses `MockLibraryClient`, whose fixtures are fictional JSON in Jellyfin `/Items` shape and decode through the same `BaseItemDTO` mapping a live client would use. The launch argument `-FinMusicMockLibrary empty|failure` forces the empty and error states for UI tests.
- Unit tests in the app's test target must be `@MainActor` (or call from main-actor contexts), because the app target defaults to MainActor isolation and the test target does not.
- Official Jellyfin Swift SDK (`jellyfin/jellyfin-sdk-swift` 3.3.0, 2026-10-02, MPL-2.0, deps `Get` + `swift-nio-transport-services`) is maintained and offers `JellyfinClient` + generated Entities/Paths. Adoption vs a typed URLSession adapter is decided in Phase 02. The UI only sees `LibraryClient`.

### Verified in Phase 02 (2026-10-21)

- **Adapter:** own typed URLSession client (`Jellyfin/JellyfinAPI.swift`), no SDK dependency. Reasons: the SDK's `signOut()` uses `DELETE /Auth/Keys/{token}` (token in the URL path, an API-key admin endpoint) instead of `POST /Sessions/Logout`; alias verification, the HTTP token policy and redaction would need wrapping around its request pipeline; it adds `Get` + `swift-nio-transport-services`. The endpoints used were confirmed from the SDK's generated `Paths` (3.3.0, "Generate 12.1"): `GET /System/Info/Public`, `POST /Users/AuthenticateByName` (`Username`, `Pw`), `GET /Users/Me`, `POST /Sessions/Logout`, and `GET /Items` (`userId`, `IncludeItemTypes`, `Recursive`, `Limit`). The UI still sees only `LibraryClient` and `AccountsModel`.
- **User's server:** Jellyfin Server **12.1.0** (unauthenticated `/System/Info/Public`, 2026-10-21). LAN and Tailscale MagicDNS aliases return the same `Id`. **Minimum supported server version: 10.9.0** (`ServerVersion.minimumSupported`). Older servers are refused at discovery with an "update Jellyfin" message.
- **Auth header:** `Authorization: MediaBrowser Client="FinMusic", Device="…", DeviceId="…", Version="…"[, Token="…"]`. Values are quoted and percent-encoded like jellyfin-web's `encodeURIComponent`. `/System/Info/Public` is sent with no `Authorization` header at all.
- **Auth forms accepted by the user's Jellyfin 12.1.0** (live `GET /Users/Me` with a fresh token, `scripts/test-live.sh`, 2026-10-21):

  | Form | Status |
  |---|---|
  | `Authorization: MediaBrowser …, Token="…"` | **200** |
  | `ApiKey=` query item | **200** |
  | `api_key=` query item | 401 |
  | `X-Emby-Token` header | 401 |
  | `X-MediaBrowser-Token` header | 401 |
  | `X-Emby-Authorization: MediaBrowser …, Token="…"` | 401 |

  Consequences: use only the `Authorization` header. A future token-in-URL fallback (AirPlay, Phase 04) must use `ApiKey`, not `api_key`. The redactor covers both anyway.
- **Live sign-in round trip verified on 12.1.0:** `AuthenticateByName` returns a `ServerId` equal to the public `Id`; `/Users/Me` and the song-count probe work; `POST /Sessions/Logout` makes the token return 401 afterwards. An unknown user name gets 401 (`invalidCredentials`).
- **Layers** (`Packages/JellyfinMusicCore`):
  - `Networking/`: `Redactor`, `ServerURL`, `HostKind`, `TransportPolicy`, `ConnectionError`, `HTTPTransport`/`URLSessionTransport`.
  - `Jellyfin/AuthDTOs.swift`, `Jellyfin/JellyfinAPI.swift`.
  - `Accounts/`: `ServerProfile`/`ServerAlias`/`ServerRegistry`, `SecretStore` (Keychain + in-memory), `ProfileStore` (JSON file + in-memory), `LocalNetworkProbe`, the `ServerAccounts` actor, and the `@MainActor @Observable` `AccountsModel`.
- **`ServerAccounts` (actor; owns profiles and the token cache):**
  - Discovery parses the URL and applies `TransportPolicy` *before any request*, then fetches public info.
  - Sign-in requires the `AuthenticationResult.ServerId` to equal the discovered `Id`. On a mismatch the stray token is logged out and discarded.
  - Connecting probes all policy-eligible aliases concurrently and uses the first whose `Id` equals the profile's `ServerId`. A mismatching alias never receives a token. If any alias mismatched and none verified, the error is `serverMismatch`.
  - Sign-out calls `/Sessions/Logout` before deleting the Keychain item. If the server can't be reached, nothing is deleted unless the user confirms "sign out on this iPhone only".
  - Startup deletes Keychain tokens no profile refers to (Keychain items outlive an uninstall).
  - State is re-read after every `await`.
- **Storage:**
  - Tokens are Keychain generic passwords, service `com.AC.FinMusic.secrets`, account `token.<serverId>.<userId>`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, `kSecAttrSynchronizable = false`, `kSecUseDataProtectionKeychain = true`.
  - `DeviceId` is a random 32-hex value under account `device-id`, created once and reused.
  - Profiles (no secrets) are in `<Application Support>/JellyfinMusic/servers.json` (path resolved at runtime), written atomically with `completeFileProtectionUntilFirstUserAuthentication`.
- **Transport:**
  - Ephemeral `URLSessionConfiguration`: no `URLCache`, cookies or credential storage; 15 s request timeout, 8 s for alias probes.
  - Redirects are never followed (a per-task delegate returns nil), and a 3xx becomes `ConnectionError.redirected`.
  - All request logging is in `NetworkLog`: method, `Redactor`-scrubbed URL (private interpolation), status and duration. Error text is redacted too.
- **Plain-HTTP policy as implemented:** private = IPv4 RFC 1918, 127/8, 169.254/16, Tailscale 100.64/10, IPv6 `::1`, `fe80::/10`, `fc00::/7`, `localhost`, `*.local`, names without dots. Shorthand or octal IPv4 forms count as public. **`*.ts.net` FQDNs count as public** (classifying them needs DNS), so they need HTTPS (user decision 2026-10-21: Tailscale HTTPS via `tailscale serve`). The `ServerId` check catches misconfiguration but does not authenticate the server over plain HTTP.
- **Local Network denial:** `URLSession` reports it as an ordinary connection failure. After a timeout or unreachable error on a private, non-loopback host, `NetworkLocalNetworkProbe` opens an `NWConnection` and checks `currentPath.unsatisfiedReason == .localNetworkDenied`. Behavior on a real device: see the Phase 02 manual validation in `docs/archive/PROGRESS-roadmap-1.md`.
- **Testing:**
  - The real Keychain is tested in the hosted `FinMusicTests` (`KeychainTests`), because the macOS `swift test` binary is unsigned.
  - UI tests launch with `-FinMusicInMemoryAccounts`.
  - Hosted Swift Testing `print` output isn't captured in the `.xcresult` (no console log), so the ATS matrix uses `Attachment.record`, which `scripts/test-live.sh` exports with `xcresulttool export attachments`.
- **Info.plist:** `Config/FinMusic-Info.plist` is a partial plist outside the synchronized folder, merged via the app target's `INFOPLIST_FILE`. It contains `NSAppTransportSecurity` › `NSAllowsLocalNetworking = YES` and `NSLocalNetworkUsageDescription` (later phases add keys; Phase 17: `ITSAppUsesNonExemptEncryption` and the About link keys).

#### ATS matrix (measured 2026-10-21; simulator iPhone 18 Pro, iOS 27.0; one unauthenticated `GET /System/Info/Public` per URL)

| Host form | No ATS dictionary | `NSAllowsLocalNetworking` only |
|---|---|---|
| `http://` LAN IPv4 literal (192.168.x) | allowed | allowed |
| `http://` Tailscale IPv4 literal (100.x) | **blocked (-1022)** | **blocked (-1022)** |
| `http://` MagicDNS short name (no dots) | allowed | allowed (resolves to a `100.x` address; ATS goes by the name's form) |
| `http://<host>.<tailnet>.ts.net` | **blocked (-1022)** | **blocked (-1022)** |
| `http://<host>.local` | not measured (name doesn't resolve on the user's network) | not measured |
| `https://<host>.<tailnet>.ts.net` (Tailscale Serve) | not measured | allowed |

The physical iPhone (iOS 18.5) is NOT VERIFIED for this matrix.

**Consequence:** `NSAllowsLocalNetworking` does **not** cover Tailscale `100.x` literals or `*.ts.net` names. Plain-HTTP Tailscale aliases fail with "iOS blocked this unencrypted connection" (`ConnectionError.blockedByATS`), even though `TransportPolicy` would allow a `100.x` literal. Remote access needs HTTPS (Tailscale Serve). No per-domain ATS exception was added. A dotless MagicDNS short name works over plain HTTP (both ATS and `TransportPolicy` treat it as local), but it depends on the device's DNS search domain, so `https://<host>.<tailnet>.ts.net` is the recommended remote alias. The UI copy says plain HTTP works only for local network addresses; the `100.x` opt-in remains (per the policy) and fails with `blockedByATS`.

### Verified in Phase 03 (2026-10-21)

#### Data-store benchmark and decision

**Decision: SQLite + FTS5 through the system `libsqlite3`** (`import SQLite3`, no third-party dependency; the user declined GRDB on 2026-10-21). SwiftData and Core Data are not used.

Setup:
- Harness: `FinMusicTests/Benchmark/` (opt-in), run by `scripts/benchmark.sh` (Release build with `ENABLE_TESTABILITY=YES`, one test process per candidate).
- Dataset: deterministic and synthetic, with 2,000 artists, 5,000 albums and 50,000 tracks, written as 114 background batches of 500.
- Each candidate does the same work:
  - **SwiftData:** `@Model` with `@Attribute(.unique)` and `#Index`; `@ModelActor` writer with a fresh `ModelContext` per batch; main-context fetches with `searchText.contains`.
  - **Core Data:** programmatic model with uniqueness constraints and indexes; `NSBatchInsertRequest` on a background context; view-context fetches with `searchText CONTAINS`.
  - **SQLite:** a writer actor and a reader actor (separate WAL connections), `INSERT … ON CONFLICT DO UPDATE … WHERE <changed>`, external-content FTS5 tables (`unicode61 remove_diacritics 2`, `prefix='1 2 3'`) kept in sync by triggers.
- Search: 29 keystrokes (a track title, an artist name, a non-matching word, one letter), each returning up to 50 songs, 20 albums and 20 artists, timed on the main actor from request to results.
- UI refresh: one background write, then the time until a main-actor observer sees it:
  - SwiftData: a real `@Query` view hosted in a window.
  - Core Data: an `NSFetchedResultsController` with `automaticallyMergesChangesFromParent`.
  - SQLite: a commit signal (`AsyncStream`) followed by a reader re-query.
- Memory: `phys_footprint`, sampled after each batch.

**iPhone 15 Pro, iOS 18.5 (22F76), Release, 2026-10-21** (`scripts/benchmark.sh --device <UDID>`):

| | SQLite + FTS5 | Core Data | SwiftData |
|---|---|---|---|
| Initial sync, 57k items | 1.92 s (batch p50 14 ms, max 58 ms) | 1.94 s (p50 15 ms, max 40 ms) | 4.10 s (p50 34 ms, max 54 ms) |
| Re-sync of unchanged data (dedupe; counts unchanged for all) | **0.15 s** | 2.21 s | 14.07 s |
| Search per keystroke, p50 / p95 / max | **0.4 / 13.5 / 20.3 ms** | 66.9 / 68.5 / 68.8 ms | 30.1 / 38.1 / 42.3 ms |
| Songs page of 100 by title, offset 0 / 25,000 | 0.2 / 0.8 ms | 2.2 / 1.1 ms | 22.2 / 216.2 ms |
| Background write seen by the UI observer | 4.2 ms | 1.0 ms | 1.2 ms (`@Query` **did** refresh after a `@ModelActor` save on 18.5) |
| Memory footprint, start / peak during sync / end | 46 / 46 / 41 MB | 46 / 47 / 40 MB | 46 / 47 / 40 MB |
| Store on disk | 26.4 MB | 25.8 MB | 24.2 MB |

**Simulator, iPhone 18 Pro, iOS 27.0, Release** (`scripts/benchmark.sh`): the same ranking.
- SQLite: sync 2.62 s, re-sync 0.23 s, search p50 0.5 / max 32.1 ms, page at 25k 1.1 ms, refresh 6.5 ms.
- Core Data: 2.59 s, 2.88 s, 83.5 / 89.3 ms, 1.6 ms, 2.2 ms.
- SwiftData: 4.30 s, 22.10 s, 33.5 / 49.7 ms, 277.2 ms, 5.9 ms.

Why SQLite:
- As-you-type search is 75–170× faster at the median and stays under one frame (16 ms) at p95. It runs on a reader actor, while the others ran on the main context (where `@Query`/FRC-driven UI would run them).
- A launch re-sync of unchanged data is 14–90× faster, because the `WHERE <changed>` upsert skips unchanged rows and their triggers.
- Deep paging is flat.

Costs accepted:
- Our own small wrapper (`Storage/SQLite.swift`).
- Explicit schema migrations (`PRAGMA user_version`).
- Explicit change signalling instead of `@Query`/FRC (4.2 ms on the device).

Caveats:
- Memory differences were within noise at this size.
- Search semantics differ: FTS5 matches word prefixes across title/artist/album, while the other two did substring `CONTAINS`. That's why result counts differ from the 8th character on.
- Timing resolution of the refresh measurement is about 1 ms (polling).
- iOS 18.5 system SQLite has FTS5: the device run created and queried FTS5 tables.

#### Shipping sync path at 50k songs (`CANDIDATES=app scripts/benchmark.sh`, Release)

What it runs: the real `LibraryModel` and `LibrarySync` against a synthetic paged server (2,000 artists, 5,000 albums, 50,000 songs, pages of 500). A main-actor heartbeat (5 ms sleep) records the longest gap between ticks.

**iPhone 15 Pro, iOS 18.5:**
- First full sync including store creation: 2.29–2.39 s.
- Launch (incremental) sync with nothing changed: 9.5–10.4 ms.
- Pull-to-refresh (full) sync with nothing changed: 253–261 ms.
- Search through the model, per keystroke: p50 0.4 ms, p95 16.8 ms, max 20.8 ms.
- Songs page of 200 at offset 25,000: 1.1 ms.
- Memory footprint: 51 MB at start, 76 MB at end.

Main-actor gaps:
- 6.0–6.2 ms during launch and refresh syncs, i.e. the 5 ms tick plus about 1 ms.
- The first large import in a process shows **one** gap of 22–43 ms at about +1.26–1.28 s. It shows up the same way in a control run of the sync engine alone, with no `LibraryModel` and no app code on the main actor except the heartbeat. The model's sync that ran after the control in the same process had no gap over 16 ms (max 6.2 ms).
- So FinMusic's main-actor code does not cause it. Its cause is not identified (it would need Instruments). Running sync at `.utility` priority didn't change it, but that priority is kept because sync is background work.

**Simulator iPhone 18 Pro, iOS 27.0:** full sync 3.1 s; launch sync 14 ms; refresh 348 ms; longest main-actor gap 6.5 ms; page at 25,000 2.0 ms.

Index fixes this benchmark found:
- The song sort index is the **partial** index `track(sort_name COLLATE NOCASE, id) WHERE removed_at IS NULL`. With a plain `(sort_name)` index, the `id` tie-breaker forced a full sort and the `removed_at` filter forced a table lookup per skipped row: the same page took 27–38 ms.
- The other sort indexes include `id` for the same reason.

#### Library endpoints (verified read-only on Jellyfin 12.1.0, 2026-10-21)

| Data | Request |
|---|---|
| Songs | `GET /Items?userId&IncludeItemTypes=Audio&Recursive=true&Fields=DateCreated,SortName` (Phase 16: `…,People` for composers) |
| Albums | `GET /Items?…IncludeItemTypes=MusicAlbum…&Fields=DateCreated,SortName,ChildCount,Genres` |
| Artists | `GET /Artists/AlbumArtists?userId&Fields=SortName&SortBy=SortName` (album artists: 312 on the user's server; `/Artists` has 358, MusicArtist items 401) |
| Genres | `GET /MusicGenres?userId&Fields=SortName&SortBy=SortName` |
| Playlists | `GET /Items?IncludeItemTypes=Playlist&MediaTypes=Audio&Recursive=true&Fields=DateCreated,SortName,ChildCount` |
| Playlist songs | `GET /Playlists/{id}/Items?userId` (entries carry `PlaylistItemId`) |

Common to all requests:
- Parameters: `StartIndex`, `Limit`, `EnableTotalRecordCount=true`, `EnableUserData=false`, `ImageTypeLimit=1`, `EnableImageTypes=Primary`.
- Songs, albums and playlists use `SortBy=DateCreated,SortName`, `SortOrder=Ascending`, so items added during a sync land on later pages.
- Incremental requests add `MinDateLastSaved=<ISO 8601>`. 2100 returned 0 songs and 2000 returned 917.

Fields the server returns or omits:
- Album: `AlbumArtists[{Name,Id}]` and `GenreItems[{Name,Id}]` link to the IDs of `/Artists/AlbumArtists` and `/MusicGenres` (live: 0 dangling links).
- Artwork: `ImageTags.Primary`, and `AlbumPrimaryImageTag` on songs.
- `Fields=DateLastSaved` is **not returned**, so the watermark is the HTTP `Date` header of the server's first answer (the server clock).

Payload: a full song listing is about 1.27 KB per item (917 songs: 5 pages, 1.17 MB, about 0.4 s over LAN). That is why launch syncs are incremental.

#### Library store, sync and UI wiring

- **Store** (`Storage/`): one SQLite database per server + account at `<Application Support>/JellyfinMusic/Library/<serverId>/<userId>.sqlite`.
  - The path is resolved at runtime and never stored. Components are normalized hex IDs; anything else is replaced by its SHA-256.
  - The `Library` directory is excluded from backup. Files keep the iOS default protection `completeUntilFirstUserAuthentication`.
  - Schema is versioned with `PRAGMA user_version` (`LibrarySchema.migrations`, append-only). A corrupt database or one from a newer app version is deleted and rebuilt (it's a cache; recent searches are lost then).
  - Tables: `artist`, `album` (+ `album_artist`, `album_genre`), `track`, `playlist` (+ `playlist_entry`), `genre`, `recent_search`, `retained_item`, `meta`. There are external-content FTS5 indexes on artist, album, track and playlist (Phase 16: also `lyrics`).
- **Writer and reader:**
  - `LibraryWriter` (actor, the only write connection, WAL) does one transaction per page. `INSERT … ON CONFLICT DO UPDATE … WHERE <any column changed>` deduplicates by ID and skips unchanged rows.
  - After each committed change, its `changes` stream yields.
  - `LibraryReader` (actor, separate read-only connection) runs every UI query, so queries never run on the main actor and never wait for a sync transaction.
- **Sync** (`LibrarySync` actor; joins a running sync, and a full request waits for a running incremental one and then runs):
  1. Artists, genres and playlists (with each playlist's songs) are listed in full on every sync.
  2. Albums and songs:
     - **Launch:** incremental, with `MinDateLastSaved = watermark − 1 h`, followed by a `Limit=0` count check. If the local count differs from the server's, a full listing of that kind follows.
     - **First sync and pull-to-refresh:** full listing.
  3. **Removal only after a complete, consistent full listing:**
     - The listing must have the same `TotalRecordCount` on every page, 0 undecodable items, and as many distinct IDs as the total.
     - Otherwise nothing is removed and the report lists the kind as incomplete. Undecodable items are skipped and counted (lossy decoding), never fatal.
     - A playlist's songs are replaced only from a complete listing.
  4. Failures:
     - A failure of one kind is recorded and the other kinds continue. Offline, an expired session or cancellation stop the sync.
     - The watermark advances only when the album and song sections both completed.
- **Removed server items vs pinned downloads:** removal never touches files. `retained_item` (filled by Phase 05 pinned downloads) keeps a removed song's row and sets `removed_at`. Such rows are hidden from browsing and search, and come back if the server lists the song again.
- **Account scoping:**
  - `LibraryScope(serverID, userID)` comes from the active profile, so the saved library shows offline. `AccountsModel` is the `LibrarySource`.
  - `libraryClient(for:)` throws `cancelled` if the current connection belongs to another scope, so a connection can never fill another account's database.
  - Switching account reopens the store of that scope.
  - Signing out keeps that account's saved library on the device but hides it (signing in again shows it at once).
  - **Removing a server deletes the libraries of all its accounts** (`AccountsModel.onServerRemoved` → `LibraryModel.deleteData(forServer:)`).
- **UI:**
  - `LibraryModel` (`@MainActor @Observable`) holds only counts, status, recent searches and a `revision` counter. Screens re-query through the reader when `revision` changes; bursts of commits are coalesced over 250 ms.
  - Long lists (artists, albums, songs) use `PagedList`, 200 rows per page, loading the next page near the end.
  - `RootView` runs `.task(id: library.activationKey)`: open the saved library at once, then sync incrementally whenever a connection for that scope appears. (Phase 20: `AppSession` does this now, not a view.)
  - Pull-to-refresh calls `refresh()`, which reconnects if needed and then runs a full sync. There is no periodic or background sync.
- **Search:**
  - Every typed word is quoted as an FTS5 prefix term and all must match, so FTS syntax in the input is inert. `unicode61 remove_diacritics 2` makes it case- and accent-insensitive.
  - Results are ranked by bm25: 50 songs and 20 each of albums, artists and playlists.
  - **Superseded by Phase 16** (typo tolerance, more fields, lyrics, Top Hit, suggestions); see "Phase 16" below.
  - Recent searches are per account, deduplicated case- and accent-insensitively, capped at 20, and deletable one by one or all at once.
- **Artwork cache contract** (`Storage/Artwork.swift`, loader in Phase 07):
  - `ArtworkRequest(serverID, itemID, tag, size ∈ {144, 360, 720} px)`.
  - `cacheKey` includes the server.
  - `relativePath = Artwork/<server>/<item>-<sha256(tag) prefix>-<px>.jpg`, relative to the named base `<Caches>/JellyfinMusic`.
  - URL: `/Items/{id}/Images/Primary?tag&maxWidth&maxHeight&quality=90` on the verified alias.
  - `ArtworkCache.resolve` refuses absolute or `..` paths.
  - Image tags are stored with albums, songs, artists and playlists. (Phase 07: real artwork everywhere through `ArtworkPipeline`; placeholders only while loading and for items without artwork.)

### Verified in Phase 04 (2026-10-21)

#### Media fields and formats (live, read-only, Jellyfin 12.1.0)

- The default song listing (`Fields=DateCreated,SortName`, 1,072 B/item) already carries `Container`, `NormalizationGain` and `AlbumNormalizationGain`. The codec needs `Fields=MediaStreams` (2,392 B/item, 2.2×), so it is not synced. `Container` equals `MediaSources[0].Container` for 915/917 songs; every song has exactly one media source.
- The user's library: 917 songs. Containers: 872 FLAC, 18 MP3, 17 WAV (PCM s16le), 8 Ogg (5 Opus, 3 Vorbis), 1 MOV (AAC), 1 M4A (AAC). Sample rates 32–192 kHz; bit depths 16 (726), 24 (163), none reported (28).
- Normalization coverage: `NormalizationGain` on **917/917** songs and `AlbumNormalizationGain` on 858/917. Track gain ranges −14.9 to +9.6 dB (median −8.89). **40 songs have a positive gain** and are not boosted (attenuation only).
- **Schema v2** (`LibrarySchema.migrations`, appended): `track.container`, `track.normalization_gain`, `track.album_normalization_gain`. The migration deletes the sync watermark, so the next launch sync is a full listing that fills the new columns for songs stored by v1. Upserts compare the new columns too.

#### Stream endpoints (paths from SDK 3.3.0 `Paths`, behavior measured on 12.1.0)

| Request | Result |
|---|---|
| `GET /Audio/{id}/stream?static=true` | 206 with byte ranges and suffix ranges for every format. Content types: `audio/flac`, `audio/mpeg`, `audio/wav`, `audio/mp4`, `audio/ogg`. The MOV/AAC file is served as `audio/flac` (server mislabel), and AVFoundation still opens it. |
| Same, **without any authentication** | **206: this server serves static streams to anyone who knows an item ID.** With `ApiKey` or `api_key`: also 206. A server-side property, not a client choice; the app always sends its header. |
| `GET /Audio/{id}/universal` with a direct-play container list | Serves compatible files directly (206, no redirect even with `enableRedirection` on). Transcodes Ogg to `video/mp4` progressive. |
| `universal`, `transcodingProtocol=hls` | `application/vnd.apple.mpegurl`. The master's variant URI is relative (`main.m3u8?…`) and carries no token. **The variant playlist and segments return 401 without auth**, and AVURLAsset fails with NSURLErrorDomain −1008 with either the header or `ApiKey` on the master URL. **HLS is not used.** |
| Progressive MP4 transcode (`universal` mp4/http, `stream.m4a`) | AVURLAsset −11850 (no byte ranges). Not used. |
| `GET /Audio/{id}/stream.aac?audioCodec=aac&audioBitRate=256000` | ADTS AAC, plays in AVPlayer (not byte-seekable). `startTimeTicks` is honored: a stream from 10 s before the end decoded to 10.03 s. **Used as the transcode.** |
| `stream.mp3?audioCodec=mp3` | Plays, but ignored `startTimeTicks` (a "last 10 s" request decoded to 92 s). Not used. |

- **Transcode jobs and `playSessionId`:** a second transcode request for the same song from the same device, without a new `playSessionId`, was served the earlier job's output from 0:00, ignoring `startTimeTicks` (jobs are keyed by song, device and play session). Every transcode request now gets a fresh 32-hex `playSessionId` (SDK `GetAudioStream` parameter). After that change, the same requests started where asked.
- **Direct-play policy** (`DirectPlayPolicy`): `flac mp3 m4a m4b mp4 mov aac wav aif aiff caf` play directly, and a song without a container is tried directly. Anything else is transcoded. A direct file that fails as undecodable is retried once as a transcode. Verified with AVFoundation on macOS: flac, mp3, m4a, mov, wav load with the right duration (within 52 ms of `RunTimeTicks`). Ogg "loads" but with durations off by +5 s and +23,330 s, so it is transcoded. m4b/mp4/aac/aif/aiff/caf are NOT VERIFIED on a real library.

#### Stream authentication

- **Replaced again in Phase 36, increment 6** (the stream proxy is gone; the own engine's fetchers authenticate themselves: "Networking and authentication"; the current text is "Phase 36: one engine" below). The Phase 04 and Phase 18 records below stay as history.
- **Replaced in Phase 18 (2026-10-31):** streams now go through `StreamProxy` (loopback HTTP proxy, public Network framework API) and the app no longer uses the header key. The Phase 04 record below stays as history; the current design and its measurements are in "Phase 18".
- Streams use `JellyfinAPI.authorizedRequest` on the verified alias (transport policy enforced). The URL carries no token; the `Authorization` header goes to `AVURLAsset` through the options key `"AVURLAssetHTTPHeaderFieldsKey"`.
- **Correction:** that key is **not declared in the public iOS 27.1 or macOS 27 SDK headers**. `AVAsset.h` declares only `AVURLAssetHTTPCookiesKey` and, since iOS 16, `AVURLAssetHTTPUserAgentKey`. The `AVURLAssetHTTPHeaderFieldsKey` symbol is exported by AVFoundation (`AVFoundation.tbd`) but undocumented, so the earlier note "public since iOS 16" was wrong. The approved Phase 04 plan relies on it, and it is used as a string key.
  - Public-API alternatives: an `AVAssetResourceLoaderDelegate` with a custom scheme (the app performs the HTTP requests), or a token-in-URL `ApiKey` (rejected: the token would reach URLs and server logs).
  - Evidence that it works: the loopback test server (requires the header, 401 without it) saw the header on **all 4 requests, all ranged**, of a two-song HTTP playback on macOS. Without the header the item failed. iOS behavior: covered by the real-server playback on the Simulator and iPhone (manual checks), but this server streams without auth anyway, so only the loopback test proves the header is sent.
- AirPlay: `AVPlayer.allowsExternalPlayback = false`, so AirPlay is an audio route: the iPhone keeps fetching (with the header) and sends audio to the receiver, which never gets the URL. No token-in-URL fallback exists. NOT VERIFIED on a real receiver.

#### Player engine (`AVQueuePlayerEngine`, package, real AVFoundation)

- **Removed in Phase 36, increment 6 (2026-11-27)** (the record of its time below; the app's engine is `OwnPlayerEngine`).

- `AVQueuePlayer` holds the coordinator's window: current + 2. Skips and refills reuse already-buffered `AVPlayerItem`s; edits replace only the changed tail (tested with the real player).
- **No auto-skip:** measured on macOS 27, `AVQueuePlayer` replaces a failed item by the next one at once (`bad.wav(status 2) -> b.wav`). A natural end posts `didPlayToEndTime` on the main thread just before the `currentItem` change. So a `currentItem` change counts as an end only for an item that posted `didPlayToEndTime`. Otherwise the engine stops, empties its queue and reports `.failed`. Tested: a 404 item is reported and the next song is not played; a non-audio file is classified `unsupportedFormat`.
- **Overrun guard:** after **any seek in a real FLAC original streamed directly**, AVFoundation never ends the item. Its clock ran past the duration (406.16 s → 429 s and on) in silence. This was reproduced with seeks 3, 5 and 15 s before the end and on three different files; it didn't happen with synthetic FLAC or without a seek. A boundary time observer at duration + 0.15 s ends such an item (`advanceToNextItem`). Items that end by themselves never reach it.
- Resuming mid-song seeks the item when it is ready, before it is heard (tested). Normalization is a per-item `AVMutableAudioMix` volume, applied from the first sample (tested). A volume change rebuilds the mix for the tracks of the item's last mix while the item isn't ready yet (Phase 25).
- `timeControlStatus` → `.playing`/`.waiting`; a pause is reported only when nobody asked for it (e.g. a route change).
  - **Corrected 2026-10-25 (Phase 07 R2-2):** measured on macOS 27 with the real engine, `timeControlStatus` KVO arrives synchronously on the main thread. The player reports `.paused` (1) while the engine pauses it, removes and inserts items itself, and (2) **at rate 1.0** for a moment while it opens a new current item. The old check took both for system pauses. After "jump to Up Next" the coordinator then showed **Play while the music played**, and stayed so through later skips and seeks. A seek in a transcode (which reopens the item) paused the song. A failing current item reported a pause first, so its retry task found `wantsToPlay == false` and never ran.
  - Now a system pause needs **rate 0, outside the engine's own item changes** (`isChangingItems` around `setItems`/`removeAll`), with an item and no start seek pending.
  - Coordinator side: a skip onto the buffered next song keeps `.playing`/`.buffering`, because a player that keeps playing reports nothing new; before, the status stayed "Loading…" (Lock Screen rate 0). A system pause is also accepted while the song is `.loading`.
  - Tests: `PlayPauseStateTests` (coordinator + real engine, muted tones: play, next, jump, seek, previous, pause, toggle, natural advance, transcode seek, `player.pause()` from outside) and two fake-engine tests in `PlaybackCoordinatorTests`. The button reads only `wantsToPlay` (one `PlayPauseButton` view for the mini-player and Now Playing), so the two always agree.

#### Gapless measurement

**Removed in Phase 36, increment 6** (`GaplessMeter`, `GaplessDeviceTests` and `scripts/gapless.sh` are deleted with the player they measured; the own engine's joins are exact by sample count and logged as `joined at tick`; the current text is "Phase 36: one engine" below). The numbers below stay as the record.

Method (`GaplessMeter`, debug-only): play through the real engine with the coordinator's window. Each item's `timebase` maps item time to the host clock. Gap = host time of the next song's time 0 minus host time of the previous song's content end.
- An `MTAudioProcessingTap` was tried first and rejected. The tap itself created 172–272 ms gaps: the same files measured +261 ms with a tap and 0.0 ms without one. That shows the timebase method detects real gaps.
- The tap run also confirmed that decoders trim encoder padding: each 2 s file had exactly 2000.0 ms of audible audio in every format, including AAC.

| Source (macOS 27, real engine, muted) | Gap at each boundary |
|---|---|
| Local WAV, AIFF, ALAC, AAC 256k, FLAC: continuous tone in three 2 s files | **0.0 ms** (all, ±0.1) |
| Same files over loopback HTTP (the direct-play HTTP path) | **0.0 ms** (all, ±0.1) |
| Same files, plain `AVQueuePlayer` vs with the normalization audio mix | 0.0 ms either way: the mix doesn't break gapless |
| Real server, direct MP3, unseeked (167 s and 297 s songs) | **−0.5 ms, −0.9 ms** |
| Real server, direct FLAC, unseeked (30 s and 32 s songs) | −56.7 ms, −85.1 ms against AVFoundation's duration. The next song starts where the audio ends; AVFoundation over-reports FLAC durations (the synthetic FLAC showed the same −89.8 ms against its duration and 0.0 ms against the true length) |
| Real server, direct FLAC after a seek near the end | **+338 ms** (the overrun guard) |
| Real server, AAC transcode | Not measurable: AVPlayer's clock for ADTS is inaccurate (a 3 s and a 6 s request both reported about 5.03 s). The next song started 3–5 ms after the previous one ended, and ADTS has no gapless metadata. **Transcodes are not gapless-verified.** |

Inside the app (`scripts/gapless.sh`, hosted `GaplessDeviceTests`, real engine and audio session, muted), 2026-10-22:

| Source | Simulator iPhone 18 Pro, iOS 27.0 | iPhone 15 Pro, iOS 18.5 |
|---|---|---|
| Local WAV PCM | +0.0, −0.0 ms | −15.7, −1.3 ms |
| Local ALAC m4a | −0.0, −0.0 ms | −15.8, −0.0 ms |
| Local AAC 256k m4a | −0.0, −0.0 ms | −15.8, +0.0 ms |
| Local FLAC (generated by `AVAudioFile`) | −0.0, −0.0 ms | **+74.1, +89.8 ms** |
| Real direct FLAC, 30 s song, unseeked | −56.6 ms | −19.9 ms |
| Real direct MP3, 167 s song, unseeked | −0.5 ms | **+354.4 ms** |
| Real direct FLAC after a seek | +434.3 ms (guard) | +391.6 ms (guard) |

How to read the iPhone column:
- The −16 ms appears only at the first boundary of each run (a start-up timebase offset); every second boundary is ±1.3 ms. So WAV, ALAC and AAC are gapless on iOS 18.5.
- The generated FLAC files gain about 90 ms on iOS 18.5. That is the same length macOS reports as their duration over-run: iOS 18.5 appears to play the padded last FLAC block of files written by `AVAudioFile`. Real FLAC from the library showed no gap (−19.9 ms).
- Real MP3 measured +354 ms against AVFoundation's duration on iOS 18.5 (−0.5 ms on macOS and the Simulator). Whether that is a real gap or a different VBR duration estimate on iOS 18.5 can't be told by this method: **NOT VERIFIED, needs a listening check.** *Phase 13:* that pair has 5.5 s of silence in its files at the change, so no gap of this size can be heard there; see "Phase 13" › "MP3 gapless".

#### Coordinator, persistence, recovery

- `PlaybackCoordinator` (`@MainActor @Observable`, package) owns `PlaybackQueue` (a value type: entries with their own IDs, current index, repeat off/all/one). It mirrors `window(lookAhead: 2)` into the engine after every skip, edit and repeat change.
  - Repeat one queues the same entry as separate player items.
  - Manual skips wrap unless repeat is off.
  - "Previous" restarts the song after 3 s.
  - While an in-place seek is in flight, the engine's time reports are ignored. `AVPlayer`'s periodic observer keeps reporting the old position until the seek finishes, and copying it made the scrubber jump back and forth after a drag (user report on the iPhone, 2026-10-22; tested with a fake engine that holds seeks).
- `RecoveryPolicy`:
  - An undecodable original → one transcode retry at once.
  - Network, server or unknown failures → retries after 1, 2, 4, 8, 16 s from the last position. From the second retry the aliases are verified again (`ServerAccounts.connect`: `ServerId` check and `/Users/Me`).
  - An expired session, no server, or exhausted retries → pause on the same song with an error. **Never skip.**
  - A stall over 20 s while playing counts as a network failure.
  - A network path that returns (or switches Wi-Fi/cellular) retries a waiting recovery at once.
  - **Changed in Phase 09 round 3 (F09-7):** a network change also reopens a streamed song that was opened but never started playing (it was probably opened over the old path). A retry no longer forces a transcode just because the failed item was one; the current quality decides, and only a transcode forced by an undecodable original stays forced.
  - A failed look-ahead item isn't reopened until its turn.
- Failover goes through `PlaybackSourceProvider` (`AccountsModel`), which re-verifies aliases **without changing `AccountsModel.status`**, so playback never triggers a library sync.
- `PlaybackStateStore` (actor): one JSON snapshot (queue with song metadata and gains, repeat mode, position; no URLs or tokens) per server + account at `<Application Support>/JellyfinMusic/Playback/<server>/<user>.json`.
  - Path components come from IDs or their hash. Files are written atomically with `completeUntilFirstUserAuthentication`.
  - It is saved on every edit, song change, pause and backgrounding, and every 10 s of playback. (Phase 20: backgrounding means any scene going inactive or to the background, `AppSession.saveQueue`.)
  - Restored paused, and nothing opens until play. Removing a server deletes its snapshots.
- Normalization: `min(1, 10^(dB/20))` of the track gain, else the album gain. The setting is "Volume Normalization", **off by default** (like Apple Music's Sound Check).

#### App integration

- `UIBackgroundModes = [audio]` is in the committed partial `Config/FinMusic-Info.plist`, which is all the Background Modes › Audio checkbox writes. No GUI step and no entitlement. Verified in the built `FinMusic.app/Info.plist`.
- `PlaybackSystem` (app target):
  - Audio session `.playback` with `.longFormAudio`.
  - Interruptions pause and resume only if the system says so and music was playing.
  - `oldDeviceUnavailable` route changes pause; a media-services reset reconfigures and pauses.
  - `MPNowPlayingInfoCenter`: title, artist, album, duration, elapsed, rate, queue index/count, artwork.
  - `MPRemoteCommandCenter`: play, pause, toggle, next, previous, scrub, repeat. Shuffle and skip intervals are disabled.
  - `NWPathMonitor` provides network-return hints.
  - A background task (about 30 s) is held while recovering, so retries can run on the Lock Screen.
- Artwork for the player and Lock Screen: `GET /Items/{album}/Images/Primary` (Phase 03 contract) on the verified alias, kept in memory only (40 images). (Phase 07 replaced this with the disk-cached `ArtworkPipeline`.)
  - **Verified 2026-10-22, after the user reported placeholders only.** Every layer was tested against the real server (read-only), and each one worked:
    - `JellyfinStreamClient.artwork` on macOS: 8/8 albums, 200 `image/jpeg`, decoded to 720×720, over both the LAN alias and the Tailscale Serve HTTPS alias.
    - `AccountsModel` → `PlaybackCoordinator.artwork` on macOS: works before and during playback.
    - In the app target (`LIVE_APP=1 scripts/test-live.sh`, hosted `LiveArtworkTests`), on the Simulator and on the iPhone (iOS 18.5): `ArtworkStore` gives a `UIImage` for 4/4 albums at 144 and 720 px, and the Lock Screen artwork draws off the main thread.
    - The iPhone's own data (copied read-only with `devicectl`): library schema v2, 860/917 songs with tags; saved queue 17/17 songs with tag and album ID.
    - The running app on the iPhone (launched with debug logging): both artwork requests for the restored song returned 200.
    - The SwiftUI view on the Simulator: the fixture library now has generated artwork. Its songs carry `AlbumPrimaryImageTag`, and `SampleStreamClient.artwork` draws a PNG square whose color comes from the album ID. A UI test asserts that the Now Playing artwork replaced the placeholder. On the iPhone that UI test couldn't start: "Timed out while enabling automation mode" needs Enable UI Automation on the device.
  - **The user's failure was not reproduced.** The defect found and fixed: a failed artwork load was never retried. `TrackArtwork`'s task is keyed by album and tag, so all later songs of that album kept the placeholder, and the Lock Screen loaded once per song. A fetch fails silently (`try?`) when it runs before the connection is up, or through an alias that went away. The phone's Tailscale alias failed DNS (−1003) at launch during the check.
  - **Fix:** `PlaybackCoordinator.connectionRevision` changes whenever playback gets a new stream client (first play, a recovery with fresh alias checks). `TrackArtwork` (task id includes it) and `PlaybackSystem` (Lock Screen) ask again on a new revision while they still show no artwork. Cancelled loads no longer write a stale image. Artwork failures are logged with their kind (`playback` category), and `NetworkLog` logs HTTP error statuses (≥ 400) at error level instead of debug.
  - The Now Playing artwork is an accessibility image ("Album artwork", identifier `nowPlayingArtwork`) once loaded. Smaller artwork stays decorative (hidden).
- "Playing from" header (user request, 2026-10-22): `PlaybackQueue.source` (`QueueSource`: kind album/playlist/songs/search, display name, album or playlist ID) is set by `replace(…, source:)` and `PlaybackCoordinator.play(_:startAt:from:)`. Play Next, Add to Queue and other edits keep it. It's dropped with an empty queue. It is an optional `Codable` field, so snapshots saved before it existed still load (tested).
  - Now Playing shows it centered under the grabber: "PLAYING FROM ALBUM / PLAYLIST / LIBRARY / SEARCH" over the album title, the playlist name, "Songs", or the quoted search text. It stays above Up Next too.
  - Sources: album detail → album; playlist detail → playlist; Songs list → library; a Search song result → the search text. A search plays only that song, so its album isn't claimed as the source.
  - Names are display text only, never used in paths or URLs.
- UI: a mini-player above the tab bar (`safeAreaInset` on each tab's `NavigationStack`, the same on iOS 18 and 26+). **Corrected 2026-10-25:** the inset didn't reach the lists' content, so the last rows stayed under the mini-player (user report for Playlists; simulator screenshots of Playlists and a playlist). **Corrected again 2026-10-26:** `contentMargins(.bottom, …, for: .scrollContent)` on the stack worked on iOS 27, but on the user's iOS 18.5 it put the room between a list's last rows and its footer, and the footer stayed under the mini-player. Now each screen gets the room as its own bottom safe area: `clearsMiniPlayer()` (a clear `safeAreaInset` of the measured mini-player height + 20 pt, from the stack's `miniPlayerClearance` environment value, 0 while nothing is queued). It is applied to each tab's root screen and to every `libraryDestinations()` destination. The iOS 18.5 simulator runtime isn't downloadable with Xcode 27.1 (`xcodebuild -downloadPlatform iOS -buildVersion 18.5` / `22F77`: "not available for download"), so iOS 18 is checked on the iPhone only. UI test `testTheLastRowsScrollAboveTheMiniPlayer`. Full-screen Now Playing as a sheet: artwork, scrubber, transport, system volume (`MPVolumeView`), output picker (`AVRoutePickerView`), repeat, and editable Up Next (move, delete, clear, tap to jump). The `…` items are disabled placeholders.
  - Polish after the user's iPhone check (2026-10-22), modeled on Apple Music:
    - No navigation bar. A top row under the grabber holds Close (chevron), the "Playing from" header, and Edit while Up Next shows.
    - One 28 pt side margin for artwork and controls. Title and artist are left-aligned with a round `…` button.
    - The scrubber is a knobless capsule that thickens while dragged. The drag is relative, so a tap doesn't seek. VoiceOver and UI tests see a "Position" slider (`accessibilityRepresentation`).
    - Volume: `MPVolumeView` with capsule track images and a clear 28 pt knob, between speaker icons, as wide as the scrubber.
    - Gray icons, tinted only when on.
    - The sheet's top corners use `presentationCornerRadius(40)` (`CornerRadius.nowPlayingSheet`), rounder than the default sheet and closer to the screen corners.
    - Artwork-colored backgrounds are not done ("advanced visuals" are out of Phase 04 scope).
  - Tapping a song plays its list from there. The context menu offers Play Next and Add to Queue.
  - Search song results play the song instead of opening its album (a change from Phase 03).

### Verified in Phase 05 (2026-10-22)

#### Single-file download formats (live, read-only, Jellyfin 12.1.0; `LIVE_FILTER=LiveDownloadProbeTests scripts/test-live.sh`)

Each output was fetched completely to a file, then opened **from disk** (no network) with AVFoundation: `AVURLAsset` duration against `RunTimeTicks`, PCM decoding from the start and from the middle, `AVAudioFile` frame length, and an `AVPlayer` seek to 60 %. Samples: the shortest song of each container (FLAC 60 s, MP3 118 s, Ogg 88 s).

| Request | Response | Offline result |
|---|---|---|
| `GET /Audio/{id}/stream?static=true` (FLAC, MP3) | 200, `audio/flac` / `audio/mpeg`, with `Content-Length` | Exact duration (60.80 / 118.54 s), seek lands exactly |
| `GET /Audio/{id}/stream.m4a?audioCodec=aac&audioBitRate=256000&playSessionId=…` | 200, `audio/mp4`, **no `Content-Length`**, MP4 (`ftyp`), ≈ 259 kbps | **Exact duration** (60.80, 88.90 s), decodes from the middle, seek exact |
| `stream.mp4` (same query) | 200, `video/mp4`, otherwise identical bytes | Same as `stream.m4a` |
| `/universal?container=m4a&transcodingContainer=m4a&transcodingProtocol=http&audioCodec=aac&maxStreamingBitrate=256000` | 200, `audio/mp4`, no `Content-Length` | Same as `stream.m4a` |
| `stream.aac` (ADTS) at 256k / 128k | 200, `audio/aac`, no `Content-Length` | Plays and seeks, but `AVURLAsset` estimates the duration (60.50 / 60.27 s for a 60.80 s song) |

- **Decision:** transcoded downloads use `stream.m4a?audioCodec=aac&audioBitRate=<256000|128000>&playSessionId=<new>` and are stored as `.m4a`. Progressive MP4 can't be *streamed* (Phase 04: −11850), but a *completely downloaded* one is a normal file. Streaming transcodes stay ADTS.
- HLS is never requested for downloads. A response whose `Content-Type` contains `mpegurl` or whose bytes start with `#EXTM3U` is rejected (`hlsResponse`, not retried).
- Originals AVFoundation plays (`DirectPlayPolicy`) are downloaded as `stream?static=true`; Ogg and unknown containers as the M4A transcode.

#### Storage, database and file names

- Base `<Application Support>/JellyfinMusic` (resolved at runtime). Roots `Pinned/`, `SmartCache/` and `Staging/` (same volume, so a commit is an atomic rename). All three get `isExcludedFromBackup = true` at creation and at every manager start (`DownloadLocation.prepareRoots`). Files get `completeUntilFirstUserAuthentication` (iOS only).
- File path: `<Pinned|SmartCache>/<server>/<user>/<item>.<ext>`.
  - **Refinement of the planned `<serverId>/<itemId>.<ext>`:** a user folder was added, so two accounts of one server never share or reconcile each other's files (invariant 6).
  - Components are normalized hex IDs or their SHA-256 (`LibraryLocation.component`); an item ID that isn't a valid Jellyfin ID is refused.
  - The extension comes from the **bytes received** (`AudioFileSignature.sniff` → `flac mp3 m4a wav aiff caf aac`), never from the server's container string or content type (12.1.0 labels a MOV file `audio/flac`). Ogg, text and unknown bytes are refused.
  - `DownloadLocation.resolve` accepts only relative paths under a partition root, without `.`/`..`/empty components.
- Pinned artwork: `Pinned/<server>/<user>/Artwork/<album>.jpg` (720 px, the Phase 03 image request), one per album (or song without album) that a pinned song needs; deleted when no pinned song needs it.
- **Schema v3** (appended to `LibrarySchema.migrations`; v1/v2 unchanged; the watermark is kept, so no full sync is forced): `download_collection(kind, item_id)`, `download_pin(track_id, kind, item_id)` (a song is pinned while any collection holds it), `download_file(track_id, partition, relative_path, byte_count, quality, duration, completed_at, last_played_at)`, `download_job(track_id, partition, state queued|failed, quality, attempts, failure, requested_at)`, `download_artwork`, `listen_event(track_id, kind meaningful|skip, at)`. Only relative paths; no URL, host or token.
- **Second write connection:** `DownloadManager` owns its own `SQLiteConnection` to the library database (`DownloadDatabase`), next to `LibraryWriter`. SQLite serializes the two writers (WAL, `BEGIN IMMEDIATE`, 5 s busy timeout). Reason: the manager's bookkeeping runs synchronously inside its actor, with no suspension point between a check and a write. The Downloads tab reads through `LibraryReader` (`downloadsSnapshot()`).
- Pinned songs are added to `retained_item`, so a song the server removes keeps its row (hidden from browsing, shown in Downloads) and its file. Unpinning releases it.
- A corrupt or newer library database is still deleted and rebuilt (Phase 03 rule). Its pinned files then stay on disk and are registered again by reconciliation once the song is back in the library (adoption, below).

#### Download engine (`DownloadManager`, actor, one per server + account)

- Flow per job: track from the database → `DownloadSource.audioRequest` (token only in the `Authorization` header) → `DownloadTransport` into `Staging/<key>.download` → HTTP status (3xx `redirected`, 401 `sessionExpired`, 404 `notFound`, other errors `server`) and redirect-host check → sniff and rename to the real extension → `AVFoundationAudioVerifier` (not audio / HLS / undecodable / **duration within max(3 s, 3 %) of `RunTimeTicks`** / decodes from the middle) → atomic rename into the partition → `download_file` row in the same transaction that deletes the job.
- An original that fails verification is fetched again once as the AAC 256 transcode.
- Failures: transient ones (network, server, storage) are retried after 2, 10, 30 s, then the job is `failed` until **Retry**. "Not connected", "offline" and "expensive network refused" don't use an attempt; the job waits for the network. A 401 drops the source (no further requests) until a new connection.
- At most 2 transfers at once; pinned jobs first, in request order.
- Each transfer run owns its queue entry (a run ID per job key). A cancelled run (removal, Smart Cache switched off) that ends late, after the same song was queued again, neither clears its successor's entry nor commits, retries or fails for it (`aCancelledTransferThatEndsLateDoesNotDisturbTheNextOne`; added 2026-10-22 in the re-verification session).
- Removal deletes files first, then rows (a crash in between leaves rows of missing files, which reconciliation forgets). Eviction deletes rows first, then files (a SmartCache orphan is safe). A pinned file supersedes a Smart Cache copy (deleted on commit); a cached copy of the same quality is moved into Pinned instead of downloaded again.
- Downloaded albums and playlists follow server changes after each library sync (`refreshCollections`): new songs are queued, songs taken out of a playlist are unpinned; songs the server removed entirely stay pinned.
- **Launch reconciliation** (every manager start, i.e. launch and account switch): row whose file is missing → pinned: queued again / cache: forgotten; SmartCache file without a row → deleted; Pinned file without a row → registered again (as a single-song download) if its song is in the library, otherwise left untouched; pinned file of a song nothing pins (interrupted removal) → deleted; this account's staging leftovers → deleted. **Pinned files are never deleted as orphans.**
- Job state survives relaunch in the database; a running transfer is simply `queued` there and starts again. Removing a server deletes its `Pinned/<server>` and `SmartCache/<server>` folders (all accounts); signing out keeps them, hidden.

#### Transfers

- `URLSessionDownloadTransport`: one delegate-based class for both session kinds; files are moved to `Staging/<key>.download` inside `didFinishDownloadingTo`.
  - **Foreground** (ephemeral, redirects refused, 60 s idle timeout): fixtures, tests, and the fallback below. Resume data of an interrupted transfer is kept **in memory only** (it embeds the request with the `Authorization` header, and tokens never go to disk); after a relaunch the transfer starts over.
  - **Background** (`com.AC.FinMusic.downloads`, `sessionSendsLaunchEvents`, not discretionary): the app's transport. Re-attaches to tasks from an earlier launch by `taskDescription` (= job key). The app's scene has `.backgroundTask(.urlSession(…))`, which waits for `urlSessionDidFinishEvents` (at most 25 s). Background sessions follow redirects by themselves; a response from another host is discarded. iOS holds the request (header included) in its transfer daemon until the transfer ends. No capability or entitlement is needed.
  - iOS scheduling limits: iOS decides when background transfers run (Low Power Mode, network quality, thermal state). Force-quitting the app cancels its background transfers; they start again at the next launch from the database.
- `FallbackDownloadTransport` (app): background first; if no byte arrives within 20 s or the connection fails, the same transfer is redone with the foreground session (while the app runs). Reason: a background task that can't connect waits instead of failing, and the daemon's reach to every alias (LAN under Local Network privacy, Tailscale on cellular) isn't verified.
- **Verified 2026-10-22** (hosted `LiveDownloadTests`, app in the foreground, the live-test server address from `.env.test`, whose kind wasn't recorded): a background-session download completed on the Simulator (1.8 s) and on the **iPhone 15 Pro, iOS 18.5** (3.1 s); on the iPhone the committed file had `NSFileProtectionCompleteUntilFirstUserAuthentication`, and the real `AVQueuePlayerEngine` played and seeked it with a source provider that always fails (0 server requests). Suspended/relaunched delivery is NOT VERIFIED.
- Progress: transcodes come without `Content-Length`; their size is estimated as duration × bit rate / 8 + 3 % (`DownloadRequest.estimatedBytes`) so rings and bars fill. Song rows show waiting / ring / failed / done (`DownloadsModel.transfer(of:)`). Free space is read off the main thread, at most every 15 s (`volumeAvailableCapacityForImportantUsage` can take long).
- Smart Cache transfers set `allowsExpensiveNetworkAccess`/`allowsConstrainedNetworkAccess = false` on "Wi-Fi only", so URLSession itself refuses cellular, hotspots and Low Data Mode. Manual downloads use cellular unless "Download over Cellular" is off.

#### Offline playback

- `LocalFileResolver` (`DownloadsModel`) gives the coordinator a file URL for a song with a committed file that exists right now (pinned preferred), only for the coordinator's own scope.
- `PlaybackCoordinator`: every window entry with a local file plays it (`StreamDelivery.local`, no headers, seek in place), with or without a connection. A downloaded current song opens **without asking for a stream client**; the client is fetched in the background (at most every 30 s) only if a later song in the window isn't downloaded. A song that isn't downloaded still goes through the Phase 04 recovery and is **never skipped**. A local file that fails is retried from the server (`skipLocal`).
- Artwork of pinned albums is read from disk first (Now Playing and Lock Screen offline).
- **No network** (round-1 iPhone fix, 2026-10-22): the app sets `PlaybackCoordinator.isNetworkAvailable` from `NWPathMonitor`. Without a path, a song that isn't downloaded goes to `waitingForNetwork` (no attempts used, never skipped). A path appearing or changing (`networkBecameAvailable()`) retries a recovery, a wait, a song still connecting (a hanging attempt is dropped through `generation`), or a network/server failure of the last 10 minutes (not after the user paused). A retry whose item only waits for data is ended by the stall watch, like normal playback.
- Measured on macOS (loopback, 2026-10-22): when a progressive ADTS stream's connection is cut, AVPlayer does not re-request the URL by itself; it stalls (`AVPlayerItemPlaybackStalled`, `.waiting`) until the coordinator's stall watch reopens the song with a fresh `playSessionId` and `startTimeTicks`. iOS behavior on a network switch is NOT VERIFIED.

#### Address changes (round-1 request, 2026-10-22)

- `ServerAccounts.resolveAlias` still probes every eligible alias concurrently and requires `ServerId`. It now prefers routes (`ServerAlias.route`, from the host alone: `NetworkRoute.localNetwork` for private/link-local/`.local`/unqualified hosts, then `.tailscale` for `100.64/10` and `*.ts.net`, then `.internet`). After the first verified alias, it waits up to `aliasPreferenceGrace` (1.5 s) for a more preferred one still being probed. Reason: the first answer won before, so at home the LAN and Tailscale aliases could alternate.
- The app calls `AccountsModel.networkChanged()` on every path change (`PlaybackSystem.onPathChange`). Connected, it re-resolves and replaces only the alias (same account; `LibraryModel.ActivationKey` is unchanged, so no sync); if nothing answers, the alias is kept. After a connectivity failure it runs `connectActive()` (the library's launch sync then runs). Each move sets `addressChange`: a 3 s banner "Connected via …" plus Settings › Connected Via. Downloads get a new source; `PlaybackCoordinator.serverAddressChanged()` drops the cached stream client so later songs use the new alias (the current song keeps playing).
- The app doesn't discover aliases: the Tailscale address must be added to the server's profile (Settings › Add Address).

#### Smart Cache (`SmartCachePolicy`, pure; `ListenTracker`)

- Listening signals: `ListenTracker` counts time actually heard (forward steps ≤ 3 s; seeks don't count). Meaningful = heard ≥ half the song or 4 min (min 10 s; 60 s if the length is unknown). Skip = the user moved on (next, previous, jump) after < 30 s and not meaningfully. Events go to `listen_event` (pruned after 90 days).
- Eligible: ≥ 2 meaningful listens in 14 days, or a favorite with ≥ 1 meaningful listen in 90 days. Favorites come from `GET /Items?…&Filters=IsFavorite` (read-only, refreshed at most hourly; live: the request works, 0 favorites on the test account).
- Score: Σ 0.5^(age / 14 days) per meaningful listen + 1 for a favorite − 0.5 × decayed skips; candidates need ≥ 1.0.
- Budget (default 2 GB): new downloads only fill room that is left (most useful first). Over the limit (e.g. after lowering it), the least useful cached files go first (score, then least recently used). At commit, a file bigger than estimated may displace only less useful cached songs; otherwise it is dropped. Pinned songs are excluded from planning and eviction, and eviction only resolves SmartCache paths.
- Off switch: stops new cache jobs (queued and running ones are cancelled) and keeps existing files. Normal stream buffering never becomes cache storage (AVPlayer's buffers aren't kept).

#### Quality

- `DownloadSettings` (one set per device, `UserDefaults` JSON, tolerant decoding): Wi-Fi streaming Original, cellular streaming AAC 128, downloads Original, Smart Cache AAC 256, Smart Cache 2 GB on Wi-Fi only, artwork cache budget 500 MB (used by the Phase 07 disk cache; shown in Downloads).
- Streaming: `PlaybackCoordinator.streamQuality` is set from `NWPath` (`isExpensive || isConstrained` → cellular quality) and applies to the next song opened. AAC 128/256 streams use the Phase 04 ADTS transcode at that bit rate.
- Storage accounting is separate: pinned audio, Smart Cache audio (against its limit), pinned artwork, and the artwork cache folder (`<Caches>/JellyfinMusic/Artwork`, empty until Phase 07).

### Verified in Phase 06 (2026-10-22)

#### Server operations (SDK 3.3.0 `Paths`; Jellyfin `v12.1` source, read only; live probe GET-only)

| Operation | Request | Behavior that matters |
|---|---|---|
| Favorite | `POST` / `DELETE /UserFavoriteItems/{id}` | Sets the state; idempotent; returns `UserItemDataDto.IsFavorite` |
| Favorites list | `GET /Items?…IncludeItemTypes=Audio&Filters=IsFavorite` | Paged by 500 |
| Play report | `POST /UserPlayedItems/{id}?userId&datePlayed=yyyyMMddHHmmss` (UTC) | With a date: `PlayCount + 1`, `LastPlayedDate = datePlayed` (`BaseItem.MarkPlayed`) |
| User data | `GET /UserItems/{id}/UserData` | `PlayCount`, `IsFavorite`, `LastPlayedDate` (absent until played) |
| Playlist read | `GET /Items?ids={id}` (name, `Type == Playlist`), `GET /Playlists/{id}/Items`, `GET /Playlists/{id}` | The listing is the playlist's `LinkedChildren` that resolve **and** that this user may see (`IsVisible`, per item: a song is visible in all its copies or none), with `PlaylistItemId`. `GET /Playlists/{id}` → `ItemIds`: every entry that resolves, visible or not, in order (live 2026-10-23: 35 = 35 entries, 0 hidden). Entries whose song was deleted from the library resolve to nothing and are in neither |
| Create | `POST /Playlists` body `{Name, Ids, UserId, MediaType: "Audio", IsPublic: false}` | Returns `{Id}` |
| Rename | `POST /Playlists/{id}` body `{Name}` | Owner or a share with `CanEdit`, else 403. `Ids` would replace every entry: never sent |
| Add | `POST /Playlists/{id}/Items?ids=a,b&userId` (`&position=n`) | Appends; duplicates allowed. `position` is an index into **all** `LinkedChildren` (≤ 0: first, ≥ count: last), including entries this user can't see |
| Remove | `DELETE /Playlists/{id}/Items?entryIds=` | **Unknown IDs: 204, nothing removed.** Rewrites `LinkedChildren` as the resolving entries minus the removed ones, so entries of deleted songs are dropped too (any client's remove does this) |
| Move | `POST /Playlists/{id}/Items/{entryId}/Move/{newIndex}` | `newIndex` = final index among visible entries; **unknown ID: 204, nothing moved.** `MoveItemAsync` takes the neighbor `visible[newIndex − 1]`, finds it by ID in the resolving entries (the **first copy** of that song), and inserts into the raw `LinkedChildren`; the result is wrong when the neighbor is a later copy of a song, or when hidden or deleted-song entries lie in between (traced in the source, reproduced in `FakePersonalServer`) |
| Delete | `DELETE /Items/{id}` | Allowed for the owner or an administrator (`Playlist.CanDelete`), else **401**. Deletes the item's files, so it is sent only after `GET /Playlists/{id}` answered 200 (a song ID gives 404, live) |
| Access | `GET /Playlists/{id}` (`OpenAccess`, `Shares[{UserId, CanEdit}]`), `GET /Playlists/{id}/Users` (owner only: 200/403), `GET /Users/Me` (`Policy.IsAdministrator`) | The listing's `CanDelete` field is computed differently and said `true` for playlists the account doesn't own (live): not used |

- **`PlaylistItemId` equals the song's item ID on 12.1** (`LinkedChild.ItemId = item.Id`; live 35/35 entries; stable across requests). Copies of a song share it: a remove takes all copies, a move the first. Older servers (≥ 10.9) may give entries their own IDs; the client handles both.
- **One copy of a song is removed or moved with a rebuild** (round 1, R5; `PlaylistRebuild`): remove every copy (`DELETE …?entryIds=<song>`), then add back each copy that stays, one request per copy, at its position (`POST …/Items?ids=<song>&position=n`), where `n` = 1 + the index in `ItemIds` of the entry that precedes the copy in the target (0 for the top). The next request is always derived from the playlist read back from the server (listing + `ItemIds`): the list before → remove; the target with only its first k copies → add copy k + 1; the target → done; anything else → conflict. `POST /Playlists/{id}` with `Ids` (replaces every entry, can drop hidden ones) is **not** used.
- A single request is still used where it is exact: entries with their own IDs (remove and move by entry ID), a song in the playlist once (remove), and on 12.1 a move whose song and new neighbor each have one copy and whose playlist has no hidden entry (`ItemIds` = listing). A single Move whose read-back doesn't show it (e.g. next to a deleted song's entry, which no read shows) is redone as a rebuild.
- **Session reports (`/Sessions/Playing…`) are not used:** start already counts a play (`PlayCount++`, `LastPlayedDate = now`), so skips would count, offline plays couldn't carry their time, and combining them with `MarkPlayed` would double count. Consequence: the Jellyfin dashboard doesn't show FinMusic as "now playing". A replayed offline play sets "last played" to its own (earlier) time.
- Server play counts and other clients' history aren't imported; Home and the Smart Playlists use this device's history only.

#### Storage (schema v4, appended; v1–v3 unchanged; no forced full sync)

- `favorite(item_id, added_at)`: the server's favorite songs (refreshed on connect and after each library sync); unsent changes are shown on top (`PersonalSQL.effectiveFavorites`).
- `pending_change(kind favorite|played|playlist, item_id, payload, state pending|sent|conflict, attempts, attempt, failure)`: the outbox. Payloads are `1`/`0`, a time, or a `PlaylistEdit` (JSON); no URL, host or token.
- `playlist_access(playlist_id, can_edit, can_delete, checked_at)`.
- `listen_event` (v3) is the single history for the app: Smart Cache reads its last 90 days, the insights 400 days (`ListeningHistory.retention`, pruned by `PersonalSync`). A meaningful listen and its play report are written in one transaction.
- Personal writes go through `LibraryWriter` (its `connection` is internal for `LibraryWriter+Personal`). They signal `personalChanges`, not `changes`: `PersonalModel` re-reads (coalesced 250 ms) and bumps its own `revision`, which Home, playlist detail and Smart Playlists follow; library screens follow `LibraryModel.revision` only. Storing or deleting a playlist signals both (its name and songs are library data). Round 1 (R1): before, one heart tap reloaded the library model twice and every visible library screen re-queried twice (measured, signposts). `LibraryModel.onReload` still refreshes `PersonalModel`.

#### `PersonalSync` (actor, one per server + account) and `PersonalModel` (`@MainActor @Observable`)

- Every change is stored first and sent oldest first while a client for **this** account exists (`ServerAccounts.personalClient(for:)`, same alias/session checks as the other clients; `AccountsModel` hands out the current connection only).
- **Rebuilds survive interruptions:** the rebuild (song, list before, target) is saved in `pending_change.attempt` before the first request. After a lost connection or a relaunch the change is resumed from what the server shows, never planned afresh (with copies missing, the original edit can't match again). Each request must move the list one step on, at most one removal plus one add per copy is sent, and a list that is no step of it becomes a conflict: `changedOnServer` if no copy was touched, else `interrupted` ("some copies of that song may be missing on the server"), with the server's version shown. Try Again resumes an interrupted rebuild (or plans afresh if nothing was touched); a copy is never lost without a conflict saying so. Tested against `FakePersonalServer` (12.1 semantics, hidden and deleted-song entries): every copy removed and moved to every position, and a cut before the request, after it (answer lost) and at the read-back, each followed by a relaunch.
- A playlist read after a request is stored together with deleting its change (one transaction), so no reader sees the server's new list with the change still applied on top.
- **Duplicate prevention:** a change is marked `sent` right before its request. A `sent` change is checked before it is sent again: a play is dropped if the server's `LastPlayedDate` ≥ its time − 1 s (it counted, or counting it could double it); a playlist edit is done if the playlist already shows it (`PlaylistEditing.isApplied`). No exactly-once claim: Jellyfin has no idempotency keys.
- Favorites: newest change per song wins (older unsent ones are replaced); no conflict concept (the state is idempotent).
- **Playlist edits** name entries as `EntryRef` (song, which copy, how many copies) and are planned against a fresh listing before each request: the `PlaylistItemId` is looked up then. A different number of copies, a missing anchor, a rename elsewhere, shared entry IDs for one copy, 403 or 404 become **conflicts**; later edits of that playlist wait. After each request the playlist is read back and stored; if it doesn't show the edit, that is a conflict (`notApplied`). The user retries or discards; nothing is applied silently.
- Create and delete need a connection and are never queued. Add, remove, move and rename work offline and show at once (`PlaylistContents`: the stored playlist with unsent edits applied; rows of songs missing from the library are hidden but counted).
- `ListeningInsights` (pure): On Repeat (≥ 3 listens in 14 days, skips < listens, 7-day half-life), Most Played (≥ 2), Recently Played, Forgotten Favorites (favorite or ≥ 3 listens, none in 45 days), Favorite Songs; Home: Recently Played albums, Heavy Rotation (≥ 3 album listens in 30 days, 14-day half-life), Recommended (unplayed-for-30-days albums of the top 10 artists of 90 days, then the top 3 genres). Smart Playlists are local only and labeled "Smart Playlist · On this iPhone", apart from "On Your Server".
- Smart Cache: `DownloadManager` reads favorites from the store (unsent hearts included) and is told about listens (`listened`) and favorite changes; it no longer fetches favorites or prunes history.

- **Network path (2026-10-26, Phase 06 follow-up F06-4):** `PersonalModel.isConnected` needs both the account's verified connection (`setConnected`) and a network path (`setNetworkAvailable`, from `PlaybackSystem`'s `NWPathMonitor` via `onNetworkChange`). The account's state only changes at its next connection check, so in Airplane Mode playlist edits showed "Saving…" while every send failed. Without a path the client is dropped and edits wait as offline changes; the returning path brings the client back and flushes them.

#### Smart Shuffle

- `SmartShuffle.order` (pure, `SeededGenerator` SplitMix64 with its own Fisher–Yates): one entry per song, artists dithered evenly over the order with albums alternating inside each artist, then a greedy pass that never puts two songs of an artist (or album) together unless one artist has more than half the songs left (then the unavoidable minimum, tested). Recently heard songs (the history's last 30 days, oldest first) go last. 40k songs: well under 1 s.
- `PlaybackQueue.shuffle` (`ShuffleState`: seed, original song order, cycle, cycle start) and `manualEntryIDs` are saved with the queue (custom `Codable`; older snapshots load). Hand-queued songs stay next; turning shuffle off continues in the original order from the current song. With repeat all, reaching the last song appends the next cycle (seed + cycle, the last 3 songs placed last) and drops the previous one, so the queue holds at most two cycles and no song repeats inside a cycle.
- "Shuffle All" (Songs) takes at most 5,000 songs (`PlayShuffleButtons.shuffleLimit`), because the whole queue is saved on every change.
- The Lock Screen / Control Center shuffle command toggles Smart Shuffle.

#### Responsiveness (round 1, R1; Points of Interest signposts in `Signposts.poi`)

- Signposts: `App init` (and the Accounts/Library/Playback/Downloads factories), `Audio session category`/`activation`, `Root appeared`, `Play`/`Playing`, `Favorite`, `New Playlist`, `Library reload`, `Personal reload`, `Home`, `Playlist contents`. Names only, no user data. Instruments shows them next to the Hangs lane.
- The audio session's `setActive(true)` runs off the main thread (`@concurrent`): iOS logged "This method can lead to UI unresponsiveness if called on the main thread" at the first play. The category stays synchronous at launch (it must be set before anything plays; AVPlayer activates the session itself if it starts first).
- Measured on the simulator (iOS 27.0, Debug, no debugger; device NOT measured, see `docs/archive/PROGRESS-roadmap-1.md`): first `…` and New Playlist are UIKit first-use costs (first context menu presentation; alert + first keyboard), not our code; first play ran 82 ms of main-thread work; launch blocks the main thread ~0.4–0.5 s in `App init`, mostly waiting on system services (audio category XPC, remote commands, URL sessions).

#### App

- Now Playing: heart (`FavoriteButton`) and `…` with Go to Album, Go to Artist (album artist, else an artist with the song's artist name), Add to Playlist, Favorite. Going somewhere closes the sheet and pushes onto the selected tab (`RootView` keeps one `NavigationPath` per tab; `LibraryNavigator` environment value). Shuffle button in the bottom row; Up Next says "Shuffled".
- Song context menus: Add to Playlist, Favorite. Song rows show a small heart for favorites.
- Playlists: Play/Shuffle, Edit (move any copy, swipe to delete exactly that copy), Rename, Delete (online, owner/admin), a status section for unsent edits or conflicts (Try Again / Discard My Changes). Permissions are asked online when a playlist opens; until known, edits are allowed and a refusal shows as a conflict.
- **Reordering (R3, R4):** rows are identified by song + copy number (`PlaylistContents.Row.id`), not by position, so the reload after an edit finds the same rows. A drop or delete shows the result at once, computed by the package (`PlaylistContents.moving/removing`, the same rules a reload applies to unsent edits); edits are saved in order (`PersonalModel` chains them); the store's change then reloads once to the same rows. The edit mode is applied outside `.toolbar`, so the toolbar's Edit button and the list share it (it was applied to the list only, and Edit never showed the handles).
  - **Corrected 2026-10-25 (follow-up after the user's iPhone check, iOS 18.5):** SwiftUI's `List` reorders through a collection view, and the lifted row **does** follow the finger sideways, even by the edit handles. Simulator frames on iOS 27 show it too; the earlier UI test only checked where the row landed. There is no SwiftUI option to constrain it.
  - Edit mode now shows `ReorderableRows` (app `DesignSystem/ReorderableRows.swift`): a `UITableViewController` in a `UIViewControllerRepresentable`, rows as SwiftUI views in `UIHostingConfiguration` cells, carrying the SwiftUI environment (`.environment(\.self, …)`). Its handles move a row only up and down; delete uses the red button. Both the playlist and Now Playing › Up Next use it; outside edit mode the SwiftUI lists are unchanged (swipe to delete, tap to play, menus).
  - After a move or delete, the table keeps its own order. When the owner's rows come back in the same order, it only reconfigures the visible cells, so the dropped row isn't redrawn.
  - **No note above the songs that comes and goes:** the online "Saving changes…" section appeared above Play/Shuffle for about a second after every edit, moving the whole list down and back up (simulator frames 2026-10-25). Pending edits (online or offline) are now shown in the songs section's footer; only conflicts stay above the songs.
- Add to Playlist rows are as wide as the list (`frame(maxWidth: .infinity)` + `contentShape`), as are album and Smart Playlist tiles (R2).
- `-FinMusicMockLibrary`: `SampleLibrarySource` is also a `PersonalClientProvider` with an in-memory `SamplePersonalServer` (12.1 semantics), so UI tests exercise the same paths.

### Verified in Phase 07 (2026-10-23)

#### What the server supplies (SDK 3.3.0 `Paths` + `Entities`; Jellyfin `v12.1` source, read only; live probe GET-only)

| Need | Request | Behavior that matters |
|---|---|---|
| Lyrics | `GET /Audio/{id}/Lyrics` (`GetLyrics`, any signed-in user) → `LyricDto { Lyrics: [{Text, Start (ticks), Cues}], Metadata }` | The server parses the song's lyric file (`.lrc`/`.elrc` → lines with `Start`; `.txt` → no `Start`). An `.lrc` its LRC parser rejects falls through to the text parser, with the timestamps left in the text (the client re-parses that). **No lyrics → 404.** `Metadata` is empty for local files |
| Has lyrics | `HasLyrics` on every song DTO (no `Fields` needed) | Live 2026-10-23: 174 of 917 songs; sample of 40: 27 synced, 13 plain, no word cues |
| Image sizes | `GET /Items/{id}/Images` (`GetItemImageInfos`) | Live: album covers 226–1400 px (median 700, JPEG); album artists 700 px; playlists/genres 600 px PNG collages. The server doesn't upscale |
| Image types | listing `ImageTags`, `BackdropImageTags`, `ImageBlurHashes` | Live: 47/52 albums Primary; 152/312 album artists Primary (101 Backdrop, 97 Logo); BlurHash on every image (not used yet) |
| Fetchers | `GET /Libraries/AvailableOptions?libraryContentType=music` (any signed-in user) | Live: **no lyric fetcher**; album/artist images: TheAudioDB only. The official catalog has **LrcLib Lyrics** 5.0 and **Cover Art Archive** 10.0 (targetAbi 12.0); the user chose to install both (server-side, no client privacy surface). The server's "Download missing lyrics" task (24 h) fills lyrics with enabled fetchers |

#### Artwork (`Artwork/` in the package; app `DesignSystem/ArtworkViews.swift`)

- `ArtworkPipeline` (actor): **pinned file → disk cache → server**, one load per `cacheKey` at a time, failures not remembered (asked again on `connectionRevision`), only ImageIO-recognized bytes cached. The server fetch is `PlaybackCoordinator.fetchArtwork(_:)` (`StreamClient.artwork(_:)`, the Phase 03 contract on the verified alias, any item: album, artist, playlist; requests for another server are refused).
- `ArtworkDiskCache` (actor): `<Caches>/JellyfinMusic/Artwork/<server>/<item>-<tag hash>-<px>.jpg` (Phase 03 `relativePath`), **LRU by last use**, budget `DownloadSettings.artworkCacheLimit` (250/500/1000 MB, default 500, Settings › Artwork), evicting to 90 % when over. The index is rebuilt from the directory at first use; last use = file modification date (refreshed at most hourly). Files `completeUntilFirstUserAuthentication`. A purged file is a miss. Removing a server deletes its folder. Eviction never leaves the folder, so **pinned artwork (`Pinned/…/Artwork`, Phase 05) is never touched**; the pipeline reads it first and doesn't copy it.
- Sizes: `ArtworkRequest.Size.fitting(points:scale:)` picks the smallest of 144/360/720 px covering the view (`ArtworkImage` measures its own width): 48 pt rows → 144 px, grid tiles at 3× → 720 px.
- App `ArtworkStore` (`@MainActor`): decoded bitmaps in an `NSCache` (64 MB cost limit); decoding and downsampling (`ArtworkDecoder`, ImageIO thumbnail) and the palette run `@concurrent`. `ArtworkImage` loads in `.task` (lazy: only on screen, cancelled when it scrolls away) and shows the deterministic placeholder while loading and for items without a tag (no request at all).
- `ArtworkPalette` (pure): dominant + second color from a 24 × 24 RGBA sample (4-bit bins weighted by count and saturation), darkened until white text has ≥ 7:1 and 55 %-white secondary text ≥ 4.5:1 (tested on 500 random colors).

#### Lyrics (`Lyrics/` in the package)

- `LRCParser`: `[mm:ss]`, `.f/.ff/.fff` or `:ff` fractions, several time tags per line, `[offset:±ms]` (positive = earlier), ID tags ignored, sorted (stable), text without tags → plain. `ServerLyrics.decode` maps `LyricDto` (ticks), re-parsing timestamp text. `LyricsTimeline.index(at:)`: binary search, lines turn current 0.2 s early.
- **Word timing (round 1, 2026-10-25):** `Lyrics.Line.words` (optional; texts joined = the line). Sources: enhanced LRC `<mm:ss.xx>` (a tag starts the text after it; a tag followed only by spaces ends the word before; kept only on lines with one time tag), and the server's `Cues` (v12.1 `LrcLyricParser` → `LyricLineCue { Position, EndPosition (UTF-16 offsets into Text), Start, End (ticks) }`; invalid or decreasing cues drop the words, not the line). Both shift with the offset. `LyricsTimeline.words(of:in:)` gives each word's start/end from the lyrics' own timings only. **Lines timed as a whole light up whole (round 2, R2-1, user decision 2026-10-25: "Real timings only"; confirmed in Phase 19 round 1, see below).** The round-1 estimate (length-weighted, 0.07 s per character) was removed, because an even sweep doesn't follow the singing. The only guess left is the end of a word-timed line's last word without an end tag (by its length, never past the next line). `TimedWord.progress(at:)` with a 0.1 s lead. Cached lyrics without `words` still decode. Measured share of word-timed lyrics: 0 of 40 sampled songs (2026-10-23). The full library count is NOT VERIFIED, because the test account's sign-in has returned 403 since 2026-10-25.
- **Phase 19 (karaoke, P12-3): the line sweep was tried and undone.** The user first chose "Line sweep, gaps capped" (2026-11-02): an even fill by characters over each line's time, at least 2 characters a second. On the iPhone it looked like "a steady pace" that doesn't follow the words (round 1, 2026-11-03). No source has word timings for this library: the server 0 of 376 synced songs (`Cues`, enhanced LRC tags), LRCLIB `hasWordSync` 0 of 40 sampled (its docs: true when `lyricsfile` has `lines[].words`). Apple's MusicKit offers no lyrics; other word-timed services weren't checked in detail (commercial, or unofficial). The server's only lyric fetcher is "LrcLib Lyrics" (the user's Apple Music plugin adds none). So the user chose **"Whole lines again"**. `sweep`, `parts`, `fill` and `slowestSweep` were removed. `LyricsClock` stays: the time the word sweep draws with, carried at most 0.75 s past the player's half-second reports, the reported time while paused. Word timings would only come from word-timed (enhanced) LRC files on the server, which Jellyfin turns into `Cues`; that is the user's side.
- Rendering: the current line is a `Text` of per-word runs (custom `TextAttribute`) drawn by a `TextRenderer` (`WordSweep`, iOS 18) dim → full with a 12 pt soft edge; a `TimelineView(.animation)` at 30 fps runs only while playing, with the time from `LyricsClock`. **Frame rate (user decision 2026-11-03: "30 fps, as before")**: with lyrics on screen (Debug, simulator iPhone 18 Pro Max, app process) the display's rate measured 15.1 / 16.7 % of one core, a 30 fps cap 12.4 %, the Phase 18 code 11.2 / 10.3 % (Phase 19 sweep code; the artwork panel 5.5–6.6 % in every run). The app doesn't opt into ProMotion's rates above 60 Hz. **`TextRenderer.draw` is called off the main thread:** the renderer is `nonisolated` (the main-actor version trapped, see `docs/archive/PROGRESS-roadmap-1.md` round 1). **The lyrics ignore Reduce Motion (Phase 19, user decisions 2026-11-02 "Sweep them too" for word-timed lyrics, and round 1, 2026-11-03: the feature should be "the exact same")**: the word sweep, the current line's 1.03 scale-up and the animated scroll to the next line. iOS has no limit here; Apple's guidance only recommends following it. Setting "Highlight Words as They're Sung" (`AppPreferences.lyricsWordHighlight`, default on; word-timed lyrics only; Phase 19 had renamed it "Light Up Lyrics as They're Sung" until round 1).
- `LyricsModel` (`@MainActor @Observable`, one for the app): on every song change asks the server (`PlaybackCoordinator.fetchLyrics`, 404 → none); server lyrics are cached (`LyricsCache`, `<Caches>/JellyfinMusic/Lyrics/<server>/<song>.server.json`) so they show offline; states `loading / lyrics / none / searchable / searching / offline / providerUnavailable`. A song change drops older answers (generation).
- **LRCLIB (opt-in, off by default; user decision 2026-10-23: LRCLIB only, no client-side MusicBrainz/Cover Art Archive)**: asked only when the server has none, the user turned it on (Settings › Lyrics, with the disclosure), the lyrics are **on screen**, and the iPhone is online. `LRCLIBClient`: `GET https://lrclib.net/api/get?track_name&artist_name&album_name&duration` (title, artist, album, rounded length only; no Jellyfin header, ID or host), `User-Agent: FinMusic/<version> ( <contact> )`. `ProviderThrottle`: one request at a time, ≥ 1 s apart, `Retry-After` × (1 + up to 30 % jitter) on 429/503 with nothing sent meanwhile. Results cached (found: kept; not found: 30 days). Turning it off hides LRCLIB lyrics. "Lyrics from LRCLIB (lrclib.net)" is shown under them.
- The contact is the build setting `FINMUSIC_PROVIDER_CONTACT` (empty in `Config/Shared.xcconfig`, set in the gitignored `Config/Local.xcconfig`) → Info.plist `FinMusicProviderContact`. Empty: no provider exists and Settings says "Not Set Up" ("Not Available" since Phase 17, with no developer terms). The user chose their email (kept out of the repository).
- Terms checked 2026-10-23 (LRCLIB docs and API terms): no key; identify the client; ~90 req/min identified; honor `Retry-After`; sequential with 200–500 ms gaps; "Lyrics may be protected by third-party copyright. You are responsible…". **Before any public release:** a licensing review of showing third-party lyrics.

#### Preferences and UI

- `AppPreferences` (package, JSON in `UserDefaults`, tolerant per-field decoding): appearance (Automatic/Light/Dark), accent (11 named colors), album tile size (100/150/220 pt minimum), Reduce Motion (app-level, OR-ed with the system's), artwork colors in Now Playing, LRCLIB opt-in. Appearance and accent are applied to every window (`overrideUserInterfaceStyle`, `tintColor`), so sheets, menus and alerts follow.
- Now Playing: artwork / lyrics / Up Next panels; background `MeshGradient` from the palette (slow drift, still with Reduce Motion), forced dark scheme and white tint over it; on/off icons use a highlight shape, not color alone; zoom transition from the mini-player artwork (iOS 18 `navigationTransition(.zoom)`, plain sheet with Reduce Motion). Synced lyrics: current line highlighted and kept at 30 % height, following paused 3 s after the user scrolls, tap seeks; VoiceOver: each line a button with "Plays from m:ss", current line value "Now".
- Mini-player: tap or swipe up opens, swipe left/right next/previous (also VoiceOver actions), 44 pt targets. Since round 4 (user: text "pretty small"): title `.body` semibold, artist `.subheadline`, 44 pt artwork. Title regular weight since round 5 (the user didn't like the bold one). Both lines, and Now Playing's title and artist — album line (round 5), are `MarqueeText`: text that doesn't fit waits 2.5 s, scrolls left at 28 pt/s until a second copy (40 pt gap) is at the start, waits and repeats. It is clipped to its line with faded edges, and one static text for VoiceOver. **It scrolls with Reduce Motion on too (round 6, user decision 2026-10-26: "Always scroll").** The user has iOS's Reduce Motion on, which is why nothing scrolled on the iPhone (the iOS 18 measuring path was fine). Everything else keeps following Reduce Motion; the Settings footer says long names still scroll. Simulator (iOS 27, app switch on): Now Playing's "Aurora Field — Low Tide Signals" line scrolls.
- `TrackRow`: no spacer between the title and the trailing marks/duration, so titles use the free width (round 4: titles were cut short beside an empty gap).
- **Removed in Phase 36, increment 6:** `LiveSeekProbeTests` is deleted with the player it measured. Seek accuracy (round 1 investigation, `LiveSeekProbeTests`, opt-in `FINMUSIC_SEEK_PROBE=1`): decoded audio captured with an `MTAudioProcessingTap` and located in a reference decode by cross-correlation. macOS 27, generated files over loopback HTTP and from disk: FLAC (libFLAC ± seek table, ffmpeg, 96 kHz/24-bit, 1.4 MB embedded cover) lands within 0.01 s of the time AVFoundation reports, 8 s after a zero-tolerance seek; VBR MP3 −0.2 s (exact with `AVURLAssetPreferPreciseDurationAndTimingKey`). The user's real files were first measured in Phase 19 round 1 (2026-11-03, after "only after a seek, streamed songs"): without the precise key, a FLAC (276.5 s) landed **−13.3 s, −15.3 s and +2.7 s** off after seeks to 60, 150 and 30 s, streamed and from a local file alike, and stayed that far off; an MP3 +0.1, +2.0 and +1.2 s. With `AVURLAssetPreferPreciseDurationAndTimingKey` both were within 0.05 s. **Since then the engine opens direct streams and files with that key** (`AVQueuePlayerEngine.assetOptions(for:)`); transcodes seek by reopening and are left as they were (the probe can't load their ADTS stream). Through the app's proxy and options, every seek was within 0.011 s at 8 s. **Cost:** a forward seek in a streamed FLAC waits while AVFoundation reads the song up to the target (Mac, home network: 2.6 s and 0.3 s in one run, 10.3 s and 13.0 s in another under load; seeks back and downloads 0.06–0.24 s; 4 requests instead of 8). With the key, AVFoundation parses files with Core Audio: a non-audio file fails as `-11800` wrapping OSStatus `'dta?'`, which `PlaybackFailure.classify` maps to `.unsupportedFormat` (with `'typ?'`), so the transcode fallback still works. A downloaded MP3's item duration is now its exact length; the engine's exact end (`downloadedMP3End`) stays. By default only Wi-Fi streams originals. The user chose to keep it and time seeks on the iPhone (2026-11-03). The iPhone re-checks passed, including seek speed ("All pass, approve", Phase 19 approval, no times reported). If seeks ever feel slow, the fallback is for the proxy to read streamed originals ahead. iOS 18.5 is NOT VERIFIED.
- Light mode colors (round 1): `Palette.background` #E5E5EA behind every screen and `Palette.card` #F0F0F3 for grouped rows instead of pure white (user: white was a "flashbang"); dark mode uses the system grouped colors. Applied per screen with `themedBackground()` (hides the scroll background) and `themedRows()` on sections (`listRowBackground` on a `Group` or `Section` inside the list reaches its rows; checked in simulator screenshots).
- Dynamic Type: rows and tiles wrap to 3 lines at accessibility sizes; track rows and Play/Shuffle stack vertically; album grid one column; Now Playing capped at AX1 and the mini-player at xxxLarge (checked at AX5 on the iPhone 17e simulator).
- UI tests: `-FinMusicResetPreferences`, `-FinMusicPreferencesJSON '<json>'` (sample library only); fixture lyrics: track 1 synced, track 2 plain, others none.

#### Launch states (round 6, 2026-10-26)

- User report: at launch, the app briefly showed "not connected", then "signed out", and a few seconds later it signed in and pulled data. Cause: three wrong in-between states before the saved session and library were in place:
  1. `AccountsModel` started with an empty registry and `.noServer` until `start()` had awaited `ServerAccounts.registry` ("No Server"; Settings "Not connected").
  2. The profile was known, but `LibraryModel.state` was still `.noLibrary` until the activation `.task` ran ("Signed Out").
  3. `open()` set `.ready` before the first `reload()` read the counts. With the connection check still running (alias probing takes seconds), `presentation` gave `.failed(.connection(.unreachable))` ("Couldn't Load Library / Couldn't reach the server.").
- Fix:
  - `ServerAccounts.savedRegistry` (a `nonisolated let`, the registry read in its synchronous `init`). `AccountsModel.init` takes it, with status `.connecting(profile)` for a signed-in account (`.signedOut`/`.noServer` otherwise), so the library scope exists from the first frame.
  - `LibraryModel.presentation` is `.loading` while a scope exists but nothing is open yet, and until the opened store's counts were read once (`hasReadCounts`, also set when that read fails, so loading never sticks).
  - Downloads shows a spinner instead of "Sign in to a server…" while the library is loading.
- The connection check itself still takes as long as before. Meanwhile the saved library shows, then "Updating library…". Package tests: `relaunchKnowsTheSavedAccountBeforeStarting`, `aSignedInAccountsLibraryIsLoadingBeforeItOpens`, `anOfflineLaunchNeverShowsAFailureBeforeTheSavedLibrary`. The last two fail without the fix (checked). On the iPhone: NOT VERIFIED.

### Phase 08 (2026-10-26)

#### Targets

- **`FinMusicWidgetExtension`** (added by the user in Xcode, 2026-10-26): bundle ID `com.AC.FinMusic.FinMusicWidget`, iOS 18.0, Swift 6, embedded in the app, synchronized folder `FinMusicWidget/` (`FinMusicWidgetBundle`, `SnapshotProvider`, `NowPlayingWidget`, `LockScreenWidget`). It links only `JellyfinMusicShared`; `FinMusic/Intents/TogglePlaybackIntent.swift` is also a member (synchronized-folder exception). The built extension imports only Apple frameworks (AppIntents, CryptoKit, Foundation, SwiftUI, UIKit, WidgetKit) and has no `SecItem*`, `URLSession` or `sqlite3` symbols (`otool -L`, `nm -u`).
- Entitlements: `FinMusic/FinMusic.entitlements` and `FinMusicWidgetExtension.entitlements`, each only `com.apple.security.application-groups = [group.com.AC.FinMusic]`. Signed with the free personal team (automatic signing).
- No Control Center control (needs the user's approval).

#### Package split

- `Packages/JellyfinMusicCore` now has a second library, **`JellyfinMusicShared`** (no dependencies): the App Group name, the widget snapshot and its store, deep links, and the widget's display/timeline rules. It is the **only** code the widget extension links, so the widget can't open the database, reach the network or touch the Keychain. `JellyfinMusicCore` depends on it and re-exports it (`@_exported import`), so the app keeps linking one product.

#### Widget data flow

- App Group `group.<app bundle ID>` (`group.com.AC.FinMusic`), derived from the bundle ID by `AppGroup` (an extension drops its last bundle-ID component). The free "Apple Developer" membership supports App Groups (Apple's capability table, 2026-10-26).
- `PlaybackSystem.update()` (every Now Playing change: song, play state, seek, account; not the time updates) → `WidgetSnapshotPublisher.publish(coordinator.widgetState)` → only if `differsMeaningfully` → `@concurrent` atomic write of `<group>/Library/Application Support/Widget/WidgetSnapshot.json` (+ `Artwork-<hash>.jpg`, 300 px JPEG, made once per cover) → `WidgetCenter.shared.reloadTimelines(ofKind:)` for `WidgetKinds.all`.
- Snapshot (schema 1): display text, play state, position at `updatedAt` and length, thumbnail name, "Playing from" (albums and playlists only) with a deep link, and a `WidgetScopeID` (SHA-256 prefix of the normalized server + user IDs). Never a token, URL other than `finmusic://`, raw ID, or search text (tested against a real coordinator whose stream source carries a token). Signed out or server removed: no song, and the thumbnail is deleted.
- **Folder under `Library`** (moved 2026-10-26, round 1): `xcrun devicectl device copy from --domain-type appGroupDataContainer` only reads a container's `Library`, `Documents` and `tmp` (error 7000 "outside the allowed container directories" for `<group>/Widget/…`, measured on the iPhone). Under `Library/Application Support/Widget/` the snapshot can be read on a device with `--source "Library/Application Support/Widget/WidgetSnapshot.json"`. The app deletes the first builds' `<group>/Widget/` at launch (`WidgetSnapshotStore.removeOldFolder`).
- **Termination** (round 1, verified on the iPhone 15 Pro, iOS 18.5, 2026-10-26): swiping FinMusic away in the app switcher while it plays in the background **does** deliver `UIApplication.willTerminateNotification`. `PlaybackSystem` observes it and calls `WidgetSnapshotPublisher.appWillTerminate(_:)`. That call synchronously writes the song as paused at the current position (the app reopens it paused), keeps the thumbnail already on disk, and asks WidgetKit to reload. After it, no further writes happen. Measured: the snapshot on the device said `isPlaying false` at the swipe. The widget showed "PAUSED" a minute or two later, not at once: once the app is gone it isn't the Now Playing app, so that last reload falls under WidgetKit's budget and timing. No API forces it. If no notification comes (crash, jetsam, or a suspended app, which already shows paused), "Last Played" at the song's end + 60 s remains the fallback.
- Files use `completeUntilFirstUserAuthentication`: readable on the locked iPhone after its first unlock; before it, the widget shows "Unlock your iPhone…".
- Widget timeline (`WidgetTimeline`): the entry for now, plus one when the song turns stale (end + 60 s while "playing", 15 min without a length, 24 h for anything); policy `.never`. Placeholders: not set up, locked, needs update (other schema version), nothing playing.
- WidgetKit refresh (Apple, "Keeping a widget up to date"): 40–70 reloads a day for a frequently viewed widget; reloads are not counted while the app is in the foreground, has an active audio session, is the Now Playing app, or after a widget intent. No real-time refresh is promised.

#### Widget text (round 1, 2026-10-26)

- Home widgets, after the user found the text too small:
  - Small: title `.headline`, artist `.subheadline`, status `.caption` semibold, cover 48 pt.
  - Medium: title `.title3` semibold, artist `.subheadline`, status `.caption`, cover 104 pt. The "Playing from" name is `.footnote` with no icon, gets all the room between the play button and the heart, and may shrink to 85 % before truncating.
- Dynamic Type is capped at `.xxLarge` (`widgetTextSizes`). Checked by rendering both sizes (iPhone 15 Pro: 158 × 158 / 338 × 158 pt, 16 pt margins) with `ImageRenderer` at large through accessibility1 in a temporary hosted test (removed): no text leaves the content area. Without the cap, the small widget already overflowed at xxxLarge.
- Lock Screen widgets are unchanged.
- **Superseded for the medium size in Phase 09 round 2** (below): the "Playing from" line moved to the top with its icon, and nothing shrinks any more.

#### Deep links

- Scheme `finmusic` (`CFBundleURLTypes` in `Config/FinMusic-Info.plist`): `now-playing`, `playlists`, `favorites?scope=`, `playlist/<id>?scope=`, `album/<id>?scope=`. Strict parser; links only navigate. Scoped links open only for the signed-in account's `WidgetScopeID`; otherwise an alert. `RootView.openLink` opens Now Playing (after the saved queue is in place), or the Library tab with the destination; `PlaylistRoute` finds a playlist by ID in the saved library.

#### Play/pause from widgets

- `TogglePlaybackIntent` (`AudioPlaybackIntent`, `FinMusic/Intents/`, member of the app and widget targets). Phase 09 round 2 added `NextSongIntent` and `PreviousSongIntent` in the same file and replaced the per-intent handler with `WidgetPlaybackHandler.perform(WidgetPlaybackAction)` (see "Phase 09 round 2"). Apple: such intents run in the **app's process**, and the widget reloads when `perform()` returns. The app sets the handler at launch: activate the library's scope (a second `activate(scope:)` waits for the saved queue), toggle, `flush()` the snapshot. Not discoverable in Shortcuts; `authenticationPolicy = .alwaysAllowed` (works locked, like the system's media controls). iOS 18 device behavior: NOT VERIFIED until the user's iPhone check.

#### Playback event log (P08-B1, 2026-10-26)

- **Why:** a streamed song once restarted its audio from 0:00 at ~0:50 and again at ~1:40, while the shown time ran on. It wasn't reproduced in four device tests with diagnostics: direct on Wi-Fi, a transcode on cellular, and Wi-Fi ↔ cellular switches with each. Each run gave continuous positions, no reconnects and no reopens.
- **What the code shows:** only a **transcode** (`.transcode(startSeconds:)`, e.g. cellular AAC 128) shows `startOffset + player time`. So the symptom means a transcode was restarted mid-song while the server sent audio from 0:00. Two candidates:
  - (a) The app reopened it (stall/failure recovery, `load(at:)`).
  - (b) AVFoundation re-requested the same URL by itself (progressive ADTS has no byte ranges). Phase 04 measured that this server serves a repeated transcode session from 0:00.
- **`PlaybackEventLog`** (package): `<Caches>/JellyfinMusic/PlaybackLog.txt` plus the previous `PlaybackLog.1.txt`, ≤ 100 KB each, fixed names. The artwork and lyrics caches only clean their own subfolders.
  - Lines: UTC timestamp (ISO 8601, no zone suffix) + numbers/enum values only. Checked on the iPhone 2026-10-26 (R6): 6 lines for a 60 s direct stream, no address, token or ID. The coordinator records loads, opens of the current song (delivery, start, quality), next song, player states, seeks, failures with the recovery decision, and network/address/quality changes. The engine records AVFoundation access/error log entries with the player time (requests, bytes, stalls, HTTP status), plus stalls.
  - Never a title, URL, host, token or server/user/track ID (tested with a coordinator whose sources carry a token).
  - Only for the real library (`PlaybackFactory`); fixtures and UI tests record nothing.
  - Read on a device: `xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer --domain-identifier com.AC.FinMusic --source Library/Caches/JellyfinMusic/PlaybackLog.txt --destination <file>`.
- **How to tell (a) from (b) next time:**
  - (a) shows `failure …`/`load at <t>`/`open … transcode(startSeconds: <t>)`.
  - (b) shows a new `access entry` for the same item mid-song with no `load`.
- **Device logging note:** `xcrun devicectl device process launch --console` with `DEVICECTL_CHILD_OS_ACTIVITY_DT_MODE=YES` mirrors the app's `os.Logger` output to the Mac, including private values such as URLs, so filter it. It drops when the iPhone's network connection to the Mac does (Wi-Fi off), so use a file in the app container instead.

#### Lifecycle re-check

- **Since Phase 36, increment 6:** `rebuild()` makes a new output (`EngineOutput`), not an `AVQueuePlayer` (the current text is "Phase 36: one engine" below). Media-services reset: the coordinator pauses with queue and position kept and the engine makes a new `AVQueuePlayer` (`PlayerEngine.rebuild()`); the next Play reopens the song with a fresh stream client (tested with the fake and the real engine). Interruptions, route loss, AirPlay and remote commands were reviewed and unchanged (see `docs/archive/PROGRESS-roadmap-1.md`).

### Phase 09 (2026-10-26/27): privacy, diagnostics, accessibility

#### Privacy review (code read and tests; device items in the Phase 09 steps)

| Area | Finding | Evidence / change |
|---|---|---|
| Keychain | Tokens and `DeviceId` are generic passwords, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, `kSecAttrSynchronizable = false`, `kSecUseDataProtectionKeychain`. Orphaned tokens are deleted at launch | `SecretStore.swift`; hosted `KeychainTests` |
| ATS / TLS | Only `NSAllowsLocalNetworking`; no arbitrary loads. The widget has no ATS keys. Ephemeral sessions: no URL cache, cookies or credential storage; redirects refused | `Config/FinMusic-Info.plist`, `HTTPTransport.swift`. ATS matrix on iOS 18.5: Phase 09 device step |
| Plain HTTP | Per alias, opt-in, private hosts only (`TransportPolicy`); `*.ts.net` needs HTTPS | Unchanged since Phase 02; UI tests `testAddServer…` |
| Tokens in URLs | None: auth is the `Authorization` header everywhere (API, streams, downloads, artwork) | grep for `ApiKey`/`api_key` in sources: only the redactor |
| Log redaction | `NetworkLog` logs redacted URLs privately. **Fixed:** 38 `os.Logger` lines and 3 stored/shown error texts used `String(describing: error)` in public text. Raw errors (`URLError`, file and SQLite errors) can hold URLs, hosts, paths or IDs. They now use `Redactor.describe(_:)` | New `Redactor.scrub`/`describe` (`Redactor+Diagnostics.swift`): secrets, URLs, `.ts.net`/`.local` hosts, IPv4/IPv6, emails, 32-hex IDs, container/home paths, and whole-word personal strings. `DiagnosticScrubTests` |
| `PlaybackEventLog` | Numbers and enum values only. Kept through sign-out and server removal (no IDs). Its file is part of the diagnostics export (scrubbed again) | `PlaybackEventLogTests` (no token, host, IDs or titles) |
| Widget / App Group | The snapshot holds display text, play state, `finmusic://` links (album/playlist IDs) and a hashed scope. No token, server URL or user ID. The widget links only `JellyfinMusicShared` (no Keychain, network or database) | `WidgetTests`; Phase 08 `nm`/`otool` check |
| Account isolation | Every database, queue file, download, artwork and lyrics folder is under a normalized server/user component | Unchanged; existing tests |
| Sign out / remove | Sign Out: `POST /Sessions/Logout`, then the token is deleted. **Local data stays (user decision, 2026-10-26)**, now stated in the confirmation and the server screen's footer. Remove Server deletes the library, queue, downloads, artwork and lyrics of that server | `ServerDetailView` copy; `onServerRemoved` |
| File protection | Databases, downloads, queue, profiles, widget files, lyrics, artwork, crash reports and exports use `completeUntilFirstUserAuthentication` (explicitly or the iOS default), so a locked iPhone keeps playing | Code read |
| Backups | Excluded: library databases, Pinned/SmartCache/Staging. **Newly excluded:** the saved queue (`Playback/`), the widget folder in the App Group and crash reports. Backed up on purpose: server profiles (no secrets; a restored iPhone asks to sign in again) and settings | `BackupExclusionTests` |
| Tracking | None. No analytics, ads or third-party SDK. LRCLIB is opt-in (title, artist, album, length). **New:** `PrivacyInfo.xcprivacy` for the app (no tracking or collected data; UserDefaults CA92.1, file timestamps C617.1, disk space E174.1, changed to 85F4.1 in Phase 17) and the widget (none) | `FinMusic/PrivacyInfo.xcprivacy`, `FinMusicWidget/PrivacyInfo.xcprivacy` |
| Build contact | `FINMUSIC_PROVIDER_CONTACT` (LRCLIB User-Agent) ends up in the built Info.plist. Fine for a personal build; replace it with a project address before any public distribution | Release notes |

#### Crash reporting (MetricKit, opt-in, local; user decisions 2026-10-26)

- **Options reviewed:**
  - MetricKit: Apple's on-device diagnostics. No account, SDK or upload.
  - Local diagnostics only.
  - Third-party provider such as Sentry or Crashlytics: uploads data and needs an account and terms. Excluded by the phase rules without approval.
- **Chosen:** MetricKit, saved locally.
- **Consent gating:** Apple DTS tested on iOS 18.3.1 with a development build (developer.apple.com/forums/thread/784399). MetricKit delivered crash diagnostics on the next launch from the Home Screen, even with "Share With App Developers" and "Share iPhone Analytics" both off. So iOS's switches don't gate it, and FinMusic's own setting is the consent.
- **`DiagnosticsModel`** (`@MainActor @Observable`, package):
  - Consent is the time saving was turned on (`UserDefaults` `crashReportConsentSince`).
  - Off by default.
  - Only payloads with `timeStampEnd` ≥ consent are saved.
  - Turning it off deletes every saved report. A save that overlaps a withdrawal is deleted too (re-checked after the `await`).
  - File work runs in `@concurrent` helpers.
- **`CrashReportStore`** (package):
  - Location: `<Application Support>/JellyfinMusic/Diagnostics/Report-<UTC stamp>.json`. Names come from the time, never from server strings.
  - At most 20 reports. Excluded from backup. `completeUntilFirstUserAuthentication`.
  - The payload JSON is re-serialized with unescaped slashes, so URLs and paths are visible to the scrubber, then scrubbed. Binary UUIDs and offsets stay, so reports can be symbolicated.
- **App side (`FinMusic/Composition/DiagnosticsFactory.swift`):**
  - `CrashReportSubscriber` is a `nonisolated final class`, `Sendable`, `MXMetricManagerSubscriber`. MetricKit calls it on its own queue, and it hops to the main actor.
  - It's added to `MXMetricManager.shared` only while consent is on.
  - Fixtures and UI tests use their own defaults and a temporary folder, and never subscribe.
- **Source folders are named `Privacy/`** (package and app), not `Diagnostics/`. The `.gitignore` rule `diagnostics/` keeps exported logs out of Git, and with `core.ignorecase` it also matched a `Diagnostics/` source folder, so the files didn't show in `git status`. The rule is unchanged.
- **Debug-only crash trigger** (user decision, 2026-10-27): `-FinMusicCrashForTesting` crashes the app 3 s after launch, so delivery can be checked on a device. It's compiled out of Release (`#if DEBUG`).

#### Diagnostics export (user's choice of contents, 2026-10-26)

- Settings › Privacy & Diagnostics › Diagnostics builds a file off the main actor, shows it line by line, and offers a `ShareLink`. Nothing is sent automatically.
- File: `tmp/Diagnostics/FinMusic-Diagnostics-<stamp>.txt`. Earlier exports there are deleted.
- **Contents:**
  - `PlaybackLog.1.txt` + `PlaybackLog.txt`;
  - saved crash/hang reports, each with a summary (e.g. "1 crash, 1 hang");
  - FinMusic's own log lines from the current run: `OSLogStore(scope: .currentProcessIdentifier)`, subsystem `com.AC.FinMusic`, newest 500.
- **Not included** (not chosen): an app and device summary.
- **Scrubbing:** every part goes through `Redactor.scrub` together with the registry's personal strings (server and user names, alias hosts, server and user IDs).
- **Tests:** `DiagnosticsTests`:
  - consent (off by default, after-consent only, deletion on withdrawal, kept across relaunch);
  - store (scrubbing, cap, valid JSON, file names);
  - export (all parts present, no token, host, IP, ID or name);
  - an unreadable log store;
  - a real `OSLogStore` read on macOS.
  - UI test `testCrashReportConsentAndDiagnosticsExport`.

#### Accessibility audit (`testAccessibilityAuditOfTheMainScreens`, Xcode `performAccessibilityAudit`, simulator iOS 27.0)

- **Screens:** Home, Library, an album with the mini-player, Now Playing, Downloads, Search, Settings, all with the sample library. The first run reported 81 findings.
- **Fixed:**
  - **Light-mode contrast** (user decision, 2026-10-27: darker text, keep the background):
    - `Palette.secondaryText` replaces `.secondary` in the app's own views: light 0.35/0.35/0.37, 5.5:1 on `background` and 6.1:1 on `card`. Dark mode keeps `secondaryLabel`.
    - The standard accent is now light 0.44/0.20/0.66 (was 0.56/0.31/0.78). That's 6.1:1 on `background` and 4.5:1 on the tinted Play/Shuffle capsules (was 4.1:1 and 3.2:1).
    - A first attempt set `.foregroundStyle(primary, secondary, tertiary)` at the root. It also overrode button tints, turning them black, so it was replaced by the direct color.
  - **Mini-player play/pause hit area:** the 44 pt frame now has a `contentShape`, so the whole square is tappable, not just the glyph.
- **Triaged, not changed** (the test attaches these but doesn't fail on them; structural issues still fail it):
  - *Dynamic Type "partially unsupported":*
    - the mini-player (capped at xxxLarge) and Now Playing (capped at AX1) are deliberate, checked in Phase 07;
    - the other findings are iOS's own controls (navigation-bar Done, list headers and footers, `ContentUnavailableView`);
    - the app uses no fixed font sizes, except the widget's placeholder glyph.
  - *Text clipped:* truncation by design (one-line album tiles, marquee names that scroll), the system search placeholder, and the Downloads empty state, which the screenshot shows unclipped.
  - *Contrast:*
    - rows sliding under the translucent tab bar and mini-player;
    - Now Playing on cover colors: the palette guarantees 7:1 for white and 4.5:1 for secondary text (`ArtworkPalette` tests), and the moving background confuses the sampler;
    - iOS's own Done button;
    - Settings footers drawn by iOS.
  - *Hit area* of the mini-player's artist line: the whole bar is the tap target (`miniPlayerSubtitle`).
- **Still to check by hand** (Phase 09 device steps): VoiceOver order and labels, the largest text sizes, Reduce Motion, light-mode contrast on iOS 18.5.

#### Performance and signing (2026-10-27)

- **50k-song benchmark** (`CANDIDATES=app scripts/benchmark.sh`, simulator, Release):
  - full sync 3.14 s; launch sync 13 ms; refresh 392 ms;
  - longest main-actor stall 6.4 ms; memory 65–66 MB.
  - Unchanged from Phase 03 (3.1 s / 14 ms / 348 ms / 6.5 ms).
  - **Removed in Phase 36, increment 6** (`GaplessDeviceTests` and `GaplessMeter`). `GaplessDeviceTests` is `#if DEBUG`, because `GaplessMeter` is Debug-only and the benchmark builds Release.
- **Signing:** free personal team, automatic, 7-day profiles (the 2026-10-26 profile expires 2026-11-02). The app and widget have only the App Group entitlement, plus `get-task-allow` in Debug. Both bundles contain `PrivacyInfo.xcprivacy`.

### Phase 09 round 2 (2026-10-27): the user's round-1 requests

- **Offline note (F09-1):** "Offline · not downloaded" in Now Playing and the mini-player (`PlaybackCoordinator.Status.note`). Round 2 added "Plays when you're back online." on Now Playing; the user found that still too long (round 3), so it was dropped.
- **Marquee (F09-2):** `MarqueeText` 34 pt/s (was 28). Pause: 2 s in round 2, then **5 s** (round 3, the user's request; was 2.5 s).
- **Crash-report confirmation (F09-6):** sentence case and calmer: "Turn off crash reports?", "The 1 saved report on this iPhone will be deleted.", a red "Turn off". It used to say "Turn Off and Delete 1 Reports".
- **Songs sort (F09-3):**
  - `SongOrder` (field Title / Artist / Album / Length / Date Added, plus a direction) is part of `AppPreferences` (`songOrder`): one per iPhone, saved at once, and unknown or missing values fall back to Title A–Z.
  - `LibraryReader.songs(offset:limit:order:)` builds a fixed `ORDER BY` from the enum (no user text in SQL).
  - Only the chosen field follows the direction. Ties: an artist's songs by album title, then album, disc and track; an album's by disc and track; otherwise by title, then ID, so paging never overlaps or skips. Songs without an album, length or date come last in both directions.
  - Choosing a field starts it in its usual direction (Date Added: newest first).
  - **No new index or migration:** only title order has an index (`track_sort`). Measured with the sqlite3 CLI on 50,000 synthetic rows (M1 Mac, 2026-10-27): about 40 ms for a 200-song page at offset 25,000 by artist or length, against 1 ms by title. The reader actor runs it off the main actor; the user's library has 917 songs.
  - UI: a sort menu (↑↓) next to Shuffle All in Library › Songs, with a "Sort By" picker and Ascending / Descending. A new order makes a new `PagedList` and starts at the top. Shuffle All is unaffected.
- **Widget buttons (F09-4; the user chose the medium widget only, "modeled after Apple Music's decisions"):**
  - `NextSongIntent` and `PreviousSongIntent` are `AudioPlaybackIntent`s in `FinMusic/Intents/TogglePlaybackIntent.swift`, already a member of both targets, so no GUI step was needed. Like play/pause, they're not discoverable and `.alwaysAllowed`.
  - All three call `WidgetPlaybackHandler.perform(WidgetPlaybackAction)`, which the app sets at launch (`WidgetFactory.connectPlaybackButtons`). The app maps the action to the package's `WidgetCommand` and calls `PlaybackCoordinator.perform(_:scope:)`: activate the account's scope (the saved queue is restored first on a cold launch), then toggle / `next()` / `previous()` exactly as the in-app buttons do, then `flush()` the snapshot. **A skip from a widget always starts playing**, also after a force-quit or a deliberate pause (the user's choice in round 3; the in-app buttons keep the play state). Previous restarts a song past its first 3 s; next at the end of the queue (repeat off) does nothing, without starting the last song.
  - Tests: `WidgetActivationTests` (+4: restored queue, restart, end of queue, signed out).
  - Next isn't dimmed at the end of the queue. That would need a new snapshot field, which goes stale when the queue or repeat mode changes without a widget write.
- **Medium widget layout (F09-4/F09-5, the user's choice):**
  - The top line is the source: the list icon (`music.note.list`) and playlist name, or an album icon (`square.stack`) and album title. It links there and replaces NOW PLAYING / PAUSED, since the play/pause glyph shows that. Without a source (Songs, search, Downloads) it still shows the status, and a stale song shows LAST PLAYED.
  - The bottom row is previous, play/pause and next as plain glyphs (40 × 40 pt targets, like iOS's own media controls), then the Favorite Songs heart.
  - The small and Lock Screen widgets are unchanged.
- **Long text in widgets (F09-5):**
  - Apple ("Animating data updates in widgets and Live Activities", developer.apple.com, read 2026-10-27): widgets animate only when their data changes, and "Animations in widgets and Live Activities have a maximum duration of two seconds." So a marquee is impossible.
  - The user chose truncation with "…" and no shrinking: `minimumScaleFactor` was removed.
  - Checked by rendering the real medium view (a temporary hosted `ImageRenderer` test generated from the widget source, deleted afterwards) at 306 × 126 pt, large through AX1, with short and long names, playing, paused, last played and no source. Everything stays inside. A long title gets one line instead of two when there isn't room, as before.

### Phase 09 round 3 (2026-10-27): reconnect after Airplane Mode (F09-7)

- **Seen on the iPhone** (`PlaybackLog.txt` copied with `devicectl`, 167 lines, no address, token or ID): a song tapped in Airplane Mode waited; at "network up" iOS reported cellular first, so the AAC 128 quality was chosen and a transcode opened (16:55:45 UTC). Wi-Fi joined 1 s later (address and quality changed), but the coordinator ignored the change while the item was `buffering`. That stream hung until the 20 s stall timeout. Retries 1 and 2 were forced transcodes (`forceTranscode: !wasDirect`) and hung 20 s each. Retry 3 played at 16:57:02, 80 s after the network returned.
- **Fixes** (package, `PlaybackCoordinator` and `RecoveryPolicy`):
  - `networkBecameAvailable()` also reopens a streamed current item in `buffering` that hasn't played since it was opened (`playedSinceLoad`), with fresh address checks. A song that already played and is buffering is left to AVFoundation (unchanged; Phase 08 network switches passed that way), and so are local files.
  - Network, server and unknown failures retry with `forceTranscode: false`; the coordinator keeps a transcode that was forced because the original couldn't be decoded (`forceTranscode = forceTranscode || transcode`).
- **Tests** (+4 coordinator, 1 policy test changed): `aSongThatNeverStartedIsOpenedAgainWhenTheNetworkChanges`, `aSongThatPlayedIsNotReopenedWhenTheNetworkChanges`, `aRetryFollowsTheCurrentQualityInsteadOfKeepingATranscode`, `aTranscodeForcedByTheFormatStaysForcedAfterANetworkFailure`; `aTranscodeIsRetriedAsTheQualityAsks` replaces `aTranscodeIsRetriedAsATranscode`. The first and third fail with the old code (checked by reverting each fix).
- **Not known:** why the forced transcodes took 8–20 s to start on this server. With the fix, a retry on Wi-Fi with the original quality opens the file directly.

### Phase 10 (2026-10-27): device checks A, two UI fixes

- **Verified on the iPhone 15 Pro (iOS 18.5):**
  - offline wait and automatic start (A2);
  - Airplane Mode off during downloaded playback (step 9);
  - Smart Cache after two listens (step 12);
  - cellular AAC 128 kbps over Tailscale (step 16);
  - the address switch LAN → Tailscale with its banner (A6 parts 1–2);
  - single-song progress ring (A1);
  - long-press removal (A5);
  - no first-long-press hang from the Home Screen (A4/F3);
  - Now Playing scrubber, header and corners (P1, P3).
  
  The full table is in `docs/archive/PROGRESS-roadmap-2.md` › Phase 10.
- **`MarqueeText` (F10-2):**
  - **Problem:** the scrolling copy now lives in its own `MarqueeScroller` view, with `.id(text, distance)`. Before, a new text reused the old scroller, and the unfinished `.linear` scroll of the old text carried on over the reset to 0: SwiftUI adds an in-flight animation on top of a later non-animated change. So a new artist started off to the right and slid in.
  - **Rule:** state that a running animation drives must be discarded with the view identity when its content changes. Setting it back without animation isn't enough.
  - **Test:** `testTheArtistLineShowsAtOnceAfterASkipDuringItsScroll` checks the drawn pixels in the first 100 pt of the line. The line's accessibility frame is as wide as the whole text.
- **Volume bar (F10-1):**
  - **Problem:** UIKit fills a slider's track from its edge to the knob's **center**, so the clear 28 pt knob left a 14 pt stub at volume 0.
  - **First fix, rejected on the device:** drawing the bar from `AVAudioSession.outputVolume`. Its key-value notifications don't arrive before the app's audio session is active (nothing played since launch), so the bar didn't follow the volume buttons.
  - **Kept:** `MaskedVolumeView` (an `MPVolumeView` subclass) keeps the system drawing, which the system always keeps current. It is 14 pt wider than the bar on each side, and a `CAShapeLayer` mask shows only a 7 pt capsule from the knob's center at 0 to its center at 1. A layer mask doesn't affect hit testing. The mask follows `UISlider.trackRect` when iOS puts a slider in the view; the Simulator's `MPVolumeView` has none, so there it uses the middle.
  - **Tests:** `theVolumeBarShowsOnlyTheTrackBetweenTheKnobsEnds`, `theVolumeViewMasksItsEnds`.
- **Tests:**
  - **T3:** `aSongThatPlayedIsNotReopenedWhenTheNetworkChanges` raced the harness's 30 ms stall timeout (3/20 failures). It now uses a 10 s stall timeout: 50/50 runs pass, and it still fails with the guard removed.
  - **Single test runs:** use `-collect-test-diagnostics never`. A failed run otherwise sat for over 25 min in `simctl diagnose`.

### Phase 11 (2026-10-27): device checks B (no code change)

- Verified on the iPhone 15 Pro (iOS 18.5), with every server write made by the user by hand:
  - favorites both ways;
  - playlist create, add, duplicate prompt, reorder, delete, rename;
  - one copy of a duplicated song moved or deleted (the Jellyfin 12.1 shared `PlaylistItemId` workaround);
  - offline edits with the pending note, sent on reconnect;
  - a conflict with Discard My Changes; playlist deletion;
  - Smart Shuffle and its restore;
  - history, Home and Smart Playlists;
  - play reports, including one offline listen counted once;
  - Smart Cache for a favorite after one listen.
- **Open (P11-1, Phase 13):** Library › Playlists loads in `.task(id: LibraryModel.revision)`, but `PersonalSync` writes playlists into the library store without changing `revision`. So a new playlist or a new song count appears only after the next library reload. Likely cause from reading the code; not proven by a test yet.

### Phase 12 (2026-10-27/28): device checks C, three small UI fixes

- **Verified on the iPhone 15 Pro (iOS 18.5):**
  - launch states (LF1), scrolling names (M1c), song rows (D1);
  - appearance and accent, Album Grid Size, cover colors off (Phase 07 steps 5–7);
  - synced lyrics (step 9);
  - the final offline note "Offline · not downloaded" (F09-1);
  - the Diagnostics export, read on the iPhone and saved to Files, with no leak found (Phase 09 step 10);
  - the round-1 fixes: R1 (P12-1), R2 (P12-2), R3 (P12-4).

  VoiceOver, largest text and the fresh install were skipped by the user. The full table is in `docs/archive/PROGRESS-roadmap-2.md` › Phase 12.
- **`DurationLabel` (P12-1):**
  - **Problem:** `TrackRow`'s heart, now-playing and download marks sit left of the duration, which was only as wide as its text. So a 13:13 song's marks sat one digit further left than a 4:12 song's.
  - **Fix:** the duration is drawn over a hidden "00:00" (`monospacedDigit`, right-aligned, hidden from VoiceOver). Every duration under 100 min takes one width.
  - **Test:** `durationsUnder100MinutesTakeTheSameWidth`.
- **`MiniPlayerProgressBar` (P12-2):** a 3 pt bar, the played part in the accent color on a `Palette.secondaryText` 25 % track. It's overlaid at the mini-player's bottom and clipped by the mini-player's own shape, so it reaches both edges and follows the corners. It's decorative: no hit testing, hidden from VoiceOver (Now Playing has "Position"). **Test:** `theMiniPlayerProgressRunsEdgeToEdge(fraction:)` (`ImageRenderer` pixels).
- **Mini-player corners (P12-4):**
  - **Change:** `CornerRadius.miniPlayer` = `artworkSmall + Spacing.xSmall` = 10 pt (was 14 pt), concentric with the 6 pt cover inset 4 pt. `MiniPlayerView.shape` is the one shape for the background, the bar's clip and the tap area.
  - **Bar ends:** at 10 pt the bar's top row starts 3 pt in from each edge (6 pt at 14 pt; measured with `ImageRenderer`).
  - **Test:** `theMiniPlayerCornersFollowTheCover`. A mutation back to 14 pt fails both its constant check and its pixel check.
- **Server (step 17):** the user installed LrcLib Lyrics 5.0.0.0, ticked it for the music library and ran "Download missing lyrics". Read-only probes (`LiveVisualsProbeTests`): `HasLyrics` 174/917 right after the task, **306/917 after "Scan All Libraries"**. So new lyrics show up in `HasLyrics` only after a library scan. All are line-timed (`withCues=0`). The app reads lyrics from the server, with LRCLIB from the app off.
- **Recorded, not built:** P12-3, karaoke-style lyrics for line-timed songs (`docs/ROADMAP.md`, unscheduled).
- **Tests:** T1 failed in two full runs on 2026-10-28 and 2 of 10 alone. T4 (`offlineTheSavedDownloadsStillOpen`) failed once on 2026-10-27. Both are package timing flakes with no package code changed, and both are in Phase 13.

### Phase 13 (2026-10-28): engineering follow-ups

- **Downloads model reloads (T1/T4):**
  - **Problem:** `DownloadsModel.reload()` runs from manager events, commands and opening, and the runs overlap. Each one applied the snapshot it had read, in the order they finished. The first reload after opening also waited for the free-space query (22–27 ms on the Mac, the others 30–100 µs). A whole download could finish meanwhile, and that reload then put back the empty state it had read.
  - **Rule:** a reload shows its snapshot right after reading it, and only if no newer reload's snapshot is shown (a ticket per reload). Slow measurements (artwork cache size, free space) run in their own task (`measureStorage()`), never between reading and showing, and never inside the event loop.
  - **Test:** `aSlowerOlderReloadDoesNotPutBackAnEarlierState` (the free-space query is injectable: `DownloadsModel(…, freeSpace:)`).
- **Library › Playlists (P11-1, the user's choice "Show edits at once"):**
  - The list shows `PersonalModel.playlists()`: the stored playlists with this device's unconfirmed edits applied (name and song count), the same way `contents(of:)` shows one playlist. It reloads on `[library.revision, personal.revision]`.
  - So an add, remove or rename shows within about 0.25 s, online or offline. A new playlist still appears only once the server has created it, because it needs the server's ID.
  - The Add to Playlist sheet (`editablePlaylists()`) uses the same names.
  - **Test:** `PlaylistListFollowTests`.
- **Removed in Phase 36, increment 6** (`AVQueuePlayerEngine.downloadedMP3End` and `GaplessMeter` are gone; the own engine ends an MP3 by the LAME/Xing tag or `iTunSMPB`: "Since Phase 35 (increment 5a)"; the measurements below stay as the record). **MP3 gapless (measured on iOS 18.5 and macOS 27; the user's choice "Trim downloads only"):**
  - **What AVFoundation does with MP3** (measured, since no Apple document covers MP3 LAME/Xing delay or padding):
    - AVPlayer skips the encoder delay (576 samples) but **plays the end padding**: +24.5 ms per boundary on LAME files with 1,080 samples of padding.
    - `AVPlayerItem.duration` counts every frame: 2.0376 s for a 2.0000 s LAME file.
    - For a **local** file, Core Audio's packet table, `AVAudioFile` and `AVURLAsset` give the exact length.
    - For a **stream**, the plain `AVURLAsset` duration equals the player item's untrimmed one. Only `AVURLAssetPreferPreciseDurationAndTimingKey` gives the exact length.
    - Files without an encoder tag (Xing frame only, or no frame) can't be trimmed: every length agrees.
  - **Rule:** `AVQueuePlayerEngine.downloadedMP3End` reads a downloaded MP3's packet table and sets `forwardPlaybackEndTime` to its valid length. This happens when the item is created, before the player has it, and only if the excess is at most 0.1 s. Setting it on an item that had already started made that song play twice as long in 3 of 12 runs. Streams and other formats are unchanged.
  - **Sources:** Apple, `AudioFilePacketTableInfo` (Core Audio) and QuickTime File Format appendix G ("audio priming"), which describe priming/remainder trimming with AAC as the example. Third-party background on LAME delay and padding: the LAME technical FAQ (lame.sourceforge.io/tech-FAQ.txt) and the Hydrogenaudio wiki ("Gapless playback", "LAME tag"). **NOT VERIFIED from Apple documentation for MP3:** that AVPlayer plays MP3 end padding, and how it reads LAME/Lavc tags.
  - **Gap measurements** (`GaplessMeter`, ms, gap against the exact length; first boundaries include a start-up offset of about −16 ms on the iPhone):

    | Songs | Delivery | macOS 27 | iPhone iOS 18.5 |
    |---|---|---|---|
    | LAME 4.0 test files (CBR, VBR), 2nd boundary | local, before the fix | +24.5 | +24.5 |
    | same | **local, with the fix** | **±0.0** | **−0.0** |
    | same | loopback HTTP / stream | +24.5 (unchanged) | – |
    | LAME without a tag | local | +37.5 (unchanged) | +37.5 (unchanged) |
    | Real `Lavf56.4` pair (298 s → 330 s), 1st boundary | streamed / downloaded / AAC 256 transcode downloaded | – | −70.0 / −72.9 / −127.9 (against the server length: −83.1 / −86.0 / −127.9) |
    | Real untagged pair (167 s → 182 s), 1st boundary | streamed | – | −52.8; one run didn't see song 2 start within 30 s |
    | same | downloaded | – | −54.7 and **+354.4** in two runs: not explained, **listening check** |
    | 3 real padded songs, **not consecutive** (44.1 ↔ 48 kHz) | streamed / downloaded | – | +188 to +414: not comparable (sample-rate changes) |

  - **The library's 18 MP3s** (read-only probe): 6 untagged (one album), 7 `Lavf56.4` (padding 0, no packet table), 3 `Lavc58.13`, 1 `Lavc62.11` and 1 LAME 3.98r (padding 1,532–1,728). No two padded songs follow each other on an album.
  - **Silence in the files** (`LivePlaybackProbeTests/albumEdgeSilence`, below −60 dBFS): both MP3 albums have 3.5–7.2 s of silence at every song change. That is the pause the user heard (P13-1), so it's not a player gap, and MP3 gaps of 25–400 ms can't be heard there.
- **Battery and network measurement tools** (free team, iPhone iOS 18.5, Xcode 27.1):
  - Power Profiler: "requires iOS 26.0".
  - **Network template: not used.** It records all HTTP traffic, including tokens and server addresses, into the trace and the iPhone's system log, and waits at a "Record Anyway" prompt.
  - **Activity Monitor (`--all-processes`):**
    - It records with the screen locked, but must start while the iPhone is unlocked; otherwise "Device got disconnected".
    - Before a recording, `devicectl device info processes` wakes the developer services; otherwise "Timed out waiting for device to boot".
    - Saving takes longer than recording (1 min → 5.5 min; 10 and 30 min → not finished after 34–80 min), so only 1-minute samples are practical.
    - `--attach` by name or PID: "Cannot find process".
- **UI tests, scrolling a row into view (T2):** `reveal()` in `FinMusicUITests` accepts a row only once it lies between y = 120 and the tab bar's top. Stopping at a row half under the tab bar left the row after it off-screen, and a lazy `List` keeps off-screen rows out of the accessibility tree.
- **Battery and network results:**
  - **Measured so far** (FinMusic's processes only): a 60 s streaming trial with the Phase 12 build, 0.8 % CPU and 5.2 idle wakeups/s; a 30 min streaming run with screen use inside it, 1.43 % and 5.8/s; one 1-min streaming sample with the Phase 13 build, 6.5 % and 83/s (P13-2: possibly a Smart Cache fill at the same time, NOT VERIFIED).
  - **The rest of the scenario wasn't measured** (the user's choice "Skip, record limits", 2026-10-29): downloaded playback in Airplane Mode, the Smart Cache fill, Settings › Battery and `PlaybackLog.txt` request counts are NOT VERIFIED. No waste was confirmed, so no code was changed for it.

### Phase 14 (2026-10-29): CarPlay research only — **nothing implemented**

- The research report and design note is [`docs/research/CARPLAY.md`](research/CARPLAY.md). FinMusic has **no** CarPlay code, entitlement, scene or Info.plist entry, and no CarPlay entitlement has been requested. The report is a proposal, not approved scope.
- Points from it that affect this architecture if CarPlay is ever built:
  - `com.apple.developer.carplay-audio` is a managed capability. The request needs the Account Holder in Certificates, Identifiers & Profiles, which the free personal team doesn't have, so it needs a paid membership (inferred from Apple's account help, 2026-10-29).
  - Start-up (`accounts.start()`, library and queue activation, `setConnected`) runs from `RootView` today. A CarPlay-only launch would skip it, so it would move into a shared app session called by both scenes. (Done in Phase 20: `AppSession`, see below.)
  - `PlaybackSystem`'s `MPNowPlayingInfoCenter`/`MPRemoteCommandCenter` work and its delayed audio-session activation already match CarPlay's rules. The Keychain and file-protection classes work while the iPhone is locked (after the first unlock).
  - CarPlay must never show lyrics, and has at most 4 tabs and 5 template levels for audio apps.

### Phase 15 (2026-10-29): public-release research only — **nothing changed**

- The report and ordered checklist is [`docs/research/PUBLIC_RELEASE.md`](research/PUBLIC_RELEASE.md). Nothing was enrolled, purchased, registered, uploaded or submitted. No code, Info.plist, privacy manifest, entitlement or signing setting changed.
- Findings about the current code that a later, approved phase would act on:
  - **Privacy manifest:** the disk-space reason E174.1 doesn't match the code. `volumeAvailableCapacityForImportantUsageKey` is read only to display "Available on iPhone" (Downloads › Storage), which is reason **85F4.1** per Apple's `NSPrivacyAccessedAPIType` text (read 2026-10-29). UserDefaults CA92.1 and file timestamps C617.1 match the code.
  - **Export compliance:** FinMusic uses only OS cryptography (HTTPS through `URLSession`, the Keychain, `SHA256` for identifiers). `ITSAppUsesNonExemptEncryption` isn't set yet.
  - **2.5.1 public APIs:** the undocumented `"AVURLAssetHTTPHeaderFieldsKey"` (Phase 04) is a review risk. The public alternative is an `AVAssetResourceLoaderDelegate`.
  - **Missing for any public build:** an app icon image, in-app privacy-policy, Terms-of-Use and support links, user-facing wording for the LRCLIB row without a contact (`SettingsView.swift:206`), and StoreKit (the user's goal is a free app with in-app subscriptions).
  - No Bonjour or multicast is used, so neither `NSBonjourServices` nor the multicast entitlement is needed. FinMusic contains no Jellyfin SDK code or Jellyfin assets.

### Phase 16 (2026-10-29): advanced search

**User decisions (2026-10-29, asked with options):**
- fuzzy approach **B** (vocabulary + edit distance);
- fields: album artist, album genres and composer ("+ composer");
- lyrics matches in their **own Lyrics section**; LRCLIB lyrics count **only while that setting is on**;
- genre matches as **labeled items** (albums and songs, "Genre: …"), no Genres section;
- **one Top Hit**; suggestions as **rows above the results**;
- a **"Showing results for"** note;
- lyrics from **played songs only** (downloads don't fetch lyrics).

#### Fuzzy options measured (`CANDIDATES=fuzzy scripts/benchmark.sh`, simulator iPhone 18 Pro iOS 27.0, Release, SQLite 3.54.0)

50,000 songs, 30 mistyped names (one substitution, transposition, deletion or insertion each), every keystroke from 3 characters. Fallback cost only; the shipping prefix pass on the same keystrokes was p50 0.3, p95 1.0–1.4 ms.

| Option | Build | Memory | Per keystroke p50 / p95 / max: 3,000 → 30,000-word vocabulary | Found |
|---|---|---|---|---|
| A: FTS5 trigram index of folded names, re-ranked | 253–319 ms, +10–12 MB database, maintained on every sync | +0.6 MB | 30.0 / 63.1 / 93.4 → 30.0 / 77.1 / 135.9 ms | 8–10 / 30 |
| **B: `fts5vocab` words + bounded edit distance (chosen)** | 28–47 ms, no index, no sync work | +0.1–1.3 MB | 0.9 / 2.7 / 7.4 → 3.1 / 7.8 / 11.4 ms | 30 / 30 |
| C: B with a SymSpell deletion dictionary | 88 ms → 1,016 ms | +7 → +98 MB | 0.6 / 3.1 / 10.3 → 0.4 / 1.3 / 5.9 ms | 30 / 30 |

The trigram tokenizer's `remove_diacritics` needs SQLite 3.45. iOS 18.5's system SQLite version wasn't measured (inferred older), which was one more reason against A. The harness stays in `FinMusicTests/Benchmark/FuzzySearchBenchmarkTests.swift`.

#### Fields (read-only live probe `LiveLibraryProbeTests.searchFieldCoverage`, Jellyfin 12.1.0, 2026-10-29; counts only)

| Field | Where it comes from | Coverage (917 songs) | Cost |
|---|---|---|---|
| Album artist | `AlbumArtist`, already in the default song listing | 889 (differs from the song's artists for 153) | none; v5 fills it from the stored albums at once |
| Composer | `People[]` with `Type == "Composer"` (SDK 3.3.0 `BaseItemPerson`, `PersonKind.composer`), only with `Fields=People` | 198 (`People` also lists `Artist`, `AlbumArtist`) | song listing 1,107 → 1,303 bytes per song (+18 %), and one full listing after the update |
| Genres | album `GenreItems` (already stored in `album_genre`); song genres need `Fields=Genres` (+5 %, 339 songs) | albums 32 / 52 | song genres not used (user's choice) |

#### Store (schema v5, append-only)

- `track.album_artist`, `track.composer`. The migration fills album artist from `album.artist_name` and drops the watermark, so the next launch sync is a full listing (fills composers).
- `track_fts` is rebuilt with `title, artist_name, album_title, album_artist, composer` (FTS5 can't add columns; `'rebuild'` from the table, no server request) *(schema v8 rebuilt it again with `other_names` as a sixth column: see Phase 32 below)*.
- `lyrics(track_id UNIQUE, source, text)` + `lyrics_fts` and a trigger that deletes a song's lyrics with the song.
- Migration of a 50,000-song v4 database: **413–449 ms** (benchmark), off the main actor (`LibraryStore.open` runs detached).
- `meta.searchRevision` is bumped by the writer whenever names change (upserts and removals that changed rows, playlist store and delete), not by lyrics, history or recent searches.

#### Search (`Storage/LibrarySearch.swift`, `Storage/FuzzyMatch.swift`)

*(Changed in Phase 32: see "Phase 32 … search by more ways" below. The list below is the state of Phase 16: the song weights now have a sixth value for `other_names`, the typo limit starts at 3 characters, the saved lyrics are read first, and a result that is empty gets one more search with the last typed word left out.)*

1. **Prefix pass:** every folded word is a quoted FTS5 prefix term, joined with explicit `AND`. FTS5 refuses an implicit AND next to a parenthesized group. Songs are ranked by `bm25(track_fts, 4, 2, 2, 1, 1)`, so the fields a song row shows count more. When more than 1,000 songs match (one or two letters in a large library), songs are listed by title through the `track_sort` index (ranking them all took 15–45 ms, the index walk 5–8 ms).
2. **Genres:** genres whose name has every typed word add their albums and those albums' songs after the name matches, at most 3 genres, labeled "Genre: …".
3. **Typo pass:** when fewer than 5 names matched, each word that no indexed word starts with gets alternatives:
   - indexed words within the edit limit, closest and most common first, at most 8. The limit is 0 below 4 characters, 1 from 4 and 2 from 7 *(changed in Phase 32: 0 below 3 characters and 1 from 3, a word of exactly 3 letters compared with whole words only; see "Phase 32 … search by more ways" below)*. The distance is optimal string alignment (a swap of neighbors is one edit); the word still being typed is compared with word starts;
   - a split into two indexed words ("acdc" → `"ac dc"`), so punctuation and spaces don't matter.

   The corrected query's results follow the others. If nothing matched as typed, `correctedText` drives "Showing results for".
4. **Lyrics:** from 3 typed characters, exact word starts only (not corrected), `source = 'server'` unless `includeProviderLyrics`. The line with the most typed words is shown.
5. **Reasons:** a song gets "Album: …", "Album artist: …" or "Composer: …" when some words matched only there (its row shows title and artist).
6. **Top Hit:** whole name, then name start, then all words in the name. Typo-pass results rank after exact ones; genre-labeled and other-field matches are excluded. Ties go artist, album, song, playlist.
- **Vocabulary:** read on the reader from `temp.<table>_vocab` (`fts5vocab`, created before `query_only`) plus genre names. It is cached until `searchRevision` changes, and warmed after the library opens and after each sync.
- **Suggestions:** `RecentSearch.suggestions(for:in:)`: up to 3 recent searches whose folded text starts with the typed text, most recent first, excluding the one equal to it. Per account, like recent searches.
- **Saved lyrics:** `LyricsModel.onSaved` → `LibraryModel.indexLyrics` (the same server only). `LyricsCache.savedLyrics(serverID:)` is indexed once per library (`meta.lyricsIndexed`), when it has songs. Server lyrics are never replaced by provider lyrics; "has none" removes that source's text.

#### Shipping benchmark (`CANDIDATES=app scripts/benchmark.sh`, simulator, Release, 2026-10-29)

| | Phase 15 code (same day, same Mac) | Phase 16 |
|---|---|---|
| First full sync | 3.61 s | 3.60 s (other runs 4.07–4.32 s, noisy) |
| Launch sync, nothing changed | 14.1 ms | 20.1 ms |
| Pull-to-refresh, nothing changed | 437 ms | 432 ms |
| Prefix keystrokes (29) p50 / p95 / max | 0.8 / 19.9 / 41.4 ms | **1.1 / 12.0 / 17.1 ms** |
| Typo keystrokes (234) | — | **1.7 / 3.5 / 5.7 ms**; whole names found 30 / 30 |
| With 2,000 saved lyrics (263 keystrokes) | — | 2.2 / 6.3 / 19.3 ms; indexing them 351 ms |
| Main-actor gaps > 16 ms | none | none |

On the iPhone: NOT VERIFIED (the user's checks).

### Phase 17 (2026-10-30): release-readiness fixes

The repository part of `docs/research/PUBLIC_RELEASE.md` § 12 B steps 3, 4 and 6 and the error part of step 8. Decisions in `docs/PROGRESS.md` › Phase 17. Nothing was submitted; no target, capability, signing or `project.pbxproj` change.

- **Privacy manifest (O7):** the app's disk-space reason is **85F4.1** ("display disk space information to the person using the device"). `volumeAvailableCapacityForImportantUsageKey` is read only in `DownloadLocation.availableCapacity`, shown as "Available on iPhone" in Downloads › Storage; no code changes behavior on free space. UserDefaults CA92.1 and file timestamps C617.1 unchanged. The widget's manifest still declares nothing: the widget and `JellyfinMusicShared` use no UserDefaults, file-timestamp, disk-space, boot-time or keyboard APIs (grep, 2026-10-30).
- **Export compliance (E5):** `ITSAppUsesNonExemptEncryption = NO` in `Config/FinMusic-Info.plist` only. Apple's key reference and "Complying with Encryption Export Regulations" (both read 2026-10-30) ask for it in "your app's Info.plist" and say nothing about extensions, so `FinMusicWidget/Info.plist` doesn't carry it. FinMusic's cryptography is the OS-provided kind (`URLSession` HTTPS, Keychain, `SHA256` for identifiers).
- **Settings footers (user feedback during validation):** every Settings footer is one short line per setting (Appearance, Playback, Lyrics, Downloads, Audio Quality, Artwork, Privacy & Diagnostics). The LRCLIB footer still names the service and that only song details are sent; the Diagnostics screen keeps its own explanation.
- **LRCLIB row (N3, O1 c):** with no contact built in, the row reads "Not Available" and the footer "Lyrics come from your Jellyfin server." Public builds ship without `FINMUSIC_PROVIDER_CONTACT`; a build with a local contact behaves as before.
- **About (N2, O6):** Settings › About › About FinMusic (`AboutView`): name, "A music player for your Jellyfin server" (interoperability wording, J1; no Jellyfin logo), version and build, and up to four rows: Privacy Policy, Terms of Use, Support (`Link` to HTTPS) and Email Support (`mailto:`). `AboutLinks` (package) builds the rows from the Info.plist keys `FinMusicPrivacyPolicyURL`, `FinMusicTermsURL`, `FinMusicSupportURL`, `FinMusicSupportEmail`, filled from the build settings `FINMUSIC_PRIVACY_POLICY_URL`, `FINMUSIC_TERMS_URL`, `FINMUSIC_SUPPORT_URL`, `FINMUSIC_SUPPORT_EMAIL`. They're empty in the committed `Config/Shared.xcconfig`, so the committed build shows no link rows. Rules: empty or unexpanded values hide the row; web addresses must be HTTPS with a dotted host and no user info, and may leave out `https://` (because `//` starts an `.xcconfig` comment); the email must be one plain address (no `?subject=`). UI tests can pass values with `-FinMusicAboutLinksJSON` (sample library only).
- **Unknown-server errors (N4):** same `ConnectionError` cases and redaction; no new endpoint.
  - `GET /System/Info/Public` is anonymous in Jellyfin, so a **401 or 403** there now means something in front of it (a proxy login, a router page) and maps to `notJellyfin` (was `accessDenied`, "This account isn't allowed to do that."). 5xx stays `serverError`.
  - `notJellyfin` also covers: no `Id`, no or unreadable `Version`, a `ProductName` without "Jellyfin" (Jellyfin's source sets `AssemblyProduct("Jellyfin Server")` in `Jellyfin.Server/Properties/AssemblyInfo.cs`, branches `release-10.9.z` and `master`, read 2026-10-30), and versions below 10 (Jellyfin starts at 10.0; an Emby server reported "Jellyfin 4.x is too old" before).
  - `ServerVersion` ignores a suffix after the numbers (`12.1.0-rc1` → 12.1.0). Such versions used to be refused as too old.
  - `ServerVersion.latestTested` = 12.1. `PublicServerInfo.isNewerThanTested` (newer major.minor than 12.1) shows a note in the Add Server summary: "FinMusic has been tested with Jellyfin 12.1. Most things should work with this version." Never blocking.
  - New texts: public `http://` "This address needs HTTPS." (+ local-network explanation); ATS "iOS allows unencrypted http:// only on your local network." (+ Tailscale Serve); `notJellyfin` "No Jellyfin server answered at this address." (+ ports 8096/8920, reverse proxy, subfolder); unreachable/timeout/offline suggestion names the address and port; TLS "Check that this port uses HTTPS and that iOS trusts its certificate."; too old "This server runs Jellyfin X. FinMusic needs 10.9.0 or newer."; wrong password + "Quick Connect codes and single sign-on aren't supported."
  - Quick Connect isn't implemented. The Add Server and Sign In account sections say "Sign in with your Jellyfin user name and password. Quick Connect and single sign-on (SSO) aren't supported." (`SignInText.methods`).
- **Tests:** `UnknownServerErrorTests` (12 tests, mocked by `FakeJellyfin`, which can now leave out or change `ProductName`), `AboutLinksTests` (6 tests, including one that the committed `Shared.xcconfig` leaves the four settings empty and the Info.plist maps them), UI `testAboutScreenShowsTheVersionAndOnlyConfiguredLinks` (with and without values, accessibility audit), and `testAddServerRefusesPlainHTTPToPublicHost` now expects "needs HTTPS".
- **Not done:** the icon (N1, no art supplied); a hosted privacy policy, Terms and support page (the user's); the `Lrclib-App-Id` header (O1 d, not chosen).

### Phase 18 (2026-10-30/31): stream authentication through a public API

**Removed in Phase 36, increment 6** (the loopback proxy and everything below about it; the own engine's fetchers send their own requests: "Networking and authentication"; the current text is "Phase 36: one engine" below). The record stays.

Measurements and the user's choice in `docs/PROGRESS.md` › Phase 18. The user chose **"Loopback proxy"** (2026-10-31) after the options were measured. **Approved** by the user on 2026-11-02 (**"APPROVE PHASE 18"**, tag `phase-18-approved`).

#### Why a proxy

- The iOS 27.1 SDK declares no public header-fields option (`AVAsset.h`: cookies, user agent, and others).
- Jellyfin `v12.1` reads the token only from `Authorization`/`X-Emby-Authorization`, `X-Emby-Token` or the `ApiKey`/`api_key` query (`AuthorizationContext.cs`); no cookie, and it never sends `WWW-Authenticate`. So `AVURLAssetHTTPCookiesKey` and the resource loader's authentication-challenge callback can't carry the token.
- `AVAssetResourceLoadingRequest.redirect` (documented: "supports redirects to HTTP URLs only"): AVFoundation follows it but **drops the redirect request's headers** (measured on macOS 27).
- A resource loader that serves the bytes itself (`AVAssetResourceLoaderDelegate`, custom scheme) works for ranged files, but:
  - Jellyfin's progressive transcode has `Accept-Ranges: none` and no length, and the loader must give an exact `contentLength`, so a transcode had to be fetched whole first: +2 s start-up on a 222 s song.
  - After a seek near the end, MP3s stopped 0.3 s before their end in 3 of 4 runs (the overrun guard can't catch that) and FLAC ended at the seek in 2 of 6.
  - +21 MB memory, and 58 MB fetched for a 20 MB file.
- The loopback proxy leaves AVFoundation's own HTTP handling in place. It measured the same as the header key: gaps, seeks, the guard and transcodes; start-up +50–170 ms; CPU 3.6 % instead of 2.9 %; no memory growth.

#### `StreamProxy` (`Playback/StreamProxy.swift`, `Sendable`, state in a `Mutex`)

- **Removed in Phase 36, increment 6 (2026-11-27)** (the record of its time below; the own engine's fetchers authenticate themselves: "Networking and authentication").

- **Listener:** `NWListener` bound to `127.0.0.1` only (`requiredLocalEndpoint`), any port. `AVQueuePlayerEngine.init` starts it. `localURL(for:)` waits at most 0.5 s for it right after a start or restart, and otherwise returns nil; the engine then opens `http://127.0.0.1:0/unavailable`, which fails at once as a network error, and recovery retries.
- **Routes:** `http://127.0.0.1:<port>/<32 hex>/<the stream's last path component>`. Each player item gets a random route mapping to the stream URL and its headers, in memory only. It is removed with the item (`Entry.localURL`, `discard`). The URL has no query and carries no token or server address. Other processes on the device can reach a loopback port, but without a route they get 404.
- **Requests:** only `GET` and `HEAD` (else 405). The upstream request has the route's headers plus the player's `Range` (`bytes=…` only); nothing else of the player's is forwarded.
- **Responses:** status plus `Content-Type`, `Content-Length`, `Content-Range`, `Accept-Ranges`, `Last-Modified`, `ETag`, with `Connection: close`. No `Location` or cookies.
  - **A song without a length is kept in memory** (P18-1 round 2, the user's choice "Keep the song in memory", 2026-11-01). When the server answers a GET from the start with 200 and no `Content-Length` (Jellyfin's progressive transcode), the route keeps the bytes (`Memory`):
    - The engine marks each item's route with its role (`StreamProxy.Role`, `mark`) after every `setItems` and whenever the player moves on by itself: `.playing` (the current item), `.next`, `.later`. The current and the next item are kept in memory, as the user chose. A later item's probe (a range) streams as before and isn't kept; AVPlayer closes it, which cancels the transfer. Before this (2026-11-02, iPhone log) all three queued items were downloaded at once.
    - **The next item's whole song is answered only once it has arrived, with its length** (round 4, 2026-11-02). A request without a range on a `.next` or `.later` route waits for the end of the transfer, then gets 200 with `Content-Length` and `Accept-Ranges: bytes`. Marking the route `.playing` answers a waiting request at once, chunked; so does a full memory.
      - Why: the iPhone's player keeps only about 50 s of a queued song that reached it as a stream without a length. When the song starts, it asks for the whole song again and appends the answer to what it has. In the user's report a 58 s song played for 108 s and restarted at about 0:50; the song before it had arrived complete, with its length, and played its own 89 s. Reproduced on the iPhone with `TranscodeStreamDeviceTests` (a transcode-like server in the test process): before the fix a 100 s third song played 151.1 s.
      - **A whole song that already went to the player as a stream** (chunked) **isn't sent again** on the same route. Since the round 4 re-check the request gets the rest of the song after what the player holds (see "The iPhone's player drops a stream" below); without that point, no answer, so the coordinator reopens the song at its position (a new route).
      - **The iPhone's player waits only 15 s** for the answer to a queued item's request, then fails it (`CoreMediaErrorDomain -16830`, classified `.other`; measured with `aLongNextSongOnASlowNetworkStillStartsOnTime`, 2026-11-02). At the pace in the user's log (about 119 KB/s; AAC 128 is about 16 KB per second of audio) only about 1 min 50 s of song arrives in 15 s.
    - **Download first** (the user's choice, 2026-11-02): `AVQueuePlayerEngine` holds a transcode after the current item back from the player until the proxy has it whole, then hands it over; its requests are then answered from memory with the length at once.
      - `StreamProxy.prefetch(_:arrived:)` downloads the whole song (route headers, no `Range`) into the route's memory with no player connection. `arrived` is called once, on the proxy's queue: true when the song is complete, false when it won't be (the server sent a length, an error status, or the transfer failed or timed out). A song already arriving for the player reports when that transfer ends; a prefetch whose answer comes after another transfer was kept is cancelled and waits for that one. Not called after `remove` (the route's transfers are cancelled), nor while a song past `memoryLimit` waits for a reader (the item stays held until it becomes the current one).
      - The engine downloads only the next item ahead (memory for the playing and the next song only). Items after a held one wait, in order. A held item is handed over when `arrived` comes, true or false. A failed download then fails the item in the player, and the coordinator's look-ahead fallback opens it when the current song ends.
      - **If the current song ends first,** the held item is handed over as the current one and streams from what has arrived: its route is `.playing`, and its first request (a probe from byte 0) is answered at once with 200, chunked, like the server's own answer to a transcode. The whole-song request that follows is answered chunked while arriving, as before.
      - A held item's tracks aren't loaded (`loadMix` runs when the item enters the player): loading them requests the stream.
      - Event log lines: `item <tag> held until downloaded`, `… downloaded, handed to the player` (or `not downloaded whole`), `… handed to the player before its download ended`; proxy `request N: prefetch, GET, no range`, `prefetch not kept`, `prefetch failed before an answer`, and `from memory, 200 while arriving (…), from byte 0`.
      - **A new current item keeps the next song's download** (session 5, 2026-11-02, the user's choice "Fix in Phase 18"). A seek in a transcode opens the current song again as a new item, and the coordinator keeps the next item's spec. Before the fix, `setItems` dropped every item when the current one changed, so the next song was downloaded again: in the user's round-5 log, 3,201,011 bytes twice, 11 s apart, on cellular, while the seeked song started.
        - Now, when the next item stays next (same spec ID and source) and its download is running or arrived whole, `removeAll(keepingRouteOf:)` keeps its route and the song in memory. The new player item opens that route (`makeEntry(_:reusing:)`) and takes over the download state.
        - A download that didn't arrive whole isn't kept; a new route tries again.
        - Log line: `item <tag> keeps its download`.
        - **Not covered:** a reopen after a failure. There the coordinator empties the engine first and may switch to another address, so the next song is downloaded again. *(Covered since Phase 25 for a song downloaded whole: see "Phase 25" below.)*
        - **Verified on the iPhone** (round 6, 2026-11-02, cellular): after a seek from 1:02 to 2:01, the log shows `keeps its download`, and the next song (3,427,266 bytes) was fetched from the server once and served to the new item from memory. The seeked song played 0.6 s after the seek.
    - **Player errors are logged** (2026-11-02): an item that fails writes `item <tag> failed to open|failed while playing: <domain> <code>[, underlying <domain> <code>]` (numbers only), because the classification alone (`.other`) doesn't say what happened.
    - The server transfer runs to its end on its own. Measured on the user's server: 4.0 MB in 2 s for a 251 s song at AAC 128. Closing the player's connection doesn't cancel it.
    - Every later request on the route is answered from memory, so the player can't get the song from 0:00 again: 200 with the length, 206 for a range, or 416. A range that arrives before the end of the transfer waits for it, except a range from byte 0 on the current item's route (answered at once, see Download first). A request for the whole song while bytes still arrive is answered chunked from memory only on the current item's route.
    - It is freed with the route. Past `memoryLimit` (64 MB) the bytes every reader has passed are dropped in steps of 8 MB, and the transfer waits while the limit is reached. A request for a dropped byte gets no answer (recovery).
    - A failed transfer cuts its readers without the last chunk and isn't repeated: later requests get no answer, so the coordinator reopens the song at its position.
    - Side effect: one server request per transcoded song instead of two. AVPlayer's first request is `bytes=0-1`, and the second, without a range, is now answered from memory.
  - A GET body without a length (Jellyfin's progressive transcode) goes to the player **chunked** (P18-1, 2026-11-01). A cut transfer then lacks the last chunk, so the player sees a lost connection instead of the end of the song. Before, a cut transcode looked like a normal end.
  - **A range after the start that the server answers 200 (from byte 0) is closed without an answer** (P18-1). Jellyfin's transcode ignores `Range` (`Accept-Ranges: none`), so passing that answer on made the player append the song from 0:00 to what it had played. Without an answer the player reports a lost connection and the coordinator reopens the song at its position (`transcode(startSeconds:)`, fresh `playSessionId`).
  - A 3xx is answered 502 and not followed, so the header never reaches another host.
  - 401/403/404/5xx pass through unchanged. A 401 is classified `sessionExpired` as before (`StreamProxyEngineTests`).
- **Removing a route** (the item is gone) cancels all of its transfers, including requests the server hasn't answered yet, and drops its memory (2026-11-02). On the iPhone, requests of items already replaced were answered about 13 s later and held up the next song, which took 17 s to start on cellular.
- **Failures and cancellation:**
  - A network error before an answer closes the connection without one, so AVFoundation reports a network failure and the existing recovery (backoff, re-verified alias, failover) applies.
  - A player that closes its connection cancels the upstream task.
- **The iPhone's player drops a stream it isn't reading** (round 4 re-check, measured 2026-11-02 on iOS 18.5). A transcode reaches the player as a stream without a length. Given a whole 180 s song at once, the player read about 118 s of it, then nothing. About 60 s after its last read it closed the connection itself (a normal close, logged as `closed by the player after the end (end of stream)`), with the rest unread. When it held about 49.7–49.8 s past the playhead (5 runs) it asked for the whole song again (three requests a few ms apart when each is refused) and appended the answer to what it had. The same happens after a pause of more than about a minute: on Play it asks again at once.
  - This is the player's own behaviour. A server or proxy that keeps the connection open doesn't change it. It matches a 60 s timeout that runs while the player reads nothing (inferred, not confirmed for the player).
  - **While it waits for data, the player gives up after 15 s without any** (`CoreMediaErrorDomain -16830`, classified `other`; measured on the iPhone twice: a queued song's unanswered request, 15.0 s, and a paced stream paused at 0:10 with one frame per 20 s, 15.0 s after its last byte). Every transcode longer than about 2 minutes meets it, on any network. Before Phase 18 Jellyfin would have answered with a new transcode from 0:00, which the player would append (inferred, not measured).
  - The player doesn't say what it holds: `loadedTimeRanges` stayed at 0–52.2 s while it played past 100 s, and `accessLog()` had no events (iPhone, 2026-11-02). Advertising `Accept-Ranges: bytes` on the stream didn't make it ask for a range instead.
  - Before the fix the proxy refused that request (a whole song already sent as a stream). The player played what it had, stalled and failed: the user's 179 s song stopped at 2:42 for about 20 s, until the coordinator reopened it at its position. After a 3-minute pause (R2) the song failed at once and was reopened ("briefly reconnecting"). Reproduced on the iPhone in the foreground: a 180 s song that arrived in 1.5 s stalled at 2:53, 2:12 and 2:50 in three runs (`aLongCurrentSongThatArrivesAtOncePlaysToItsEnd`), and a 2-minute pause failed on Play (`aTwoMinutePauseContinuesWithoutAskingAgain`).
  - **The fix: paced streams** (the user's choices "Continue seamlessly", then "Hand over gradually", 2026-11-02). A song without a length goes to the player **`StreamProxy.lead` (30 s) ahead of the playhead**, cut at ADTS frame boundaries (`ADTSFrames.Index`, built as the song arrives; the app streams only `stream.aac` transcodes) and looked at every `paceInterval` (1 s). The server's transfer still runs at full speed into memory; only the hand-over is paced. 30 s is below the about 50 s the player wants, so it reads everything that arrives, and what it holds is exactly what was sent.
    - **Playhead:** the engine reports the current transcode's position and rate (`notePlayhead`): at creation (0, paused), on every periodic time callback (twice a second), on play, pause, `timeControlStatus` changes and item changes. In between, the proxy counts on at that rate. The rate is the one asked for, so a song waiting for data counts as moving and is never held back.
    - **Paused:** while nothing else goes out, one frame (about 23 ms of audio) goes out every `trickleInterval` (5 s), inside the player's 15 s, so it keeps waiting. The frames stop at `2 × lead` (60 s) ahead, about 1.8 hours into a pause, so the player is never handed more than it reads (it read about 118 s of a whole song); after that it gives up 15 s later and Play reopens the song (below).
    - **Asked again anyway:** a whole-song request on a route whose song already went out as a stream continues **at the byte where the last stream stopped** (`Memory.streamedTo`), 200 chunked like the server's answer. A stream of it still open is stopped. Log: `request N: from memory, paced, the rest from byte B of T`.
    - **No byte counted that the player may not have:** the proxy watches every player connection for its close (`watchClose`), so a paused stream the player drops is noticed at once (`closed by the player at byte B`), before the playhead moves on. A stream that got nothing for three `trickleInterval`s (15 s, as long as the player waits: the app was suspended, or the server was slow) gets nothing more (`nothing sent for a while, stopped at byte B`); the player has given up by then, or its next request continues it.
    - Without ADTS frames or a reported playhead nothing is paced, and a second whole-song request still gets no answer (recovery as before).
    - **Not covered:** while the app is suspended (paused in the background), the proxy can neither trickle nor answer. The player gives up on the stream 15 s after its last byte (`-16830`, or `-1004` when it can't reconnect, as at 19:02 in the user's round-4 log); the retry waits while paused, and Play reopens the song at its position, as in the user's R2 (1.9 s).
    - **Rejected first attempt** (same day): continuing from the end of the item's `loadedTimeRanges`. On the iPhone that value was stale (52.2 s while the player held about 118 s), and a 180 s song played 239.5 s: the player got audio it already had.
- **An answer stays open after its last byte until the player closes it** (`finish`; round 4 re-check, 2026-11-02). The proxy sends the end (the last chunk, if any) with `.finalMessage` (TCP's FIN; `isComplete` on the default context doesn't send one), and `watchClose` notices the player's close. Removing the route or stopping the proxy cancels such connections. Before, the proxy cancelled the connection as soon as the last byte was handed over. That wasn't the cause of the stops above (they happened either way), but now the log shows when the player drops a stream, and nothing it hasn't read yet is cut by the proxy.
- **Session:** `URLSessionTransport.makeConfiguration()` (ephemeral, no `URLCache`, cookies or credential storage), 24 h request and resource timeouts. URLSession's request timeout keeps running while a task is suspended (measured on macOS 27: `NSURLErrorTimedOut` 30 s after `suspend()`), so the proxy has its own.
- **Flow control:** the upstream task is suspended when 2 MB are queued for the player and resumed under 512 KB.
- **Idle timeout (P18-1, 2026-11-01):** `idleTimeout` (30 s) counts from the last response, data or resume, and only while the task isn't suspended. A player with a full buffer can stop reading for as long as it likes. A server that sends nothing for 30 s while the player waits is cancelled and logged as `URLError.timedOut`. Phase 18 first used URLSession's 30 s request timeout, which also fired while the player wasn't reading.
- **Playback event log** (P18-1 round 2): with `AVQueuePlayerEngine.eventLog` set, the proxy writes numbers only, tagged with the item's tag: each request (method, range), the server's answer (status, length, "kept in memory"), answers from memory, refusals, cuts with byte counts, the player closing a connection mid-answer, and the end of a transfer kept in memory.
- **Logging:** every upstream request goes through `NetworkLog`: response (error level from 400), failure, or debug "cancelled" when the player gave up before an answer. The logged URL is the server's, redacted (`Redactor`); the proxy URL and the header are never logged. `NetworkLog.observer` exposes the redacted lines to tests.
- **Restart:** iOS may reclaim a suspended app's listening socket (Apple TN2277, "Networking and Multitasking"). A failed listener is started again, preferring the same port so existing routes keep working (tested), else any port, in which case items fail and are reopened by recovery. Background audio keeps the app running while it plays. **NOT VERIFIED on the iPhone:** a listener reclaimed after a long pause in the background. *(Phase 30: the iPhone's log shows the reclaim isn't reported as a failure on iOS 18.5, so this restart didn't run; the proxy now tests its own port, see "Phase 30".)*
- **Engine:** HTTP(S) sources go through the proxy; files (downloads, fixtures) open directly.
- **System pause confirmation (2026-11-02):** `AVQueuePlayerEngine` reports a pause nobody asked for (rate 0 while it wants to play) only if it still holds 300 ms later (`pauseConfirmation`).
  - The iPhone log showed `player paused` 2 ms after a stream opened, then `waiting` again. The coordinator took it for a system pause and set itself paused, so the song played on behind a frozen Lock Screen (rate 0 in Now Playing) until the app was opened.
  - Seen 4 of 7 opens that day, and 2 of 47 before Phase 18 (2026-10-27).
  - Test: `PlayPauseStateTests.aMomentAtRateZeroIsNotASystemPause`. With immediate reporting it fails exactly like the report: the coordinator paused, the player playing. ATS: plain HTTP to `127.0.0.1` worked in the app on the iOS 27.0 simulator without any ATS change (`NSAllowsLocalNetworking` only, as before), and on the iPhone (iOS 18.5): every round's streams played through the proxy (event logs, rounds 1–6). Loopback doesn't trigger the Local Network prompt.
- AirPlay stays an audio route (`allowsExternalPlayback = false`): the receiver never gets the loopback URL.
- **Tests:**
  - `StreamProxyTests`, with `StubUpstream` (`URLProtocol`) as the server: route URLs, ranges and content headers, whole file and HEAD, unknown routes and methods, 401/403/404/500, a refused redirect, a network error, cancellation, redaction, and the listener restart.
    - P18-1 tests, with `RawPlayer` (a raw TCP client that can stop reading):
      - a player that stops reading for 4 s with a 1 s idle timeout gets the whole 8 MB song. It uses the loopback server, because a `URLProtocol` keeps delivering to a suspended task;
      - a quiet server is cut after the idle timeout, without the last chunk, and logged as timed out;
      - a body without a length is chunked;
      - a range from 50,000 that the server answers from 0 gets no answer.
    - Checked by disabling each rule: the stopped-player test and the range test then fail.
    - Kept in memory: `aSongWithoutALengthIsAnsweredFromMemoryAfterItsFirstTransfer` (206/416 from memory, `Accept-Ranges: bytes`, no second whole answer, one server request, freed with the route), `aRangeWhileTheSongStillArrivesIsAnsweredWhenItHasArrived`, `thePlayerClosingItsConnectionDoesntStopTheTransfer`, `aFailedTransferIsCutAndNotRepeated`, `pastTheMemoryLimitWhatThePlayerPassedIsDropped` (1 MB limit). With the memory path disabled, the first and the third fail.
    - Roles (round 4): `theNextSongsWholeRequestWaitsForTheEndOfTheTransferAndGetsItsLength`, `aWaitingNextSongIsAnsweredAtOnceWhenItStartsPlaying`, `aLaterItemsProbeIsStreamedAndNotKeptButItsWholeSongIs`, and `StreamProxyEngineTests.theEngineMarksTheCurrentTheNextAndTheLaterItems`. With the next song answered at once, the first and the third fail; with a second whole answer allowed, `aSongWithoutALength…` and `aWaitingNextSong…` fail.
    - Download first (round 4): `aPrefetchedSongIsAnsweredWithItsLengthFromMemory`, `aPrefetchOfASongWithALengthOrAnErrorIsLeftToThePlayer`, `aSongStillDownloadingIsStreamedAtOnceWhenItStartsPlaying`, `aPrefetchOfASongAlreadyArrivingReportsWhenItEnds`, `removingARouteCancelsItsPrefetchWithoutAReport`, `aPrefetchTheServerNeverAnswersReportsThatItWontArrive`; with the real engine and ADTS AAC (`ADTSTone`) from `StubUpstream`: `theEngineHoldsTheNextTranscodeUntilItHasDownloaded` (held, handed over after the download, one server request, no player request before, the song after it waits), `aHeldSongStartsAsAStreamWhenTheCurrentOneEndsFirst`, `removingAHeldItemCancelsItsDownload`. These engine tests sit in the serialized `StreamProxyTests` suite because `StubUpstream`'s state is static. Checked by disabling each rule (holding, deferred track loading, the probe answer while arriving, joining a transfer already arriving, the hand-over when the current song ends): each makes at least one of them fail.
    - Kept download (session 5): `aNewCurrentItemKeepsTheNextSongsDownload` (the next song downloaded and handed over, then a new current item: the next is handed over at once, plays to its end from the kept route, one server request, held once) and `aNewCurrentItemKeepsTheNextSongsDownloadStillRunning` (the new current item arrives while the next song still downloads: the download goes on and hands it over, one server request). With the keeping disabled, both fail.
    - Round 4 re-check (paced streams), with `ADTSTone` songs from `StubUpstream` and short `lead`, `trickleInterval` and `paceInterval`:
      - `ADTSFramesTests`: the bytes after `offset(at:)` decode (Core Audio) to exactly the frames after that time, at 0.5, 4 and 7.3 s; 0 and the file's end; an ID3 tag skipped; nil for other data, a broken header on the way, or a point far past the end. `theIndexGrowsAsTheSongArrives`: fed in uneven pieces, the index holds exactly the frames that arrived whole; `start(after:)`; a dropped start (`base`); a gap before the next header marks it broken.
      - `aStreamGoesToThePlayerJustAheadOfThePlayhead`: exactly the song up to the frame 3 s past a paused playhead at 0:00, then at 0:10; playing, it moves on with the clock but never past the playhead plus the lead; near the end the rest and the last chunk; one server transfer.
      - `aPausedStreamGetsOneFrameNowAndThen`: with a 0.3 s trickle, 2–4 whole frames in 1 s past the paced point, and only the song's own bytes. `aPausedStreamIsntTrickledPastTwiceTheLead`: with a 0.5 s lead and a 50 ms trickle, exactly the song up to 1 s, and nothing more.
      - `aStreamAskedForAgainContinuesWhereTheLastOneStopped`: the player's close of a paused stream is noticed at once; a second whole-song request continues at that byte (first + second = the song up to the new paced point, no gap or repeat); a third while the second is still open stops the second; all three together are exactly the song; one server transfer; the log lines.
      - `aStreamThatGotNothingForAWhileStopsAndTheNextRequestContinuesIt`: a stream that got nothing for two trickle intervals gets nothing more, even when the playhead moves; the next request continues it without a gap or repeat.
      - `aSongThatIsntAACIsntPaced`: other data goes out at once, whole.
      - `theEnginePlaysAPacedTranscodeAndReportsWhereItPlays`: the real engine (macOS AVFoundation) plays an 8 s transcode paced 2 s ahead to its end, with a pause; the engine reports rate 0 before playing and while paused, 1 while playing; a song with a length isn't paced; the log shows the answer paced while arriving and no stall.
      - `anAnswerStaysOpenUntilThePlayerClosesIt` (from memory and streamed: the whole answer with its end and FIN, still open 300 ms later, closed with the player's side, cancelled with the route) and `aPlayerThatReadsSlowlyGetsTheWholeSongFromMemory` (3 MB, the reader pauses 3 s).
      - Checked by disabling each rule (filter `ADTSFrames|StreamProxyTests|StreamProxyEngineTests`, files restored and compared afterwards): no pacing → 4 pacing tests fail; no trickle → the trickle test; no cap on the trickle → the cap test; continuation from byte 0 → both continuation tests; no close watch → the continuation test (`anAnswerStaysOpen…` still passes: the connection's state handler also sees the close once both sides ended); no stop after a silence → its test; no engine reports → the engine test (the song starves and fails); a second whole request answered without a playhead → `aSongWithoutALength…` and `aWaitingNextSong…`. Earlier: with the old cancel, or the end sent without `.finalMessage`, `anAnswerStaysOpen…` fails.
  - `TranscodeStreamDeviceTests` (app test target, opt-in with `FINMUSIC_TRANSCODE_CHECK=1`, passed as `TEST_RUNNER_FINMUSIC_TRANSCODE_CHECK`): the real engine and proxy play ADTS AAC songs from a server in the test process that behaves like Jellyfin's transcode (no length, `Accept-Ranges: none`, `Range` ignored, paced like cellular). It runs in real time (about 12 minutes), on the simulator or the iPhone: every song plays once for its own length (15, 90, 100 s); a 5-minute next song arriving over 45 s starts on time after a 60 s song; a 60 s next song still downloading when the 10 s song before it ends starts on time and plays 60 s; a 180 s current song that arrives in 1.5 s is heard to its end, paced, with no second request (`aLongCurrentSongThatArrivesAtOncePlaysToItsEnd`); a current song paused 2 minutes at 0:10 plays on for 45 s on the same connection (`aTwoMinutePauseContinuesWithoutAskingAgain`).
  - `StreamProxyEngineTests`: the real engine against the loopback server (token in the header only, routes removed, 401, an unreachable address then another address).
  - `LiveStreamProxyTests`: opt-in, read-only.
- **Gapless and seeks with the proxy:** `scripts/gapless.sh` on the simulator (iPhone 18 Pro, iOS 27.0), real server, against the same day's baseline before any change:

  | Source | Baseline (header key) | Proxy, full run | Proxy, rerun of that test |
  |---|---|---|---|
  | Real direct FLAC, 30 s song, unseeked | −56.6 ms | −106.0 ms | **−56.7 ms** |
  | Real direct FLAC after a seek to 3 s before the end (guard) | +370.2 ms | +573.3 ms | **+348.9 ms** |
  | Real direct MP3, `Lavf56.4` pair, unseeked | −0.6 ms | −1008.3 ms | **−0.8 ms** |
  | Same, each song ended at its exact length (trial) | −13.8 ms | −36.1 ms | −13.9 ms |
  | Real direct MP3, untagged pair, unseeked | −0.5 ms | −103.1 ms | −73.6 ms (the same pair *downloaded*, no proxy, in the same run: −73.7 ms) |
  | Local WAV / ALAC / AAC / FLAC (no proxy) | ±0.0 ms | 0.0 / −16.3, 0.0, 0.0 / −55.3, 0.0 ms | – |

  - The full run had outliers on local files too, which never touch the proxy. Reruns of the streamed tests gave the baseline values.
  - The untagged pair varies between runs without the proxy as well: downloaded −367.2, −0.4, −73.7 ms.
  - The −1008 ms didn't reproduce, and its cause wasn't found. No network failure was logged, and AVFoundation's lengths through the proxy equal the baseline's. **Open:** the iPhone listening checks.
  - The macOS live probe gives the same picture: FLAC −56.6 ms, after a seek +303–314 ms, and FLAC and MP3 seeks near the end ending like the header key (FLAC 3.25 s, MP3 3.24 s after a seek to 3 s before the end, in the engine).
- **Comparison only:** the live probes `LivePlaybackProbeTests` and `LiveSeekProbeTests` (Phase 04/07 measurements) and `LiveStreamProxyTests` still use the `"AVURLAssetHTTPHeaderFieldsKey"` string, in test code, to compare with the old path. `Sources/` has none (grep).

### Phase 20 (2026-11-03): app lifecycle — a shared app session

Start-up no longer depends on the iPhone window's views, so a later CarPlay scene (Phase 21) can start the same work. Decisions are the user's (`docs/PROGRESS.md` › Phase 20). No CarPlay code, entitlement, scene or Info.plist change.

- **Process launch** (`FinMusicApp.init()`, any launch, with or without a scene): the models and their wiring as before (`connect`, `onServerRemoved`, lyrics, preferences), the widget buttons (`WidgetFactory.connectPlaybackButtons`), and the `AppSession`, given `AccountsModel`, `LibraryModel`, `PlaybackCoordinator`, `DownloadsModel` and `PersonalModel`. Nothing connects or opens here.
- **`AppSession`** (`Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/AppSession.swift`, `@MainActor` class, no actor):
  - `start()`: each scene calls it when it appears (the iPhone window: `.task` on the `WindowGroup` content). The first call does the work; later calls (a second scene, a repeat) wait for the first and do nothing again. It reads the account's state, acts on it, then runs `accounts.start()` (connect). It returns when the connection attempt finished; the library sync goes on.
  - It follows the account with `withObservationTracking` (re-armed after each change, read on the next main-actor turn, so a burst of changes is one), reading `library.activationKey` (scope, connected) and `accounts.connection?.alias.id`. `SessionAccountState.changes(from:to:)` (pure) turns a change into work, the same as the view modifiers it replaces:
    - new scope (and the first state) → `player.activate(scope:)`: that account's saved queue, paused;
    - new scope or connected/disconnected → `library.activate()`: open at once, sync when connected;
    - connected/disconnected → `downloads.setConnected` / `personal.setConnected` (through `ConnectionGated`, which both models conform to);
    - a move between two verified addresses → `setConnected(true)` on both and `player.serverAddressChanged()`.
    - The same state again → nothing (no second connection check, sync or restore).
  - `saveQueue(on:center:)`: `player.flush()` whenever one of the given notifications is posted for any object. The app passes `UIScene.willDeactivateNotification` and `UIScene.didEnterBackgroundNotification`, so any scene going inactive or to the background saves (the iPhone window now; `CPTemplateApplicationScene` is a `UIScene`). This replaces the `App`-level `scenePhase` save. Apple's `ScenePhase` page only covers SwiftUI scenes; `UIApplication`'s notifications are posted "regardless of whether your app uses scenes", but when they fire with a CarPlay scene still on screen isn't documented.
- **Launches without a scene** (a widget button, finished background downloads) don't start the session, as before: no connection check, no library open or sync. A widget button restores the saved queue through `PlaybackCoordinator.perform` and plays (it connects for the stream only). If the window appears later, `start()` doesn't restore the queue again (same scope: `activate(scope:)` only waits).
- **`RootView`** keeps only UI state: tabs and their paths, sheets, Settings, the address-change banner, deep links (`openLink` still awaits `player.activate(scope:)` so Now Playing opens after the saved queue is in place), appearance and lyrics loading.
- **`LibraryModel.activate()` fix** (found by the session tests): an activation for an account whose library is still opening now waits for that open. Before, the launch activation and the one when the connection appeared could open the same file at once; while the file was created or migrated, one open failed ("disk I/O error", SQLite 6922/1802), and `LibraryStore.open` deletes and rebuilds the database when its writer fails to open. The same overlap existed with `RootView`'s `.task(id:)`. Not covered: an open for account A still running when A is opened again after a switch to B and back (the earlier open is discarded but may still be using the file). *(Covered since Phase 25: see "Phase 25" below.)*
- **Tests (no window):** `AppSessionTests` (start: connects, library ready and synced, queue Song 2 at 42 s paused with nothing opened; start with the server unreachable; a second and a concurrent start; a switch between two servers; an address change; both scene notifications save; a widget button before any scene, then the session keeps the playing queue), `SessionAccountStateTests` (the change rules), `LibraryModelTests.overlappingActivationsOpenTheFileOnce` (fails without the fix: 2–8 of 20 opens "disk I/O error"). UI test `testGoingToTheBackgroundSavesThePosition` (home button while playing, end the app, relaunch: the position is kept; it restores 0:00 without `saveQueue`).

### Phase 23 (2026-11-08): engineering cleanup (KISS)

Evidence and the full item list: `docs/research/CODE_AUDIT.md` (tiers 0, 1 and 3 done in this phase; tier 2 deferred). What changed in the architecture:

- **Database rebuild rule, narrowed.** `LibraryStore.open` deletes and rebuilds a library database only when `LibraryStore.shouldRebuild(after:)` says so: `LibrarySchema.Error.newerVersion`, or an `SQLiteError` whose primary code is `SQLITE_CORRUPT` or `SQLITE_NOTADB` (`SQLiteError.isCorruptDatabase`). Any other open failure (a locked file, an I/O error such as the overlapping-open `SQLITE_IOERR_SHORT_READ` of Phase 20, no space) propagates, `LibraryModel.state` becomes `.unavailable`, and the file, with its downloads, history and unsent edits, stays. `LibrarySchema.Error.olderVersion` names the case where the downloads database meets a file the library store hasn't migrated yet (it never should).
- **Song starts share one reset.** Every way a song becomes current (`play`, `next`/`previous`, a jump, and the engine's own gapless advance in `advanced(to:)`) runs `PlaybackCoordinator.beginSong()`. Before, the gapless advance had its own copy that didn't cancel the stall watch or clear the recovery position: a stall watch started near the end of a song outlived the advance, `startStallWatch()` then refused to start a new one, and a stall in the next song went unwatched until a `.playing` event.
- **Connection refreshes apply only the newest result.** `DownloadsModel.refreshSource` and `PersonalModel.refreshClient` carry a per-call ticket; two quick connection flips can't let the older, slower fetch win.
- **`Support/`** (package): `AppDirectories` (`applicationSupport()`, `caches()`, `excludeFromBackup(_:)`, `writeProtected(_:to:)`, `resolve(_:in:)`) is the one home for the storage rules of "Storage layout" below; `Duration.timeInterval`; `Logger.finMusic(_:)` (the subsystem in one place, `AppLogReader.subsystem`). Path strings on disk are unchanged.
- **`Jellyfin/JellyfinID`**: `normalize`, `isValid`, `pathComponent` replace `ServerID.normalize`, the old `JellyfinID.isValid` and `LibraryLocation.component`.
- **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **`StreamProxy.ResponseHead`** spells every head the proxy answers with (200 chunked or complete, 206, 416, HEAD) once; `chunk(_:)` and `lastChunk` frame chunked answers.
- **`ServerAccounts.credentials(for:)`** is the one guard every client of a connection passes (signed in, alias still belongs to the server); `ActiveConnection.scope` is the account a connection belongs to.
- **`LibrarySync.forEachPage(_:handle:)`** walks every listing; `isComplete(totals:skipped:seen:)` is the one statement of when removal is allowed.
- **Files**: `Lyrics/` has one type per file (`LRCParser`, `ServerLyrics`, `LyricsTimeline` with `LyricsClock`); `Storage/LibraryStore.swift` and `Storage/LibraryResults.swift` left `LibraryReader.swift`; `Personal/PersonalTypes.swift` holds `PlaylistContents`, `HomeContent`, `PlaylistActionError`; `Personal/ListenTracker.swift`; `Mock/SampleLibrarySource.swift`. `WidgetCommand` lives in `JellyfinMusicShared` (the widget extension names it directly; `WidgetPlaybackAction` is gone).
- **Access**: public types in the package are those the app, the widget or the app tests use (counts in `docs/PROGRESS.md`); the rest are internal. Package tests use `@testable import`.
- **App target layout**: `Composition/` (one factory per file, `LaunchOptions` parsed once at launch with `sampleDirectory(_:keptAcrossLaunches:)` for the sample library's folders, `AppInfo`); `Presentation/` (the app's words and symbols for the package's enums: playback status, queue source, song order, smart playlists, playlist errors, network routes, About links, preferences, `RGBColor`, search reasons); `Views/Settings/` (one section per file); `Artwork/ArtworkStore.swift`; `Previews/PreviewModels.swift`; `DesignSystem/ItemRow.swift` (artwork + title + subtitle rows), `Formatting.swift` (`Int64.fileSizeText`, `Logger.finMusic`), `HitTarget.minimum`; `Servers/ServerComponents.swift` (`ServerFormSheet`, `CredentialFields`, `performFormWork`).
- **Left to tier 2** (`CODE_AUDIT.md` § 3; done in Phase 26, see below): splitting `DownloadManager`, one account-following lifecycle for the Downloads and Personal models (and one provider protocol), the coalescing-task helper, `ConnectionError.cancelled` as "wrong account", business rules still in views, event-log I/O on the main actor, the proxy's `usleep`, one listening-history model.

### Phase 22 (2026-11-04, resumed 2026-11-09): brand and store-page prep — **assets and documents only**

No Swift code, Info.plist, entitlement, build setting or `project.pbxproj` changed. Decisions in `docs/PROGRESS.md` › Phase 22; Apple's rules with dates in `docs/store/RESEARCH.md`.

- **Icon masters live outside every target** in `Design/AppIcon/`: `generate.py` (Python 3 standard library, run with `python3 -B`) draws the three SVGs from geometry: a translucent glass jellyfish with two oval eyes and two music notes as legs (light with an opaque lavender-to-blue background; dark with a transparent background and the glass tinted lavender to blue; tinted as grayscale). The bell is one closed outline and each note one path, so the translucent shapes are never painted twice, and `render-png.swift` renders them to 1024 × 1024 sRGB PNGs with AppKit's own SVG support, so nothing is installed. The PNGs are the only icon artifacts in a target: `FinMusic/Assets.xcassets/AppIcon.appiconset/` (`AppIcon.png` without alpha, `AppIcon-Dark.png`, `AppIcon-Tinted.png`, named in `Contents.json`). The asset catalog is in a synchronized folder, so no project edit was needed. Design record and regeneration commands: `Design/AppIcon/README.md`.
- **Icon Composer (`.icon`) was not chosen:** it is a GUI step, and whether iOS 18 (the deployment target and the user's iPhone) would get separate dark and tinted images from it is not stated by Apple (RESEARCH.md § 4). The asset-catalog variants are what iOS 18 documents.
- **The widget extension's `AppIcon` set stays empty.** Only the app target sets `ASSETCATALOG_COMPILER_APPICON_NAME`; the widget gallery shows the app's icon; builds emit no warning for the empty set.
- **Store material:** `docs/store/RESEARCH.md` (limits, screenshot sizes, icon specification, Icon Composer and iOS 18, six comparable apps' pages), `docs/store/LISTING.md` (every App Store Connect text with its character count and the evidence for each claim), `docs/store/PRIVACY_AND_RATING.md` (draft App Privacy and age-rating answers citing the code). `Design/Screenshots/`: five full-screen 1320 × 2868 captures from the bundled sample library (`-FinMusicMockLibrary sample -FinMusicInMemoryAccounts -FinMusicResetPlayback`) on the iPhone 18 Pro Max simulator with the status bar overridden to 9:41 (`xcrun simctl status_bar … override`); no real album, song or lyric text. `website/`: `index.html`, `privacy.html`, `support.html`, `terms.html` and one `style.css`; system fonts, no JavaScript, no external scripts, fonts or requests; placeholders for the project contact and the developer name. The pages say what the code does (`docs/research/PUBLIC_RELEASE.md` § 7.1, § 7.3, § 7.4) and are not hosted.
- **Rules kept:** the user's email and server names appear nowhere in these files; nothing was uploaded, hosted, published or submitted; no contact with Apple, Jellyfin, LRCLIB or other developers.

### Phase 25 (2026-11-10): engineering follow-ups 2

Evidence, run counts and the user's decisions: `docs/PROGRESS.md` › Phase 25. **Approved** by the user on 2026-11-10 (**"APPROVE PHASE 25"**, tag `phase-25-approved`).

- **Removed in Phase 36, increment 6** (`AVQueuePlayerEngine`; the own engine scales each song's PCM: `EngineVolume`). **The mix rule (F25-1).** `AVQueuePlayerEngine` keeps, per item, the track IDs its audio mix was built for (`Entry.mixTrackIDs`; empty means no mix yet).
  - The first mix comes from the asset's tracks (`loadMix`), usually before the item is ready. An item that isn't ready has no tracks of its own (`item.tracks` is empty).
  - `setVolume` rebuilds the mix for the item's own tracks, or, while it has none, for the tracks of its last mix. Before, it rebuilt from `item.tracks` only: a volume change between the first mix and "ready" changed nothing, and the ready callback didn't apply it either (a mix existed), so the song kept the old volume to its end. The coordinator changes volumes when volume normalization is switched (`applyVolumes`).
  - A change before any mix is stored and applied by the first mix; an item whose tracks appear only once it is ready gets its mix then, as before.
  - Tests: `normalizationVolumeIsAnAudioMixOnTheItem` (failed alone every time before) and `aVolumeChangeHoldsAtEveryMomentOfLoading` (before the first mix, right after it, after "ready").
- **Changed in Phase 36, increment 6:** the proxy is gone; `removeItems(keepingDownloadOf:)` stays and the own engine keeps the next converted song that has arrived whole in its cache file (`parkedNext`); the cost described below was the proxy's memory. **A reopen after a failure keeps the next song downloaded whole (F25-2, the user's choice "Keep a fully downloaded song").**
  - Before: the engine emptied itself when the current item failed, and the coordinator emptied it again before the retry (`dropItems`), so the next transcode, already whole in the proxy's memory, lost its route and was downloaded again by the reopened window. Measured with the real engine and proxy against the scripted server: 2 requests for the whole next song, both after the retry delay and after waiting for the network (Airplane Mode).
  - **Engine:** `PlayerEngine.removeItems(keepingDownloadOf:)` takes every item out like `setItems([])`, but keeps the route (and the song in memory) of the next item when the proxy has it whole (`Entry.downloaded`), and says whether it did. The kept entry is `parked`; `entries` is empty meanwhile. When the current item fails by itself, the engine parks the downloaded next song before it reports the failure. The next `setItems` whose second item is the same spec (ID and source) opens the kept route (`makeEntry(_:reusing:)`, as for a seek); any other `setItems`, an empty one, or `rebuild()` removes the route. Log line: `item <tag> kept for the reopen`, then `keeps its download`.
  - **Coordinator:** `dropItemsForReopen()` (a retry decision, and `waitForNetwork`) keeps the next slot in `keptNext` when the engine kept its song; `openWindow` puts that slot at index 1 again if the queue's next entry is still the same, and clears it. `dropItems()` (a new song, giving up, tear-down) keeps nothing.
  - **Only a song that arrived whole is kept.** It needs no network any more, so it also plays after the retry moved to another address (its slot still names the old one; every request is answered from memory). A download still running at the failure is dropped as before: over a broken network it would stall and then fail the item.
  - **Cost:** one song (a few MB at AAC 128 or 256) stays in the proxy's memory while the coordinator retries or waits for the network, until the song is opened again or something else is played.
  - **Not covered:** skipping to the next song while the current one is recovering opens it as a new stream (the kept copy is let go); a listener that came back on another port after a long background pause fails the kept item, and the look-ahead fallback opens it when the current song ends.
  - Fake engines keep nothing (the protocol's default calls `setItems([])`).
  - Tests (`StreamProxyReopenTests`, in the serialized "Stream proxy" suite): `aReopenAfterAFailureAsksForTheNextTranscodedSongOnce` (retry, offline, give up: 1 request for the next song, the kept route alone while waiting, nothing kept after giving up), `aSongKeptForAReopenIsLetGoWhenItIsntUsedAgain`, `aSongStillDownloadingIsntKeptForAReopen`. With the keeping disabled the first two fail. The seek case of Phase 18 is unchanged (`aNewCurrentItemKeepsTheNextSongsDownload` and its running-download variant).
- **The library open guard (F25-3).** `LibraryModel` tracks the file open running per account (`fileOpens`), including one whose result a later open or close already discarded. `load` waits for it before it opens the same account's file, then checks its attempt again (another account may have been chosen meanwhile).
  - Before: `activate()` only waited for the *current* open (`opening`). After a quick switch A → B → A the first open of A was discarded but could still be creating the file; the new open of A ran at the same time and failed ("SQLite error 1: table meta already exists"), which left the library `.unavailable` until the next activation. Nothing was deleted (the Phase 23 rule), and a library that already existed opened fine.
  - Opens of different accounts still run at the same time.
  - Tests: `aQuickSwitchAwayAndBackOpensTheLibraryWhileItsFirstOpenStillRuns` (a new library; 15 of 20 switches failed before) and `aQuickSwitchAwayAndBackKeepsTheSavedLibrary` (24 songs still there; passed before and after).

- **Artwork passes of the download manager don't lose a request (found by F25-5).** `DownloadManager.scheduleArtwork()` used to return while `artworkTask` was set, and the task was cleared in a separate actor turn after the pass. A request that arrived during a pass, or between its end and the clearing, was dropped: an album pinned just then had no offline artwork until the next download, removal, network change or launch. Now such a request sets `artworkRequested`, and `runArtworkPasses()` (actor-isolated) runs another pass and clears the task in the same turn that finds no further request. Test: `DownloadManagerTests.artworkAskedForWhileAPassRunsIsFetchedAfterIt` (the first album's artwork transfer waits while a second album is pinned). `scheduleSmartCache()` still has the old shape (a debounced re-plan; a dropped request there only delays the next plan); the coalescing-task helper of audit item 2.3 (Phase 26) is the place to unify both. (Phase 26 did: both are on `CoalescingTask`, and a Smart Cache request during a re-plan is no longer dropped.)
- **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **Gapless measurement (F25-4).** `GaplessMeter.Measurement.boundaries` (debug builds only) records, per transition, how far the earlier song's clock was from its length when last seen, how long nothing was seen playing, and where the next song's clock was when first seen. `GaplessDeviceTests.realMP3WithGaplessTagsRepeated` repeats the tagged pair's streamed transition `FINMUSIC_GAPLESS_REPEAT` times (passed to the test runner as `TEST_RUNNER_FINMUSIC_GAPLESS_REPEAT`, with `GAPLESS_TEST='realMP3WithGaplessTagsRepeated()' scripts/gapless.sh`). Playback itself is unchanged. Values and their reading: `docs/PROGRESS.md` › Phase 25.

### Phase 26 (2026-11-10): structural cleanup (audit tier 2)

Evidence, line counts and the user's decisions: `docs/PROGRESS.md` › Phase 26. **Approved** by the user on 2026-11-10 (**"APPROVE PHASE 26"**, tag `phase-26-approved`). Each item of `docs/research/CODE_AUDIT.md` § 3 tier 2 is marked there as done, kept on purpose, or wrong.

- **Error cases for "not this account" and "no such server" (2.4).** `ConnectionError.notCurrentAccount` ("The signed-in account changed.") is thrown when a client is asked for an account other than the connected one (`AccountsModel`'s library, stream, download and personal providers, `SampleLibrarySource`) and when the profile or its token changed during `ServerAccounts.connect`. `ConnectionError.unknownServer` ("This server is no longer set up in FinMusic.") is thrown by `signIn(serverID:)` and `addAlias` for a server that isn't set up (any more). Both used to be `.cancelled`.
  - `ConnectionError.isSuperseded` (cancelled, or one of the two) is how callers treat them alike: `PersonalSync` stops a flush quietly, `LibrarySync` stops the remaining kinds, `PlaybackFailure.classify` gives `other` (retried). Behaviour is as it was with `.cancelled`.
  - `.cancelled` is still thrown where work really was abandoned: a `PersonalSync` that was closed or whose client was replaced, and lyrics asked for with no account.
  - `AccountsModel.requireAccounts()` throws `.storageFailure` when secure storage couldn't be opened. Playback classifies it as `server` and retries, like the `.invalidResponse` it replaced (the user's choice).
- **`Support/CoalescingTask` (2.3):** "start if idle, run again if asked meanwhile", once. A `Sendable` final class around a `Mutex`, not an actor: it owns no domain state, only a task and a flag.
  - A request while idle starts a task, after an optional delay. Requests while that delay runs are covered by the coming pass. Requests while a pass runs cause one more pass (the latest request's delay and operation). The task is cleared in the same locked step that finds no further request, so no request can fall between a pass's end and the clearing (the defect Phase 25 found in the artwork pass).
  - The operation hops to its owner itself (`{ [weak self] in await self?.pass() }`); the owner's own conditions (closed, no client) are checked at the start of that pass.
  - Users: `DownloadManager` (artwork passes; Smart Cache re-plans with the debounce as delay), `PersonalSync` (flushes; the retry timer), `WidgetSnapshotPublisher` (writes). **Smart Cache now re-plans once more for a request made while a re-plan ran** (before, that request was dropped until the next trigger; the user's choice).
  - Not on it, because they do something else: `DownloadManager`'s progress throttle (its flush is also called directly and cancels the timer) and `wake` timer (each new one replaces the last), `PersonalModel`'s edit chain (every edit runs, in order).
- **The download manager's parts (2.1).** `DownloadManager` is still the one actor that owns the download state (queue, running transfers, settings, network, source), on its own `DownloadDatabase` connection. Two plain, non-`Sendable` structs work on that connection inside the actor, every step of theirs synchronous:
  - `DownloadReconciler`: `reconcileFiles(downloadQuality:)` (rows against files, orphans, jobs) and `removeStagingLeftovers(running:report:)`; the report is their result. The manager asks the transport for its running transfers between the two and re-checks `closed`.
  - `PinnedArtworkSync`: `removeUnneeded()`, `fetch(_:from:)`, `store(_:for:)` (status → move → protect → row), `discard(_:)`. The manager decides whether a transfer may run (closed, network, settings, a source) and runs it.
  - `DownloadKey` (transfer keys and their per-account prefixes) has its own file.
- **`Support/AccountFollower` (2.2):** what `DownloadsModel` and `PersonalModel` share. It holds the followed store, a `generation` that changes with the account (work started earlier compares it after every `await`), the connection flag, and `refresh(when:fetch:failed:apply:)`: one connection check, applied only if the account didn't change and no newer check started meanwhile (Phase 23's ticket). Each model keeps its own set-up and tear-down.
  - **The three provider protocols stay** (`PlaybackSourceProvider`, `DownloadSourceProvider`, `PersonalClientProvider`; the user's choice): each consumer uses one, and seven test doubles each implement exactly one.
- **`Personal/Listening.swift` (2.8):** `ListeningHistory` is the one model of "how much was this listened to": `bySong(_:)` groups the events, `weight(of:now:halfLife:)` is the decay, `retention` is how long history is kept. `ListeningInsights` (Home, Smart Playlists) and Smart Cache (`ListeningStats.from`, `SmartCachePolicy.weight(of:now:)`) build on them with their own thresholds and half-lives.
- **The playback event log writes off the caller's thread (2.6).** `PlaybackEventLog.record` stamps the line and hands it to a serial queue shared by the log's copies; the folder, size, rotation and append work runs there. Stamping and queueing are one locked step, so lines from several threads are written in the order of their times. `flush()` returns once everything recorded so far is in the files; the Diagnostics export calls it before reading. `StreamProxy` records from its own queues (no hop to the main queue per line), so its lines carry the time of its event.
  - **Why a serial `DispatchQueue` (the justification "Concurrency model" asks for):** `record` must stay a synchronous call that keeps order, from the main actor and from the proxy's queues. An actor would need a task per line, and tasks give no order.
  - Lines still queued when the process is killed are lost; until this phase a line was on disk when `record` returned.
- **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **The proxy's listener wait stays (2.7, the user's choice "Keep it, log its length").** `StreamProxy.waitBriefly` blocks the calling thread (the main actor) in 2 ms steps for at most 500 ms, only when the listener isn't ready: right after launch, or after iOS reclaimed the socket. It is the one blocking wait on the main thread. Whenever it waited, the playback log gets `proxy <tag> waited <n> ms for the listener` (with `, not ready` when the limit passed and the item then opens `unavailableURL` and comes back through recovery). The audit's alternative (no wait, always through recovery) was not taken: every item made in that window would fail first. **NOT VERIFIED on the iPhone:** how often and how long it waits there; the new line is for that.
- **Rules that left the views (2.5):** `PlaybackCoordinator.shuffleLimit` (applied by `playShuffled`), `AudioQuality.transcodeKilobitsPerSecond` / `kilobitsPerSecond(_:)`, `DownloadsSnapshot.isEmpty`, `PlaylistContents.alreadyHolds(_:)`, `LibraryModel.playlist(linkedAs:)`, and `PagedList.show(_:load:)` (the same key reloads in place and keeps the depth; another key starts over at the first page; `key` is what `SongListView` uses as its identity so a new order starts at the top).
  - **Volume normalization belongs to `PreferencesModel`** (`normalizationEnabled`), saved as its own plain Bool under `normalizationEnabled`, exactly as `@AppStorage` saved it; it is not part of the `appPreferences` JSON. `PreferencesModel.normalizationEnabled(in:)` reads it for `PlaybackFactory`, which runs before the model exists.

### Phase 29 (2026-11-10): downloads management

Removing songs from Smart Cache and removing several downloads in one step. **Approved** by the user on 2026-11-11 (**"APPROVE PHASE 29"**, tag `phase-29-approved`). Evidence and the user's nine decisions: `docs/PROGRESS.md` › Phase 29; the decisions in full: `phases/29-downloads-management.md` › "The user's answers". Local storage only: nothing is sent to the server.

- **Schema v6** (appended; v1–v5 unchanged; the watermark stays, so no sync is forced): `smart_cache_removal(track_id PRIMARY KEY, removed_at)`. (v7 follows in "Round 1" below; `DownloadDatabase` requires version 7.)
- **The removal rule (decision 1, "When played again").** `ListeningStats.from(_:favorites:removedAt:)` drops a removed song's listens and skips up to the moment of its removal (a listen at that very moment is "before"). The song is planned again by the normal rule from what is played afterwards (3 whole listens in 14 days, or 1 for a favorite; "Round 1" below). The plan reads the removals each time; a removal older than the history Smart Cache reads (90 days) is deleted there, since it changes nothing any more.
  - **Pinning ends it:** `DownloadDatabase.pin` deletes the song's removal, so after a manual download is removed again, its whole history counts as before.
  - Automatic eviction is unchanged and writes no removal: an evicted song can come back whenever the plan has room for it.
- **`DownloadManager.removeFromSmartCache(_:)`**: only songs with a cache file are touched (a pinned song or one that isn't on the device is ignored and gets no removal). Rows first, then files, as in eviction (a SmartCache orphan is safe). Then a re-plan: the freed room may go to other songs.
- **`DownloadManager.clearSmartCache()` (decision 2):** one transaction deletes every cache file row and every cache job and writes a removal for each of those songs **and for every other unpinned song with history in the last 90 days**. Without the last part, songs that qualified but hadn't fitted would be downloaded right after the clearing. Running cache transfers are cancelled; a cancelled one that ends late finds no job and no run ID and commits nothing.
- **`DownloadRemoval`** (collections and Smart Cache songs) is what the user chose. **`DownloadManager.remove(_: DownloadRemoval)`**: `DownloadDatabase.remove(_:at:)` deletes the chosen collections with their pins and the chosen cache rows (with their removals) in **one transaction**, and returns the songs that lost their last pin. Then the files: cache files, then `deletePinned` (pinned files first, then their rows, as before). One change event, one artwork pass, a re-plan if cached songs went. If the transaction fails, nothing changed and no file is touched (tested with a trigger that refuses a delete halfway). `remove(_: DownloadCollection)` calls it with one collection.
  - **A song that a collection not chosen still pins keeps its pin and its file** (it is decided inside the transaction by `unpinLeftovers`, as for a single removal).
- **`RemovalEstimate`** (`DownloadManager.estimate(_:)`, read-only): the pinned files of songs that only chosen collections pin, plus the chosen cache files. Artwork isn't counted, so the confirmation says "about".
- **Selection rules in the package:** `DownloadsSnapshot.removableItems` (every collection and every cached song), `isDownloadedOnItsOwn(_:)` (the song has its own `song` collection), `DownloadRemoval.Item` (the list's selection value) and `Kind` (downloads, cached songs, mixed: which words the confirmation uses).
- **App (`FinMusic/Views/Downloads/DownloadsView.swift`).** The list uses SwiftUI's own selection (`List(selection:)` with an edit mode the view owns), so the circles, the selected trait and VoiceOver's "selected" are the system's.
  - "Select" at the top right; while selecting the title is "Select Items" or "n Selected", Cancel is at the top left and a red Remove at the top right. The tab's Settings button is hidden meanwhile (`hidesSettingsButton`, a preference `RootView` reads per tab). The mini-player and tab bar are untouched.
  - Albums, playlists, songs downloaded on their own and Smart Cache songs are one selection. **The Songs section lists only songs downloaded on their own** (`DownloadsSnapshot.songsDownloadedOnTheirOwn`; round 1, replacing the dimmed rows of the first version), so every row there can be ticked. Downloading, Storage and the Clear button aren't selectable. While selecting, song rows are plain rows (a tap ticks, it doesn't play).
  - One confirmation for the selection, with the count and the space from `RemovalEstimate` (`Presentation/DownloadRemoval+Text.swift`). The selection is cut down to what still exists whenever the snapshot changes (a cached song can be evicted meanwhile).
  - Single rows: swipe left (not a full swipe) or the menu. An album or playlist asks, as before; one song (its own download, or cached) goes at once. Cached rows get "Remove from Smart Cache" in their menu (only on this screen). "Clear Smart Cache" is the last row of the Smart Cache section and always asks.
- **Playback is unchanged (decision 6).** `PlaybackCoordinator` isn't told about removals. Measured with AVFoundation on macOS 27 and read from the code: the playing song and a next song the player already loaded finish from the removed file; later queue entries ask `localFile`, find nothing, and use the server, or wait as "Offline · not downloaded" (two coordinator tests in `OfflinePlaybackTests`). If only downloads were played since launch there is no connection yet, so the first such song isn't loaded ahead: it is opened when it is reached (a short pause, not a skip). The file's space is freed when the player closes it. NOT VERIFIED in the app and on the iPhone.
- **Round 1 (2026-11-11, the user's requests after the iPhone checks).**
  - **Smart Cache counts whole listens only; 3 in 14 days.** `ListenTracker` marks a meaningful listen as whole (`ListenEvent.heardAll`) when the song ended by itself (`Ending.completed`) and the time really heard is at least nine tenths of its length (`wholeThreshold`; a jump over more than a tenth, moving on before the end, a stop, or an unknown length: not whole). **Schema v7** (appended): `listen_event.heard_all INTEGER NOT NULL DEFAULT 0`, so listens from before are not whole (the user's choice "Count only new ones"). `ListeningStats.from` takes only whole listens (and skips); `SmartCachePolicy.minimumListens` is 3; the favorite rule (1 whole listen in 90 days) is as before. `DownloadManager.listened` re-plans only for a whole listen. **Everything else still counts every meaningful listen** (Home, Smart Playlists, Smart Shuffle's recents, the play reports to the server): the event's kind is unchanged, only the flag is new. `ListeningStats.meaningfulListens` is now `wholeListens`.
  - **A downloaded playlist's row shows its download state** like an album's (`DownloadedPlaylistRow`, `DownloadStateIcon`).
  - **Rows with a cover are as tall as rows without one** (the user's request): `ArtworkSize.row` is 40 pt (was 48), no taller than two lines of text at the standard size, so the text decides the height of both; `TrackRow` has `minHeight: ArtworkSize.row` so a numbered row matches at small text sizes. No row padding is set by hand: the system's differs between iOS versions and iPhone widths. A UI test compares the two heights.
- **`-FinMusicSampleListens`** (new launch argument, sample library only; the existing ones are unchanged): after the first sync, `MockLibraryClient.sampleListens()` (three whole listens for each of the first three sample songs) is recorded through `PersonalModel.record`, the path of a real play, so the real planner caches them about 3 s later. Used by the UI tests of this screen.

### Phase 30 (2026-11-11): the address choice (R29-A); the stream proxy after a suspension (R29-B)

Evidence, the user's decisions and what is still open: `docs/PROGRESS.md` › Phase 30; the decisions in full: `phases/30-remote-playback-and-address.md` › "The user's answers". R29-B was read from the iPhone's playback log (three findings, below after the address choice): two are fixed, one is `BLOCKED` on evidence. **Approved** by the user on 2026-11-11 (**"APPROVE PHASE 30"**, tag `phase-30-approved`); the iPhone checks weren't reported one by one.

- **A per-server choice, "Connect Via" (the user's decision "Per-server choice").** `ServerProfile.preferredAliasID` (nil: Automatic) is saved with the server in `servers.json`; a file written before it has no such key and reads as Automatic. No library migration (the schema stays at version 7). `ServerAccounts.setPreferredAlias(_:for:)` accepts only one of the server's own addresses; `removeAlias` clears a choice that pointed at the removed address.
- **One rule, in one place.** `ServerAccounts.resolveAlias` still probes every policy-eligible address at once and requires the profile's `ServerId` from each. The order of preference is now: the chosen address, then the routes as before (local network, Tailscale, internet).
  - A chosen address that verifies is taken at once, without the grace period (nothing is more preferred). On cellular this also ends the 1.5 s wait for a home address that can't answer.
  - When another address verifies first, the chosen one gets the grace period (`aliasPreferenceGrace`, 1.5 s; an `init` parameter so a test can make waiting visible).
  - **When the chosen address fails, times out or answers as another server, the automatic order stands in for it** (the user's decision "Fall back and say so"). The choice is kept and tried again at every later check.
  - **Invariant 2 is unchanged:** a chosen address gets no token before it answered `/System/Info/Public` with the server's `ServerId`, and `TransportPolicy` applies to it as to every address. A choice is a preference among verified addresses, never a way around the check.
- **Everything that picks an address goes through that rule:** connecting and the library sync (`connect`), playback's re-checks during recovery (`PlaybackSourceProvider.streamClient(reverify:)` → `connect`), signing in again and signing out. Downloads and personal changes use the current connection, as before.
- **`AccountsModel`:**
  - `addressChoice`: `automatic`, `chosen` (the chosen address is in use, or nothing is connected yet), or `fallback(chosen:)` (another address stands in).
  - `setPreferredAddress(_:for:)` saves the choice and, for the connected server, checks the addresses again and moves to what the choice gives now. It is the same step as `networkChanged()` (same account, only the address changes, no sync), so `AppSession`'s `.address` change gives downloads, personal sync and playback the new address as for any move.
  - `AddressChange.isFallback`: the move went to a stand-in. A launch that ends on a stand-in sets `addressChange` once, so it is said at launch and not only in Settings; a launch where the choice answers says nothing, as before.
- **When the choice returns:** at every `networkChanged()` (a path change), at "Try Again" and launch, and whenever the app comes forward while a stand-in is in use (`RootView`, `scenePhase`): Tailscale switched on in another app is not always a path change the monitor reports. No timer.
- **App.** `ConnectViaSection` (`Views/Servers/ServerComponents.swift`) on a server's screen when it has two or more addresses: Automatic and one row per address (its kind, the address), a checkmark, and a footer that says what Automatic does, what a choice does, or that the chosen address isn't reachable right now. Settings › Server: "Connected Via" reads "<kind> · chosen" when the choice is in use; a row "Chosen address not reachable" when another stands in. The banner has two lines for a stand-in and stays 5 s. The words are in `Presentation/AddressChoice+Text.swift`.
- **Tests:** `ServerAccountsTests` ("choosing between verified addresses": the chosen address before a more preferred one, a slower chosen one inside the grace, no waiting for others, giving way and coming back, another server at the chosen address gets no `Authorization` header, saving and clearing), "Persistence" (a file from before the choice), `AccountsModelTests` (moving on a choice, giving way and coming back, a choice that doesn't answer, what a launch says). `FinMusicTests/ConnectViaRenderTests` (opt-in, `FINMUSIC_RENDER_DIR`) renders the screens over an in-test server for a look; it checks no behaviour.
- **A row's value with an icon is not a `Label` (found by the render, the user's choice "Fix both rows now").** On iOS 27 a `LabeledContent` row whose value is a `Label` is about five times too tall and its separator starts at the value's text. `RowValue` (`Views/Settings/ServerSections.swift`: an `Image` and a `Text` side by side) is used for "Status" and "Connected Via" instead. A `Label` limited to one line (`AliasLabel`, the "Address" row) keeps the normal height.

#### R29-B: what the iPhone's playback log showed (2026-11-11)

- **Removed in Phase 36, increment 6** (findings 1 and 3 and the `proxy …` log lines belonged to `StreamProxy`; finding 2, requests that got a late answer, is still open in kind: compare R36-2 in "Phase 36: one engine" below).

- **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **The proxy's listening socket can die without the proxy being told (finding 1, fixed).** After the app had been suspended, 31 items failed to open within 80 ms with `NSURLErrorDomain -1004` and the proxy saw no request for any of them, while its state said "ready" (no listener wait was logged), its own requests to the server were answered and downloaded songs played. Apple's TN2277 describes the reclaim; on iOS 18.5 `NWListener` did not report it as `.failed`, so Phase 18's restart never ran, every retry made a route on the dead port, and only a new process helped. Which state it did report isn't known.
  - **`StreamProxy.checkListener()`** doesn't rely on being told: it opens a connection to the proxy's own port (`probeLimit`, 500 ms) and replaces a listener that doesn't accept it, on the same port when it can be had (routes made before keep working), else on another (queued items then fail and are opened again by recovery). A listener that claims to be ready is probed whatever its age; one that isn't ready gets `listenerSettle` (1 s) before it is replaced without a probe. One probe at a time. The probe's connection sends nothing and is closed.
  - **When it is asked:** by `AVQueuePlayerEngine` whenever an HTTP item fails as a network error (before the failure is reported, so the coordinator's first retry, 1 s later, makes its route on a working listener: one "Reconnecting… (1 of 5)", then the song), and when a scene comes forward (`AppSession.resumeConnections(on:)` on `UIScene.didActivateNotification` → `PlaybackCoordinator.appBecameActive()` → `PlayerEngine.appBecameActive()`), so the first stream after a suspension usually needs no retry. A play from the Lock Screen after a long pause comes through the first way.
  - **Every listener state is handled** (`listenerChanged`): `.ready`; `.failed` (start again; a listener that wanted the routes' port and didn't get it tries it `samePortTries` (3) more times, `samePortDelay` (40 ms) apart, before any port: the listener before it needs a moment to let the port go); `.waiting` (not ready; replaced by the next check if it stays so); a `.cancelled` the proxy didn't ask for (start again). Each writes `proxy listener …` into the playback log.
  - `AppSession.resumeConnections` also tries a chosen address that gave way again (above); it replaced a `scenePhase` hook in `RootView`.
  - Tests (`StreamProxyListenerTests`, the real proxy, engine and coordinator; `simulateReclaimedSocket()` closes the socket without telling the proxy): found and replaced; a song after it plays on its first retry (before: every attempt failed and playback gave up); coming forward replaces it before a song needs it. `AppSessionTests`: the notification reaches the engine once; a chosen address is returned to.
- **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **A server that pauses mid-song no longer ends the stream (finding 3, fixed).** Phase 18's rule stops a paced stream that got nothing for three `trickleInterval`s (15 s), because by then a player waiting for data has given up or may have dropped the connection unnoticed. It was written for a proxy that couldn't or wouldn't send: the app suspended, or a paused player given all it gets. On the iPhone it also fired when the *server* had sent nothing for more than 15 s and then went on: the player was playing the 32 s it had, with its connection open, and stalled when they ran out.
  - Now a reader that holds everything the server has sent so far (the transfer still running) counts as up to date at every look, and the proxy keeps looking at it every `paceInterval` (it is `paced`). Something to send and nothing sent for 15 s is stale as before; nothing to send is not.
  - Test: `StreamProxyServerPauseTests.aPauseOfTheServerIsntTakenForAStreamThePlayerGaveUp` (a scripted server with two pauses longer than the limit: the whole song arrives, one transfer). The Phase 18 pacing tests are unchanged and pass.
- **Still open in kind** (the proxy is gone; compare R36-2 in "Phase 36: one engine" below). **Requests the server didn't answer (finding 2): `BLOCKED` on evidence, nothing changed for it.** That evening, and once the next morning after 70 minutes in the background, transcode requests through the proxy's session got a late answer or none, attempt after attempt, while each restart of the app was answered at once (six of six) and the address checks, which use the accounts transport, were answered meanwhile. Either something held up transcodes on the server (the user restarted Jellyfin and its PC; that state is gone), or the proxy's one long-lived `URLSession` kept sending over a connection that no longer worked (its request timeout is 24 h and the proxy cancels a silent request itself, so the session isn't told the connection is bad). The log had nothing about connections. The user chose logging only (no unproven mitigation).
- **Playback log additions (numbers and enum words only, as before):**
  - `proxy <tag> request N: connection <protocol> new|reused [port <n>][, connect <n> ms], answered after <n> ms | unanswered`: from `URLSessionTaskMetrics`, only when the connection is new, the answer took more than `slowAnswer` (1 s), or there was none. The port is this side's and names the connection. The time to the answer is the proxy's own.
  - `address <localNetwork|tailscale|internet|unknown> in <n> ms[, checked again | , in the background]` or `address failed (<kind>) in <n> ms…`: each request for a stream client (`StreamClient.route`).
  - `app launched`, `app active, status …`, and the `proxy listener …` lines.

### Phase 27 (2026-11-11 and 12): device checks D, small changes the user asked for in Parts A, B and C

Test-only phase. After Part A the user chose "Small ones now, rest later": four requests were done in this phase, each with a test; the feature requests wait for a later phase (`docs/PROGRESS.md` › Phase 27, R27-1 to R27-10).

- **Search joins two typed words into one name (R27-3).** A name the library writes as one word wasn't found when it was typed with a space: every typed word must start a word of the same field, and the typo pass could only split a typed word ("acdc"), never join two.
  - `LibraryReader.search` has one more pass after the typo pass, under the same condition (the words as typed found fewer than `typoPassThreshold` names; the user's choice "Like typos"). `joins(_:)` gives the typed words with two neighbors joined, once for each pair whose joined text starts a word of the search vocabulary. Each such list runs the name and genre queries; what it finds comes after everything else.
  - `correctedText` names the joined word when nothing matched before and the typo pass set none. The join pass's results count as corrected for the Top Hit (after every exact match); `topHit` takes the joined word lists so a name can match one of them.
  - Not joined: a typed word that also has a typo, three words into one, lyrics (exact word starts only, as before).
  - Tests: `SearchTests.aNameWrittenAsOneWordIsFoundWhenTypedWithASpace`, `joinedNamesFollowWhatMatchesAsTypedAndOnlyWhenLittleWasFound` (failing first).
- **Library › Playlists (R27-8):** "On Your Server" is the first section, "Smart Playlists" the second (`PlaylistListView`). Texts and identifiers are unchanged. Checked in `testPlaylistAndGenreBrowsing`.
- **Settings notes (R27-1), the user's wording.** `FinMusic/Presentation/SettingsText.swift` holds the four that changed: Library "Updates when FinMusic opens or you refresh.", Appearance "Reduce Motion stops moving backgrounds." (the lines for Album Grid Size and Cover Colors are gone), Playback "Evens out loudness; songs are only turned down.", Lyrics "Asks lrclib.net, sending only song details.".
  - **This replaces two statements of the Phase 17 section above:** the LRCLIB note is the shorter one, still naming where the lookup sends and what; and without a contact built in the Lyrics section has no note at all (the row still reads "Not Available").
  - Downloads, Audio Quality, Artwork and Privacy & Diagnostics keep their notes (the user's choice).
- **The Smart Cache note on the Downloads tab (R27-2):** two lines at most, the rule and the limit: "Keeps songs you play to the end 3 times in 14 days (favorites: once), up to <limit>." With Smart Cache off: "Smart Cache is off in Settings. Cached songs stay until space is needed." `DownloadSettings.smartCacheFooter(policy:)` in `FinMusic/Presentation/SmartCache+Text.swift` takes the numbers from `SmartCachePolicy`. No longer said there: the quality, Wi-Fi only, how room is made, that downloads are never removed, and that a removed song returns only when played again (the removal confirmations still say the last).
  - Test for both: `FinMusicTests.theShortenedNotesFitTheirLines` measures each note in the footnote font at the standard size, in a footer as wide as an iPhone 15 Pro's (one line for a Settings note, two at most for Smart Cache's at every size option), and checks that the Smart Cache note carries the policy's numbers.
- **Changed again after Part B (R27-11):** the Smart Cache note reads "Keeps songs you listen to in full 3 times in 2 weeks (once for favorites), up to <limit>."; "2 weeks" is the policy's window in whole weeks (`DownloadSettings.period`).
- **The address in use is said more often (R27-12, R27-14), `AccountsModel.addressChange`:**
  - A launch that connects a saved account sets it (`start()` → `connect(announcing: true)`): "Connected via …" once per launch. This replaces the Phase 30 rule that a launch says nothing unless a stand-in address is used. Signing in, switching servers and "Try Again" (`connectActive()`) say only a stand-in, as before; a network change that connects after a failed start says it, as before.
  - `setPreferredAddress` always sets it: the address in use after the choice, also when the connection didn't move, and as a stand-in (`isFallback`) when the chosen address didn't answer.
- **Choosing an address (R27-12):** on a server's screen the rows of "Addresses" are the choice when the server has two or more (`AddressChoiceRow`: address, kind, lock, tick, a spinner while the check runs); "Connect Via" keeps one row, Automatic. The rule behind it is unchanged (`ServerAccounts.resolveAlias`, the `ServerId` check and the transport policy before anything is sent).
- **The banner above Settings (R27-13):** `connectionBanner()` (`ConnectionBanner.swift`) is carried by the main screen, by Settings and by a server's screen; each shows `addressChange` for 3 s (5 s for a stand-in). The VoiceOver announcement is posted once, by `RootView`. Now Playing has no banner of its own.
- Tests: `AccountsModelTests.aLaunchSaysWhichAddressItConnectedThrough`, `choosingTheAddressInUseSaysItIsConnected`, and the changed `choosingAnAddressThatDoesntAnswerKeepsTheConnectionAndSaysSo` and `startingWithAChosenAddressThatDoesntAnswerSaysSo`. The layer and the rows have no UI test: the sample library has no server.
- **Round 3, after Part C (2026-11-12; R27-15 to R27-20 and R27-22, the user's choices). This replaces the two entries above about the rows and "Connect Via":**
  - **"Automatic" is the first row of "Addresses"** on the screen of a server with two or more addresses (`AutomaticChoiceRow`, with the line "Uses the best address that answers"); the section "Connect Via" (`ConnectViaSection`) is gone. The identifiers stay: `connectViaAutomatic` on that row, `connectViaAddress<n>` on the address rows, `connectViaFooter` on the footer of "Addresses".
  - **Address rows have no lock icon** on a server's screen (`AddressChoiceRow`, and `AddressRow` for a server's only address). The second line is the kind, with "· Connected" for the address in use (`ServerAlias.rowDetail(isInUse:)`); the tick marks the user's choice. Whether an address is encrypted is no longer visible there (the user's choice "No locks, no words"); VoiceOver still says "encrypted" or "unencrypted", and "Connected" as the row's value. `AliasLabel` with its lock stays on Settings' "Address" row and in Add Server's summary.
  - **Deleting an address asks first:** the swipe's Delete (`swipeActions`, no full swipe, not a destructive-role button, so the row stays) sets `addressToDelete`; "Delete This Address?" names the server and the address and, for the chosen one, says that FinMusic goes back to Automatic (`ServerProfile.deleteAddressMessage(for:)`). `ServerAccounts.removeAlias` is unchanged.
  - **The words when another address stands in for the chosen one** (`AddressChoice+Text.swift`): the banner "Chosen address not reachable." over "Automatically connected via local network." (`NetworkRoute.shortName`; VoiceOver hears the same as one sentence); under "Connected Via" on Settings' main page "Chosen address not reachable. Connected automatically via your local network." (`AddressChoice.fallbackNote(inUse:)`); the footer of "Addresses" keeps its sentence about it.
  - **The HTTP warning** under "Allow Unencrypted Connection" (Add Server, Add Address): "Only allow HTTP if this is a network you trust. Your password and session are sent without encryption." (`ServerAddressText.insecureHTTPWarning`).
  - **Lyrics, a scroll isn't a tap (R27-19).** Each line is a button inside the scroll view; on the iPhone a finger that rested on a line for half a second and then dragged scrolled the lyrics and still ended as that button's tap, which seeks. `LyricTapGuard` (package, `Lyrics/LyricsTimeline.swift`) is told by `onScrollPhaseChange` when the user's finger moves the lyrics (`.interacting`) and drops a tap that arrives during such a drag or within 0.3 s of its end. `SyncedLyricsView` asks it before seeking.
  - **Round 4 (2026-11-13; R27-25, R27-27, part of R27-26):** both warnings about a stand-in address are two rows, the warning icon before "Chosen address not reachable." and a green dot (`ConnectedDot`) before the line that says there is a connection; the banner lays them out in a `Grid` so the lines start together. Each is one element for VoiceOver with the whole sentence. An address row's context menu offers Delete, which opens the same confirmation as the swipe. Editing an address isn't built (Phase 32).
  - Tests: `LyricTapGuardTests` (package, failing first), `FinMusicTests.theAddressTextsSayWhatTheUserChose` (hosted, the texts), `FinMusicUITests.testAHoldThenAScrollOnTheLyricsIsNotATap`. The rows, the confirmation and the banner on screen have no UI test (no server in the sample library); `ConnectViaRenderTests` draws them.
- **A failure while paused starts no recovery (round 5, 2026-11-14, F27-3).** `PlaybackCoordinator.handleFailure`: a retry decision with `wantsToPlay == false` leaves the song paused (items dropped, stream client forgotten, position and queue kept; `paused, no retry` in the playback log) instead of `.recovering`. Before, the recovery's retry and `networkBecameAvailable()` both did nothing without `wantsToPlay`, so the status stayed on "Reconnecting… (1 of 5)" until the next play (seen on the iPhone for 13 hours). The next play opens the song at its position through a fresh stream client. Decisions to give up are unchanged. Test: `PlaybackCoordinatorTests.aFailureWhilePausedDoesNotStartARecoveryThatNeverRuns` (failing first).
- **The stall watch counts from the last data (round 6, 2026-11-14, F27-5).** `PlaybackCoordinator.startStallWatch` ends a song as a network failure when it hasn't started `stallTimeout` (20 s) after the engine last saw data of it arrive, not 20 s after it began to wait. `PlayerEngine.lastDataAt` (default nil: the timeout alone) is answered by `AVQueuePlayerEngine` from `StreamProxy.lastData(for:)`, set whenever the server sends data of that route. Why: originals are opened with `AVURLAssetPreferPreciseDurationAndTimingKey`, and the iPhone's player then reads such a file whole before it plays (in 19 of 20 starts in two exports the bytes counted at the start were the file's length); a 90 MB original over the tailnet took 20 s, was ended at 20 s and fetched again. Tests: `aSongWhoseDataIsStillArrivingIsNotEndedByTheStallWatch` (failing first), `aSongThatNeverStartsIsEndedByTheStallWatch`, and `lastData` in `StreamProxyTests.aWholeFileAndAHeadRequestPassThrough`.
- **Changed in Phase 36, increment 6:** `checkStreams()` stays in the protocol; the own engine tells its converted fetchers (`noteAppActive()`), there is no listener to check. **Play and a move to another song check the proxy's listener (round 7, 2026-11-14, F27-6).** `PlayerEngine.checkStreams()`, called by `PlaybackCoordinator.play()` and `moveToCurrent(play:)`; `AVQueuePlayerEngine` runs `StreamProxy.checkListener()` in it. Before, the listener was checked when a scene came forward and when an item failed; a resume from the Lock Screen after a suspension did neither, and on the iPhone nothing listened for 24 s. Test: `playAndSkipsCheckWhatTheStreamsGoThrough` (failing first).
- **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **A streamed original is opened alone (round 8, 2026-11-15, F27-7).** `PlaybackCoordinator.load` asks for a hold (`holdLookAhead`), and `openWindow` keeps it only when the current song's source is `.direct`: the window is then that song alone. When the engine reports playing and no data of the song has arrived for `lookAheadSettle` (1 s; at once without `PlayerEngine.lastDataAt`), `releaseLookAhead` opens the songs after it (`refreshWindow(rebuildCurrent: false)`, so the playing item is kept). Why: the iPhone's player fetches every open original whole, at once; with `lookAhead = 2` that was three files on one connection, and the current song got a share of it or, once, nothing for 20 s. Converted and downloaded songs are opened with the songs after them, as before. Tests: `theSongsAfterAStreamedOneAreOpenedOnceItPlaysAndHasArrived`, `theSongsAfterAStreamedOneAreOpenedWhenItPlays` (failing first); nine older tests now state the window in this order.
- **Decided for the next playback phase, not built (R27-29):** an original played from its start is opened without `AVURLAssetPreferPreciseDurationAndTimingKey`, so it plays before all of it has arrived; the first seek opens it again with the key at the target. The key stays for anything opened at a position.
- **Built later:** Phases 33 to 36. **Replaced the same day by the user's choice of an engine of the app's own (2026-11-15), not built:** a second `PlayerEngine` beside `AVQueuePlayerEngine` that fetches a song by range itself, reads the FLAC frames itself, decodes with `AudioConverter` and plays through `AVSampleBufferAudioRenderer` with `AVSampleBufferRenderSynchronizer`; phases 33 (a proof on the iPhone), 34 and 35. Verified so far only on the Mac, muted and on loopback (`docs/research/FAST_START.md` § 11); what the new engine has to match is in `docs/research/ENGINE_PARITY.md`. Nothing in this document describes it as existing until a phase has built and checked it.
- **Removed in Phase 36, increment 6** (F27-4 and F27-1 below belonged to the proxy's pacing; R29-B finding 2 on reused HTTP/2 connections is still open and looks like R36-2). **Also found in this phase and not changed (the user's choice: the later playback phase), F27-4:** a paced stream the player asks for again is continued from the last byte sent (`StreamProxy.answerFromMemory`), on the measured rule that the player holds all it was sent. After a pause of some minutes in the background the iPhone's player didn't hold it: about 31 s of the song were skipped and the rest played in 5 s pieces, because the pacing counts from what was sent. And R29-B finding 2 has evidence now: on cellular over the tailnet, after several skips, requests on a reused HTTP/2 connection went unanswered or took 19 to 28 s. Evidence in `docs/PROGRESS.md` › Phase 27.
- **Removed in Phase 36, increment 6** (F27-1: the proxy's rule is gone; F27-2 is unchanged). **Found on the iPhone in this phase and not changed (the user's choice: a later phase):** resuming a converted song after the app was suspended for more than 15 s takes about 15 s, because the proxy's rule for a stream after a suspension stops the answer while the player is still waiting on it (F27-1); at home the background transfer session delivers nothing for the local-network address, so downloads run in the app's own session and stop when the app is suspended (F27-2). Evidence in `docs/PROGRESS.md` › Phase 27.
- No schema, storage or concurrency change. No new accessibility identifier or launch argument; `connectViaAddress<n>` moved to the "Addresses" rows.

### Phase 33 (2026-11-15 to 19): FinMusic's own playback engine, proved on the iPhone (not yet behind the app's player)

**Superseded in part:** since Phase 34 the engine plays in the app's player, and since Phase 36, increment 6 it is the only engine; `AVQueuePlayerEngine` and `StreamProxy`, named below as unchanged, are removed, and "No Volume Normalization in the engine" stopped being true in Phase 34 (`EngineVolume`). The fetcher, reader, decoder, planner and output notes below still describe the code; the current text is "Phase 36: one engine" below.

FinMusic plays an original FLAC through code of its own in `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Playback/Engine/`. In this phase it is reachable only from the debug-only screen Settings › Privacy & Diagnostics › Engine Proof. `AVQueuePlayerEngine`, `StreamProxy`, `PlaybackCoordinator` and `PlaybackSystem` are unchanged, and a Release build contains none of the screen.

- **`RangeFetcher` (an actor):**
  - Range requests through a `URLSession` of its own: no cache, cookies or stored credentials; redirects refused; the token only in the `Authorization` header from `StreamSource`.
  - What arrived is kept in a sparse cache file with a random name in one fixed temporary folder, protected "until first user authentication". The folder is emptied when the proof screen opens and closes.
  - The current need is served first. The running request keeps going for a need up to `Options.reachAhead` (2 MiB) ahead of it, or the read's own `reachAhead` (the header walk uses 64 KiB, `EngineTrack.walkReachAhead`). Otherwise it is cancelled and a new one starts there.
  - The fill: on for a song as soon as the output loads it (the header and the first frames then ride one request; a picture is jumped). It is held for a following song until that song is fed.
  - Network errors are waited through, with retries.
  - On the iPhone each cancelled request costs its connection: a new request's first answer took 0.06 to 0.3 s at home and 0.1 to 3.3 s over the tailnet.
- **The FLAC reader** (plain values):
  - `FLACHeaderWalk`: the header blocks, an ID3v2 tag, a picture skipped by its length. When STREAMINFO's minimum and maximum block sizes differ, it reads the first frame's header for the fixed block size.
  - The frame search and the bisection to the frame that holds a sample.
  - `FLACLayout`.
- **`FLACDecoder`** (Apple's `AudioConverter`), facts checked on macOS 27 and iOS 18.5:
  - It refuses told block sizes outside 192...32768, so the decoder tells it the clamped sizes (in its cookie copy only).
  - Frames of more than 32768 samples decode to 0 samples on iOS, so they are refused (`frameTooLarge`).
- **`EnginePlanner`** (plain value):
  - Start at 0.5 s arrived; stall at 0.25 s left; resume at 2 s arrived past the enqueued end. At most 2 s enqueued ahead.
  - `refillHold` after an automatic flush.
  - `awaitsRenderer` after a media-services reset.
- **`EngineOutput`** (an actor on a custom serial executor, a `DispatchSerialQueue`, entered with `assumeIsolated` from the renderer's callback):
  - `AVSampleBufferAudioRenderer` and `AVSampleBufferRenderSynchronizer` on one timeline of 56,448,000 ticks per second (8 to 384 kHz).
  - A seek is a flush and a new start at a known sample; the landing frame's own first sample plus the samples dropped equals the asked sample. All 56 landings logged on the iPhone are exact.
  - The next song opens after the current one starts and joins on the tick after the last one's last sample (exact on the iPhone).
  - An automatic flush refills from the clock.
  - `recover()` replaces the renderer and synchronizer from the cached bytes at the larger of the clock and the last clock seen running. -11819 (`AVErrorMediaServicesWereReset`) asks for that rebuild; every other renderer error fails the output for good.
  - No Volume Normalization in the engine.
- **The proof** (`FinMusic/Views/Settings/EngineProof/`, `#if DEBUG`; its decisions are in the package's `EngineProof*`):
  - It takes the app player's current song (a `.direct` FLAC original), pauses the app's player, and stops itself when that player wants to play.
  - It activates the session itself, never deactivates it, and pauses on an interruption or a lost route.
  - It refuses a metered network (`isExpensive || isConstrained`).
  - Its log lines (`ENGINE-PROOF`) carry numbers and enum words only.
  - A watchdog rebuilds once when the clock hasn't moved 1 s after a start, and the rebuild rule (`EngineProofRebuild`) allows one per media reset.
- **Verified on the iPhone 15 Pro (iOS 18.5):**
  - Starts: median 0.61 s at home and 0.57 s over the tailnet.
  - Scrubs into parts not yet arrived: median 1.13 s at home and 2.64 s over the tailnet (missed: the server's first answers there).
  - Scrubs into arrived parts: 0.19 to 0.42 s, with no request.
  - Also: the join; the locked screen; AirPlay and Bluetooth; a timer, twice (after one failure in the first run, cause unknown); headphones pulled.
  - Details are in `docs/PROGRESS.md` and `docs/research/FAST_START.md` § 12.

### Phase 34 (2026-11-19 to 21): the own engine behind the app's player, for streamed FLAC originals

**Partly removed in Phase 36, increment 6:** `RoutingPlayerEngine` with its rule, crossing and reasons, `AVQueuePlayerEngine`, `StreamProxy` and `keepsNextItemsFromCompeting` no longer exist, and the Settings switch went at Phase 35's router increment. `OwnPlayerEngine`, the clock count and the rest below still describe the code; the current text is "Phase 36: one engine" below.

The engine of Phase 33 plays in the app's own player when the Settings switch **Fast Start for Originals (Beta)** (Settings › Playback, its own section below Volume Normalization; off by default) is on. `AVQueuePlayerEngine` and `StreamProxy` are unchanged, and with the switch off the queue engine gets the same calls in the same order as before.

- **`RoutingPlayerEngine`** (package, `@MainActor`): the coordinator's one `PlayerEngine`. It holds `AVQueuePlayerEngine` and `OwnPlayerEngine`.
  - **The rule** (`route(for:switchOn:networkAccess:)`): the own engine only for a `.direct` HTTP(S) source with `container == "flac"`, the switch on and an unmetered network (`PlaybackSystem.networkAccessForEngine`, metered until the path monitor has reported once). Every refusal has a reason word in the event log: switch off, local, not direct, not flac, metered, offline.
  - **Placing:** read at each placing; an item keeps its engine while it stays in the window, so a change applies from the next song. The current item's engine gets the run of following items routed the same way; the other engine is paused and emptied.
  - **Crossing:** at the end of a run the next run is loaded on the other engine (not gapless) and `.advanced(to:)` is said. A crossing into the queue engine with a streamed original holds the songs after it until it plays and its data has settled for `PlaybackCoordinator.lookAheadSettle`, as the coordinator's own hold does.
  - Events of the engine that isn't playing, or about an item placed on the other, are dropped. One log line per placed item: `item <tag> engine own` or `engine queue (<reason>)`.
  - The own engine stays among the engines that "may hold something" while it keeps a fetcher, so a reload routed to the queue engine empties it.
- **`OwnPlayerEngine`** (package, `Playback/Engine/`, `@MainActor`): one `EngineOutput` behind the `PlayerEngine` contract (`docs/research/ENGINE_PARITY.md`).
  - Commands run in order on one serial task chain with an epoch; nothing is said inside a command. Each queue item gets a tag of its own (a counter, never the track), so repeat-one and a volume change name exactly one item.
  - Times from the output's snapshot every 250 ms; `.advanced` only at a real join; `.ended` only at the real end; failures mapped on purpose (reader, decoder, sample rate → `.unsupportedFormat`; unknown length → `.server`; network kinds kept; the rest `.other`).
  - **Volume Normalization** scales each song's decoded samples before they are enqueued (`EngineVolume`; attenuation only, exact from a song's first sample and at a join), because the renderer has one volume for everything it plays.
  - **The audio session:** the clock runs only after `PlaybackSystem.activateSessionForEngine()` has answered (the existing activation, awaited); a false answer is logged and playback goes on.
  - **Recoveries:** `rebuild()` (after a media-services reset) makes a new output; a lost renderer is recovered once (`EngineProofRebuild`); the stuck-clock watchdog calls `recover()` once when the clock hasn't moved for 2 s (`defaultStuckClockLimit`) while it should, and a clock still stuck fails the item as `.other`. Neither ran on the iPhone in Phase 34.
  - **The next song** opens only when the current one is safe (`EngineOptions.NextOpen.safe` = `.whenSafe(ahead: 30, nearEnd: 30)`): its file has arrived whole or 30 s of it past the feed, at most 30 s are left, or the feed reached the end. `keepsNextItemsFromCompeting` is true, so the coordinator doesn't hold the next item back (C4). The proof screen keeps `.atStart`.
  - **The kept fetcher:** on the coordinator's reopen (`removeItems`) or a `.network` failure, the current item's fetcher is kept (`EngineOutput.stop(sparing:)`); the next item with the same queue entry and the same media (track, `.direct`, container; not the URL) takes it over with `RangeFetcher.adopt(_:log:)` (new URL and headers, backoff reset) and goes on from its cached bytes. One at most; its fill is held after 5 s without a reload, and it is closed by another load, an emptying, an end, a rebuild or after 60 s. **Since Phase 35 (increment 2)** this also holds for a network error while the song still opens: the output no longer closes that song's fetcher at once (it is let go at the next load, a stop or the output's release), so the engine keeps an open fetcher; before, the reload adopted a closed one and failed `.cancelled` (`.other`), losing a retry.
  - **Cache:** `<Caches base>/OwnEngine` (fixed name, nothing from the server), `completeUntilFirstUserAuthentication`, emptied when the engine is made; one sparse cache file with a random name per fetcher.
  - **Log lines:** numbers, enum words and item tags only, in the playback log and the Diagnostics export, including the fetcher's request lines (`own engine: item <tag> fetch #N …`).
- **`EngineOutput` additions:** load and seek in seconds; `replaceNext(_:after:)` with a partial flush from the join (`flush(fromSourceTime:)`, with a fall-back after 1 s); per-song volume.
  - **The clock count** (`ClockCount`: unknown, standing at a tick, running from a tick). `AVSampleBufferRenderSynchronizer`'s header says `setRate:time:` "updates the rate property synchronously, but the timebase is updated asynchronously", and on the iPhone `currentTime()` gave the farthest earlier time for a moment after a rate change. So the output records the tick it stopped or started at, believes a read after a run only within [from − 1 ms, from + host time since + 50 ms] (`clockSlack`) until one has moved off its start, and sets the time while the clock stands, right after a flush. Logged once per start: `clock believed after N ms, M reads set aside`.
- **Since Phase 35 (increment 3): two seams and no 64 KiB floor.**
  - **Byte sources:** `EngineByteSource` (an `Actor` protocol: `read(_:reachAhead:)`, `snapshot` as `EngineByteSnapshot`, `setFilling`, `close`); `RangeFetcher` conforms (`RangeFetcher.Snapshot` is a typealias), and `EngineOutput` owns, spares and closes sources by identity. A length not yet known is `totalLength == nil` (for converted songs, later); a local file will be complete from the start.
  - **Track readers:** `EngineTrackReader` (format, `start(at:)`, `supply`, `next()` to PCM, needs, end or failure, `secondsArrived`), chosen by `EngineSong.reader` (`EngineReaderKind`, `.flac` by default); `FLACTrackReader` is Phase 33's reader and decoder behind it. A reader reports playable samples: an encoder's delay and padding are trimmed inside it.
  - **The open reads only what it needs** when the fill is on (the loaded song, and a next song the feed already waits for): before, a song's open waited for the file's first 64 KiB in full, a floor of 64 KiB over the link's rate under the first sound (about 11 s at 6 KB/s). A next song opened ahead with the fill held still reads 64 KiB at once (small reads would each cost a request). The picture jump keeps its reach (a block ending within about 128 KiB is read through, one beyond is jumped).
  - **Log line (C8):** `own engine: item <tag> source <direct|transcode|local> <container|other|none>` for each item made.
- **Since Phase 35 (increment 4): downloads and PCM.**
  - **`LocalFileSource`:** the byte source of a file on the device (a download, the sample library): opened at init, complete from the start (its length known, no request, `lastDataAt` nil), reads clamped to the length and bounded by the output's 512 KiB fetch, `close()` ends reads with `CancellationError` and never deletes the file. An open handle keeps reading a download deleted while it plays.
  - **`PCMTrackReader` (`EngineReaderKind.pcm`):** WAV (PCM, IEEE float, extensible), AIFF/AIFC (`NONE`, `twos`, `sowt`, `in24`, `in32`, `fl32`, `fl64`) and CAF (lpcm only), told apart by their magic bytes. The walk reads chunk heads and skips other bodies without reading them; every chunk size is clamped before any arithmetic (a hostile size is a failure, never a trap). Output as the FLAC decoder's: interleaved signed integers in the device's order, 16 bit (8 and 16 bit sources) or 32 bit with the sample in the high bits (24, 32, float). Exact totals (a claimed size past the file cut to its whole frames; a WAV `data` of 0 or 0xFFFFFFFF runs to the end only when nothing follows it) and exact seeks by arithmetic; packets of up to 4096 frames.
  - **A reader-neutral failure:** `EngineFailure.unreadable(EngineReaderKind, ReadProblem)` (`notThisFormat`, `damagedHeader`, `unsupportedEncoding`, `truncated`, `noAudio`), `.unsupportedFormat` for the coordinator; FLAC's `.reader`/`.decoder` unchanged.
  - **`OwnPlayerEngine`:** an item's source is `any EngineByteSource` (a `RangeFetcher` for `.direct`, a `LocalFileSource` for `.local`); the reader from the direct container or the local file's own extension (C4: the app chose it); the kept fetcher stays for direct originals only. C8 for a download: `source local <extension>`.
  - **Removed in Phase 36, increment 6** (the router; every song goes to the own engine: "Phase 36: one engine" below). **Routing, switch on only:** streamed FLAC, WAV, AIF and AIFF originals on an unmetered network; streamed CAF stays on the current engine until Apple's parser reads Apple Lossless (the user's answer at increment 4's review); a download goes to the new engine on any network when it is FLAC, or when a 64 KiB look at its first bytes (`PCMTrackReader.canRead`) says the PCM reader takes it; any other download, and everything with the switch off, as before.
- **Since Phase 35 (increment 5a): MP3 and ADTS AAC through Apple's parser.**
  - **Readers `.mp3` and `.adts`** (`EngineAudioStreamReader`): `AudioFileStream` parses (`EngineAudioStreamParser`, a non-Sendable owner: callbacks capture nothing, packets copied inside them, the parser closed and asked nothing more after any failing call) and `AudioConverter` decodes one packet per call (`EngineAudioPacketDecoder`, 16-bit output, a drain at the end). The open walks the header in a `Sendable` function with a parser of its own.
  - **Exact positions:** each packet's output is counted from the decoder's fixed delay (MP3 529, HE-AAC 962, AAC-LC 0, as measured; a count that differs is `damagedAudio`, never garbage or a skip). MP3 totals from the LAME/Xing tag, then a bounded `iTunSMPB`, else the full length (decision C; Apple's packet table only a logged check: it is one frame long on LAME 4.0 CBR files). Seeks: CBR by arithmetic with a check; otherwise by counting frame headers from the audio start (`EngineFrameRun`; decision B: a seek past what has been counted waits for those bytes, then is exact); pre-roll 10 packets for MP3, 2 for AAC-LC, 80 for HE-AAC and HE-AAC v2 (HE-AAC was 4 until increment 5b's review: after a seek the high band was missing until the next SBR header, up to about a second).
  - **Ends:** tags after the audio (ID3v1, `TAG+`, APE, Lyrics3, an appended ID3v2) are found backwards from the file's end by small reads (`EngineAudioTail`), never read through; a tag's end is trusted only where the counted frames end exactly and no frame starts there. Frames that end cleanly before the tag's count are a normal end (the user's ruling "End where the audio ends"), the total corrected as soon as it is known: `EngineOutput.Event.totalChanged`, and `OwnPlayerEngine` sends `.ready` again with the new duration. A download's open counts up to 32 MiB of frames.
  - **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **Routing, switch on only:** streamed `mp3` and `aac` originals on an unmetered network; `.mp3`/`.aac` downloads when the reader's own header step on the file's first bytes passes. M4A and the other MP4 files, and streamed CAF, wait for increment 5b.
- **Since Phase 35 (increment 5b): the MP4 family and CAF through Apple's parser.**
  - **Readers `.mp4` and `.caf`** (`EngineAudioFileReader`): M4A, M4B, MP4, MOV and CAF holding AAC (LC, HE, HE v2) or Apple Lossless, mono or stereo. The app's own walks find the header's parts (`EngineMP4Walk`: `ftyp`, the whole `moov` wherever it lies, the `mdat` head; `EngineCAFWalk`: the chunks up to `data`, and a `pakt` after the audio) and hand them to `AudioFileStream` in the order it needs, so a `moov` after `mdat` and a packet table after the audio are read (the user's answer "Always": every MP4 file's `moov` is given first). Audio is then fed from `AudioFileStreamSeek`'s byte with the discontinuity flag; the decode accounting is shared with increment 5a (`EngineDecodeCursor`). Apple Lossless is 16-bit, or 32-bit with the sample in the high bits; its source bits come from the format flags or the magic cookie.
  - **Checked before Apple's parser sees a header** (it walks every sample a table claims: one call ran for minutes on a hostile `stsz`): `EngineMP4Movie.sampleTablesFit` (every track: each table fits its box, one table of a kind, the chunks hold the samples, no packet over 1 MiB), `soundChunksAscend`, a `moov` of at most 32 MiB, no `moof`; `EngineCAFWalk.packetTableFits`; rates and counts converted with `Int(exactly:)` before any arithmetic. A header that fails is a failure step (`damagedHeader` or `unsupportedEncoding`), never a trap or a wait.
  - **MOV** (the user's answer "Rewrite its header"): `EngineMP4Movie.isoMovie(fromQuickTime:)` turns each `mp4a` sound description from QuickTime version 1 into ISO's (16 bytes dropped, `wave`'s inner `esds` lifted, every parent size fixed, the brand `M4A `); other tracks stay as they are. Refused: a version 2 description, a sound track that isn't `mp4a`, a MOV without `ftyp`.
  - **Totals and gapless:** Apple's packet table (from `iTunSMPB` or the edit list; HE counts doubled), else `stts`, else every packet. With neither `iTunSMPB` nor an edit list an AAC file takes Apple's 2112 samples of priming (the user's answer "Follow Apple"), so its total equals Apple's file reading. Apple Lossless with no total ends where the decoder cuts its last packet, the total corrected there (`.totalChanged`).
  - **The user's answers at the review:** a picture or video track is read past and the sound plays, for MP4 and MOV; more than 2 channels are refused here (`unsupportedEncoding`) until the channel layout is carried to the renderer, **a task before Phase 36**; a streamed file whose codec the engine can't read fails its first open and comes back as a converted song (the app knows the container, not the codec).
  - **Requests of a stream:** `moov` first: one for the open and the audio. `moov` after `mdat`: three. A scrub into a part not yet arrived: one, at the packet's byte (Apple Lossless) or the pre-roll's.
  - **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **Routing, switch on only:** streamed `m4a`, `m4b`, `mp4`, `mov` and `caf` originals on an unmetered network; downloads when the reader's header step passes. The router keeps the last 64 answers by path, size and modification date (`RoutingPlayerEngine.ownEngineReads(localFile:)`), because Apple's parser needs about 0.2 s for a 10-hour audiobook's table and the rule is asked at every queue change.
- **Since Phase 35 (increment 6a): converted songs.**
  - **The source** (`ProgressiveFetcher`, an actor, the third `EngineByteSource`): exactly one request ever (`GET` the source's URL, no `Range`, `Accept-Encoding: identity`, the token only in the header, redirects refused, the session set up as `RangeFetcher`'s), the bytes kept in a cache file as they arrive, with no cap (the user's answer "Keep all of it"). No retry and no second request, so nothing that starts at 0:00 can be spliced in (C2); each fetcher's request gets a fresh `playSessionId` (`OwnPlayerEngine.withFreshPlaySession`), because the server replays the job of a repeated one. `isProgressive` is true: only such a source may be opened without a length.
  - **The end** (the user's answer "Treat it as the end"): `URLSession` reports no error for some cuts (a clean close between two chunks; any close of a body without chunking), so the fetcher counts ADTS frames as they arrive. A transfer that ends without an error on a whole frame is complete and its length known (a body whose end can't be checked, one that isn't ADTS or has more than 8 or invalid ID3v2 tags, never ends cleanly); one that ends inside a frame, with a transport error or after 15 s of silence is `.network`, kept for good. 401 is `.sessionExpired`; 206, a refused redirect, an encoded body, `Content-Length: 0`, 404 and 5xx are `.server`.
  - **The reader** is 5a's ADTS reader with the length unknown at the open (`EngineTrackReader.learn(fileLength:)`, told through `EngineTrack.supply(_ fetched:)` once the source knows it; an empty read is no longer an error by itself: each reader says `truncated` in its own word). A scrub inside what arrived counts frame headers from the start and lands on the sample (an hour is counted in about 20 ms on the Mac).
  - **A dead transfer plays out:** the output stops feeding, plays what is enqueued and fails when the clock gets there (at once, without a start, when less than the start threshold is enqueued), so each reopen by the coordinator starts further in and five tries without a start give up. The range path (`RangeFetcher`: retries, the wait) is unchanged.
  - **The one coordinator change (C3):** `PlayerEngine.canSeekInPlace(to:)` (false by default; stream seconds). `PlaybackCoordinator.seek` asks it for a delivery that can't seek by itself; true: `engine.seek` in place; false, a target before the stream's start, or a seek the engine then refuses (only the latest one): the reopen at the position, as before. For `.direct`, `.local` and the queue engine nothing changes.
  - **`OwnPlayerEngine`:** `.ready(id, duration: nil)` for a converted song (its counted total is the rest of the song from the start position, not the song's length); the next converted song is fetched whole once its open starts and is kept across a reopen (`parkedNext`, as the queue engine parks); `checkStreams()` and `appBecameActive()` tell the fetchers (`noteAppActive()`: a transfer silent for longer than the idle timeout gets 1 s to bring a byte, then fails), so Play after a suspension has sound at once from what arrived.
  - **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **Routing, switch on only** (the user's answer "Every network now"): a converted song goes to the own engine on unmetered and metered networks; originals on a metered network stay on the queue engine until the router's increment, so one queue can cross between the engines.
  - **Measured on the user's server (2026-11-24, read-only probe `LiveTranscodeProbeTests`):** chunked over HTTP/1.1; the answer after 0.12 to 0.19 s; 30 s of audio in 0.42 s; every stream ends on a whole frame and is 57 to 67 ms longer than the library's run time; a start in the middle lands within about 2 ms; a client that reads nothing for 60 s gets the rest whole afterwards; **a start within a song's last 5 s returns its last 5.056 s** (open: a reopen there replays up to 5 s, as the queue engine does today).
  - **Decoder restarts:** a start at packet 0 makes a new `AudioConverter` (`EngineAudioPacketDecoder.renew()`): a reset one differed at sample 0 for AAC from `ffmpeg`'s encoder. After any other seek the position is exact and the values are within a tolerance that grows as the bit rate falls (up to 1,100 of 32,768 at 128 kbit/s), new and reset converters alike.
- **Since Phase 35 (increment 6b): converted songs reconnected in place, and no replay near the end.**
  - **A reopen within 10 s of a song's end** (the server answers any start in the last 5 s with the last 5.056 s): on an engine that says `canStartInsideStream(of:)` (the own engine, for a converted song; false by default and for the queue engine, whose calls are unchanged), the coordinator asks for `max(0, runTime − 10)` and sets `PlayerItemSpec.startPosition` to the position inside that stream (`PlaybackCoordinator.openWindow`, `endZone`).
  - **A converted transfer that dies** (at Play after a pause, at the app's return, or while the song plays): the own engine says `.transferLost`; the coordinator's `continueCurrentIfLost()` asks a new conversion from where the kept whole frames end (`continuationPoint()`, `continueCurrent(with:)`), unless that is in the last 10 s, the length is unknown, or the source would differ in kind or bit rate. `ProgressiveFetcher.continueTransfer(with:)` cuts back to the last whole frame, makes one new request, drops the overlap frames and appends the rest: the reader, the item's times and seeks see one stream. The server cuts `startTimeTicks` to whole milliseconds (measured), so the overlap (2 to 16 frames) is chosen where a frame edge lands on a whole millisecond: 0 samples off at 48 kHz, at most about 2 at 44.1 kHz. A continuation that repeats the stream's start byte for byte, has another format, or fails before its join leaves the song to 6a's play-out and reopen. Only whole frames are handed to the reader past what it needs (`EngineByteSource.read(_:aheadTo:)`), so no reader holds part of a frame at the join.
  - **Not caught** (the user's answer "Cheap check is enough"): a server that ignores the start for a song first opened mid-way, or starts later than asked. To be confirmed on the iPhone: the join by ear, and what a suspension does to the connection.
- **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **Since Phase 35 (the router increment, 2026-11-25): the own engine is the default; the switch is gone** (decisions 5 and 6; the user's answers of 2026-11-25). Every bullet above that says "switch on only" now holds without the switch, and on every network.
  - **The rule** (`RoutingPlayerEngine.route(for:networkAccess:)`, no `switchOn`): a streamed original whose container the own engine reads, and a converted song, go to it on an unmetered and a metered network; offline a streamed song is `.queue(.offline)`; a download goes to it when its header step passes, on any network. The queue engine (`AVQueuePlayerEngine`, unchanged, with `StreamProxy`) plays only what the own engine refuses: a download it can't read (more than 2 channels, ADPCM WAV, another codec; "Old player until Phase 36"), a streamed container it has no reader for (`.queue(.notFLAC)`), a source that isn't HTTP(S) and isn't a download. A codec it can't decode inside a container it reads fails the first open and comes back as a converted song ("Keep as is").
  - **The queue reasons `switch off`, `metered` and `not direct`** are no longer said; the words stay in `QueueReason` and `scripts/pass_lines.py` for older exports.
  - **Settings:** the row "Fast Start for Originals (Beta)" and its footer are removed; `PreferencesModel` deletes the saved key `fastStartForOriginals` when it is made.
  - **Phase 36** removes the queue engine and the proxy, after the channel-layout task (more than 2 channels) lets the own engine read those downloads.
- **Partly removed in Phase 36, increment 6** (the router and the queue engine are gone; the homes described here are the current rules: "Phase 36: one engine" below). **Since Phase 36 (increment 1, 2026-11-26): every streamed song on the own engine, also offline** (decisions 3 and 4). `RoutingPlayerEngine.route(for:)` no longer reads the network: a `.direct` or `.transcode` source over HTTP(S) goes to the own engine.
  - A song with no container is read as FLAC (one request; the user's "Keep the FLAC try"). A container without a reader is refused without a request. Either refusal is `.unsupportedFormat`, and the coordinator's `RecoveryPolicy` brings the song back as a converted one.
  - Offline, a fetch fails `.network` and `handleFailure` waits for the network, as with the queue engine. The current song never opens offline, because `load` waits first. A look-ahead song that fails is dropped from the window and opened at its turn.
  - `PlaybackSystem.networkAccessForEngine` is gone. The queue engine now gets only downloads the own engine can't read, and sources that are neither HTTP(S) nor downloads (which tests make and the app doesn't).
- **Since Phase 36 (increment 2, 2026-11-26): the channel layout** (decision 1). `EngineSampleBuffers.format(_:layout:)` attaches each track's `EngineChannelLayout` to the renderer's format description. Mono and stereo are built as before; 3 to 8 channels carry a layout:
  - **FLAC:** the speakers of a `WAVEFORMATEXTENSIBLE_CHANNEL_MASK` comment, else FLAC's order by count; a comment block over 16 KiB that isn't read gives none.
  - **PCM:** the WAV mask, AIFF `CHAN`, CAF `chan`.
  - **AAC and Apple Lossless (ADTS, MP4, CAF):** the decoder's output layout, which wins over a file's `chan` (they can disagree).
  - **The checks:** every layout passes Apple's `ValidateChannelLayout` and names exactly the stream's channels, else none is attached. `kAudioChannelLayoutTag_Unknown` is never sent (it stopped the renderer's clock on the Mac). The renderer's default spatialization stays (the user's answer).
  - **What it changes:** the MP4/CAF reader takes 1 to 8 channels, so 5.1 AAC and Apple Lossless downloads play on the own engine.
- **Since Phase 36 (increment 3, 2026-11-26): other codecs through Apple's converter, and every download on the own engine** (decision 2, "Apple's decoder first"; the API gotchas in `phases/36-engine-only.md` › "Read for increment 3").
  - **`PCMCodecTrackReader`** (behind `PCMLayout.makeReader()`; reader kind `.pcm` or `.caf`): µ-law and A-law (WAV, also `WAVE_FORMAT_EXTENSIBLE`; AIFC; CAF; 1 to 8 channels), IMA4 (AIFC, CAF; 1 or 2), DVI/IMA ADPCM and Microsoft ADPCM (WAV, CAF; 1 or 2) and GSM 6.10 (WAV, CAF; mono), decoded by `EngineAudioPacketDecoder` several fixed-size packets a call (`decode(_:packets:)`). Microsoft and DVI ADPCM get Apple's WAV cookie form (`frma`, the `fmt ` body, a terminator); the SDK has no Microsoft ADPCM constant (`0x6D730002`, as Apple's reading).
  - **`PCMHeaderWalk`** tells a codec from PCM and checks each codec's packet size and samples per packet itself (Apple's converter checks only some); it reads `fact`, and for a codec CAF its `kuki` and a `pakt` before the audio (a `pakt` after it through the CAF open). Every size clamped first.
  - **Exact:** no decoder delay; totals are whole packets, a WAV `fact` that ends inside the last block cuts the padding (Apple's reading ignores `fact`; the user's "Trust fact"), AIFC's `COMM` counts packets, a CAF `pakt` gives valid frames and priming. Starts and seeks by arithmetic: a new converter at packet 0, a reset elsewhere, pre-roll 0 except GSM 6.10's 2 packets (the user's answer after the review). A failing converter call or a frame count other than the packets' is `damagedAudio`.
  - **Refused at the open** (`.unsupportedFormat`, then the converted song online and waiting offline, C2): MACE, QDesign, MP3 in WAV (`0x55`), ADPCM of more than 2 channels or GSM of more than 1, ADPCM in `WAVE_FORMAT_EXTENSIBLE`, headers that don't fit together. A codec CAF's failures say `.caf`.
  - **Removed in Phase 36, increment 6** (the current text is "Phase 36: one engine" below). **The router:** a download goes to the own engine whenever its extension has a reader (every allowed one has), unread; `.queue(.local)` for a download can no longer happen in the app. The sniffs (`EngineReaderKind.canRead(localFile:)`, `RoutingPlayerEngine.ownEngineReads` and its cache, the readers' `canRead(fileAt:)`) are removed. Downloads the own engine still can't read (a MOV with a version 2 sound description, fragmented MP4, other codecs inside MP4 or CAF, RF64, a cut header…) play converted online and wait offline (the user's "Accept, count first": counted in the library before increment 6).
  - **Streamed** WAV, AIFF and CAF originals in these codecs play as originals too.
  - **Log lines (increment 3):** `opened: … codec <EngineCodec>` (`flac pcm mp3 aac heAAC heAACv2 appleLossless uLaw aLaw appleIMA4 imaADPCM msADPCM gsm610 other`), `unsupported format: <reader> <problem>` and `unsupported format ahead: …`; `scripts/pass_lines.py` counts opens per codec, refusals once per song, refusals ahead and the converted retries after them.
- **Since Phase 36 (increment 4, 2026-11-27): the slow-link start** (decision 5; the API gotchas in `phases/36-engine-only.md` › "Read for increment 4"; the user's answers there).
  - **The rule** (`EnginePlanner`, `Engine/EngineStartMargin.swift`): after the base rules (a start 0.5 s arrived; a resume 2 s past the enqueued end), a clock that stands waits until `stallLow + (1 − 0.9 × rate) × min(10 s, the seconds left in the song being fed)` is ahead of it, when the measured rate (song seconds arrived per wall second) is known and below 1. At most 8 s past the moment the base rule first held; a margin that let the clock go stays given for that wait. It applies to load, scrub, refill and recovery starts and to resumes after a stall, not to Play after a pause.
  - **The measurement** (`EngineArrivalMeter`, inside the pure planner, from `Feed.wallTime` on `ContinuousClock`): song seconds arrived ahead of the standing clock (enqueued plus bytes), counted from the first look where they grew by 0.1 s or more (the first byte's wait and the first lump left out), over the last 2 s, unknown until 0.5 s of growth; a fall of more than 0.5 s, a seek, any new generation (a refill, a recovery, a replaced next song) or a new stall starts it again.
  - **Unchanged:** a song arrived whole (`arrived`), an unknown rate (`unknown`) and a rate of 1 or more (`fast`, judged on the raw rate) start by the base rule alone, so a link that keeps up waits no longer than before; downloads are complete and never wait; a running clock and gapless joins are never stopped. A first lump that alone meets the base rule starts as before (the user's "Keep, read the iPhone").
  - **On in the app only:** `OwnPlayerEngine.appOptions(_:)` (`.safe` look-ahead and `startMargin = .app`, used by its convenience init; a test pins it); off by default for the Engine Proof screen and the output's own tests. The coordinator's 20 s stall watch doesn't fail a waiting song: bytes keep `lastDataAt` fresh and the cap is below it.
  - **Log lines:** `own engine: item <tag> margin <arrived|unknown|fast|slow|capped>: rate …, song … KB/s, buffer … s, margin … s, waited … s (<load|seek|refill|recovery|resume>)`; `EngineOutput.Event.resumed` carries the margin. `scripts/pass_lines.py` splits starts and scrubs by margin word and adds rows for the margin waits, rate over song rate, and stalls within 10 s of a start or scrub.
- **Since Phase 36 (increment 5, 2026-11-27): the AAC 128 fallback** (decision 6, "After two tries" and "This song only").
  - **The rule** (`ConnectionFallback`, pure, beside `RecoveryPolicy` in `Playback/PlaybackRecovery.swift`): from the third try on, a song is asked for as the server's conversion at `AudioQuality.aac128`. The first open is try 1, retry attempt 1 try 2, retry attempt 2 try 3: the first retry that verifies the server's addresses again. It applies when every failed try since the song last played was `.network` and none came from a download (`ConnectionFallback.Streak`), the try's address check answered, `isNetworkAvailable` holds, and the song isn't already asked for at AAC 128.
  - **The coordinator:** `load(at:reverify:)` decides it after a reverified `streamClient(for:reverify:)` answers and before the window opens. The current song (index 0) is then asked with `forceTranscode` and `.aac128`, also for a scrub's reopen, the last-seconds start and a continuation; the songs after it keep `streamQuality`. Delays, positions, the number of tries and the give-up are unchanged. The streak starts again whenever `attempt` is 0 (a new song, the song plays, a returning network, Play). Offline failures spend no try and aren't counted.
  - **How long:** `playsAtFallbackQuality` (public, observed) is true from that try for that song. It stays through pause, Play, a scrub, a later stall, a returning network, another verified address and "Try Again" after the give-up. It ends when another song is current or the same song starts again from its beginning (tapped again, repeat one; both go through `beginSong()`), on a scope change (sign-out, account switch, `deleteData`: `resetQueue()` calls `beginSong()`, which also clears `forceTranscode`, `skipLocal` and `transcodeFailed`; `tearDown()` alone keeps them, for `mediaServicesWereReset()`), on a relaunch (not saved), and when the song's download finishes: the next reopen plays the file (the fallback doesn't keep a download out, unlike `forceTranscode` and `skipLocal`).
  - **The app:** the big player shows "Lower quality · slow connection" (`PlaybackCoordinator.fallbackQualityNote`, `FinMusic/Presentation/PlaybackStatus+Text.swift`) in place of the "Converted to AAC … kbps" line, when no status note shows ("Reconnecting…", "Loading…" and failures keep priority). The mini player is unchanged.
  - **Log lines:** `fallback aac128 chosen (connection), try <n>, network failures <n>`; `fallback aac128 plays <tag>` (the song's first sound, once); `fallback aac128 gave up (<failure>), try <n>`; `fallback aac128 ended (local)` (the download took over). The open line's `quality` is the quality asked for that item. `scripts/pass_lines.py` adds the row "connection fallbacks: chosen N, played N, gave up N, ended by a download N".
- **Since Phase 36 (increment 6, 2026-11-27): one engine; the previous player, the stream proxy, the router and the look-ahead hold removed** (decisions 7, 8, 9 and 11; corrections C5 to C8).
  - **The composition:** `PlaybackFactory` hands `OwnPlayerEngine` to `PlaybackCoordinator` directly, with the same cache folder (`Caches/OwnEngine`), the audio-session link and the event log. `PlayerEngine` stays as the test seam (`FakePlayerEngine`, the engine tests).
  - **Removed:** `RoutingPlayerEngine` with `QueueReason`, `AVQueuePlayerEngine` (with its end guard after a seek), `StreamProxy`, `GaplessMeter`, `ADTSFrames.Index` (`ADTSFrames.sampleRates` stays for `EngineFrameRun`), and the comments that named them. No cache folder went with them: the proxy kept songs in memory and the queue engine wrote no files (C6, read in the removed code).
  - **The coordinator:** the look-ahead hold is gone (`holdLookAhead`, `releaseLookAhead`, `lookAheadSettle`, `lookAheadHeld`, and the protocol's `keepsNextItemsFromCompeting(with:)`). Every window the coordinator opens gives the engine the current song and the next ones in one `setItems`; the own engine opens the next song only once the current one is safe (`EngineOptions.NextOpen.safe`), as before. `appBecameActive`, `checkStreams`, `removeItems(keepingDownloadOf:)`, `rebuild` and the stall watch stay (the own engine uses them). Proven unchanged by `EngineLookAheadTests` (the next song comes with the current one at a load, while it still waits for its bytes, after a scrub that opens it again and after a recovery), run before and after the removal.
  - **Sources no stream client of the app makes** (C5): a streamed source that isn't HTTP(S) fails on the own engine as its fetcher meets it (a streamed original's file URL `.server`; a converted song's file URL and another scheme `.network`), a download that isn't a file URL `.other`, a download whose extension has no reader `.unsupportedFormat` at once; the coordinator retries or converts and never skips (`OwnPlayerEngineLocalTests`, `EngineHomesTests`).
  - **Tests:** `PlayPauseStateTests` rewritten on the own engine and the fake renderer; the app's `LiveDownloadTests` and `LiveArtworkTests` use the own engine; the previous player's, the proxy's, the router's and the hold's tests deleted with the code; the library probes of the old playback probe kept as `LiveMediaProbeTests`. `scripts/test-fast.sh` runs the whole package suite (its `--with-proxy` option is gone); `scripts/gapless.sh` is deleted.
  - **Older exports:** `scripts/pass_lines.py` still reads the router's lines and queue-reason words (decision 11); in a newer export, which has none, an item with the own engine's source line counts as on the own engine.
- **`EnginePlanner`:** neither a start nor a resume while the stall rule would stop the clock again at once (`wouldStall(from:feed:)`); a refill's hold ends once more than the stall point is enqueued past it.
- **Partly removed in Phase 36, increment 6** (`keepsNextItemsFromCompeting(with:)`). **Additive changes elsewhere:** `StreamSource.container` (lowercased, set for a direct source); `RangeFetcher.Snapshot.lastDataAt`; `PlayerEngine.keepsNextItemsFromCompeting(with:)` (false by default; the coordinator's one changed condition).
- **Verified on the iPhone 15 Pro (iOS 18.5), three runs:** starts at home median 0.70 s; scrubs into parts not yet arrived at home median 0.73 s; arrived parts 0.07 to 0.12 s; joins, the Lock Screen, a timer and an alarm, the locked screen, AirPlay, AirPods, headphones pulled, the switch off. Missed: starts over the tailnet (median 3.00 s), mostly the second request's first byte. The pass-line table is in `docs/PROGRESS.md` › Phase 34; the numbers also in `docs/research/FAST_START.md` § 13.

### Phase 36 (2026-11-26 to 27): one engine — playback as it is now

This section is the playback chapter as it stands at the end of Phase 36: FinMusic plays every song through its own engine (`OwnPlayerEngine`) and nothing else. It is written from the code (`Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Playback/`, `FinMusic/Composition/PlaybackFactory.swift`, `FinMusic/Playback/PlaybackSystem.swift`) and `docs/PROGRESS.md` › Phase 36. The sections above (Phase 04, 18, 25, 27, 30, 33, 34 and the "Since Phase 3N" bullets) stay as the record of their time; where one describes code removed in Phase 36 it carries a marker, and where they disagree this section holds. The numbers measured on the iPhone are in `docs/research/FAST_START.md` § 15.

- **The pieces and who owns what:**
  - **`PlaybackFactory`** (app, an enum) makes one `OwnPlayerEngine` and gives it to the coordinator. The engine's cache folder is `<Caches base>/OwnEngine` (fixed name, nothing from the server, `completeUntilFirstUserAuthentication`, emptied when the engine is made). The engine asks for the audio session through a weak `PlaybackSystemLink`. For the real library one `PlaybackEventLog` is set on the coordinator and on the engine.
  - **`PlaybackSystem`** (app, `@MainActor`): the audio session (category `.playback`, policy `.longFormAudio`; activation runs off the main actor and `activateSessionForEngine()` awaits it), interruptions, a lost route (`outputRouteLost()`), a media-services reset, the remote commands and Now Playing, the path monitor (`isNetworkAvailable`, `networkBecameAvailable()`), and a background task while a recovery runs. The app sets `coordinator.streamQuality` from the network (a metered network takes the user's cellular quality).
  - **`PlaybackCoordinator`** (package, `@MainActor @Observable`): the queue, the window (the current song and the next two, `lookAhead` 2), the choice of source for each song, `RecoveryPolicy`, `ConnectionFallback` and the stall watch. It holds one `any PlayerEngine`.
  - **`PlayerEngine`** (protocol, `@MainActor`): the contract the coordinator uses (`setItems`, `removeItems(keepingDownloadOf:)`, `play`, `pause`, `seek`, `setVolume`, `rebuild`, `appBecameActive`, `checkStreams`, `lastDataAt`, `canSeekInPlace`, `canStartInsideStream`, `continuationPoint`, `continueCurrent`, and the events). It stays as the test seam: the coordinator's tests use `FakePlayerEngine`, and `docs/research/ENGINE_PARITY.md` § 11 says where each rule stands.
  - **`OwnPlayerEngine`** (package, `@MainActor`): one `EngineOutput`, one item per song with a tag of its own, every call to the output in order through one task chain, nothing said inside a command, the time from the output's snapshot every 250 ms, the kept fetcher of a failed item (`kept`, for the reload of the same entry) and the next converted song set aside (`parkedNext`), the stuck-clock watchdog (2 s, `recover()` once) and `rebuild()`. It chooses the source and the reader of each item (`item(for:)`, `readerKind(for:)`).
  - **`EngineOutput`** (actor; its executor is the serial queue the renderer calls back on): the feed, the start, stall, resume and end decisions (`EnginePlanner`, a pure `Sendable` struct, with `EngineTimeline` and `EngineArrivalMeter`), the songs' readers and sources, one timeline of 56,448,000 ticks per second (8 to 384 kHz; another rate fails `.unsupportedSampleRate`). It owns each source it is given and closes it when the song goes.
  - **The renderer:** `EngineSampleBufferRenderer` (behind `EngineRendering`; not `Sendable`, used only by the output's executor) is Apple's `AVSampleBufferAudioRenderer` on an `AVSampleBufferRenderSynchronizer` whose rate change doesn't wait for "sufficient media data": the engine's own start rule decides. Tests use a recording fake renderer with a clock of its own.
  - **The byte sources** (`EngineByteSource`, all actors): `RangeFetcher` (a streamed original, by range), `ProgressiveFetcher` (a converted song, one request), `LocalFileSource` (a download). Every cache file is `<UUID>.rangecache` in the engine's folder; no file name comes from the server.
  - **The readers** (`EngineReaderKind`; plain classes owned by the output actor, made from `Sendable` header values; none fetches: `next()` says which bytes it needs):
    - `flac`: `FLACTrackReader` (its own header walk, frame search and seek; Apple's `AudioConverter` decodes).
    - `pcm`: `PCMTrackReader` (WAV, AIFF/AIFC, CAF with linear PCM, by arithmetic) and, for µ-law, A-law, IMA4, DVI and Microsoft ADPCM and GSM 6.10 in WAV, AIFC or CAF, `PCMCodecTrackReader` (Apple's converter).
    - `mp3`, `adts`: `EngineAudioStreamReader` (Apple's `AudioFileStream` parser and `AudioConverter`).
    - `mp4`, `caf`: `EngineAudioFileReader` for AAC (LC, HE, HE v2) and Apple Lossless in M4A, M4B, MP4, MOV and CAF.
    - Every decoded song is interleaved PCM; its channel layout (`EngineChannelLayout`) goes into the renderer's format description.
  - **Isolation in short:** coordinator, engine, `PlaybackSystem` and the factory's link on the main actor; the output and each fetcher and local source actors; readers and the renderer owned by the output's actor; the planner, headers, layouts, `RecoveryPolicy` and `ConnectionFallback` plain values.
- **The path of a song, by source kind.** The coordinator chooses (`openWindow`): a finished download of the song unless `skipLocal` or `forceTranscode` is set, else the stream client's source (`JellyfinStreamClient.source`): `.direct` when the container is in `DirectPlayPolicy.containers` (`flac mp3 m4a m4b mp4 mov aac wav aif aiff caf`, or none given), quality is Original and the song isn't forced; else `.transcode`, `GET Audio/<id>/stream.aac` with `audioCodec=aac`, the bit rate of the quality (256 or 128 kbit/s), a new `playSessionId` and `startTimeTicks` for a start. The engine reads the container word, not the codec.
  - **A streamed original** (`.direct`, `RangeFetcher`):
    - Range requests from the exact URL, the token only in `Authorization`, redirects refused, no cache, cookies or stored credentials, an idle timeout of 15 s.
    - The header walk and the first frames ride one request (a picture is jumped), and the request goes on into the audio (the fill). The running request serves a need up to 2 MiB ahead of it; any other need cancels it and starts a new one there.
    - A `.network` failure is retried by the fetcher (1, 2, 4, 8, 16 s, then every 30 s) and the output waits through it. A scrub into an arrived part makes no request.
  - **A converted song** (`.transcode`, `ProgressiveFetcher`): the server's progressive ADTS AAC, status 200, no length, `Range` ignored.
    - One request from the first byte, kept as it arrives with no cap. There is no retry (a new answer would start at 0:00). A body that ends on a whole frame is the song's end; one that ends inside a frame or with an error is `.network` for good.
    - A transfer that died plays out what is enqueued and then fails, so the coordinator opens the song again at its position.
    - **A scrub** inside what arrived is made in place (`canSeekInPlace`: the part has arrived, 2 s clear of the end of what arrived). A scrub beyond it is a reopen (`reopenCurrent`): a new conversion from the target.
    - **The last 10 s** (`endZone`): a start or reopen there asks a conversion from 10 s before the end and starts inside it (`canStartInsideStream`), because the server answers any start in the last 5 s with the last 5.056 s.
    - **The continuation** of a dead transfer: `.transferLost` → `continueCurrentIfLost()` → `continueCurrent(with:)`, a new conversion joined after the last whole frame; not in the last 10 s.
  - **A download** (`.local`, `LocalFileSource`):
    - The file's extension, which the app chose from the file's signature (`AudioFileExtension`: `flac mp3 m4a wav aiff caf aac`), picks the reader.
    - No request, no server needed, complete from the start. A download that fails sets `skipLocal`, and the retry uses the server.
  - **Which formats play as they are, which are converted:**
    - As originals: FLAC; WAV, AIFF and CAF with linear PCM or one of the codecs above; MP3; ADTS AAC; M4A, M4B, MP4 and MOV with AAC or Apple Lossless; CAF with either; 1 to 8 channels (the renderer gets a layout for 3 to 8 when Apple's check takes it, none otherwise; mono and stereo as always).
    - Converted: every container not in the list (Ogg, and an MP4-family song whose container word is the server's list `mov,mp4,m4a,3gp,3g2,mj2`: R36-1 *(since Phase 32, increment 5: read as MP4, R36-1; see "Phase 32" below)*), and any song the coordinator forces (below).
    - **An unsupported format** fails `.unsupportedFormat`: a reader's or decoder's refusal at the open (MACE, QDesign, MP3 in WAV, ADPCM of more than 2 channels, a fragmented MP4, more than 8 channels, a damaged header, a rate outside 8 to 384 kHz, and others), or a download whose extension has no reader.
      - `RecoveryPolicy` opens the song again at once as a converted song (`forceTranscode`). Offline, `load` waits for the network (`.waitingForNetwork`, the line "Offline · not downloaded") and spends no try.
      - A converted song that fails `.unsupportedFormat` gives up with a message. Never a skip.
    - **A source with no container** is read as FLAC on one request: a FLAC plays as the original, anything else fails `.unsupportedFormat` and comes back converted (the user's "Keep the FLAC try").
    - **A container with no reader** is refused without a request. `DirectPlayPolicy.containers` and `EngineReaderKind.forContainer` list the same words, so the app doesn't make such a source today; a test does.
    - The library counted on 2026-11-27 (`LiveLibraryFormatProbeTests`, read-only): 980 songs; 970 read as originals (935 FLAC, 18 MP3, 17 WAV, all stereo), 0 refused, 10 converted (8 Ogg, 2 AAC under the MP4-family word).
- **Starts, scrubs, the look-ahead song and joins:**
  - **A start** (a pick, a scrub's reopen, a recovery):
    - The coordinator opens the window in one `setItems` and says `play()`. The engine says `.waiting` at once and awaits the audio session; the output opens the song's header with the fill on.
    - The clock starts when 0.5 s of audio has arrived from the start position (`startThreshold`), after the slow-link rule below. `.playing` follows when the clock moves with audio enqueued.
  - **A scrub in place** (`seek(to:)`: an original, a download, or a converted song's arrived part): a flush and a new start at the asked sample; the reader's first PCM begins exactly there. `.time` is dropped meanwhile (`pendingSeek`). A scrub just after a join is refused, and the coordinator plays on.
  - **The look-ahead song:**
    - The window holds the current song and the next two; the engine uses the first two and ignores the rest.
    - The next song is opened (its header fetched) only once the current one has started and is safe (`EngineOptions.NextOpen.safe`: its file whole, or 30 s of it past the feed, or at most 30 s left, or the feed at its end). Its fill is held until it is fed, so nothing competes with the current song.
    - A next song that fails (no network, a refusal) is dropped from the window (`lookAheadSuspended`) and opened again at its turn; a refusal then is the failure of the current song.
    - `EngineLookAheadTests` pin that the next song comes with the current one at a load, while the current one waits for bytes, after a scrub's reopen and after a recovery.
  - **Joins:**
    - Each reader counts exact playable samples, the encoder's delay and padding left out: LAME/Xing or `iTunSMPB` for MP3; `iTunSMPB`, the edit list or the packet table for AAC and Apple Lossless; sample counts for FLAC and PCM.
    - The next song's first sample is placed on the tick after the last one's last sample, whatever its rate. `.advanced` is said only at a real join, `.ended` only at the real end. A queue edit after a join flushes from the join tick (`replaceNext`, with a fallback after 1 s).
    - Each song has its own format description and the timeline counts in ticks whatever the rate (`everyRateFrom8To384KilohertzLandsOnWholeTicks`). Two sample rates in a row are covered only by the opt-in real-renderer suite (`twoSongsOfDifferentRatesPlayOn`; passed on 2026-11-27, a join from 44.1 kHz into 96 kHz on the expected tick); NOT VERIFIED on the iPhone.
  - **Volume Normalization:** the coordinator gives each item its volume (`VolumeNormalization.volume`: the song's or album's gain, attenuation only). The engine scales each song's PCM before it is enqueued (`EngineVolume`), exact from the first sample and at a join; a change is enqueued again from the clock and heard at once (iPhone run 1: pass).
- **The slow-link start** (decision 5; `EngineOptions.StartMargin.app`, on in the app's player only, through `OwnPlayerEngine.appOptions(_:)`):
  - On top of the start rule (0.5 s) and the resume rule (2 s past the enqueued end), a clock that stands waits until the audio arrived ahead would last `horizon` 10 s (or to the song's end) at 0.9 × the measured rate, when that rate is known and below 1: `stallLow + (1 − 0.9 × rate) × min(10 s, seconds left)`.
  - The wait is at most `cap` 8 s past the moment the base rule first held.
  - The rate is song seconds arrived per second over the last `window` 2 s of the wait, counted from the first growth of 0.1 s or more, and unknown until 0.5 s of growth (`EngineArrivalMeter`).
  - It applies to a load, a scrub, a refill and a recovery start and to the resume after a stall, not to Play after a pause. A song that has arrived whole, an unknown rate and a rate of 1 or more start by the base rule alone (`arrived`, `unknown`, `fast`); a download never waits.
- **Stalls, resumes, retries:**
  - The output stops the clock when 0.25 s is left (`stallLow`) and resumes it once 2 s has arrived past the enqueued end (`stallResume`; at most 2 s is enqueued ahead); the engine says `.waiting` and then `.playing`.
  - **The stall watch** (coordinator): `.waiting` arms a 20 s timer (`RecoveryPolicy.stallTimeout`) counted from `lastDataAt`, so a song whose bytes still arrive isn't ended; one that is quiet for 20 s fails `.network`.
  - **`RecoveryPolicy`** (pure, so every transition is tested):
    - A failure of an original that can't be decoded is retried at once as a converted song.
    - `.network`, `.server` and `.other` are retried from the last position after 1, 2, 4, 8 and 16 s ("Reconnecting… (n of 5)"), the addresses verified again from the second retry.
    - An expired session or no server gives up at once; running out of tries gives up with a message and the queue unchanged. Never a skip.
    - A returning network (or a change of path) retries a waiting or recovering song at once, and a give-up on a network failure is retried when the network returns within 10 minutes (`networkRetryWindow`).
  - **The AAC 128 fallback** (decision 6; `ConnectionFallback.applies`, checked in `load(at:reverify:)` once a reverified stream client answers):
    - From the third try on, the current song is asked as a forced conversion at `AudioQuality.aac128` when every failed try since it last played was `.network`, none came from a download, the address check answered, the phone is online, and the song isn't asked at AAC 128 already.
    - `playsAtFallbackQuality` stays for that song through a pause, a scrub, a network or address change, a media-services reset and "Try Again". It ends when another song is current, the song starts again, the scope changes, or its download finishes; it is not saved.
    - The big player shows "Lower quality · slow connection" (`fallbackQualityNote`). Delays and the number of tries are unchanged (2 at the normal quality, 4 at AAC 128).
  - **The engine's own recoveries:** a renderer lost with the media services (-11819) is recovered once (`EngineOutput.recover()`); `rebuild()` after a media-services reset starts a new output; a failed item's fetcher is kept for 60 s for the coordinator's reload and goes on from its cached bytes.
- **Offline and address changes:**
  - **Offline** (`isNetworkAvailable` false):
    - A download plays with no server. A streamed current song is not opened: `load` sets `.waitingForNetwork` (no try spent), and `networkBecameAvailable()` opens it again with the addresses verified again; it plays by itself. A streamed song that fails `.network` while the phone is offline also waits.
    - The songs after a download are asked for by a background connection at most every 30 s.
  - **An address change** (`serverAddressChanged()`): the stream client is dropped, songs opened from then on use the new verified address, and the current song plays on; if its stream breaks, the retry gets a client on the new address. An item kept across a reopen is matched by track and container, not URL (`RangeFetcher.adopt`). Every address goes through the `ServerId` check first (invariant 2).
  - **The app's return and a suspension:** `appBecameActive()` and `checkStreams()` (also at Play and at a move to another song) tell the converted fetchers (`noteAppActive()`): a transfer silent for longer than the idle timeout gets 1 s to bring a byte, else it is ended `.network`, and `.transferLost` lets the coordinator continue it.
- **Logs and tools:**
  - **The playback log** (`PlaybackEventLog`, two files of 100 KB at most, in the Diagnostics export) carries numbers, enum words and item tags only:
    - The coordinator's lines: `load`, `open`, `seek`, `player <state>`, `failure`, `next`, `network up|down`, `fallback aac128 …`, `address …`, `app launched`.
    - The engine's lines: `own engine: item <tag> source <kind> <container>`, `opened: …, codec <word>`, `margin <word>: …`, `started (<reason>)`, `stalled`, `resumed`, `joined at tick`, `fetch #n`, `unsupported format [ahead]: <reader> <problem>`, `failed: …`, `transfer lost`, `rebuild`, `recover`, `clock believed after …`.
  - **`scripts/pass_lines.py <export> [--from …] [--to …] [--events]`** (Python standard library; prints numbers and fixed words, never a raw line, URL, host, tag or title) turns the playback section of an export into the table. It shows:
    - starts and scrubs (new part, arrived, converted reopen), split by address, kind, container and margin word; resumes after stalls; margin waits and the rate over the song's rate; stalls within 10 s of a start or scrub;
    - joins, stalls, failures and recoveries; opens per codec; refusals once per song, refusals ahead and "converted after"; connection fallbacks (chosen, played, gave up, ended by a download); launches.
    - It still reads older exports' router lines and queue-reason words.
  - **The Engine Proof screen** (Settings › Privacy & Diagnostics, `#if DEBUG`; `FinMusic/Views/Settings/EngineProof/` and the package's `EngineProof*`) stays as a measuring tool: it plays the app player's current FLAC original through an `EngineOutput` of its own, pauses the app's player, refuses a metered network and logs `ENGINE-PROOF` lines. It is not a `PlayerEngine`; a Release build contains none of it.
- **Removed in Phase 36, increment 6, and why nothing replaces it:**
  - `RoutingPlayerEngine` and `QueueReason`: one engine, nothing to route.
  - `AVQueuePlayerEngine` with its end guard: the own engine ends by its sample count.
  - `StreamProxy`: the fetchers send their own requests and authenticate themselves ("Networking and authentication").
  - `GaplessMeter`: the engine logs its own joins (`joined at tick`). `ADTSFrames.Index` (`ADTSFrames.sampleRates` stays for `EngineFrameRun`).
  - The coordinator's look-ahead hold (`holdLookAhead`, `releaseLookAhead`, `lookAheadSettle`, `lookAheadHeld`) and `PlayerEngine.keepsNextItemsFromCompeting(with:)`: the own engine opens the next song only when the current one is safe, so every window goes in one `setItems`. `PlaybackSystem.networkAccessForEngine`: no network rule is left.
  - Their tests, `scripts/gapless.sh` and 14 unused MP3 fixtures. No Xcode step, no cache folder retired.
  - Kept, because the own engine uses them: `appBecameActive`, `checkStreams`, `removeItems(keepingDownloadOf:)`, `rebuild`, the stall watch; and the Engine Proof screen.
- **Known limits (each with its record):**
  - **R36-1:** 2 AAC songs of the library play converted because the server names their container `mov,mp4,m4a,3gp,3g2,mj2`, a word the app doesn't read as MP4. The user chose "Keep as is, note it"; a candidate for `phases/32-feature-requests.md`. *(Since Phase 32, increment 5: read as MP4, R36-1; the two songs play as originals once the iPhone run confirms it, `docs/DEVICE_TEST_GUIDE.md` § 10.)*
  - **R36-2** (`phases/36-engine-only.md` › "After a stopped request"): after the engine stops a request to read elsewhere in the file, the next request's answer was late in iPhone run 1 (4.76 to 13.20 s; once none for 15 s). The cause is not proven (a guess: the shared HTTP/2 connection still busy with the stopped request); the log has no connection word. Recorded for a later phase; nothing changed.
  - **R36-3** (`phases/36-engine-only.md` › "iPhone run 1b"): a converted song reopened at a scrub's target holds only the stream from that target on, so a scrub back before it (to 0:00, for example) is another reopen (about 0.5 s on Wi-Fi in run 1b), although that part had arrived before. By Phase 35's rule; the user chose "Record as a candidate".
  - **Downloads the engine still can't read** (a MOV with a version 2 sound description, fragmented MP4, a `moov` over 32 MiB, other codecs inside MP4 or CAF, RF64/BW64/RIFX, a cut header, more than 8 channels) play converted online and wait offline, never skip. The library count found no song of that kind.
  - **NOT VERIFIED on the iPhone:**
    - the bad network and the AAC 128 fallback with its line: deferred by the user into Phase 32's iPhone run;
    - a WAV, and a join between two sample rates (iPhone run 1b had neither in its export): carried by the user into Phase 32's iPhone run;
    - F27-6 (a look-ahead song kept across a long suspension).
    - Checked in iPhone run 1b (2026-11-27) on the one-engine build: a converted song (first sound 0.78 s, reopens 0.54 to 0.61 s, two joins), headphones pulled, a downloaded song with the network down.
    - 5.1 files and the other codecs (checked with generated files in tests), how iOS batches deliveries on cellular, and the live tests (compiled only in Phase 36). The opt-in real-renderer suite passed on the simulator on 2026-11-27 (8 tests, with the 5.1 WAV and its layout).

### Phase 32 (2026-11-27 to 28): search by more ways, list directions, Home, two small playback-adjacent items

This section is written from the code at commit `652f622` (increments 1 to 5: `13c31a6`, `e4d5a84`, `11b12be`, `cc909e7`, `652f622`) and `docs/PROGRESS.md` › Phase 32. The user's decisions are in `phases/32-feature-requests.md` › "The user's answers". The phase isn't approved: the iPhone run is NOT VERIFIED (see the end of this section). The Phase 16 section above stays as the record of its time; where this section changes it, Phase 16 carries a marker.

- **The order of a search now** (`LibraryReader.search`, `Storage/LibrarySearch.swift`):
  1. Saved lyrics are read first (from 3 typed characters; their results are unchanged).
  2. `addNames` runs for all typed words: the prefix pass over names and other names; genres; the typo pass when fewer than 5 names were found; the join pass when fewer than 5 were found; then the Top Hit.
  3. Rule A, below, runs only if the result is still empty (`LibrarySearchResults.isEmpty` counts lyrics too) and more than one word was typed.
- **Rule A: the last word left out.** `addNames` runs once more for the typed words without the last one. If that finds something, `correctedText` is those words joined, unless the typo pass of that second run already set it; `SearchView` shows it as "Showing results for “…”". It applies to any last word that finds nothing together with the others, finished or begun (the user chose "Marlow's results, with the line" after the first version was written). It costs nothing unless the result is empty: for "marlow w" at most 22 more statements, usually 5 to 10 (counted by the author; the vocabulary is cached).
- **Rule B: one typo for a 3-letter word.** `FuzzyMatch.limit(forLength:)` is 0 below 3 characters, 1 from 3 and 2 from 7. `FuzzyMatch.wholeWordLength` is 3: `SearchVocabulary.corrections` compares a typed word of exactly 3 letters with whole indexed words only, also when it is the last word (longer words still go by word starts as the word being typed). The rule is part of the typo pass, so it applies to a word that no indexed word starts with, and only when the prefix pass and the genre pass found fewer than 5 names; its results follow the others and count as corrected (Top Hit score +6). 1 and 2 letters get no typo. `limit(forLength:)` has one caller, `corrections`.
- **The false matches of Rule B, counted before it was built** (the author's temporary test over every 3-letter word from a to z that starts no indexed word; made-up vocabularies):

  | Library | Compared with | Typed words corrected | Alternatives for each (mean / max) | Results for each (median / p90 / max) |
  |---|---|---|---|---|
  | Sample (74 words) | whole words (built) | 489 of 17,508 | 1.02 / 2 | 1 / 6 / 11 |
  | Sample | word starts | 5,129 of 17,508 | 1.78 / 8 | 4 / 11 / 29 |
  | Synthetic (2,930 short made-up words) | whole words (built) | 4,122 of 8,449 | 2.71 / 8 | 53 / 74 / 85 |
  | Synthetic | word starts | 5,835 of 8,449 | 6.95 / 8 | 82 / 89 / 90 |

  The synthetic vocabulary is dense with short words, so many results follow a correction there. A 3-letter word can also be corrected to a whole word of 2 to 4 letters (one letter more or less is one typo, as for longer words). An apostrophe splits a word, so Rule A can leave out the part after it.
- **Schema version 8** (`Storage/LibrarySchema.swift`; `currentVersion` is 8; migrations 1 to 7 unchanged; no server request; the sync watermark stays):
  - `artist`, `album`, `track` and `playlist` each get `other_names TEXT` (NULL when a row has none, as most rows). The four `*_fts` indexes can't get a column, so for each table the migration drops its three triggers and index, creates the index again with `other_names` as the last column (`LibrarySchema.otherNamesIndexes` lists the tables and their name columns: artist `name`; album `title, artist_name`; track `title, artist_name, album_title, album_artist, composer`; playlist `name`) and rebuilds it (`'rebuild'`).
  - **`search_alias(item_id, source, name)`** (primary key all three, `WITHOUT ROWID`) is new and empty. It is where a later source adds names (R32-2 would be one). `LibraryWriter.OtherNamesBatch` reads an item's rows (`ORDER BY source, name`) only if the table has any row, and gives them to `OtherNames.text(aliases:)`. A later source needs neither a schema change nor an index rebuild; it has to write its rows before the item is next written, and the upsert's `WHERE` clause (`other_names IS NOT excluded.other_names`) then updates the row. Nothing writes `search_alias` yet.
  - **The fill:** `LibrarySchema.migrate` calls `fillOtherNames` inside the same transaction as migration 8, before `PRAGMA user_version` is set. It reads each table by rowid, `fillPageSize` (2,000) rows a page, with one `LatinReader`, and writes `other_names` only for rows that have text, so no trigger fires for the rest. If it fills anything it bumps `meta.searchRevision`. A migration that fails part-way leaves a usable version 7 (a test). The triggers update the indexes, so names are found before the next sync.
  - **Write paths:** the four `upsert` functions of `LibraryWriter` (names: artist `[name]`; album `[title, artistName]`; track `[title, artistName, albumTitle, albumArtist, composer]`; playlist `[name]`, each with its sort name) and `PersonalStore.storePlaylist` (an extension of the writer; the sort name is the name there). An upsert changes a row if `other_names` differs too.
- **The other-names text** (`OtherNames.text(names:sortName:aliases:reader:)`, `Storage/OtherNames.swift`): the Latin readings of every searched name of the row that has a letter outside the Latin script (`OtherNames.needsReading`), then the sort name's words and their readings, then the aliases' words and readings. Words the names themselves have are left out, and so are sort-name words of only digits (the server pads numbers there). An all-Latin name gets nothing. The script is decided word by word (`LatinReader.spellings(of:)`):
  - **Kana, or Han in a name without Hangul:** Apple's Japanese tokenizer (`CFStringTokenizer`, locale `ja`, `kCFStringTokenizerAttributeLatinTranscription`); a piece without a reading (nil, or an empty string for an unknown kanji) gets the general conversion. A word of kana without kanji is joined by the general conversion (`.toLatin`), not by the tokenizer's word guesses; the tokenizer's pieces are indexed beside it ("hoshizora" and "hoshi zora" for a made-up ホシゾラ). **The long-vowel form:** a short-vowel form of each Japanese reading is indexed beside it (`OtherNames.shortVowels`: "ou" and "oo" become "o", "uu" becomes "u", left to right, one pass; "toukyou" gives "tokyo").
  - **Hangul:** the general conversion ("nolae" for a made-up 노래) and a second spelling by the Revised Romanization's letter table (`OtherNames.revisedRomanization`: "norae"). The table goes letter by letter: initial ㄹ is "r", final ㄹ "l", a final cluster is its first sound, no sound changes between syllables.
  - **Cyrillic:** the general conversion ("zuk" for a made-up Жук) and the English-style one (`Russian-Latin/BGN`: "zhuk"), then the general conversion for letters the English-style one leaves (ї, є).
  - **Every other script** (Greek, Arabic, Hebrew, Thai and so on): the general conversion.
  - Spacing modifier letters (U+02B0 to U+02FF) and combining marks are dropped from a reading before it is folded; left in, the whole word was thrown away as "not Latin" (found by the review: a Russian ь gave a word with U+02B9). A reading keeps only words that are Latin now. Readings are case-, accent- and width-folded.
  - **The limits (made-up examples, each with a test):**
    - A kanji reading can be wrong for a name, and a kanji that the tokenizer doesn't know falls back to the general conversion's pinyin-like reading for that piece.
    - A name written only in Han characters is read as Japanese (the user's choice): a Chinese name gets a Japanese reading and isn't found by its pinyin.
    - Korean goes letter by letter: 한국어 is "hangukeo", written "hangugeo"; a family name comes out as the table writes it ("gim" for 김, not "Kim"); there is no space between family and given name.
    - Katakana ヴァ comes out as "vu…" from both of Apple's readers; a long-vowel mark gives only the short form (コーヒー gives "kohi").
    - Arabic and Hebrew come out without the vowels the script doesn't write; Thai without its marks.
    - A spelling an artist chose for themselves can't be made from the script.
    - The readings depend on the system's dictionary, so an iOS update can change them; the next sync rewrites those rows. `FinMusicTests/OtherNamesDeviceTests.swift` runs the macOS expectations on iOS (it passed on the iOS 27.0 simulator; iOS 18.5 is the iPhone run's).
  - **Cost and ownership:** creating a tokenizer is the cost (300 to 430 µs for each name; 23 to 43 µs with a reused one; under 1 µs for an all-Latin row). `LatinReader` (a final class, not `Sendable`) therefore keeps one tokenizer and a cache of spellings (emptied at 10,000 names). The writer actor holds one (`LibraryWriter.latinReader`), the migration makes a local one, each `addNameMatches` call makes one for the reasons, and `topHit` and `reason` take one as a defaulted argument.
- **Ranking, the Top Hit and the reasons** (`LibrarySearch.swift`): `bm25` weights follow the column order, `other_names` last: songs 4, 2, 2, 1, 1, 0.1; albums 1, 1, 0.1; artists and playlists 1, 0.1. A name as written ranks above a match in other names in every index (a test pins each). The Top Hit scores a reading just below the same match of the written name (twice the match's rank, plus one for a reading), also with all typed words among a name's reading words ("tokyo yakou"). A song found only through a reading of its own title or artist gets no "Album: …" label (`reason` counts the readings and the title's sort name as shown). The typo pass's vocabulary (`fts5vocab` over the four indexes) holds the reading words, so a mistyped Latin spelling is corrected.
- **Measured costs** (`docs/PROGRESS.md` › Phase 32, increment 2; macOS, release, back to back):
  - A 50,000-song upsert: 2.10 to 2.20 s before; 2.24 to 2.25 s with 2 % of the names in other scripts (about +6 %; it was +19 % before the writer kept one reader); 2.14 to 2.15 s all Latin (about +1.5 %).
  - The database: 27.8 MB before, 28.5 MB with 2 % of the names in other scripts.
  - The search benchmark's "before" numbers (iPhone 18 Pro Max simulator, iOS 27.0, 2026-11-27) are in `docs/PROGRESS.md` › Phase 32 › "The baseline". Phase 32's new `BENCH` lines in `FinMusicTests/Benchmark/AppSyncBenchmarkTests.swift` (a begun second word; 3-letter names with a typo; "migration v7 -> v8"; Latin-typed keystrokes for names in other scripts) were run twice on 2026-11-28; both runs are in `docs/PROGRESS.md` › Phase 32 › "Increment 6". The medians of the older lines are unchanged within the scatter of a loaded Mac; a begun second word costs a median of about 2 ms a keystroke, a Latin-typed keystroke 5 to 8 ms. The older line "migration v4 -> v5" now also runs migration 8, so its number isn't comparable to the 413 to 449 ms of Phase 16.
- **List directions (increment 3):**
  - `ListDirection` (`.ascending`, `.descending`; `Preferences.swift`) and `ListDirections` (`@MainActor @Observable`: `artists`, `albums`, `playlists`, each A to Z at its start), owned by `FinMusicApp` as `@State` and put in the environment. **Not saved** (increment 7, the user after iPhone run 1: a launch starts A to Z; a chosen direction lasts while the app runs). Increments 3 to 6 saved the three directions in `AppPreferences`; a preference saved by those builds still decodes (its direction keys are ignored and dropped at the next save). Songs' `songOrder` stays saved. No migration.
  - `LibraryReader.nameOrderClause(_:)` is the order clause: `sort_name COLLATE NOCASE, id` or, for Z to A, `sort_name COLLATE NOCASE DESC, id DESC`, the exact reverse including ties, so pages never overlap. SQLite reads the `artist_sort`, `album_sort` and `playlist_sort` indexes backwards (`EXPLAIN QUERY PLAN` in a test: no temporary tree). `artists(offset:limit:direction:)`, `albums(offset:limit:direction:)` and `playlists(direction:)` default to A to Z, so callers that pass nothing behave as before; `LibraryModel` passes the direction on.
  - **The unsent rename:** `PersonalModel.playlists(direction:)` puts a playlist whose rename isn't sent yet where its new name sorts, in both directions (before, it kept its place in A to Z: a change beyond the request, said to the user). Only a rename can move a row; then the list is sorted again in Swift by the store's own order (ASCII letters folded, then bytes, then the ID) and reversed for Z to A.
  - **App:** `NameSortMenu` (`FinMusic/Views/LibraryView.swift`) in the toolbar of Artists, Albums and Playlists: a "Sort" menu with a "Direction" picker, "A to Z" and "Z to A". A change reloads the list from its start (`PagedList.show`). In Playlists only "On Your Server" follows the direction; the Smart Playlists keep their fixed order.
- **Home (increment 4)**, top to bottom (`FinMusic/Views/HomeView.swift`): the sample and sync notes; `HomeShuffleButtons`; the footnote shown while there is no history; "Recently Played" (song tiles); "Smart Playlists" (the tile of the same name stays and opens the whole list); "Heavy Rotation"; "Recently Added"; "Favorite Songs" (rows); "Recommended for You" (song tiles). A shelf with nothing in it is hidden.
  - **`HomeShuffleButtons`** (`FinMusic/Views/HomeSongShelf.swift`; **the look since increment 7**, the user after iPhone run 1: "way too huge"): one row of small pills that scrolls sideways edge to edge, "Shuffle All" and "Shuffle Downloaded" (`HomePill`, `HomePillStyle`: a capsule in the accent's tint, about 35 pt high with a 44 pt tap area, icon and title on one line, never wrapped or cut; the row's identifier is `homeShuffleRow`). At accessibility text sizes it stays one scrolling row. A further pill is one more `HomePill(…)`. Increments 4 to 6 had two large buttons side by side, the second titled "Shuffle All Downloaded". "Shuffle All" is Library › Songs' action (`ShuffleAll.play`, the first `PlaybackCoordinator.shuffleLimit` (5,000) songs in the default `SongOrder()`, title A to Z, whatever order the Songs list is in). "Shuffle Downloaded" plays `DownloadsSnapshot.songsToShuffle(limit:)` from the snapshot in memory, so it needs no network, with the source `.downloads("Downloaded Songs")` (Now Playing says "Playing from Downloads").
  - **`songsToShuffle(limit:)`** (`Downloads/LibraryReader+Downloads.swift`): the snapshot's `songs` (pinned songs with a committed file, by title; this includes songs that came with a downloaded album or playlist) and then the Smart Cache songs (`cached`, most useful first), each song with a file in `files`, each once, at most `limit`. `hasSongsToShuffle` says whether there is one; without one the second pill isn't in the view tree.
  - **Tile width on Home** (increments 7 and 8; `View.homeShelfTileWidth()`, `HomeLayout.margin` 16): in all five shelves a tile's width is `(row width - 16 - whole × 12) / visible` with `visible` **2.5**, so two whole tiles and half of the third show on any iPhone width and at every text size (141, 145 and 160 pt on 393, 402 and 440 pt screens). The sizes tried: a fixed 150 pt (`ArtworkSize.shelf`, now gone; "too big" in iPhone run 1), 3.5 across with `.footnote` texts (increment 7; "a bit *too* small" in run 2), 2.5 across with the `.subheadline` texts of before (increment 8, the user's "2.5 across"). A tile asks for a 720 px image at 3x, as before increment 7.
  - **The song shelves** (`SongShelf`, `SongTile`): the cover, the title and the artist, at most 20 tiles (`ListeningInsights.Rules.shelfLimit`). A tap calls `PlaybackCoordinator.play(tracks, startAt:, from:)` with the shelf's songs as the queue and a playlist source named after the shelf; a long press gives `.songContextMenu(for:)`, the menu of a song row, moved unchanged into that modifier (`PlayerViews.swift`). One button for VoiceOver, labelled "title, artist". Playback itself is unchanged.
  - **"Recently Played"** is the Smart Playlist of that name (`ListeningInsights.smartPlaylist(.recentlyPlayed)`, cut to 50) with the songs gone from the library left out, then the first 20 (`PersonalModel.home()`).
  - **"Recommended for You" (`ListeningInsights.recommendedSongs`)**, in exact words: the albums are those of the unchanged album rule (`recommendedAlbums`). Each album's songs are put in an order from a fixed hash (FNV-1a, mixed once more) of the calendar day (`dayNumber(of:)`), the album ID and the song ID, so the order is the same all day and after a relaunch and another the next day. A song that was listened to (a meaningful listen) in the last 30 days (`notPlayedDays`), or is shown in "Recently Played", goes behind its album's other songs. Then one song of each album is taken in a round, the albums in their order, until 20 songs are chosen or no album has a song left. An album without songs is skipped; a song is on the shelf once. The albums' songs are read in one query (`LibraryReader.songs(inAlbums:)`, in `Personal/PersonalStore.swift`). `HomeContent.recentlyPlayed` and `.recommended` are `[Track]` now; `recentlyPlayedAlbums` is gone.
  - **Identifiers added:** `homeShuffleAll`, `homeShuffleDownloaded`, `homeRecentlyPlayed`, `homeRecommended`, `homeSongTile`, `homeSmartPlaylists`.
  - **The search field** (`SearchView.fieldPlacement`, increment 7): up to iOS 18 `.navigationBarDrawer(displayMode: .always)`, because with the default placement the field was out of sight after a search and Cancel on the user's iPhone (iOS 18.5); from iOS 26 `.automatic`, where the system places a search tab's field itself. **The iOS 18 path is not proven by any automated test** (the simulator runs iOS 27).
- **`ContainerWord` (increment 5, R36-1; `Playback/ContainerWord.swift`):** `ContainerWord.canonical(_:)` is the one place that reads the library's container word. Nil or empty is nil. A word without a comma is only lowercased, as before. A word with a comma is a list: each part is lowercased and trimmed of spaces, and a list that names `m4a`, `m4b`, `mp4` or `mov` is `mp4`; a list without one stays as it is and is converted as before (a `matroska,webm` test). ffmpeg's `mov,mp4,m4a,3gp,3g2,mj2` is such a list.
  - **Three consumers:** `DirectPlayPolicy.canPlayDirectly(container:)` (`Playback/StreamSource.swift`; so the stream client at line 150 and `DownloadSource` at line 69), `EngineReaderKind.forContainer` (`Playback/Engine/EngineTrackReader.swift`) and `OwnPlayerEngine.sourceWords` (the source line of the playback log, which now says `mp4` for such a list).
  - **Only the codec check decides** what the MP4 reader takes: a codec it refuses is refused for the list exactly as for a plain `mp4`.
  - **Where a file's extension comes from:** from the file's first bytes (`AudioFileExtension.forSignature`, `Downloads/DownloadLocation.swift`, used by `DownloadManager`), never from the container word. A test downloads a song with the comma list and one with `m4a`: both land at `Pinned/<server>/<user>/<id>.m4a`, and the original is asked for.
  - Nothing else of playback changed: no reader, coordinator, fetcher or recovery rule.
- **Download in the big player's menu (increment 5, R35-1):** `MoreMenu` (`FinMusic/Views/Player/PlayerViews.swift`) gains `SongDownloadMenuItems(track:)` after the favorite item, for the song that is playing. They are the song rows' items (`FinMusic/Views/Downloads/DownloadControls.swift`) under the rows' conditions: "Remove Download" when the song has a download of its own (also while it downloads), "Download" when the song isn't pinned and the downloads have a scope; a song that is pinned only by a downloaded album or playlist gets neither.
- **Accessibility:** the identifiers above, `artistSortMenu`, `albumSortMenu` and `playlistSortMenu`. A sort menu says its direction in its label ("Sort Artists, A to Z"; "Sort Albums"; "Sort Playlists"): a toolbar menu's accessibility value isn't passed on (the UI tests read it as empty). The two Shuffle buttons have hints ("Plays every song in your library in a shuffled order"; "Plays every song on this iPhone in a shuffled order, without a connection"). Existing identifiers, labels and launch arguments are unchanged.
- **Concurrency:** the writer actor keeps one `LatinReader`, a non-`Sendable` class that holds a `CFStringTokenizer`. It is a stored `let` of `LibraryWriter`, used only inside the actor's isolation and never passed out; `OtherNamesBatch` lives within one actor call. That is not an `@unchecked Sendable` and needs no entry in "Concurrency model". The Apple headers say nothing about a tokenizer's thread safety, so one tokenizer has one owner; never a global.
- **Tests, by file** (`Packages/JellyfinMusicCore/Tests/JellyfinMusicCoreTests/` unless noted; made-up names; each written before the change and failing against the unchanged code):
  - Search: `SearchLastResortTests.swift` (Rules A and B; 8 tests), `OtherNamesTests.swift` and `SearchOtherNamesTests.swift` (the readings by script, the search by Latin typing in every index, ranking, the write paths, migration 8; 34 tests together), `SearchTests.swift` (expectations changed on purpose: `limit(3)` is 1; "tidepool zzzzzzzz" and "dreams zzzzzzzz" keep the first word's results with `correctedText`), `LibraryStoreTests.swift` (two probes became one-word probes), `SmartCacheTests.swift` (reads the current schema version instead of 7). Hosted: `FinMusicTests/OtherNamesDeviceTests.swift`.
  - Directions: `ListDirectionTests.swift` (7), `PreferencesTests.swift` (three new tests).
  - Home: `ListeningInsightsTests.swift`, `PersonalModelTests.swift`, `DownloadedSongsToShuffleTests.swift`.
  - R36-1: `ContainerWordTests.swift` and `LibraryFormatVerdictTests.swift` (the comma list with AAC is now `.reads`; `Support/LibraryFormatVerdict.swift`).
  - UI tests (`FinMusicUITests/FinMusicUITests.swift`, sample library): `testArtistsDirectionLastsWhileTheAppRunsAndIsAToZAfterARelaunch`, `testAlbumsDirectionLastsWhileTheAppRunsAndIsAToZAfterARelaunch`, `testPlaylistsDirectionLastsWhileTheAppRunsAndTheSmartPlaylistsKeepTheirOrder`, `testHomeShowsSongShelvesWithSmartPlaylistsUnderRecentlyPlayed`, `testHomeShuffleDownloadedIsHiddenWhenNothingIsDownloaded`, `testHomeShuffleAllStartsPlayback`, `testHomeShuffleDownloadedPillSitsBesideShuffleAllAndPlaysTheDownloadedSongs`, `testHomeShufflePillsStayOneScrollingRowAtTheLargestTextSize`, `testAHomeShelfShowsTwoWholeTilesAndHalfOfTheThird`, `testTheSearchFieldIsStillShownAfterCancel`, `testSearchKeepsTheFirstWordsResultsWhileASecondWordIsBegun` (the names since increment 7), `testTappingASongTilePlaysItAndTheShelfFollows`, `testALongPressOnASongTileOffersTheSongMenu`, `testAccessibilityAuditOfHomeWithSongShelves`, `testNowPlayingMenuDownloadsThePlayingSongAndThenOffersRemoveDownload`. The sample library has no name in another script, so search by Latin spelling has no UI test.
- **Not built, recorded:** R27-28 (a quality of its own for remote addresses; not built by the user's choice), R32-1 (autoplay of similar songs: a phase of its own, research first), R32-2 (MusicBrainz aliases as a third source for `search_alias`; an opt-in setting, requests to an outside service), and adding and editing servers (Phase 37).
- **NOT VERIFIED:** everything on the iPhone (iOS 18.5: the migration of the real library, the readings, VoiceOver by ear, the buttons with a real download, the 2 AAC songs as originals; `docs/DEVICE_TEST_GUIDE.md` § 10), the new `BENCH` lines, and the three checks carried from Phase 36.

### Phase 39 (2026-11-28): the test checklist inside the app (Debug builds only)

This section is written from the code and the user's request of 2026-11-28 ("make iPhone test runs more streamlined"). Two tools were planned, R32-4 (a Mac command that copies the Diagnostics export from the plugged-in iPhone) and R32-5 (a checklist in the app). **R32-4 was taken out by the user at the phase's review** ("actually lets just make the diagnostics the same way we had it before where i drop it in. I dont want you probing my phone."). No Mac copy command exists and Claude runs no command against the iPhone. The export is written, shown and shared exactly as before: `DiagnosticsModel.makeExport` writes it to the temporary directory when the Diagnostics screen is opened, `ShareLink` shares it, and the user drops the file into `diagnostics/`. Only R32-5 was built. No schema change (still version 8), no playback or library change, no network request. **The iPhone run (2026-11-30, iOS 18.5): steps 1 to 6 of the seven passed, VoiceOver was skipped; the phase was approved that day.**

- **Package, `Privacy/`:**
  - `TestChecklist` is decoded from `{ "id", "steps": [{ "number", "title" }] }`. The id is `[a-z0-9-]{1,40}` (checked by hand: a regular expression's `$` also matches before a final line break). It refuses no steps, a repeated number, a number below 1 and an empty title.
  - `TestChecklistAnswer`: step number and title, `pass`, `fail` or `skip`, an optional note of at most 500 characters, and the time the result was last set (a change of the note leaves it).
  - `TestChecklistStore`: one file, `Answers.json`, a fixed name, so nothing from the list or the user becomes a file name. A missing or damaged file reads as no answers; what is read is cleaned like what is typed.
  - `TestChecklistModel` (`@MainActor @Observable`) reads the saved answers at creation and drops them when the list's id differs or a step is gone. It saves each change at once with a plain write on the main actor (a few kilobytes; a plain call in order means an earlier state can't land after a later one). It has `clearAnswers()`.
- **Where the answers live, and why:** `<Application Support>/JellyfinMusic/TestChecklist/Answers.json`, written with `AppDirectories.writeProtected`, the folder excluded from backup. It is a folder of its own, not the crash reports' `…/Diagnostics/`: `CrashReportStore.deleteAll()` removes that folder whole when crash reports are turned off, which would delete the run's answers.
- **The export section (a contract with `scripts/pass_lines.py`).** With at least one answer, `TestChecklistExport.swift` (called from `DiagnosticsExport`) puts this after the header lines and before `== Playback log ==`:

  ```
  == Test checklist (<list id>, <answered> of <total> answered) ==
  <time> step <n> <pass|fail|skip>: <title>
  <time> step <n> <pass|fail|skip> (note <count>): <title> | <note>
  ```

  - `<time>` is written like a playback log line. One line per answer, in step order, then a blank line. Without a store or an answer the export is byte for byte what it was.
  - `<count>` is the note's number of Unicode scalars as written on the line, and the note is the line's last `<count>` code points, after the three characters " | " (a title may hold " | " too). The script cuts the line by that count and never strips it.
  - **Fold, then scrub:** in a title and a note every run of control characters (category Cc, tab included), U+2028 or U+2029 becomes one space; then `Redactor.scrub`; then the spaces at both ends go. The fold comes first because Python's `splitlines()` also breaks at U+001C to U+001E, U+0085, U+2028 and U+2029: a note that kept one would end the line there and could start a new line that reads as a `== ` heading (a forged section). With the fold, an answer is one line for any way of splitting lines. The count is taken after the scrub, from the text as written.
- **The privacy fact about notes:** the redactor replaces addresses, IDs, paths, tokens and the registry's personal strings (server and user names, alias hosts). It does not know song or artist names, so **a note is written to the export as typed.** The screen says so ("Notes go into the Diagnostics file as typed. Song and artist names in a note are not removed."); the step titles of the committed list use made-up wording only; Claude reads a note's text only when the user asks (`--notes`, below).
- **`scripts/pass_lines.py`** (`scripts/test_pass_lines.py`, 37 tests in all): with the section present it prints a block before its usual output: the list id (only in the allowed form, else `?`), answered of total, the counts of pass, fail and skip, one row per answer (`step <n> <word> <HH:MM:SS> note <length|->`), a line when the header's count and the rows disagree, and `lines not read: <n>`. A title is never printed. A note's text is printed only with `--notes`, with every non-printable character shown as `?`. `--from` and `--to` do not filter the block. The section's lines are never read as playback lines. For an export without the section the output is unchanged. The header comment of the script is the exact wording.
- **App, Debug builds only:**
  - `FinMusic/Views/Settings/TestChecklist/TestChecklistSteps.swift` holds the list's JSON as text inside `#if DEBUG`. The user chose "Debug-only source file" so that a Release build holds neither the screen nor the step texts. The orchestrator rewrites this JSON, with a new id, for each iPhone run (made-up wording only).
  - `TestChecklistView.swift` is Settings › Privacy & Diagnostics › Test Checklist, after Engine Proof (`#if DEBUG` in `DiagnosticsViews.swift`): a line "n of m answered" with the list id; per step its number and title and three pill buttons, Pass, Fail and Skip, the chosen one filled with a checkmark; under an answered step a note field, saved when editing ends and not per keystroke; "Clear Answers" with a confirmation.
  - **How Release stays clean:** `DiagnosticsFactory.testChecklistStore(options:)` returns a store in Debug builds only. In Release it is nil, so the link isn't in the view tree, there is no screen, and `DiagnosticsModel.testChecklist` is nil, so the export never gets the section. The sample library (`-FinMusicMockLibrary`, UI tests) uses a kept sample folder, `sampleDirectory("TestChecklist", keptAcrossLaunches: true)`, emptied by `-FinMusicResetPlayback`.
  - **Identifiers:** `testChecklistLink`, `testChecklistProgress`, `testChecklistListID`, `testChecklistStep-<n>`, `testChecklistStepTitle-<n>`, `testChecklistResult-<n>-pass|fail|skip`, `testChecklistNote-<n>`, `testChecklistNoteDone`, `clearTestChecklist`, `confirmClearTestChecklist`.
- **Tests:** `TestChecklistTests` in the package (60 tests); `scripts/test_pass_lines.py` (37 tests in all); `FinMusicTests/TestChecklistStepsTests`; UI tests `testTheTestChecklistKeepsAnswersAndShowsThemInDiagnostics` and `testTheTestChecklistAtTheLargestTextSize` (both passed on the iPhone 18 Pro Max simulator, iOS 27.0, on 2026-11-28).
- **Verified on the iPhone (iOS 18.5) by the user's run of 2026-11-30:** the screen and its list, the keyboard from a tap near the note box's edge, a note kept across a change of result, the answers across a close from the app switcher, the section in Diagnostics, the shared file (read with `scripts/pass_lines.py`). **NOT VERIFIED:** VoiceOver on the buttons (skipped). The steps and results are in `docs/DEVICE_TEST_GUIDE.md` § 12 and `docs/PROGRESS.md` › Phase 39.

### Phase 38 (2026-11-30 to 2026-12-03): autoplay of similar songs when the queue ends

Written from the code of increments 1 to 5 (`6d9dbd7`, `6e65efc`, `879d1dd`, `8b4a935`, `39d7b4d`). The research is `docs/research/AUTOPLAY.md`; the user's answers and the plan are in `phases/38-autoplay.md`. **Nothing of it has run on the iPhone yet, and no request was sent to the user's server** (the user: "No probe").

- **The queue (`Playback/PlaybackQueue.swift`).**
  - `autoplayEntryIDs` marks the entries the app added by itself, beside `manualEntryIDs`. **Invariant:** the upcoming autoplayed entries are one block at the very end of `items`, and the set holds only IDs of queued entries.
  - `appendAutoplay`, `removeUpcomingAutoplay`, `dropAutoplayForRepeat`; read-only `upcomingAutoplay`, `ownUpNext`, `lastOwnTrack` (the seed).
  - Add to Queue lands before the block. Shuffle on and off leave the block out and last. `moveUpNext` rejects a move that would mix the two parts.
  - **Repeat:** `repeatMode`'s `didSet` drops every autoplayed entry except the current one, which becomes an ordinary entry, and `appendAutoplay` does nothing while Repeat is on. So no autoplay mark exists with Repeat on, and a wrap never replays an autoplayed song.
  - An upcoming autoplayed entry that ends up before one of the user's own (the user added a song during autoplay and went back) loses its mark (`settleAutoplay`). It can then become the seed and is no longer removed by the switch.
  - **Saved form:** one optional key, written only when not empty; an older file loads; `PlaybackSnapshot.currentVersion` stays 1. A build from before this phase drops the marks at its first save.
- **The rule (`Personal/AutoplayRule.swift`, pure) and its candidates (`Personal/AutoplayCandidates.swift`, `extension LibraryReader`).**
  - Candidates for a seed: songs of albums sharing an album artist with the seed's album, then songs of albums sharing a genre (`album_artist`, `album_genre`; genres are per album), capped at 600. No schema change: version 8.
  - `AutoplayRule.pick`: a score (shared album artist +3, shared genre +3, a server suggestion +2, a favourite +2, the seed's decade +0.5, +0.2 per meaningful listen up to 5) plus an offset in [0, 4) from a stable hash of a salt and the song's ID; the 10 highest. Filters: already queued; any listen or skip event in the last 2 hours; at least 3 skips and no meaningful listen; longer than 15 minutes; offline, only the given downloaded IDs. There is no limit per album or artist.
  - **Known limits:** a seed whose album artist is a catch-all (a compilations artist) marks every song of that artist's albums as sharing the artist. The genre query read about 125 ms on a 53,000-song scratch database on the Mac when the seed's genres cover the whole library (about 2 ms for a typical genre); not measured on the iPhone.
- **The server's request (`InstantMixClient.swift`, `JellyfinLibraryClient.instantMix`).** `GET Items/{seed}/InstantMix` with `userId`, `limit`, `enableUserData=false`, `enableImages=false`, through `JellyfinAPI.get` on the account's current verified address (`AccountsModel.instantMixClient(for:)`, like `personalClient(for:)`: no alias re-check, no sync). The seed is checked with `JellyfinID.isValid` before it is put in the path. IDs are returned as the server wrote them; the seed (the first item of the answer) is dropped in any form. A `404`, a redirect or a bad body throws. Read from the server's source only; **what the user's server returns is NOT VERIFIED.**
- **The picker (`Personal/AutoplayPicker.swift`).** The app's `autoplayProvider`. Online it races the request (limit 50) against a 3-second deadline while the library is read, and cancels the loser: `.answered(count:)` (the IDs the library holds), `.timedOut`, `.failed`. Offline it asks for no client and passes the downloads list (`DownloadsModel.downloadedTrackIDs(in:)`, without a check that each file exists) to the rule. It never throws, runs off the main actor, and returns when cancelled. A failed library read gives an empty batch labelled `.failed`.
- **The coordinator (`Playback/PlaybackCoordinator.swift`, `// MARK: - Autoplay`; types in `Playback/Autoplay.swift`).**
  - **Trigger:** `autoplayEnabled`, a provider, an account, a current entry, Repeat off, two or fewer entries after the current one (`autoplayThreshold`), a seed, no refill out, and no remembered empty answer for this seed and network state. A restored queue asks nothing until the user plays.
  - **One valid refill at a time,** each with its own id. It is dropped (slot freed at once, the task cancelled, one `autoplay drop` line) when the queue is replaced, the account changes, the server is removed, the switch goes off, Repeat comes on or the seed changes; a late answer of a dropped refill is ignored.
  - **Applying a batch:** songs already queued and repeats are left out, at most 10 are appended, the engine gets the new window (`refreshWindow`), a stream client is fetched in the background if a downloaded song is playing without one, the queue is saved.
  - **The late batch:** if the last song ends while a valid refill is out, the status is `.loading` for up to `autoplayLateWait` (5 s), then the first autoplayed song starts, or the queue ends exactly as before (`stopAtEndOfQueue`). During the wait a queue edit that makes a song follow, Next, Previous or a jump plays; Pause, a new queue, an account change, the switch going off or Repeat coming on end it.
  - **The engine is unchanged.** The coordinator only changes what the queue hands it.
  - **Log lines** (numbers and fixed words only): `autoplay ask left <n> batch <k> offline <0|1>`; `autoplay add <n> of <m> in <t> ms, server <notAsked|answered <c>|timedOut|failed>[ in <ms> ms]`; `autoplay none of <m> in <t> ms, server …`; `autoplay drop <scope|replaced|stopped|off|repeat|seed>`; `autoplay wait`; `autoplay late start <ms> ms`; `autoplay wait ended <timeout|none|dropped|user>`.
- **The setting and the screens.** `PreferencesModel.autoplayEnabled` (its own Bool, on when never saved) is set on the coordinator in `FinMusicApp.init` before anything can ask for a batch, and on every change. Settings › Playback: "Autoplay Similar Songs" (`autoplayToggle`). Up Next (`UpNextView`, `AutoplayHeader`): the heading "Autoplay" (`upNextAutoplayHeader`), its switch (`upNextAutoplayToggle`) and the rows (`upNextAutoplayRow`), in the list and, through `ReorderableRows`' optional second group, in edit mode. Clear removes the user's own upcoming songs only.
- **Tests:** in the package `PlaybackQueueAutoplayTests` (35), `AutoplayRuleTests` and `AutoplayCandidatesTests` (50), `PlaybackCoordinatorAutoplayTests` (44, the wait's timer fired by hand), `InstantMixClientTests`, `AutoplayPickerTests`, `AutoplayPickerLoopbackTests` (ten hostile cases on loopback sockets); UI tests `testAutoplaySwitchAndUpNextSection` and `…AtTheLargestTextSize`.
- **Not verified:** everything on the iPhone (the join into an autoplayed song being heard without a stop, the Lock Screen's next button, offline, a bad network, how fitting the picks are for the user's library); the server's answers; playlist edit mode and Up Next's edit mode on screen; VoiceOver.

## Concurrency model (mandatory)

- Swift 6 language mode, complete concurrency checking. App target uses default `MainActor` isolation. Package code is nonisolated by default and uses `Sendable` value types across boundaries.
- UI state: `@MainActor @Observable` models.
- `actor` only for services that **own shared mutable state**: library sync engine, download manager, listening-history event queue, token/session cache. Stateless API clients are `Sendable` structs, not actors.
- The playback coordinator is `@MainActor`, **not** an actor: the player engine (`OwnPlayerEngine`, `@MainActor`), `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter` are main-thread-oriented.
- Actor reentrancy: after any `await` inside an actor, re-validate state before mutating it. Heavy CPU work (decoding, scoring large libraries) runs off the main actor.
- Don't use `@unchecked Sendable`, `nonisolated(unsafe)` or `DispatchQueue` workarounds without a recorded justification here. Recorded: `PlaybackEventLog`'s serial writer queue (Phase 26: a synchronous `record` that keeps order from any thread); `EngineOutput`'s `DispatchSerialQueue` as the actor's executor (Phase 33: the renderer calls back on that queue, so its "ready for more" callback runs the feed directly). (The stream proxy's queue for its listener and connections, recorded in Phase 18, went with the proxy at Phase 36's increment 6.)

## Networking and authentication

- Authenticate with the `Authorization: MediaBrowser Client=…, Device=…, DeviceId=…, Version=…, Token="…"` header. Record which legacy forms (`X-Emby-Token`, `api_key` query) the user's server version still accepts, since newer Jellyfin releases are deprecating them. One stable `DeviceId` per install, stored in Keychain.
- Tokens live in Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and are not synchronizable, so locked-screen playback, stream URL creation and play reporting keep working after the first unlock. Logout calls the server's session logout before deleting the local token.
- **Server identity:** each token is bound to the `ServerId` returned at login. Before sending credentials or a token to any alias, fetch the unauthenticated `/System/Info/Public` and require `Id == ServerId`. This catches *honest* mismatches (stale LAN IP, wrong host). It is **not** authentication: over plain HTTP an attacker on the path can fake it. Only HTTPS with a valid certificate (or a WireGuard tunnel such as Tailscale) protects against active attackers.
- **Plain-HTTP policy:** HTTPS is the default. An `http://` alias is used only if the user explicitly enabled "allow unencrypted connection" for that alias (with a warning), **and** the host is private: RFC 1918, link-local, `.local`, unqualified name, or Tailscale `100.64.0.0/10`. Tokens are never sent over HTTP to any other host. iOS can't reliably identify a "trusted network" (SSID access needs an entitlement and location permission), so the policy is per alias, not per network. Recommend HTTPS via Tailscale certificates (`https://<host>.<tailnet>.ts.net`) for remote access.
- **ATS:** never `NSAllowsArbitraryLoads` or `NSAllowsArbitraryLoadsForMedia`. `NSAllowsLocalNetworking` is the only exception. Which hosts it covers was measured in Phase 02; see "ATS matrix" above.
- **Local Network privacy:** LAN access triggers the iOS Local Network permission. The app needs `NSLocalNetworkUsageDescription` and a clear error state when permission is denied.
- **Streaming auth (since Phase 36, increment 6; Phase 18's proxy removed):** the own engine's fetchers (`RangeFetcher` for an original, `ProgressiveFetcher` for a converted song) send their own `GET` requests to the URL of the `StreamSource` (`JellyfinStreamClient`'s, on the verified alias, built by `JellyfinAPI.authorizedRequest`), with the token only in the `Authorization` header from the source's `headers` (memory only; never in a URL, never persisted). Their sessions use the app's transport configuration (ephemeral, no URL cache, cookies or stored credentials) and refuse every redirect (`RangeFetchDelegate`; a `3xx` fails as `.server`). They log no URL, header or token, only numbers and fixed words (`fetch …` lines in the playback log); a URL the app logs anywhere goes through the shared redactor. AirPlay gets the audio the app renders, so no receiver is given a stream URL and no token-in-URL fallback is used.
- **Redaction:** from Phase 02, one shared, unit-tested redactor scrubs, case-insensitively, the `api_key`/`ApiKey` query items, `Authorization`/`X-Emby-Authorization`/`X-Emby-Token`/`X-MediaBrowser-Token` headers, `Token="…"` fragments and password fields from every logged URL, header and body. Use `os.Logger` with private interpolation for dynamic values. Authenticated requests use no on-disk `URLCache`.

## Storage layout

- Never persist absolute file paths. Container paths can change across app updates, restores and reinstalls. Store paths relative to a named base directory and resolve them at runtime.
- `Library/Application Support/JellyfinMusic/Pinned/` holds manual downloads. `Library/Application Support/JellyfinMusic/SmartCache/` holds automatic cache. Neither goes in `Library/Caches/`, because the OS can purge that silently and defeat offline playback. The app enforces Smart Cache's own size budget instead.
- Set `isExcludedFromBackup = true` on both root directories when they are created and again at every launch.
- File names are derived from IDs (`<serverId>/<itemId>.<ext>`), never from server-provided names. This prevents path traversal and collisions.
- Audio files and the metadata store use file protection `completeUntilFirstUserAuthentication` (never `complete`), so playback keeps working while the phone is locked.
- On launch, reconcile the database against the files on disk: missing file → mark not downloaded, orphan file → delete only if it is in SmartCache.
- `Library/Application Support/JellyfinMusic/TestChecklist/Answers.json` (Debug builds only, Phase 39) holds the answers of the test checklist: a fixed file name, the folder excluded from backup, written with `AppDirectories.writeProtected`. It is separate from `Diagnostics/` (the crash reports), which is deleted whole when crash reports are turned off.
- Disposable artwork may live in `Library/Caches/`. Artwork for pinned items is stored with the pinned data.
- The playback engine's byte cache is `<Caches base>/OwnEngine/` (`PlaybackFactory`, `CachesFactory.base`): files named `<UUID>.rangecache`, emptied each time the engine is made, never the only copy of anything.
- Library sync writes run on a background context (`@ModelActor` for SwiftData, a background `NSManagedObjectContext` for Core Data, or a GRDB writer queue). Never pass model objects across actors, only IDs/DTOs. Save in batches.

## Reliability and safety invariants

1. Do not delete manual downloads as part of Smart Cache eviction.
2. No authenticated request to an unverified server alias; no globally relaxed TLS.
3. Queue order survives restart, app suspension and failure; completed download files work offline.
4. UI remains responsive while network tasks run or fail.
5. Every feature has at least one testable invariant and user-facing error state.
6. All data belongs to an explicit server/account scope, including cache keys and history.
7. Never say 'gapless', 'offline-ready', or 'background-safe' without testing applicable cases.
8. No absolute file paths in persistent storage; no file names derived from server strings.
9. Tokens exist only in Keychain and in memory, never in logs, the database, UserDefaults, widget data or diagnostics.
10. App extensions (widgets) never hold or use a Jellyfin token.

## Decisions to validate in phase work

- Xcode/macOS compatibility, project generator or Xcode workflow; iOS 18 deployment target.
- Swift SDK vs own API adapter and supported Jellyfin API versions; licensing and authentication implementation.
- Local data-store choice and migrations: benchmark SwiftData, Core Data and GRDB (SQLite + FTS5) on roughly 50k tracks. Measure sync time, as-you-type search latency, memory, and whether UI queries refresh after background writes on **iOS 18.x** (SwiftData had known issues there).
- Minimum supported Jellyfin server version (proposed 10.9+, needed for `NormalizationGain` and lyrics); record the user's actual server version.
- Apple developer account type (free personal team vs paid program): affects 7-day build expiry and capability availability (e.g. App Groups).
- Server ID confirmation for LAN/Tailscale/HTTPS aliases; safe local HTTP handling consistent with Apple policies.
- Direct-play/transcoding content type and stream handling; codec support; background audio controls; gapless feasibility.
- Playlist reorder semantics and server-side support/conflicts. (Verified in Phase 06 for 12.1 from the source, with mocks and read-only live checks of `ItemIds`; live writes, including the copy rebuild, NOT VERIFIED: no authorized test account yet.)
- External service permissions/terms (Phase 07: LRCLIB checked and used opt-in; MusicBrainz/Cover Art Archive left to the server plugin by user decision) and widget capabilities.

Keep this document updated **only as evidence is acquired**: record chosen approach, rationale, and relevant test/SDK sources. Do not build speculative subsystems early.
