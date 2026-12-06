# Phase 24 — Docs archive: shorter `docs/PROGRESS.md` (docs only)

## Goal
Make every session's start-up read shorter without losing a line of evidence: move the work logs and checklists of the finished early phases out of `docs/PROGRESS.md` (4,416 lines, 656 KB on 2026-11-10) into `docs/archive/`, word for word, and leave pointers behind. No code, asset, test or build-setting change.

## Origin and decisions already made
- The code audit's process note (`docs/research/CODE_AUDIT.md` § 6, 2026-11-08) proposed archiving the roadmap-1 and roadmap-2 phase logs (phases 01–16). Phase 23 left it out "unless the user asks".
- In the roadmap 4 planning session (2026-11-10) the user chose **"Docs archive"** and its place **"First, as Phase 24 (Recommended)"**, so that every later session starts with a shorter file.

## Decisions asked at the start (with options)
1. **What moves.** Phases 01–16 with their checklists and the roadmap-2 planning entry (recommended; about 3,170 lines), or also phases 17–20 (about 850 more lines), or only roadmap 1 (phases 01–09).
2. **Archive layout.** One file per roadmap (`docs/archive/PROGRESS-roadmap-1.md` for 01–09, `PROGRESS-roadmap-2.md` for 10–16; recommended), or one file per phase.
3. **`docs/ARCHITECTURE.md`** (1,223 lines, 200 KB). Leave it whole (recommended: it describes the code as it is, and later phases update it), or move sections that only record superseded designs. Any section proposed for moving is listed for the user first.
4. **Start-up reading rules.** `CLAUDE.md` and `docs/WORKFLOW.md` tell each session to read `docs/PROGRESS.md`. Leave both files as they are (recommended), or add one line saying the archive is read only when an old phase is needed. `CLAUDE.md` changes only with the user's explicit yes.
5. **Commit.** One commit at approval (recommended), not pushed.

## Rules for this phase
- **Move, never rewrite.** Archived text is byte-identical to what `docs/PROGRESS.md` held: no rewording, no re-wrapping, no "tidying" of old entries. Approval records are never edited.
- **These stay in `docs/PROGRESS.md`:** the header, the "Completed phases" table with every approval quote, "Current environment evidence", the current roadmap's work logs (the phases not chosen in decision 1), "Known risks / blockers" and "Future update format".
- Each archive file starts with three lines only: what it holds, the date of the move and the commit it was cut from. Nothing else is added to the moved text.
- `docs/PROGRESS.md` gets one short "Archived phase logs" section: phase, archive file, section title.
- References in other documents that name a moved section (`docs/HANDOFF.md`, `docs/ROADMAP.md`, `docs/RELEASE_NOTES.md`, `docs/DEVICE_TEST_GUIDE.md`, `docs/ARCHITECTURE.md`, `docs/research/*.md`, `docs/store/*.md`, `README.md`, `START_HERE.md`) are updated to the new place. Phase files of approved phases (`phases/01`–`23`) are left as written: they record what was asked at the time. `AGENTS.md` is the user's file and is not touched.
- No file outside `docs/`, `README.md` and `START_HERE.md` changes, apart from `CLAUDE.md` if decision 4 says so.

## Scope
1. Measure before: line and byte counts of `docs/PROGRESS.md`, and the line range of every section, in a table.
2. Create `docs/archive/` and move the chosen sections in their original order.
3. Add the "Archived phase logs" index to `docs/PROGRESS.md`.
4. Find and update the references (a grep for each moved section title and for "PROGRESS.md ›" across the documents listed above); list every changed reference in the work log.
5. Verify (see Acceptance), then record the before/after sizes.

## Acceptance and actual verification
- **Nothing lost, nothing changed:** a script compares the pre-move file (`git show HEAD:docs/PROGRESS.md`) with the kept file plus the archive files. Every original line appears exactly once in the result, in the same order within its section; the only added lines are the archive headers, the index and this phase's own entry. The command and its output are recorded.
- The "Completed phases" table and every approval quote are unchanged (`git diff` shows no change inside that table except the new rows of later phases).
- Every reference found in step 4 points to an existing file and section (a second grep finds no stale reference).
- `git status` and `git diff --stat`: only documents changed; no code, project, asset or configuration file.
- Before/after line and byte counts of `docs/PROGRESS.md` recorded.
- No build or test run is needed (documents only); this is stated, not skipped silently.
- Then `AWAITING_USER_VALIDATION`.

## Manual user validation
1. Open `docs/PROGRESS.md`: the header, the "Completed phases" table with the approval quotes, the newest phases, "Known risks" and the new index are there, and the file is much shorter.
2. Pick two old phases (for example 05 and 13) from the index and open them in `docs/archive/`: the log and its checklist read as before.
3. Open `docs/HANDOFF.md` and follow one reference to an archived section: it leads to the right place.

## Out of scope
- Any code, test, asset, build-setting or `project.pbxproj` change.
- Rewriting, summarizing or deleting old entries; changing approval records or tags.
- Shortening `docs/ARCHITECTURE.md` beyond decision 3.
- Phases 25–28, CarPlay (Phase 21, `BLOCKED`).
