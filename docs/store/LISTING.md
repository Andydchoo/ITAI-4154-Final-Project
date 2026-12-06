# App Store listing draft (Phase 22)

**Draft, 2026-11-09.** Nothing here has been entered into App Store Connect; the user has no App Store Connect access yet (free personal team). The texts follow the user's choices of 2026-11-09: plain and factual tone; the description leads with "Your library, offline", "Sound" and "Private by design"; subtitle "Stream your Jellyfin library"; no "jellyfin" in the keywords; English (U.S.) only. Jellyfin is named only as what FinMusic works with (`docs/research/PUBLIC_RELEASE.md` J1).

Every feature claim rests on code or a measurement; § 4 lists the evidence. Claims that are NOT VERIFIED on the iPhone are marked there.

**Re-checked 2026-11-11 (Phase 28, the part that runs beside Phase 27).** Every claim was checked again against the code of commit `924c602`, which includes phases 25, 26, 29 and 30. All of them stand and no field text changed, so the counts in § 1 are the same. Eight citations in § 4 were brought up to date; § 6 lists them and what still waits for Phase 27's results.

## 1. Limits and counts

Limits from Apple's App Store Connect Help and product-page guidance, read 2026-11-04 and rechecked 2026-11-09 and 2026-11-11 (`docs/store/RESEARCH.md` § 1, sources S1, S2, S4). Counts are computed from the fenced blocks in § 2 by the command in § 5 (characters = Unicode scalars; bytes = UTF-8).

| Field | Apple's limit | This draft | Within |
|---|---|---|---|
| App name | 2–30 characters | 8 characters | yes |
| Subtitle | 30 characters | 28 characters | yes |
| Promotional text | 170 characters | 152 characters | yes |
| Description | 4000 characters, plain text | 2630 characters | yes |
| Keywords | 100 bytes (S1) / 100 characters (S4), comma-separated, no spaces after commas | 99 bytes, 99 characters | yes |
| App Review notes (not shown on the page) | 4000 bytes | 1421 bytes | yes |
| What's New | 4000 characters | not used for a first version (S1) | — |

## 2. Fields

### App name

```text name
FinMusic
```

### Subtitle

```text subtitle
Stream your Jellyfin library
```

Alternatives shown on 2026-11-09 and not chosen: "Music for your Jellyfin server" (30), "Your Jellyfin music, offline" (28), "Your music, from your server" (28). Guideline 2.3.7 says subtitles should not reference other apps; Manet and Finamp name Jellyfin in theirs (RESEARCH.md § 1, § 5). Residual risk recorded, not resolved.

### Promotional text

```text promo
Your Jellyfin music on iPhone: downloads for offline listening, gapless playback, synced lyrics and widgets. No account with the developer, no tracking.
```

### Description

```text description
FinMusic plays the music on your own Jellyfin server. Browse your whole library, keep albums on your iPhone for offline listening, and hear your files as they were encoded. It signs in to your account on your server and talks to nothing else: no sign-up, no tracking, no ads.

Requires a Jellyfin server (10.9 or newer) and an account on it. FinMusic is an independent client and is not affiliated with the Jellyfin project.

YOUR LIBRARY, OFFLINE
• Download songs, albums and playlists. They play with no connection and are never removed automatically.
• Smart Cache keeps the songs you play often, within a size you choose, on Wi-Fi only if you prefer.
• Audio quality for each case: Original (lossless when available), High (AAC 256 kbps) or Data Saver (AAC 128 kbps), set separately for Wi-Fi streaming, cellular streaming, downloads and Smart Cache.

SOUND
• Gapless playback where the format allows it.
• Volume Normalization uses your server's loudness analysis. Songs are only turned down, never up. Off by default.
• Seeks land where you put them, also in long lossless files.
• Playback keeps going through a change of network and short dropouts, can switch to another address of your server, and picks up where it left off after a relaunch.

PRIVATE BY DESIGN
• FinMusic connects only to the servers you add. There is no account with the developer, no analytics and no ads.
• Crash reports are off by default and stay on your iPhone. A Diagnostics file leaves the phone only when you share it yourself.
• Lyrics from LRCLIB are optional and off by default. When on, only the song's title, artist, album and length are sent.

LYRICS AND VISUALS
• Synced lyrics from your server, highlighted as the song plays, word by word when the lyrics carry word timings. Tap a line to jump there.
• Now Playing takes its colors from the album cover. Reduce Motion keeps it still.
• Home Screen and Lock Screen widgets show what's playing, with play and pause.

EVERYDAY
• Home with Recently Played, Heavy Rotation, Recently Added, Recommended for You and your favorite songs.
• Smart Playlists made on your iPhone from your listening, such as On Repeat and Forgotten Favorites.
• Favorites and playlists you can create, edit and reorder; the edits sync to your server.
• Smart Shuffle spreads artists and albums apart and plays every song once before any repeats.
• Search that forgives typos and also finds words in the lyrics you've viewed.
• More than one server, and more than one address per server, for home and away.
• Light and dark appearance, your accent color and your album grid size.

Requires iOS 18 or later. English.
```

