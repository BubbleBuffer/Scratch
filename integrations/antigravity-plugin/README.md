# Scratch Memory & Wiki Plugin for Antigravity

Connects Antigravity to the Scratch notes vault and per-repo wikis for cross-session memory and documentation coherence.

## What it provides

- **SessionStart hook** (`scripts/session-start.mjs`): injects `notes memory rules`, the `global` memory index (with offline cache), expired `until-YYYY-MM-DD` memory alerts, and a concise project-wiki orientation for the current workspace (`Projects/<repo>` `Current focus`, open/unstatused `Plan:` pages, and local `wiki/` or `docs/`).
- **Always-on rules** (`rules/AGENTS.md`): enforces the two-wiki split (Scratch `Projects/` for plans/decisions/focus; repo `wiki/` or `docs/` for current implementation) and routes memory, vault, and hygiene work to the right skill.
- **Skills** (`skills/`): `memory`, `vault`, `project-wiki`, and `wiki-hygiene`.

## Prerequisites

- The `scratch` MCP server configured in Antigravity (`mcp_config.json`).
- The `notes` CLI on `PATH`, configured via `notes/config.toml` or `NOTES_HUB_URL` / `NOTES_TOKEN`.

## Install

Copy this directory (excluding `test/`) to `~/.gemini/config/plugins/scratch-workflow/`:

```powershell
$dst = "$env:USERPROFILE\.gemini\config\plugins\scratch-workflow"
New-Item -ItemType Directory -Force -Path $dst | Out-Null
Copy-Item -Recurse -Force plugin.json, hooks.json, rules, skills, scripts, README.md $dst
```

## Test

```bash
node --test test/session-start.test.mjs
```
