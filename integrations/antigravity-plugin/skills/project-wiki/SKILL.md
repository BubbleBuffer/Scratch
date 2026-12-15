---
name: project-wiki
description: Keep a project's two wikis current while working on it - the internal wiki in the user's notes vault (plans, discussions, decisions, current focus) and the official docs in the repo (how it works now). Read before starting on an area, note settled discussions in the vault, update the repo docs after a subtask, fix pages found to be wrong. Use for any work inside a project (design discussion, implementation, debugging, review), and whenever the user asks what was decided or how something works.
---

# Project wiki

Each project has two wikis:

- **Internal wiki, in the notes vault.** What is planned, undecided or decided, and the current focus. We keep it up during conversations.
- **Official docs, in the repo** (`wiki/` or `docs/`, with an index). How the project works now. They ship with the code and are kept true to it.

Nothing syncs between them. A fact about how things work now lives in the repo docs, and the vault links to it. Never copy repo pages into the vault.

There is also a general wiki, the top-level vault page **Wiki**, for knowledge not tied to one project. Memory is separate (the `memory` skill).

Keeping both wikis current is part of the work. For wiki pages, the rules here replace the `vault` skill's "confirm first" and "don't restyle" rules.

## Finding the internal wiki

The project's page is a child of the vault's **Projects** page: `search_notes` with `in:[[Projects]] title:<name>` (or `in:Projects/* title:<name>`). That page is the index, and the wiki is its subtree. If the project has no page yet, create one under Projects when something worth keeping first comes up, and tell the user.

## The tree

The wiki is a tree of the things the project is made of. It reads like a small Wikipedia about the project, not like a folder of documents.

```
<Project> (index)
├─ Vision
├─ <Thing> …           the parts of the product, at most about nine
│  ├─ <Thing> …        parts of that part
│  └─ Plan: <change>   a planned change to it, temporary
├─ Roadmap             beside the tree
├─ Decisions           beside the tree: flat, numbered
├─ Log                 beside the tree: flat, dated
└─ Archive             beside the tree: flat
```

- **A page is a thing**: a part of the product or a concept in it (Views, Sync, Editor, Memory). Its title is a noun. It is never named after a document or a moment ("spec", "brief", "notes on", "v2").
- **A child is a part of, or a kind of, its parent.** If it is only *about* the parent, it is a section of the parent, not a page.
- **Pages are born by splitting.** New material goes into a section of the deepest page whose lead covers it. A section becomes a child page only when it is longer than about a screen or needs its own status. The parent keeps a one-paragraph summary and a link.
- **One home per fact.** Every fact, definition and decision is written in one place. Other pages link to it with at most a one-line summary. Before writing something, search for where it already is.
- **Shape.** At most about nine children per parent. A lone child folds back into its parent. At most four levels deep, counting the index.
- **Chronological material stays out of the tree.** Decisions go in Decisions, dated notes (releases, trial results, what happened) go in Log.
- **Small projects** start with the index and a few thing pages. Add Decisions, Log and Archive when first needed.

The top-level pages are listed on the index. Adding, removing or renaming one needs the user's yes.

## Page kinds

Every page opens with a **lead**: one to three sentences saying what the thing is and what is true of it now. Someone who reads only the lead is not misled.

**Thing page**

```
<lead>

## How it works        short; link to the repo doc for detail
## Open questions      remove the section when empty
## Decisions           links to decision pages, one line each
```

then a view of its children (see "Listing children"). No Status property.

**Plan page**, titled `Plan: <change>`, a child of the thing it changes. Property `Status`: `draft`, `proposed`, `approved`, `building`, `built`, `deferred` or `superseded`. No other spellings.

```
<lead: what changes and why, and the date it was approved if it was>

## Problem
## Proposal
## Touches             other things it changes, as links
## Open questions
```

**Decision page**, titled `0012 <Title>`, a child of Decisions. Numbers are never reused. Property `Status`: `accepted` or `superseded`.

```
<lead: the decision in one sentence, the date, who decided>

## Reason
## Consequences
## Supersedes / superseded by    links, when it applies
```

The Decisions page lists every decision, one line each, newest last. A change of course is a new decision; the old one gets `Status: superseded` and a link, and its text stays.

