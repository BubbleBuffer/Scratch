---
name: wiki-hygiene
description: Consolidate agent memories, audit project wiki plans against code, and check repo docs for drift against recent commits. Use periodically, when asked to tidy memory or wiki pages, or when stale plans or expired rules show up at session start.
---

# Wiki and memory hygiene

Run a lean consolidation and drift pass across global memory, the active project's internal wiki in Scratch, and the repo's official docs (`wiki/` or `docs/`). Edit in place where the truth is clear; confirm first before trashing or reshaping user content.

## 1. Global memory consolidation

List every global memory: `search_notes` with `in:memory in:[[global]]` (no search words).

Check for:
- **Expired time-bounded rules**: slugs or descriptions with `until-YYYY-MM-DD` / `until YYYY-MM-DD` earlier than today's UTC date, or dated workarounds whose deadline passed. Verify whether the workaround is still needed; if not, delete it with `memory_delete(path)`.
- **Duplicates and near-duplicates**: two memories covering the same topic or rule. `memory_read` both, merge the durable facts into the cleaner path with `memory_update`, and `memory_delete` the redundant one (after confirming if any non-expired guidance would be lost).
- **Contradictions and stale paths**: memories referencing moved files, retired tools, or conflicting preferences. Check current files/config or ask the user which holds, then update or delete.
- **Misplaced project facts**: rules that belong to a single project rather than all projects. Move the fact into that project's internal wiki or repo docs (`project-wiki`), then delete the global memory once relocated (confirm if unsure).
- **Empty legacy databases under `Memory`**: `search_notes` with `in:memory` (depth 1 under `Memory`) can surface empty per-project memory databases left over from older layouts. Flag them to the user and ask before trashing.

Never delete non-expired user or feedback memories without confirming first.

## 2. Project wiki plan and structure audit

For the active project (or named projects), resolve its row under `Projects` (`search_notes` with `in:Projects/* title:<name>`), read its index page, and run the three staleness queries:

1. `in:[[<Project>]] title:"Plan:" status:none` — plans missing a `Status` property.
2. `in:[[<Project>]] title:"Plan:" status:approved,building updated:<DATE>` (30 days back) — plans that may already be shipped or abandoned.
3. `in:[[<Project>]] title:"Plan:" status:draft,proposed updated:<DATE>` (30 days back) — old drafts to defer or archive.

Also check structure:
- **Against code (`git log` / files)**: for `approved` or `building` plans, inspect `git log` and touched paths. If built, move what stays true into the `<Thing>` page (briefly) and repo docs (`wiki/` or `docs/`), set `Status: built`, and `move_page` the plan into `Archive`.
- **Current focus**: check the dated `Current focus` line on the project index against recent commits and open plans; rewrite it if stale.
- **Duplicates & shape**: look for duplicate project rows under `Projects`, lone child pages that should fold into their parent, overgrown sections (> ~1 screen) ready to split, or leads that no longer match reality.

Confirm with the user before: trashing any page, changing the substance of an `approved` plan, adding/removing/renaming top-level project pages, deferring old drafts, or sweeping more than ~10 pages.

## 3. Repo docs vs code drift audit

Check whether the repo has `wiki/` or `docs/`. Compare recent commits against documentation edits:

```bash
git log --since="30 days ago" --name-only --pretty=format:
```

- If a doc page has a `<!-- covers: glob1, glob2 -->` comment near the top, check whether files matching those globs changed more recently than that doc page.
- Otherwise, match changed code directories/modules against doc filenames and headings.
- For each potentially drifted doc page, read the doc and the changed code. Fix inaccurate descriptions in place in the present tense ("Write what is true now"), without adding changelogs, "state as of <date>" notes, or drifting counts.

## 4. Reporting

Keep the report concise, with one line per change and clickable links:
- Vault pages as `[Page Title](notes://page/<page id>)`
- Memories by `global/<category>/<slug>` path and action (`updated`, `deleted`)
- Repo docs as clickable file links
- Any open items needing the user's decision (old drafts to defer, ambiguous contradictions, legacy databases to trash).