### Keywords

```text keywords
self-hosted,media server,home server,offline,download,gapless,lyrics,flac,stream,player,library,nas
```

Rules applied (RESEARCH.md § 1): no app name, no other company's or app's name ("jellyfin" left out, the user's choice), no category name as a term, no plurals of included words, ASCII only so bytes equal characters. "music" is left out because it is part of the app name, which Apple indexes on its own.

### App Review notes (draft; placeholders in square brackets are the user's)

```text review
FinMusic is a music player for the user's own Jellyfin server. Jellyfin is open-source, self-hosted media server software. FinMusic streams and downloads only from a server the user signs in to with their own account on that server. It has no account system of its own and the developer runs no server; nothing is sent to the developer.

Demo server for review (kept running for the whole review, account does not expire):
  Address: [https://demo.example.invalid]
  Username: [reviewer]
  Password: [set in App Store Connect only]
The demo library contains only music the developer has the rights to.

To test: open FinMusic, tap Open Settings, Add Server, enter the address, then sign in with the username and password above. The library syncs in a few seconds. Tap an album, then a song, to play; swipe up on the mini player for Now Playing; the queue is behind the list button; lyrics are behind the quote button.

Background audio is used for music playback only. Local Network permission is requested only when the user adds a server with a private address. Lyrics come from the user's server; the optional LRCLIB lookup in Settings is off by default and, when on, sends only the song's title, artist, album and length to lrclib.net over HTTPS. There are no analytics or tracking SDKs. Crash reports are opt-in and stay on the device unless the user shares the Diagnostics file. No in-app purchases in this version.
```

### Other App Store Connect fields (not texts with limits)

| Field | Draft value | Note |
|---|---|---|
| Primary category | Music | All six comparable apps are in Music (RESEARCH.md § 5) |
| Secondary category | none | |
| Primary language | English (U.S.) | The user's choice; the app has no string catalog (PUBLIC_RELEASE.md N6) |
| Price | Free | No in-app purchases in this phase (StoreKit out of scope) |
| Age rating | 4+ (answers in `docs/store/PRIVACY_AND_RATING.md` § 2) | The user's choice |
| App Privacy | Data Not Collected (`docs/store/PRIVACY_AND_RATING.md` § 1) | The user's choice |
| Copyright | `2026 [legal name of the developer]` | Apple shows the individual developer's legal name as the seller (PUBLIC_RELEASE.md D6) |
| Support URL | `https://[your-domain]/support` | `website/support.html` once hosted (the user's, O6) |
| Privacy Policy URL | `https://[your-domain]/privacy` | `website/privacy.html` once hosted |
| Marketing URL (optional) | `https://[your-domain]/` | `website/index.html` once hosted |
| Version | 1.0 | `MARKETING_VERSION` in the project |
| What's New | — | Not available for the first version; required from the second (S1) |
| Screenshots | `Design/Screenshots/` (five, 1320 × 2868) and `Design/Screenshots/medium/` (the same five, 1206 × 2622, added 2026-11-11) | See `Design/Screenshots/README.md` |

## 3. Decisions behind the text (the user, 2026-11-09, asked with options)

| Question | Choice |
|---|---|
| Tone | "Plain and factual" |
| Lead features | "Your library, offline", "Sound", "Private by design" |
| Subtitle | "Stream your Jellyfin library" |
| "jellyfin" in keywords | "Leave it out" |
| Language | "English (U.S.) only" |

## 4. Evidence for each claim

| Claim in the text | Evidence |
|---|---|
| Plays from the user's own Jellyfin server; signs in to the server's account; no account with the developer | `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Jellyfin/JellyfinAPI.swift`, `Accounts/`; no developer server exists (`docs/ARCHITECTURE.md` › Networking; PUBLIC_RELEASE.md § 7.1) |
| Requires Jellyfin 10.9 or newer | Minimum supported server version 10.9.0 (`docs/ARCHITECTURE.md` › Phase 02; `ServerVersion.minimumSupported` in `Networking/ConnectionError.swift`). **Only 12.1.0 was ever tested** (PUBLIC_RELEASE.md N4); older versions NOT VERIFIED |
| Downloads of songs, albums and playlists; never removed automatically | Pinned downloads are "never auto-evicted" (`docs/PRODUCT_REQUIREMENTS.md` › "Downloads, caching and storage"). Smart Cache's planning and eviction leave pinned songs out (`Downloads/SmartCache.swift`, `Downloads/DownloadModels.swift`; the root `Pinned/` in `Downloads/DownloadLocation.swift`), and the app says so itself ("your downloads are never removed", `FinMusic/Views/Downloads/DownloadsView.swift`). Since Phase 29 the user can remove several downloads in one step, which is their own action |
| Smart Cache, size setting, Wi-Fi only | `FinMusic/Views/Settings/DownloadSettingsSections.swift` ("Smart Cache", "Smart Cache Size", "Smart Cache on Wi-Fi Only"); budget logic `docs/ARCHITECTURE.md` › Phase 05. Since Phase 29 "play often" means played to the end 3 times within 14 days, or once for a favorite (`Downloads/SmartCache.swift`; the footer in `FinMusic/Views/Downloads/DownloadsView.swift`); a song the user takes out of the cache comes back only when it is played again |
| Quality per case: Original / High (AAC 256 kbps) / Data Saver (AAC 128 kbps); Wi-Fi, cellular, downloads, Smart Cache | `DownloadModels.swift` (`title`: "Original (lossless when available)", "High (AAC 256 kbps)", "Data Saver (AAC 128 kbps)"); the four `QualityPicker`s in `DownloadSettingsSections.swift` |
| Gapless where the format allows | WAV, ALAC and AAC measured gapless on iOS 18.5 (`docs/ARCHITECTURE.md` › Phase 04, Phase 13). MP3 gapless NOT VERIFIED by ear; transcodes are not gapless; a FLAC original pauses about 0.4 s at its end after a seek. Hence "where the format allows" |
| Volume Normalization: server analysis, only turned down, off by default | `FinMusic/Views/Settings/PlaybackSection.swift` footer; `docs/ARCHITECTURE.md` › "Verified in Phase 04" (`min(1, 10^(dB/20))`, off by default). Since Phase 26 the setting is held by `PreferencesModel` (`Preferences.swift`): false until the user turns it on |
| Exact seeks in long lossless files | Phase 19: precise timing; before, FLAC landed up to 15 s off (`docs/PROGRESS.md` › Phase 19). Seek speed over slow connections NOT VERIFIED on the iPhone |
| Survives network changes and dropouts, switches address, resumes after relaunch | Recovery policy and alias failover (`docs/ARCHITECTURE.md` › "Verified in Phase 04", `RecoveryPolicy`; Phase 18; Phase 30: a chosen address gives way to another verified one, and a stream listener that died while the app was suspended is replaced); saved queue and position (`PlaybackStateStore`; UI test `testGoingToTheBackgroundSavesThePosition`). Phase 30's fixes are NOT VERIFIED on the iPhone, and its finding 2 (requests the server didn't answer) is `BLOCKED` on evidence |
| No analytics, no ads | No third-party SDK (`Packages/JellyfinMusicCore/Package.swift` names no other package); `NSPrivacyTracking` false (`FinMusic/PrivacyInfo.xcprivacy`); PUBLIC_RELEASE.md § 7.2 |
| Crash reports off by default and local; Diagnostics shared only by the user | `docs/ARCHITECTURE.md` › Phase 09; PUBLIC_RELEASE.md § 7.3; `FinMusic/Views/Settings/DiagnosticsViews.swift` |
| LRCLIB opt-in, off by default, sends title, artist, album, length | `LyricsSettingsSection.swift` footer; PUBLIC_RELEASE.md G15, § 8.1 |
| Synced lyrics highlighted; word by word with word timings; tap to jump | `FinMusic/Views/Player/LyricsViews.swift` (`player.seek(to: time)` on a line tap); Phase 19 (karaoke only for word-timed lyrics) |
| Now Playing colors from the cover; Reduce Motion | `AppearanceSection.swift` footers ("Cover Colors fills Now Playing with colors from the album cover.", "Reduce Motion stops moving backgrounds and animations.") |
| Home Screen and Lock Screen widgets with play and pause | `FinMusicWidget/NowPlayingWidget.swift` ("What's playing in FinMusic, with playback buttons."), `LockScreenWidget.swift` ("The song in FinMusic, or play and pause.") |
| Home shelves | `FinMusic/Views/HomeView.swift`: "Recently Played", "Heavy Rotation", "Recently Added", "Recommended for You", "Favorite Songs" |
| Smart Playlists on the iPhone (On Repeat, Forgotten Favorites) | `ListeningInsights.swift`; `HomeView.swift` ("Made on this iPhone from your listening; not saved to your server.") |
| Playlists: create, edit, reorder, synced | Phase 06 (`Personal/PersonalSync.swift`; `PlaylistEdit` in `Personal/PlaylistEditing.swift`); live writes were only tested by hand on the user's server (PUBLIC_RELEASE.md N9) |
| Smart Shuffle: spreads artists and albums, no repeat until the round ends | `docs/PRODUCT_REQUIREMENTS.md` › Playback; `docs/ARCHITECTURE.md` › Smart Shuffle |
| Typo-tolerant search, lyrics text | Phase 16 (`docs/ARCHITECTURE.md` › Phase 16): typo tolerance, cached lyrics in the index. "Lyrics you've viewed" because only cached lyrics are indexed |
| More than one server, more than one address per server | `ServerProfile`/`ServerAlias`; Settings › Add Address (`docs/ARCHITECTURE.md` › Phase 02, Phase 18). Since Phase 30 "Connect Via" on a server's screen lets the user pick one of its addresses (`FinMusic/Views/Servers/ServerComponents.swift`; NOT VERIFIED on the iPhone); the listing doesn't mention that choice |
| Light and dark, accent color, album grid size | `AppearanceSection.swift` ("Appearance", "Accent Color", "Album Grid Size") |
| iOS 18 or later | Deployment target iOS 18.0 (`Config/Shared.xcconfig`) |

## 5. Recount

```bash
python3 -I - docs/store/LISTING.md <<'EOF'
import re, sys
text = open(sys.argv[1]).read()
for field, body in re.findall(r"```text (\w+)\n(.*?)\n```", text, re.S):
    print(f"{field}: {len(body)} characters, {len(body.encode('utf-8'))} bytes")
EOF
```

## 6. Re-check of 2026-11-11 (Phase 28, the part that runs beside Phase 27)

**What was checked.** For every row of § 4: the cited file exists in commit `924c602`, each quoted string is still in it, and the claim was read against what phases 25, 26, 29 and 30 changed. The review notes' directions were checked the same way: "Open Settings" (`FinMusic/Views/LibraryStateView.swift`), "Add Server" (`FinMusic/Views/Servers/AddServerView.swift`), a swipe up on the mini player (it also opens with a tap), the list button for the queue and the quote button for lyrics (`FinMusic/Views/Player/PlayerViews.swift`). The commands are in `docs/PHASE-28-PARALLEL-LOG.md` § 5.5.

**Result.** Every claim stands. No field text changed. The recount (§ 5) gives the same numbers as on 2026-11-09: name 8, subtitle 28, promotional text 152, description 2630 characters; keywords 99 bytes; review notes 1421 bytes. All are within Apple's limits, which were read again the same day and are unchanged (`docs/store/RESEARCH.md`).

**Changed citations in § 4 (eight rows; the claims are the same):**

1. *Requires Jellyfin 10.9 or newer:* the constant is named (`ServerVersion.minimumSupported`).
2. *Downloads never removed automatically:* the files after Phase 26's split of `DownloadManager`, the app's own sentence, and Phase 29's removal of several downloads as the user's action.
3. *Smart Cache:* what "play often" means since Phase 29 (to the end 3 times within 14 days, a favorite once), and where that is.
4. *Volume Normalization:* the setting is held by `PreferencesModel` since Phase 26.
5. *Network changes and dropouts:* `RecoveryPolicy` named instead of a "Recovery" heading that doesn't exist; Phase 30's two changes and what of them is not verified.
6. *No analytics:* the package file's full path.
7. *Playlists:* the files' paths.
8. *More than one address:* Phase 30's "Connect Via".

**In the app since the listing was written, and not in its text** (whether to add a sentence is the user's choice, best made after Phase 27 has checked them on the iPhone): removing songs from Smart Cache and several downloads in one step (Phase 29); choosing the address to connect through (Phase 30).

**Waits for Phase 27's results** (not applied here): the server versions the app was tested with ("Only 12.1.0 was ever tested"); any accessibility statement (VoiceOver, the largest text); the NOT VERIFIED marks in § 4 (seek speed over slow connections, MP3 gapless by ear, Phase 30's fixes).
