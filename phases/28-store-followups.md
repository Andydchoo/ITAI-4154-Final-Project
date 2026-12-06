# Phase 28 — Store-material follow-ups: second screenshot class, refreshed drafts (assets and documents only)

## Goal
Bring the Phase 22 store material up to date with the app as it stands after phases 25–27 and close the gaps Phase 22 recorded: the medium screenshot class, screenshots and listing claims re-checked against the final build, and the placeholders the user is ready to fill. Nothing is uploaded, hosted, published or submitted.

## Origin and decisions already made
- The Phase 22 handoff (`docs/HANDOFF.md` § 5 as committed at `phase-22-approved`), "Possible phase work": the medium Dynamic Island screenshot class (1206 × 2622); retaking the screenshots after any visible UI change; an Icon Composer `.icon`; the faint-staff variant of the icon (the user preferred it for the four-note version; not applied).
- In the roadmap 4 planning session (2026-11-10) the user chose **"Store follow-ups (Recommended)"**, scheduled last so the screenshots show the final app. StoreKit was not chosen.
- Phase 22's decisions stand unless the user changes them here: five raw full-screen screenshots from the sample library, light for the library and dark for the player; listing "Plain and factual", English (U.S.) only; "Data Not Collected"; 4+.

## Decisions asked at the start (with options)
1. **Medium screenshot class.** Capture the same five screens at 1206 × 2622 (recommended: Apple's page names this class as required in one place), or leave it until App Store Connect asks.
2. **Which simulator for it.** An iPhone 17 or iPhone 17 Pro simulator is needed. On 2026-11-10 an iPhone 17 simulator was booted and not used by this project. The user says whether it belongs to another project; if so, Claude asks before creating a separate simulator (nothing gets installed or created on the Mac without asking), and never touches the other one.
3. **Icon extras.** None (recommended: the icon was approved on 2026-11-10 after 20 rounds), the faint-staff variant as a sketch for comparison only, or an Icon Composer `.icon` (a GUI step for the user, only if Icon Composer is found installed; Claude gives exact steps).
4. **Placeholders.** If the user now has a project contact and a developer name, they type them in chat for the listing and the website (never a personal email in committed files). Otherwise the placeholders stay.
5. **Requirements recheck.** Download Apple's screenshot-specification and product-page help pages again and compare with `docs/store/RESEARCH.md` (read only; recommended), or rely on the 2026-11-09 recheck.

## Rules for this phase
- No Swift code, no `project.pbxproj`, capability or signing change. Asset-catalog files change only if decision 3 changes the icon.
- Screenshots come from the sample library only (`-FinMusicMockLibrary sample` with the in-memory and reset arguments recorded in `Design/Screenshots/README.md`): fictional names, generated covers, fixture lyrics. No album, song or lyric text from the user's library in any committed file.
- iPhone 18 Pro Max simulator for the large class. Never touch the iPhone 18 Pro simulator or other projects' processes. Under load, wait two to three seconds after each tap and confirm with a fresh capture; check pixels before "fixing" a preview artifact; strip alpha with `Design/Screenshots/strip-alpha.swift`.
- The status-bar override (9:41) and any Home Screen appearance change are cleared afterwards.
- The About rows' build settings (`FINMUSIC_PRIVACY_POLICY_URL`, `FINMUSIC_TERMS_URL`, `FINMUSIC_SUPPORT_URL`, `FINMUSIC_SUPPORT_EMAIL`) stay empty in the committed `Config/Shared.xcconfig` until the pages are hosted. Hosting is the user's; `Config/Local.xcconfig` is never read.
- No contact with Apple, Jellyfin, LRCLIB or other developers.

## Scope
1. **Compare the app with the Phase 22 screenshots.** Build the current code, open the same five screens and compare with `Design/Screenshots/1-5`. List every visible difference for the user.
2. **Retake** the large-class screenshots (1320 × 2868) that differ; all five if any shared element changed.
3. **Medium class** per decisions 1 and 2: the same five screens at 1206 × 2622, no alpha, in `Design/Screenshots/medium/`, with the README updated (device, runtime, arguments, what each shows).
4. **Listing recheck.** Every claim in `docs/store/LISTING.md` § 4 still has its evidence in the code after phases 25, 26 and 29 (Phase 29, added 2026-11-10, changes the Downloads screen: re-check its screenshot and any claim about downloads); the counts are recounted with the script in its § 5. Results of Phase 27 that affect a claim (for example a tested server version or an accessibility statement) are applied.
5. **Privacy and rating recheck.** `docs/store/PRIVACY_AND_RATING.md`'s code citations still point at the right files after the Phase 26 moves.
6. **Website.** Refresh `website/assets/screenshot-N.jpg` from any retaken screenshot; apply decision 4; serve the pages locally and check the four pages in light and dark, the console (no messages) and the network list (every request to localhost).
7. **Icon extras** per decision 3. Sketches stay in the scratchpad unless the user picks one.
8. **Docs:** `docs/research/PUBLIC_RELEASE.md` § 12 annotations, `docs/store/RESEARCH.md` (the dated recheck note), `Design/Screenshots/README.md`, `docs/PROGRESS.md` › "Known risks" › Phase 22.

## Acceptance and actual verification
- `sips` on every screenshot: the right pixel size for its class, `hasAlpha: no`, RGB.
- The difference list from step 1 is recorded, and each differing screenshot was retaken or the user chose to keep it.
- The listing recount is within Apple's limits (30 / 30 / 170 / 4000 characters, keywords 100 bytes, review notes 4000 bytes); each claim's citation was re-checked and the list of changed citations recorded.
- Website: four pages rendered, no console messages, all requests local; the commands are recorded and the temporary preview configuration is removed.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh`: PASS, 0 warnings. `scripts/test.sh` is not needed unless code changed (it must not).
- `git status`: only `Design/`, `docs/`, `website/` and, per decision 3, the icon files.
- Then `AWAITING_USER_VALIDATION`.

## Manual user validation
1. Open the screenshots of both classes: only the sample library, the same five screens, nothing cut off under the Dynamic Island or the home indicator.
2. Read the changed sentences of `docs/store/LISTING.md` (listed in the report): each matches the app you use.
3. Open the four `website/` pages in Safari on the Mac in light and dark: the screenshots are current, and the contact shows what you supplied or still a placeholder.
4. If an icon extra was chosen: compare it with the approved icon on the simulator's Home Screen and say which stays.

## Out of scope
- Hosting, App Store Connect, enrolling, paying, TestFlight, any upload or submission; legal review of the Terms page.
- StoreKit, new features, any code change.
- A reviewer demo server (the user's, `docs/research/PUBLIC_RELEASE.md` O10).
- CarPlay (Phase 21, `BLOCKED`).
