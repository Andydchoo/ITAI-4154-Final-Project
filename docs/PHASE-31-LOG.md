# Phase 31 — Website: work log

This is the Phase 31 session's own log (`phases/31-website.md` is the phase file; `docs/HANDOFF-PHASE-31-WEBSITE.md` records the exception that lets this phase run beside Phases 27 and 28). It holds the user's answers in their exact words, the commands and their results, and what waits. It is not a shared document: it is folded into `docs/PROGRESS.md` only when the user says the main checkout is free. No status word of the approval state machine is written into a shared document from this branch.

## Where this phase works

| | |
|---|---|
| Worktree | `~/Desktop/Coding/jellyPlayer-phase-31` |
| Branch | `phase-31-website`, cut from `main` at `6ada8a7` |
| May change | `website/`, `docs/WEBSITE.md`, `docs/PHASE-31-LOG.md`, `phases/31-website.md` |
| Never | the main checkout, `main`, the Phase 28 worktree and branch; merge, rebase, tag, push |

## 2026-11-11 — Start

### 1. The checkout

The session started in the main checkout. Commands (read only) and results:

| Command | Result |
|---|---|
| `git rev-parse --show-toplevel` | `~/Desktop/Coding/jellyPlayer` |
| `git rev-parse --abbrev-ref HEAD` | `main` |
| `git worktree list` | the main checkout at `6ada8a7` on `main`; `jellyPlayer-phase-28` at `924c602` on `phase-28-store-followups` |
| `git branch --list phase-31-website`; `ls -d ../jellyPlayer-phase-31` | no such branch, no such folder |

Nothing was done there. Asked whether a worktree may be created beside the repository on a new branch `phase-31-website` cut from `main`, the user answered: **"Yes, create it"**.

| Command | Result |
|---|---|
| `git worktree add ../jellyPlayer-phase-31 -b phase-31-website main` (run from the main checkout) | "Preparing worktree (new branch 'phase-31-website')", `HEAD is now at 6ada8a7` |
| `git worktree list` | three checkouts: main `6ada8a7 [main]`, `jellyPlayer-phase-28 924c602 [phase-28-store-followups]`, `jellyPlayer-phase-31 6ada8a7 [phase-31-website]` |
| `git status --short` in the main checkout, afterwards | unchanged: on `main`, the Phase 27 session's three modified files (`docs/PROGRESS.md`, `docs/ROADMAP.md`, `phases/27-device-checks-d.md`) as before |

All later work is in the worktree.

### 2. Read

