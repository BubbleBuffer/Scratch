#!/usr/bin/env bash
# SessionStart coherence contract: expired-memory warning and project-wiki digest.
set -euo pipefail
exec </dev/null
repo_root=$(cd "$(dirname "$0")/../../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/bin" "$scratch/config/notes" "$scratch/sample-repo/wiki"
touch "$scratch/sample-repo/wiki/index.md"
export XDG_CONFIG_HOME="$scratch/config" XDG_CACHE_HOME="$scratch/xdg"
export LOCALAPPDATA="$scratch/localappdata" CLAUDE_PROJECT_DIR="$scratch/sample-repo"
unset APPDATA CLAUDE_PLUGIN_OPTION_HUB_TOKEN CLAUDE_PLUGIN_OPTION_HUB_URL NOTES_HUB_URL

cat > "$scratch/bin/notes" <<'EOF'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "memory rules")
    printf 'fake-memory-rules\n'
    ;;
  "memory index")
    printf '## global\n'
    printf -- '- global/infra/old-rule-until-2020-01-01 — Old rule (feedback)\n'
    printf -- '- global/infra/future-rule-until-2099-12-31 — Future rule (feedback)\n'
    ;;
  "search in:Projects/*"*)
    if [[ "${2:-}" == *sample-repo* ]]; then
      printf -- '- **SampleRepo** `01SAMPLEPROJECTID0000000001` · in Projects [title: SampleRepo]\n'
    fi
    ;;
  "read 01SAMPLEPROJECTID0000000001")
    printf '# SampleRepo\nid `01SAMPLEPROJECTID0000000001`\n\n---\nInternal wiki.\n\n**Current focus (2026-12-14):** Finish widget tests.\n'
    ;;
  "search in:[[01SAMPLEPROJECTID0000000001]]"*)
    printf -- '- **Plan: Ship widget** `01PLAN00000000000000000001` · in Projects / SampleRepo [in: SampleRepo, title: Plan: Ship widget, Status: approved]\n'
    printf -- '- **Plan: Unstatused item** `01PLAN00000000000000000002` · in Projects / SampleRepo [in: SampleRepo, title: Plan: Unstatused item]\n'
    ;;
  *)
    exit 1
    ;;
esac
EOF
chmod +x "$scratch/bin/notes"
export PATH="$scratch/bin:$PATH"
hook="$repo_root/integrations/claude-plugin/scripts/session-start.sh"

check() {
  local message=$1
  shift
  if ! "$@"; then printf 'session coherence test FAILED: %s\n' "$message" >&2; exit 1; fi
}

bash "$hook" > "$scratch/output" 2> "$scratch/stderr"
check 'stderr not empty' test ! -s "$scratch/stderr"
check 'expired heading missing' grep -qx '# Expired memories (review/prune)' "$scratch/output"
check 'expired line missing' grep -qx -- '- global/infra/old-rule-until-2020-01-01 (expired 2020-01-01)' "$scratch/output"
check 'future rule falsely flagged' test "$(grep -c 'future-rule-until-2099-12-31 (expired' "$scratch/output" || true)" -eq 0
check 'project wiki heading missing' grep -qx '# Project wiki (SampleRepo)' "$scratch/output"
check 'repo docs line missing' grep -qx 'Repo docs: `wiki/index.md`' "$scratch/output"
check 'current focus missing' grep -qx '\*\*Current focus (2026-12-14):\*\* Finish widget tests\.' "$scratch/output"
check 'approved plan missing' grep -qx -- '- Plan: Ship widget (approved)' "$scratch/output"
check 'unstatused plan missing' grep -qx -- '- Plan: Unstatused item (none)' "$scratch/output"

printf 'session coherence: passed (expired-memory alert, project wiki digest, zero stderr)\n'
