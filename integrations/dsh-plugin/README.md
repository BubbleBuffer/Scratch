# Scratch Memory & Wiki Plugin for DeepSeek Harness

Connects DeepSeek Harness (`dsh`) sessions to the Scratch notes vault and per-repo wikis for cross-session memory and documentation coherence.

## What it provides

- **System-prompt injection (`lib/index.js`, `lib/context.js`)**: on each session's first `system-prompt/assemble`, injects the Scratch two-wiki rules, `notes memory rules`, the `global` memory index (with offline cache), expired `until-YYYY-MM-DD` memory alerts, and `# Project wiki (<Title>)` orientation for the session's working directory (`Projects/*` lookup via `Git remote` -> `Repo path` -> repo basename, `Current focus`, up to 8 open/unstatused `Plan:` pages, and local `wiki/` or `docs/`). Cached per session so subsequent steps preserve the prompt cache.
- **Skills (`skills/`)**: `memory`, `vault`, `project-wiki`, and `wiki-hygiene`.

## Prerequisites

- The `notes` CLI on `PATH`, configured via `notes/config.toml` or `NOTES_HUB_URL` / `NOTES_TOKEN`.
- The `notes` MCP server configured in your DeepSeek Harness profile (e.g. `dsh-mcp-client` directly with a token or via `@local/notes-oauth`).

## Install

1. Copy this directory (excluding `test/`) to `~/.dsh/profiles/desktop/node_modules/@local/scratch-workflow/`:

   ```powershell
   $dst = "$env:USERPROFILE\.dsh\profiles\desktop\node_modules\@local\scratch-workflow"
   New-Item -ItemType Directory -Force -Path $dst | Out-Null
   Copy-Item -Recurse -Force package.json, cordis.patch.yml, README.md, lib, skills $dst
   ```

2. Add the plugin entry to `~/.dsh/profiles/desktop/cordis.patch.yml`:

   ```yaml
   - insert:
       - id: scratch-workflow
         name: '@local/scratch-workflow'
   ```

3. Copy `skills/*` to `~/.dsh/skills/`:

   ```powershell
   Copy-Item -Recurse -Force skills\* "$env:USERPROFILE\.dsh\skills\"
   ```

4. Restart DeepSeek Harness Desktop to load the updated profile.

## Test

```bash
node --test test/scratch-workflow.test.mjs
```