**Index** (the project page): a dated "Current focus" line, then one line per top-level page. At most about 15 lines. No dated entries, no release notes.

**Log**: dated entries, newest first, a few lines each.

Set properties with `create_page` or `edit_page` `set_props`: `"properties": {"Status": "draft"}`. Rename with the top-level `title` argument, not a property.

## Listing children

A parent does not hand-list its children with their status. It ends with a view block of its own children, which stays correct by itself:

````
```view
{"page": "<this page's id>", "kind": "List"}
```
````

If the view block does not render, list the children as plain links, without status.

## Lifecycle

- **A plan is approved**: set `Status: approved` and put the date in the lead. Change the substance of an approved plan only after the user agreed in chat.
- **A plan is built**: move what stays true into the thing page (briefly; how it works goes in the repo docs), set `Status: built`, and move the plan to Archive with `move_page`.
- **A plan is dropped or replaced**: set `Status: deferred` or `superseded`, say in the lead what replaced it, and move it to Archive.
- **A thing is removed from the product**: its page goes to Archive, with a lead saying since when and why.
- Archive pages are never edited again and never linked as current. Nothing is trashed without the user's yes.

Moving a page: `move_page` with `pages` and `parent`. Links are stored by page id, so they keep working after a move or rename. Never copy a page to move it.

## Keeping it true

You may do these without asking, on pages your work touches. Say what you changed in one line per page.

- Fix a statement that contradicts a decision, the code or another page. The newer accepted decision wins; when it is unclear which is right, ask.
- Merge two pages on the same thing, fold a lone child into its parent, split an overgrown section into a child.
- Rename a page to fit the rules, fix a wrong or missing Status, move a finished plan to Archive.
- Rewrite a lead that no longer says what is true.

Ask first for: changing the top-level pages, trashing anything, changing what an approved plan says, and any sweep over more than about ten pages.

**Check before working on an area.** Read its page, its children and its repo doc. Then run these and fix what they show within the area:

- `in:[[<Thing>]] title:"Plan:" status:none`: plans without a status.
- `in:[[<Thing>]] status:approved,building updated:<DATE>` with a date a month back: plans that may be built or dead. Check against the code.
- `in:[[<Thing>]] status:draft,proposed updated:<DATE>`: old drafts. Ask the user whether to defer them.

If your task contradicts an approved plan or an accepted decision, say so before building.

## When to write

- **Something was settled in discussion.** A decision gets a decision page and a line on Decisions; the thing page links to it. A change to a plan goes into the plan.
- **A subtask is done.** Update the repo doc for that area: how it works now, in a sentence or two. Then apply the lifecycle step to the plan.
- **Something happened worth remembering** (a release, a trial result, an incident): one Log entry.
- **The focus changed.** Rewrite the "Current focus" line on the index, with the date.
- **A page is wrong.** Fix it if it is in your path. Otherwise send a subagent with the page and the code paths, and carry on.

## Repo docs

The same rules, as files:

- Pages are named after the same things as the vault tree, so each thing has one vault page and one repo page.
- Every page opens with a lead. It describes how the thing works now, in the present tense. History goes in a short "History" section at the bottom or stays in git.
- No "state as of <date>" pages, no changelogs, no counts that drift (numbers of tests, files or tools).
- One home per fact, and every page reachable from the index.
- High-churn doc pages may include an optional `<!-- covers: path/glob/** -->` comment near the top so `wiki-hygiene` can check exact code-to-doc drift.
- Some projects generate parts of their docs from code. Edit the source, not the output.

## How to write

- Short and specific. One claim per sentence, so it can be checked.
- Plain language, for the user as much as for future sessions.
- Write what is true now. Edit in place; don't append "update:" notes or keep struck-out text.
- Don't record what the code, git history or project instruction files (`AGENTS.md` / `CLAUDE.md`) already say. Record intent, reasons and what would be expensive to rediscover.
- Link every other thing you mention, the first time, as `[[Title]]`.
- Mention updates briefly in your reply, as links: vault pages as `[Agent gateway](notes://page/<page id>)`, repo pages as file links.

## Delegating

A subagent or worker does not have this skill loaded. Name the vault pages and repo docs it should read, include updating the repo doc in its scope, and paste the rules it needs (the page kind, "one home per fact", the lead rule). You keep the vault pages yourself unless the assignment is wiki work.