`CLAUDE.md`, `docs/WORKFLOW.md`, `docs/HANDOFF-PHASE-31-WEBSITE.md` (all), `docs/HANDOFF-PHASE-28-PARALLEL.md` (§ 1 to § 3), `phases/31-website.md`, every text file in `website/` (four pages, `style.css`), `docs/PROGRESS.md` (the Phase 22 entry's website lines and "Known risks" › Phase 22), `phases/22-brand-and-store-page.md`, `docs/store/LISTING.md` § 3 and § 4, `Design/AppIcon/README.md`.

### 3. Validation (nothing changed)

| Check | Command | Result |
|---|---|---|
| Working tree | `git status --short` | clean |
| Branch and commit | `git rev-parse --abbrev-ref HEAD`; `git log -1 --format='%h %s'`; `git merge-base HEAD main` | `phase-31-website`; `6ada8a7 Planning: Phase 31 (website: redesign, ready to host) may run beside Phases 27 and 28; its phase file and prompt`; merge base `6ada8a7` |
| The phase file and the record are in the commit | `git cat-file -e HEAD:phases/31-website.md`; the same for `docs/HANDOFF-PHASE-31-WEBSITE.md` | both present |
| Load | `uptime`; `sysctl -n hw.ncpu` | load averages 22.29 17.27 13.84 on 10 cores (high: other work on the Mac) |
| Tools | `command -v python3`; `python3 --version`; `command -v sips` | Python 3.14.2; `/usr/bin/sips`. Nothing to install |
| Browser | the app's built-in Browser pane | viewport sizes, light and dark emulation, console and network reading. Previews are served by `python3 -m http.server` bound to `127.0.0.1`, through a temporary `.claude/launch.json` (as in Phase 22) |
| Preview configuration left over | `ls -a .claude` | only `settings.json`; no `launch.json` |
| Image sizes | `sips -g pixelWidth -g pixelHeight website/assets/*` | `icon.png` 512 × 512; the five screenshots 660 × 1434 each (shown at 220 × 478) |
| References, before | `grep -n -o -E '<script\|https?://[^"<) ]*\|@import\|url\(' website/*.html website/*.css` | five matches: `privacy.html:47 https://lrclib.net`; `support.html:38 http://192.168.1.20:8096` and `https://music.example.com`; `support.html:43 http://`; `support.html:78 https://jellyfin.org`. No `<script`, `@import` or `url(` |

### 4. Page weight before (bytes, `stat -f%z`)

| File | Bytes |
|---|---|
| `index.html` | 5,067 |
| `privacy.html` | 5,637 |
| `support.html` | 5,270 |
| `terms.html` | 4,321 |
| `style.css` | 4,254 |
| `assets/icon.png` | 157,030 |
| `assets/screenshot-1.jpg` … `-5.jpg` | 76,570 + 110,446 + 97,105 + 132,618 + 105,520 = 522,259 |

| Page, with everything it loads | Bytes |
|---|---|
| `index.html` (page, stylesheet, icon, five screenshots) | 688,610 |
| `privacy.html` (page, stylesheet, icon) | 166,921 |
| `support.html` (page, stylesheet, icon) | 166,554 |
| `terms.html` (page, stylesheet, icon) | 165,605 |

### 5. Differences from the phase file's "State of the website"

1. **More placeholders than it listed.** Besides the App Store link, the project contact and the developer name: the developer's legal name and the effective dates (`privacy.html`, `terms.html`), a postal address (`support.html`), the jurisdiction (`terms.html`). The privacy and terms headers carry draft marks, and the Terms page has a "not legal advice" notice.
2. **The acceptance `grep` can never be empty:** the five matches in § 3 are two outbound links and three example addresses in text. None is loaded by a page.
3. **A social preview image usually needs a full address:** most link-preview services don't resolve a relative image path, so that tag can't be final until the site's address is known.

Everything else matched: the sizes of the pages and the stylesheet, no scripts, relative links, no 404 page, no `robots.txt`, no preview metadata.

### 6. The phase file's review

Shown to the user as a summary (goal, scope, rules, acceptance, out of scope), with the three differences above and three proposed clarifications: A (list every placeholder; the draft marks stay until the user says otherwise), B (word the check as "no external request", with the five expected matches listed), C (the preview image's address is written in full only once the site's address is known; `docs/WEBSITE.md` names what to fill in after publishing).

The user's answer: **"Approve with the edits"**.

Applied to `phases/31-website.md`, each marked with its letter: the review record under "Origin and decisions already made"; (A) two lines under "State of the website"; (C) one line under scope 4; (B) the `grep` line under "Acceptance and actual verification". Nothing else in the phase file changed.

### 7. Previews (temporary, nothing in the repository)

- A `.claude/launch.json` was written in the worktree and removed again at once: the app's preview tool reads that file from the main checkout only (its error named `~/Desktop/Coding/jellyPlayer/.claude/launch.json`), and this phase never writes there. `ls -a .claude` afterwards: only `settings.json`.
- Instead two servers were started directly as background processes of this session, both bound to `127.0.0.1`:
  - `python3 -m http.server 8731 --bind 127.0.0.1 --directory ~/Desktop/Coding/jellyPlayer-phase-31/website` (today's pages);
  - `python3 -m http.server 8732 --bind 127.0.0.1 --directory <session scratchpad>/phase31-mockups` (the mock-ups).
  `curl` to both: 200. They write nothing into the repository and are stopped when the previews are no longer needed.
- **Limit found:** the Browser pane's screenshot covers at most 800 × 600 of the page. At a 1280 px viewport the capture is cut off on the right; at 390 px it is complete. Wide layouts were therefore looked at through a scaled preview (a 1280 px frame at 28 %) and by measuring in the page. **Open:** the acceptance screenshots at 1280 px need a capture method; to be asked before the acceptance run.

### 8. Today's pages (scope 1), looked at in light and dark at 390 and 1280 px

| What is weak | Evidence |
|---|---|
| The page uses a narrow strip of a wide screen, and the hero is small | At 1280 px the content column is 672 px wide; the hero is a 128 px icon, the name and one line |
| Two of five screenshots are hidden on a wide screen, with no cue that the row scrolls | `.shots`: `clientWidth` 672, `scrollWidth` 1164 at 1280 px; 358 of 1164 at 390 px. The row is not reachable by keyboard in every browser |
| The navigation's links are small touch targets | Link height 23 px (the brand 28 px); 44 px is the usual minimum |
| The feature list is dense | Six cards of running text; at 390 px the page is 3,303 px tall, most of it this list |
| The headings carry little hierarchy | `h2` at 1.35 rem with 2 rem above; "Get it" and "Questions" are one sentence each with no visual end to the page |
| The band is the same bright gradient in dark appearance | `style.css` sets `--band-*` once |
| Sizes are in px | `font: 17px/1.55`; `rem` follows the reader's text size better (the 200 % check) |
| No focus style of its own | The browser's default ring on the gradient band |

### 9. Mock-ups for decision 1 (scratch files, not in the repository)

Three directions for the landing page, each in light and dark, built with today's texts under the Phase 22 constraints (system fonts, no script, no external request). Folder: `<session scratchpad>/phase31-mockups` (`base.css`, `a.css`, `b.css`, `c.css`, six pages written by `phase31-build-mockups.py`, a comparison sheet `index.html`, and copies of `website/assets`). Served at `http://127.0.0.1:8732/`.

| Direction | What it is |
|---|---|
| A · Refined band | Today's look refined: the deep gradient band with a larger icon and title and the introduction inside it; a 64 rem page; five screenshots side by side on a wide screen and a swipe rail below 60 rem; six feature cards in an even grid |
| B · Screenshot-led | The icon's own gradient (`#B9A4F8` → `#8FA9F6` → `#66B8F4`) as the hero with dark text (`#1B1638`); the five screenshots in device frames drawn in CSS, Now Playing in the middle on a wide screen, a swipe rail on a phone; the features as a two-column list; the "Screenshots" heading kept for screen readers only |
| C · Feature-led | A quiet hero with a large icon; one card per feature with its screenshot cropped inside the card; no separate screenshot row and no "Screenshots" heading; "Private by design" moves from third to fifth so the two text-only cards share a row |

Checked in the Browser pane: each direction at 390 px in light and dark (no sideways scrolling of the page: `scrollWidth` not above `innerWidth`; the rails scroll, 390 of 1190 px in B) and at 1280 px through the scaled preview. One defect found and fixed on the way: the swipe rail was overridden by the five-column rule in A and B. Not checked on the mock-ups: 320 px, 768 px, 200 % text, contrast by calculation. Those are checked on the built pages.

One more defect of the preview, not of the mock-ups: with twelve previews loading at once, one image request was reset (`net::ERR_CONNECTION_RESET` in the console; Python's server opens a connection per request by default). The sheet's previews now load lazily and the mock-up server was restarted with `--protocol HTTP/1.1`; afterwards no preview had a broken image.

### 10. The start decisions (the user, 2026-11-11, asked with options and a recommendation each)

| # | Question | The user's answer |
|---|---|---|
| 1 | Which direction should the landing page be built in? (mock-ups A, B, C shown in the Browser pane, light and dark, wide and phone) | **"B · Screenshot-led (Recommended)"**. Not chosen: "A · Refined band", "C · Feature-led" |
| 2 | Do the Phase 22 constraints stay: no JavaScript, no web fonts, no external requests? | **"Keep all three (Recommended)"**. Not chosen: "Allow self-hosted fonts", "Allow a little JavaScript" |
| 3 | Which static host will you publish the website on? | **"Cloudflare Pages (Recommended)"**. Not chosen: "Netlify", "GitHub Pages", "Undecided" |
| 3 | Will the site sit at a domain's root or under a path? | **"Works at both (Recommended)"**: every link and asset stays relative; only `404.html` needs one setting, named in `docs/WEBSITE.md`. Not chosen: "Root of a domain", "Under a path" |
| 3 (C) | How should the social preview image tag be written until the site's address is known? | **"Relative path for now (Recommended)"**: the tag exists and is checked locally; replacing it with the full address is a step after publishing in `docs/WEBSITE.md`. Not chosen: "Leave it out, marked", "I know the address" |
| 4 | Placeholders (project contact, developer name): do you have them to put in now? | **"Keep the placeholders (Recommended)"**. Nothing personal goes into a committed file; `docs/WEBSITE.md` lists every placeholder to fill before publishing. Not chosen: "I'll type them in chat" |
| 5 | Screenshots on the site until Phase 28's retakes are ready, and raw or framed? | **"Keep Phase 22's, framed (Recommended)"**: the five current screenshots in the CSS-drawn frames of mock-up B (a plain dark bezel, no Apple device image), swapped file for file when the user says the retakes are ready. Not chosen: "Keep Phase 22's, raw", "Leave them out for now" |
| 6 | How should I commit on the branch `phase-31-website`? | **"One per increment (Recommended)"**. Not chosen: "One at the end". Never pushed, merged or tagged without the user's word |

What was said about the hosts in the question was from Claude's knowledge, not checked against the hosts' documentation ("to my knowledge"): Cloudflare Pages publishes a folder as it is with no build step, reads a `_headers` file from it and serves at a root address. **To confirm before `docs/WEBSITE.md` is written**; reading the host's public documentation needs the user's word first (nothing else leaves the Mac).

### 11. Increment 1: the landing page and the stylesheet in direction B

The session was interrupted once after the files were written (a usage limit) and continued on the user's "Try again"; the checks below were all made after that.

**Changed files**

- `website/index.html`: new structure, **texts unchanged**. The header holds the navigation and the introduction (icon, name, tagline, lead). The five screenshots are the first section of `main`, each in a device frame drawn in CSS; their "Screenshots" heading is kept for screen readers and not shown. Then the requirements notice, "What it does" (each feature a heading with a paragraph, in two columns), and "Get it" with "Questions" in one tinted box. The footer is as before.
- `website/style.css`: rewritten. The icon's gradient (`#B9A4F8` → `#8FA9F6` → `#66B8F4`) runs top to bottom through the header and the screenshot area with the icon's dark `#1B1638` as text; in dark appearance a deep cut of it (`#322973` → `#283B80` → `#1B5285`) with light text. Sizes in `rem`; navigation links 44 px tall; a focus style; five screenshots side by side from 60 rem, Now Playing in the middle, and a row to swipe below that; a block at the end that keeps `privacy.html`, `support.html` and `terms.html` (untouched, Phase 22 markup) readable until increment 2.

**Checks** (pages served at `http://127.0.0.1:8731/`, looked at in the Browser pane)

| Check | How | Result |
|---|---|---|
| Texts unchanged | visible text and `alt` texts of `git show HEAD:website/index.html` against the new file, compared as sorted words (the order of sections changed, the words did not) | same words: true (377 and 377); same `alt` texts: true |
| Contrast by calculation | `python3 -I -B <scratchpad>/phase31-contrast.py website/style.css` (WCAG 2 formula on the stylesheet's custom properties, the tints composited over the page colour) | 20 pairs in light and 20 in dark, all pass. Text: lowest 5.26:1 (dark, a link on the tinted box) against 4.5. Muted text 5.31:1 or more. Text on the gradient 7.31:1 or more. Focus rings 5.98:1 or more against 3 |
| 1280 px, light and dark | a 1280 px frame scaled to 62 % (the pane's capture limit), and measured at a real 1280 px viewport | five frames side by side (row 1120 of 1120 px, each 205 px), features and the box in two columns, no sideways scrolling, nothing past the right edge |
| 768 px | measured | the screenshots are a row to scroll (768 of 1325 px), two columns below, no sideways scrolling of the page |
| 390 px, light and dark | screenshots and measured | no sideways scrolling; the row scrolls (390 of 1206 px); one column |
| 320 px | screenshot and measured | no sideways scrolling. Found: "Terms" stood alone on a second navigation row. Fixed: below 22.5 rem the name takes the first row and the three links the second (measured after a forced reload) |
| Larger text | the root font size set to 200 % in the page (inspection only), at 390 and 1280 px | no sideways scrolling, nothing past the right edge; the navigation wraps to three rows at 390 px |
| Keyboard | Tab through the page; the order read from the page | FinMusic, Privacy, Support, Terms, the screenshot row (so it can be scrolled with the arrow keys), "privacy policy", "support page", the three footer links. No positive `tabindex`. The focus ring is visible on the gradient (light text colour in dark, 3 px) and on the page |
| Headings and images | read from the page | `h1` FinMusic; `h2` Screenshots, What it does, Get it, Questions; six `h3`. Every image has an `alt` (the small icon in the navigation an empty one) |
| The seam between header and screenshot area | seen as a hairline in the scaled frame (fractional scale) | the screenshot area now overlaps the header by 1 px (measured: 1) |
| The three text pages with the new stylesheet | `privacy.html` at 390 px light, `support.html` at 390 px dark, `terms.html` and `support.html` at 320 px | readable in the new colours, bullets and paragraph spacing kept, no sideways scrolling. Their own redesign is increment 2 |
| Console | after all of the above | no messages |
| Network | the request list | every request to `http://127.0.0.1:8731/` (the pages) or `http://127.0.0.1:8732/` (the scratch frame tool); none external; all 200 |
| References | `grep -n -o -E '<script\|https?://[^"<) ]*\|@import\|url\(' website/*.html website/*.css` | the five expected matches only (clarification B) |
| Page weight | `stat -f%z` | `index.html` 5,794 bytes (was 5,067), `style.css` 8,625 (was 4,254); the landing page with everything it loads 693,708 (was 688,610). The images are unchanged until the ready-to-host increment |

Note for later checks: the pane kept an older copy of `style.css` once after an edit; a forced reload (`fetch('style.css', {cache: 'reload'})`, then reloading the page) showed the current file.

**Not done in this increment:** the three text pages' own layout; `404.html`, metadata, icons, `robots.txt`, image sizes, `_headers`; `docs/WEBSITE.md`; the acceptance screenshots at 1280 px (capture method still open).

### 12. The user's look at increment 1

Asked "Is the landing page right, so that I continue with the three text pages?", the user answered: **"Yes, continue"**. Two questions put in the same message for later increments were not answered by that and stay open: whether Cloudflare's public documentation may be read before the publishing steps are written, and how the 1280 px acceptance screenshots are captured.

### 13. Increment 2: the privacy, support and terms pages in the same system

**Changed files**

- `website/privacy.html`, `website/support.html`, `website/terms.html`: rewritten by a script that replaced six pieces of markup per page and nothing else: the header (`site-header`, `wrap`), the title block (`page-title`), `main` (`prose`), the footer (`wrap`), the small icon's size, and a class on `body`. In `support.html` each of the 12 questions and its answer is also wrapped in a `div` (allowed inside `dl`). **No word, link or placeholder changed; the draft marks are as they were.**
- `website/style.css`: the temporary block for the old markup is gone. New rules for the text pages: the header ends in the landing page's rounded corners; the title sits on the reading column (44 rem) so it lines up with the text; each section starts with a hairline; list bullets in the accent colour; one box per question on the support page.

**Checks**

| Check | How | Result |
|---|---|---|
| Statements neither weakened nor widened | the whole visible text of each page (tags removed, whitespace normalised) and every `href`, old (`git show HEAD:website/…`) against new | identical text in the same order: true for all three (671, 598 and 508 words); same links: true for all three |
| Leftover old class names | `grep -n -E '\.band\|\.inner\|\.title[^-]' website/style.css website/*.html` | none |
| Widths | every page laid out at 320, 390, 768 and 1280 px (16 layouts, measured in frames of those widths) | no sideways scrolling and nothing past the right edge in any of them |
| Look | `privacy.html` at 390 px light; `support.html` at 390 px and at 1280 px dark; `terms.html` at 1280 px light | header, title and text line up (title and text both start 16 px from the edge at 390 px); the question boxes read one by one; sections are separated |
| Contrast by calculation | `phase31-contrast.py website/style.css` | 40 of 40 pairs pass (no colour was added); lowest text pair 5.26:1 |
| Headings and images | counted | one `h1` per page; 10, 5 and 11 `h2`; no image without `alt` |
| Console | after the checks | no messages |
| References | the same `grep` as before | the five expected matches only (line numbers in `support.html` moved with the new `div`s) |
| Page weight | `stat -f%z` | `privacy.html` 5,674 bytes (was 5,637), `support.html` 5,787 (was 5,270), `terms.html` 4,358 (was 4,321), `style.css` 9,078 (was 4,254 before the phase) |

**Preview server changed:** the browser kept showing older copies of pages after edits (Python's plain server sends no caching header). The website preview now runs through a small scratch script, `<session scratchpad>/phase31-serve.py`, which serves the folder on `127.0.0.1:8731` with `Cache-Control: no-store` and can also serve it under a path prefix for the sub-path check. Nothing of it is in the repository.

### 14. The user's look at increment 2, and two answers (2026-11-11, asked with options)

| Question | The user's answer |
|---|---|
| Are the three text pages (privacy, support, terms) right? | **"I would like for just the questions to be viewable like in a FAQ page, then when theyre clicked on it will drop down the rest of the box and show the answer."** (typed; neither "Yes, continue" nor "Changes first" was chosen) |
| May I read Cloudflare Pages' public documentation before writing the publishing steps and the `_headers` file? | **"Yes, read the docs (Recommended)"**: read-only requests to the public documentation; nothing about the user or the project is sent; what is read is recorded with its date. Not chosen: "No, from knowledge" |
| How should the acceptance screenshots at 1280 px be captured? | **"Scaled frame (Recommended)"**: each page in a 1280 px frame scaled to 62 %, captured in the pane. Not chosen: "Headless browser", "I look myself" |

### 15. Increment 2, revised: the support page's questions open on a click

**Changed files**

- `website/support.html`: each of the 12 questions is now a `<details>` element with the question as its `<summary>` and the answer as a paragraph inside; the three lists are plain `div`s (`faq`). This is the browser's own element, so **no script is needed** (the Phase 22 constraint stays) and it works with the keyboard. All questions start closed; several can be open at once. The contact block, the three headings and "About Jellyfin" stay visible. **No word or link changed.**
- `website/style.css`: the question boxes' rules: only the question shows, with an arrow in the accent colour that points down when closed and up when open; the question is at least 44 px tall; the focus ring sits inside the box. No animation, so nothing to switch off for reduced motion.

**Checks**

| Check | How | Result |
|---|---|---|
| Text unchanged | the visible text and every `href` of `support.html` against the Phase 22 page (`git show 6ada8a7:website/support.html`) | identical text in the same order: true; same links: true |
| Closed at the start | counted in the page | 12 `details`, 0 open |
| Mouse | a click on "How do I add my server?" | it opens and shows its answer; the others stay closed |
| Keyboard | Tab to the next question, Return | the focused question opens; the focus ring (3 px) is visible around it |
| Widths, with every answer open | laid out at 320, 390, 768 and 1280 px | no sideways scrolling, nothing past the right edge; every question at least 52 px tall |
| Light and dark | 390 px | both look as intended |
| Script | `grep -c '<script' website/support.html` | 0 |
| Console | after the checks | no messages |

**Known limits of this pattern, accepted with the user's choice:** a closed answer is not printed, and a browser's "find on page" opens a closed answer only in some browsers.

### 16. Cloudflare Pages' documentation (read 2026-11-11, with the user's word; read only)

Eight public pages under `developers.cloudflare.com/pages/` were read by a fetch helper that was given no name, address or detail of the user or the project: `configuration/serving-pages/` (page dated Nov 11, 2026), `configuration/headers/` (Aug 25, 2026), `get-started/direct-upload/` (Apr 21, 2026), `get-started/git-integration/` (Apr 21, 2026), `configuration/build-configuration/` (Sep 18, 2026), `platform/limits/` (Sep 5, 2026), `configuration/custom-domains/` (Nov 11, 2026), `configuration/preview-deployments/` (Oct 12, 2026). What they say, as the helper reported it:

| Topic | What the documentation says | "Not stated" |
|---|---|---|
| `.html` addresses | An HTML page is redirected to its address without the extension (`/contact.html` to `/contact`) | the status code; whether it can be turned off; `/index.html` to `/` |
| Unknown addresses | With a top-level `404.html`, the closest `404.html` up the folder tree is served. **Without one, every unknown address serves the root page** (the single-page-application behaviour) | the status code |
| Caching | An `ETag` on every 200 response; `Cache-Control: public, max-age=0, must-revalidate`. "In most situations, you should avoid setting up any custom caching on your site"; long lifetimes only for files with a content hash in their names | |
| `_headers` | A plain text file in the published folder: a path line, then indented `Name: value` lines; `#` starts a comment; one `*` splat per path; `! Name` removes a header; up to 100 rules, 2,000 characters per line; not applied to Pages Functions | whether the rules apply to the 404 response and to redirects |
| Headers always added | `Referrer-Policy: strict-origin-when-cross-origin`, `X-Content-Type-Options: nosniff`, `Access-Control-Allow-Origin: *`. Preview deployments also get `X-Robots-Tag: noindex` | |
| Direct Upload | A folder or a zip by drag and drop in the dashboard (1,000 files, 25 MiB each), or `npx wrangler pages deploy <folder>` (20,000 files). **A Direct Upload project cannot be switched to Git integration later** | |
| Git integration | "If you do not need a build step, leave the Build command field blank" (another page says `exit 0`); a "Root directory" setting exists; private repositories are supported | the output directory for a site with no build step |
| Limits (Free) | 20,000 files per site, 25 MiB per file, 500 builds a month, 100 custom domains per project | |
| Addresses | `<project>.pages.dev`; previews at `<hash>.<project>.pages.dev`. An apex domain must be a Cloudflare zone (its nameservers at Cloudflare); a subdomain needs only a CNAME to `<project>.pages.dev`, added in the Pages dashboard first | |
| Status of Pages | None of the eight pages calls Pages deprecated or tells new projects to use something else | |

What I had said from memory held (no build step, a `_headers` file, a root address). One thing differs from what a reader might expect: the documentation advises **against** long cache lifetimes for files like these, so the `_headers` file sets none.

### 17. Increment 3: the ready-to-host items

**New files in `website/`**

| File | What it is |
|---|---|
| `404.html` | "Page not found" in the site's look, with links to the landing page and Support. It carries `<base href="/">`, because a host serves it for unknown addresses at any depth; a comment in the file says to change it if the site sits under a path. `noindex`. **Its three sentences are new text** ("There is no page at this address.", "The address may be mistyped, or the page may have moved.", "Go to the FinMusic page, or see Support.") |
| `robots.txt` | every page may be read; no sitemap line until the address is known |
| `_headers` | for Cloudflare Pages: a Content-Security-Policy that lets a page load only this site's own stylesheet and images (`default-src 'none'; img-src 'self'; style-src 'self'; base-uri 'self'; form-action 'none'; frame-ancestors 'none'`) and `X-Frame-Options: DENY`. **No cache rule**, as Cloudflare's documentation advises. Other hosts ignore the file |
| `favicon.ico` | 16, 32 and 48 px, with the icon's rounded corners |
| `assets/icon-96.png`, `assets/icon-336.jpg` | the icon for the navigation (shown at 32 px) and for the landing page (shown at up to 112 px) |
| `assets/preview.jpg` | 1200 × 630, the icon on its own gradient, for link previews; no text in it |
| `assets/screenshot-1-480.jpg` … `-5-480.jpg` | 480 × 1043 copies of the five screenshots for screens up to 2x; the 660 px files stay for 3x phones |

**Changed files:** the `head` of `index.html`, `privacy.html`, `support.html` and `terms.html` (theme colour for light and dark; `og:` tags with title, description and the preview image as a **relative path**, as decided; `twitter:card`; `favicon.ico`; `assets/icon.png` as the Apple touch icon) and their navigation icon (`icon-96.png`). `index.html` also: the landing icon (`icon-336.jpg`), and on the screenshots `srcset`, `sizes`, `decoding="async"`, and `loading="lazy"` on the third to fifth. `assets/icon.png` (512 px) is unchanged and still described correctly by `Design/AppIcon/README.md`; it is now only the touch icon.

**How the images were made** (scratch tools in the session scratchpad; `Design/` and the app's asset catalog were only read)

- `swift <scratchpad>/phase31-images.swift FinMusic/Assets.xcassets/AppIcon.appiconset/AppIcon.png <scratch folder>`: the favicon sizes with rounded corners (22.37 % of the side), the 96 and 336 px icons, the preview image (the gradient `#B9A4F8` → `#8FA9F6` → `#66B8F4` from the icon's palette, the icon at 320 px with a soft shadow). Core Graphics only; nothing installed.
- `favicon.ico`: the three PNGs packed into one ICO container by a few lines of Python.
- `sips -Z 1043 -s format jpeg -s formatOptions 82 Design/Screenshots/N-*.png --out website/assets/screenshot-N-480.jpg` for N = 1 to 5.

**Checks**

| Check | How | Result |
|---|---|---|
| Links and assets from the root | `python3 -I -B <scratchpad>/phase31-linkcheck.py http://127.0.0.1:8731/` (the five pages, `robots.txt`, `favicon.ico`, and an address that does not exist two folders deep; every `href`, `src`, `srcset` and `og:image`) | 63 internal references, 0 failures; the unknown address returned 404 with `404.html`, whose links all resolved |
| The same under a path | a scratch copy of the folder with `404.html`'s `<base href="/finmusic/">`, served only under `/finmusic/` on port 8733 | 63 internal references, 0 failures; `http://127.0.0.1:8733/index.html` (outside the path) 404 |
| With the `_headers` rules sent | the preview server sends the `/*` rules; all five pages opened in a fresh tab | every page styled, every image loaded, **console: no messages**; a `fetch` I tried from the console was refused, which shows the policy is in force |
| Network | the tab's request list | 21 requests, all to `http://127.0.0.1:8731/`, all 200 |
| Which screenshot file is chosen | read from the page on a 2x screen | the 480 px files at phone and wide widths; the third to fifth load after the first two |
| The 404 page | opened through `/no-such-folder/deeper/no-such-page` at 390 px | styled, icon loaded, links point to the root |
| Text unchanged | visible text of the four pages against increment 2 | identical for all four |
| References | the same `grep`, now also over `_headers` and `robots.txt` | the five expected matches only |
| Page weight (bytes) | `stat -f%z` | landing page with everything it loads: **313,944** with the 480 px screenshots (screens up to 2x), **559,303** with the 660 px ones (3x phones); before the phase 688,610. Text pages: 23,264 / 23,584 / 21,845 (before: about 166,000 each, most of it the 512 px icon). `404.html`: 18,436. Not counted: `favicon.ico` (5,167, fetched once) and `preview.jpg` (36,338, fetched only by link-preview services) |

Two notes on the preview pane: images marked `loading="lazy"` waited while the pane was hidden and loaded as soon as it drew a frame; and the 1280 px frame method cannot show pages from the port that sends `X-Frame-Options: DENY`, so a second preview port (8734) serves the same folder without the extra headers for framed captures.

### 18. Increment 4: `docs/WEBSITE.md`

New file, eight sections: what each file is; previewing on the Mac (and on the iPhone over the same Wi-Fi, as the user's choice); the placeholders and draft marks to settle before publishing, with where each stands; publishing on Cloudflare Pages by Direct Upload or by Git integration, with the choice between them and a table of checks for the first deployment; what `_headers` does and how to drop it; what to change after publishing (the preview image's full address, the App Store link, the addresses for App Store Connect, another host or a path) and the follow-up in the app; making the two screenshot sizes from new originals; the check to run after any change.

- The Cloudflare steps rest on § 16. Three things its documentation does not state are marked "not stated" in the guide, to be checked at the first deployment: the output directory for a site with no build step, whether `_headers` applies to the 404 response, and the redirect's status code.
- Checked: the guide's preview command (`python3 -m http.server 8731 --bind 127.0.0.1 --directory website`, tried on a spare port) answers 200; the folder has 23 files; `grep -n -i -E 'placeholder|draft' website/*.html` finds the 16 lines the guide's tables describe.
- Not checkable here: every step that needs a Cloudflare account. They are the user's.

### 19. The acceptance run (2026-11-11, on commit `2deaf3a`; the working tree was clean)

Preview servers for the run, all bound to `127.0.0.1` and all scratch (`<session scratchpad>/phase31-serve.py <folder> <port> […]`): port 8731, `website/` at the root, sending the `/*` rules of `_headers` and `404.html` for unknown addresses; port 8733, a scratch copy of the folder served only under `/finmusic/`, its `404.html` with `<base href="/finmusic/">`; port 8734, `website/` without the extra headers, for the 1280 px frames; port 8732, the scratch frame page. Afterwards 8732, 8733 and 8734 were stopped; 8731 was left running for the user's review. **No preview configuration exists in the repository** (`ls -a .claude`: only `settings.json`).

| Acceptance item | Command or method | Result |
|---|---|---|
| Every page in light and dark at 390, 768 and 1280 px | the Browser pane with the viewport and appearance set; 390 and 768 px directly from port 8731; 1280 px as a 1280 px frame scaled to 62 % (the user's choice), from port 8734 | **30 screenshots** (5 pages × 2 appearances × 3 widths), each looked at: header, title and text in place, nothing cut off or overlapping. Kept as `<session scratchpad>/phase31-acceptance/<page>-<width>-<light or dark>.jpg`, not committed. Each shows the top of the page; the rest of each page is covered by the measurements below |
| Console | read after the 390 and 768 px rounds and again at the end | **no messages** |
| Network | the tab's request list for the whole run | 238 requests, every one to `http://127.0.0.1:8731/`, `:8732/` (the scratch frame page) or `:8734/`; none to another host; all 200 |
| Links and assets from the root | `python3 -I -B <scratchpad>/phase31-linkcheck.py http://127.0.0.1:8731/` | 63 internal references from 8 addresses, **0 failures**; the unknown address two folders deep returned 404 with `404.html` |
| Links and assets under a path | the same against `http://127.0.0.1:8733/finmusic/` | 63 internal references, **0 failures** (with the one documented change to `404.html`) |
| Contrast by calculation | `python3 -I -B <scratchpad>/phase31-contrast.py website/style.css` | **40 of 40 pairs pass** (20 light, 20 dark). Lowest text pair 5.26:1 against 4.5; lowest focus ring 5.98:1 against 3 |
| Keyboard order | the focusable elements of each page in document order; Tab and Return tried on the landing page and the support page (§ 11, § 15) | landing page: the four navigation links, the screenshot row, "privacy policy", "support page", three footer links. Support: navigation, the 12 questions in order (a link inside an open answer comes after its question), jellyfin.org, footer. Privacy, terms and 404: navigation, the links in the text, footer. No positive `tabindex` on any page |
| Focus visible | seen on a navigation link, the screenshot row and a question (§ 11, § 15) | a 3 px ring, in the text colour on the gradient and in the accent colour elsewhere |
| 320 px | each page laid out in a 320 px frame, every answer open | no sideways scrolling and nothing past the right edge on any of the five |
| 200 % text | the root font size set to 200 % in each page at 390 and 1280 px (inspection only) | no sideways scrolling and nothing past the right edge in any of the ten layouts |
| Other widths | each page at 390, 768 and 1280 px in frames | the same, 15 layouts |
| Structure | read from each page | one `h1` per page; `lang="en"`; every image has an `alt` |
| No script, web font or external request | `grep -n -o -E '<script\|https?://[^"<) ]*\|@import\|url\(' website/*.html website/*.css website/_headers website/robots.txt` | the five expected matches only: `privacy.html:60 https://lrclib.net`; `support.html:54 http://192.168.1.20:8096` and `https://music.example.com`; `support.html:63 http://`; `support.html:115 https://jellyfin.org` |
| Page weight, before and after (bytes) | § 4 and § 17 | landing page 688,610 → 313,944 on screens up to 2x, 559,303 on 3x phones; privacy 166,921 → 23,264; support 166,554 → 23,584; terms 165,605 → 21,845; `404.html` (new) 18,436 |
| Only this phase's files changed | `git diff --name-only 6ada8a7..HEAD`; `git status --short` | `docs/PHASE-31-LOG.md`, `docs/WEBSITE.md`, `phases/31-website.md` and 17 files under `website/`; nothing else. Working tree clean |
| Reduced motion | read from `style.css` | no animation or transition anywhere, so there is nothing to switch off |

**Not verified, and why**

- The pages on an iPhone and in Safari: this run used the app's Browser pane (a Chromium engine). They are the user's checks 1 and 2.
- Anything on Cloudflare: the redirects, the 404 behaviour, `_headers` as Cloudflare applies it. Only a local imitation was run. `docs/WEBSITE.md` § 4.1 has the checks for the first deployment.
- Link previews: no service was contacted; the preview image is a relative path until the address is known.
- Screen readers: the structure was read from the page; no screen reader was run.
- The legal content of the privacy and terms pages: out of scope; their text is unchanged.

### 20. For the user's review

**What differs from what the phase file expected, to decide or accept**

1. **`_headers` carries a Content-Security-Policy** and `X-Frame-Options: DENY`, which the phase file did not name (it said "cache and header notes"). The policy makes "no external requests" a rule the browser enforces. The file can be deleted without any other change.
2. **`404.html` has three new sentences** (§ 17). The 404 page was in scope; its wording is new and is the user's to change.
3. **The support page's questions are closed until clicked**, at the user's request (§ 14). A closed answer is not printed, and "find on page" opens it only in some browsers.
4. **The check tools live in the session's scratchpad**, not in the repository (`phase31-contrast.py`, `phase31-linkcheck.py`, `phase31-serve.py`, `phase31-images.swift`): the phase may only change `website/` and its three documents. They disappear with the session unless the user wants them kept somewhere.
5. **The gradient runs straight down** instead of slightly diagonal as in mock-up B, because it spans the header and the screenshot area.

**The phase file's manual checks, written from what was built**

1. **Safari on the Mac.** Run `python3 -m http.server 8731 --bind 127.0.0.1 --directory website` in the worktree (or use the session's server while it runs) and open `http://127.0.0.1:8731/`. In light and dark (System Settings › Appearance), wide and narrow: the landing page shows five framed screenshots side by side when wide, with Now Playing in the middle, and a row to swipe when narrow; nothing overlaps or is cut off. Open Privacy, Support and Terms from the navigation. On Support, click a question: its answer drops down; click again: it closes. Tab through a page: the focus ring is always visible.
2. **iPhone.** With the server started without `--bind 127.0.0.1` (the user's choice, `docs/WEBSITE.md` § 2), open `http://<the Mac's name>.local:8731/` on the same Wi-Fi: the text is readable, the screenshots swipe sideways, the questions open on a tap, and the page does not scroll sideways.
3. **Privacy and terms.** Read `privacy.html` and `terms.html` once more: nothing says more or less than before. (Compared by script: identical text and links.) The draft marks are still there.
4. **`docs/WEBSITE.md`.** Follow it up to, not including, publishing: § 2 previews, § 3 lists every placeholder, § 4 gives the two ways to publish on Cloudflare Pages and what to check after the first deployment. Every step should be clear.

Things to try that should fail gracefully: an address that does not exist (the plain Python server shows its own error; open `/404.html` to see the page a host would show); the pages with text at 200 % (Command-plus in Safari); the support page printed with all answers closed (only the questions print).

### 21. The user's review, first answer, and the deck for narrow screens (2026-11-11)

Asked "Does the website pass your four checks?", the user answered: **"i dont really like the side scrolling of the images in the hero on narrow displays. It doesnt feel modern or nice to look or interact with. Everything else feels fine for now."**

Three alternatives without sideways scrolling were built as mock-ups from the current page (scratch files, served at `http://127.0.0.1:8732/`, each at phone width in light and dark) and shown in the Browser pane: **A · Deck** (the five overlap in one row, Now Playing in front; a tap brings another to the front; about 530 px of the page at phone width), **B · Gallery** (one large, four small beneath; a tap swaps one in; about 830 px), **C · Staggered grid** (two columns, nothing to tap; about 1,370 px). Asked which should replace the sideways-scrolling row, the user chose: **"A · Deck (Recommended)"**. Not chosen: "B · Gallery", "C · Staggered grid".

**Changed files**

- `website/index.html`: inside the screenshot group, five hidden radio buttons (one per screenshot, each named by its caption through `aria-labelledby`, the first one checked), and each device frame is now the `label` of its radio button. The `tabindex` on the group is gone (nothing scrolls any more), as is `loading="lazy"` (all five are on screen at once), and `sizes` describes the new widths. **No word, link, image file or `alt` text changed. There is no `form` element and no script; nothing is sent anywhere.**
- `website/style.css`: below 60 rem the swipe row is replaced by the deck: the five overlap in one row in the same order as on a wide screen (Synced lyrics, Your library, Now Playing, Albums, Up Next), the four that are not chosen at 86 % size; the chosen one comes to the front at full size and only its caption shows, centred below. From 40 rem the deck is spread further apart. The 0.18 s size change runs only when the reader has not asked for reduced motion. From 60 rem up the radio buttons are switched off (`display: none`) and the wide layout is as before; its rules now count figures with `:nth-of-type`, because the radio buttons come first in the group.
- `docs/WEBSITE.md`: one sentence in the file table about the deck.

**Checks** (ports: 8731 with the `_headers` rules, 8734 without, for frames)

| Check | How | Result |
|---|---|---|
| Text, links, images unchanged | visible text, every `href`, `src`, `srcset` and every `alt` of `index.html` against the commit before | identical |
| No script, no form | counted in `index.html` | `<script` 0, `<form` 0, radio buttons 5 |
| Nothing scrolls sideways | the page laid out at 320, 390, 640, 768 and 960 px | no sideways scrolling of the page, the deck itself does not scroll (`scrollWidth` equals `clientWidth`), nothing outside the page on either side |
| The switch to the wide layout | laid out at 960 and 961 px | 960: deck, radio buttons active; 961 and 1280: five side by side, radio buttons off |
| Wide screens unchanged | 1280 px frames, light and dark | as before: five side by side, Now Playing in the middle |
| Tap or click | clicks on the visible edge of Up Next and of Albums at 390 px | each came to the front at full size with its caption; the others stepped back |
| Keyboard | Left arrow with the group focused; the order read from the page | the selection moved to Synced lyrics, which came to the front with a 3 px focus ring around its frame. Tab order on a narrow screen: the four navigation links, the screenshots (one stop; the arrow keys choose), then the links as before. On a wide screen the screenshots are no stop at all |
| Names for assistive technology | read from the page | the group is labelled "Screenshots"; each radio button is named by its caption ("Now Playing", …); every image keeps its `alt` |
| Larger text | root font size 200 % at 390 and 768 px | no sideways scrolling, nothing outside the page |
| Light and dark | 390, 768 and 1280 px in both | as intended; seven captures replaced or added in `<session scratchpad>/phase31-acceptance/` (the landing page at 390, 768 and 1280 px in light and dark, 320 px, one with Albums in front, one with keyboard focus) |
| Which image file is chosen | read from the page on a 2x screen at 390 and 768 px | the 480 px files |
| Console | after the checks, on the port that sends the policy | no messages |
| Links and assets | `phase31-linkcheck.py http://127.0.0.1:8731/` | 63 internal references, 0 failures. The sub-path run was not repeated: no `href`, `src` or `srcset` changed |
| Contrast | `phase31-contrast.py website/style.css` | 40 of 40 pairs pass (no colour changed) |
| References | the same `grep` | the five expected matches only |
| Page weight (bytes) | `stat -f%z` | `index.html` 8,429, `style.css` 12,210. Landing page with everything it loads: 316,901 with the 480 px screenshots, 562,260 with the 660 px ones. Text pages: 25,559 / 25,879 / 24,140; `404.html` 20,731 (each grew by the stylesheet's 2,295 bytes) |

One thing seen only in the hidden preview pane: right after a click, a capture showed the frames before the size change had finished (the pane does not advance animations while hidden); a second later the state was right. Not seen as a defect of the page; worth a look in Safari.

**This replaces two lines of § 20** for the user's checks: on a narrow screen the landing page now shows the five screenshots overlapping in one row, Now Playing in front; a tap on another brings it to the front and shows its caption; nothing swipes or scrolls sideways.

### 22. The user's look at the deck (2026-11-11)

Asked "Does the deck feel right on a narrow screen?", the user answered: **"Yes, it does"**.

Where the review stands, in the user's words: the sideways-scrolling row was the one thing named (§ 21, now replaced), with **"Everything else feels fine for now."** The user has not said that the phase is approved, and has not said that the main checkout is free. Nothing in a shared document says this phase is awaiting validation or approved.

Still open from § 20: whether the check tools in the session's scratchpad (`phase31-contrast.py`, `phase31-linkcheck.py`, `phase31-serve.py`, `phase31-images.swift`) should be kept in the repository. That needs a place outside this phase's files, so it needs the user's word. (Answered in § 23.)

### 23. The check and image tools are kept in the repository (2026-11-11)

Asked "Should the check scripts be kept in the repository, outside this phase's files?" (they would otherwise disappear with the session's scratch folder; the example place named was `scripts/`), the user answered: **"Keep them"**.

**This is an exception to the phase's file rule, by the user's word:** a new folder `scripts/website/` with six new files. No existing file outside this phase's list was edited.

| File | What it is | From the scratch tool |
|---|---|---|
| `scripts/website/serve.py` | the preview server: `127.0.0.1` only, no caching, `404.html` for unknown addresses, `--headers` sends the `/*` rules of `_headers`, `--prefix` serves below a path | `phase31-serve.py`, with named options and a usage text |
| `scripts/website/linkcheck.py` | every internal link, image and `srcset` entry of the five pages; only `127.0.0.1` is requested | `phase31-linkcheck.py`, with clearer usage errors |
| `scripts/website/contrast.py` | the contrast of the stylesheet's colour pairs in light and dark; exit status 1 if one fails | `phase31-contrast.py`; reads `website/style.css` when no path is given |
| `scripts/website/make-images.swift` | the favicon sizes, the two icon files and the preview image from the 1024 px app icon | `phase31-images.swift`, without the two files the site does not use |
| `scripts/website/make-favicon.py` | packs the three favicon PNGs into `favicon.ico` | the lines that were run inline in § 17 |
| `scripts/website/make-images.sh` | runs the two above and copies the results into `website/` (or into a folder given as an argument) | new wrapper |

Not kept: the mock-up builders, the frame page for 1280 px captures and the acceptance screenshots. They belong to this session's review, not to maintaining the site.

**Checks, each tool run from its new place**

| Check | Command | Result |
|---|---|---|
| Contrast | `python3 -I -B scripts/website/contrast.py` | "40 of 40 pairs pass; smallest margin: 5.26:1 against 4.5"; exit status 0 |
| The image tools reproduce the committed files | `scripts/website/make-images.sh <scratch folder>`, then `cmp` of each result with the file in `website/` | `favicon.ico`, `assets/icon-96.png`, `assets/icon-336.jpg` and `assets/preview.jpg`: **identical, byte for byte** |
| Preview server | `python3 -I -B scripts/website/serve.py website 8731 --headers`; `curl` | an unknown address 404; `/_headers` itself 404; the response carries `Cache-Control: no-store`, the `Content-Security-Policy` line and `X-Frame-Options: DENY`. With `--prefix /finmusic` on a scratch copy: `/index.html` outside the path 404 |
| Link check, root | `python3 -I -B scripts/website/linkcheck.py http://127.0.0.1:8731/` | 63 internal references, 0 failures; exit status 0 |
| Link check, under a path | the same against `http://127.0.0.1:8733/finmusic/` (scratch copy, `404.html` with `<base href="/finmusic/">`) | 63 internal references, 0 failures |
| Wrong use | `linkcheck.py` with no address, and with an address on another host | a usage line; "the base address must be on 127.0.0.1 and end in /". No request was made |

`docs/WEBSITE.md` now names the tools: the preview script in § 2, the image script in § 7.1, the two checks in § 8.

For the acceptance item "only this phase's files changed": the list is now `website/`, `docs/WEBSITE.md`, `docs/PHASE-31-LOG.md`, `phases/31-website.md`, and `scripts/website/` by this exception.

## What waits

- **The user's word that the main checkout is free.** Then, each step asked first: merging `main` into this branch; folding this log into `docs/PROGRESS.md`; adding the phase to `docs/ROADMAP.md` if it is not there; merging into `main`; the tag `phase-31-approved` only after the user's explicit approval of the phase.
- **The user's own checks that this session could not make:** the pages in Safari and on the iPhone (the deck's tap and its 0.18 s size change in particular), and a first deployment on Cloudflare (`docs/WEBSITE.md` § 4.1).
- **Phase 28's retaken screenshots:** when the user says they are ready, they are taken read-only from the branch `phase-28-store-followups` with `git show`, and both sizes of each are made as `docs/WEBSITE.md` § 7 says.
- **The user's own steps:** the placeholders and draft marks, publishing, and afterwards the preview image's full address (`docs/WEBSITE.md` § 3, § 4, § 6).
- **Follow-up, not done here:** after the user publishes the pages, the app's About rows need their addresses in `Config/Shared.xcconfig` (`FINMUSIC_PRIVACY_POLICY_URL`, `FINMUSIC_TERMS_URL`, `FINMUSIC_SUPPORT_URL`, `FINMUSIC_SUPPORT_EMAIL`). That is an app change for a later phase.
