---
trigger: always_on
---

# Project wiki

- For any work in a project, load the `project-wiki` skill first and follow it.
- Each project has two wikis:
  - The internal wiki holds plans, discussions, decisions and the current focus. It lives in the Scratch notes vault, under the project's row in the `Projects` database.
  - The official docs say how the project works now. They live in the repo's `wiki/` or `docs/`.
- Read both indexes before starting, and keep both current as you work.
- General knowledge goes on the vault page `Wiki`.

# Notes vault (Scratch)

- The user's notes vault is available through the `scratch` MCP tools (search, pages, tasks, day notes, databases, memory).
- Whenever the user asks to note, plan, file, find, tidy or change anything in their notes, tasks, day notes or databases, load the `vault` skill and follow it.
- Global agent memory is stored in Scratch via `memory_*` tools, never in local files — load the `memory` skill when saving, updating, or recalling global memories.
- When auditing stale plans, expired memories, or drifted repo docs, load the `wiki-hygiene` skill and follow it.
