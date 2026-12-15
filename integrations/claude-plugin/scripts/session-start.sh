#!/usr/bin/env bash
# SessionStart hook: puts the memory rules and the notes memory index into the session context.
# Always exits 0. Stdout goes into context, so the token is never printed or cached.
set -u

if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then
  cd "$CLAUDE_PROJECT_DIR" 2>/dev/null || exit 0
fi

# The rules come from the CLI (notes memory rules), so the hook keeps no copy.
# An older or missing notes CLI gets one line instead.
print_rules() {
  local rules
  if rules=$(notes memory rules 2>/dev/null); then
    printf '%s\n' "$rules"
  else
    echo "Memory rules unavailable: update the notes CLI (notes memory rules). Full rules: the notes:memory skill."
  fi
}

# Cache directory for the last good global index: one file, global.txt.
cache_dir() {
  if [ -n "${LOCALAPPDATA:-}" ] && command -v cygpath >/dev/null 2>&1; then
    printf '%s/notes/memory-index' "$(cygpath -u "$LOCALAPPDATA")"
  else
    printf '%s/notes/memory-index' "${XDG_CACHE_HOME:-$HOME/.cache}"
  fi
}

if ! command -v notes >/dev/null 2>&1; then
  print_rules
  exit 0
fi

dir=$(cache_dir)
cache_file="$dir/global.txt"

# Config resolution for the cache identity. An environment/plugin
# hub override is a request target, not the user's configured cache identity.
notes_config_path() {
  local drive bs
  if [ -n "${APPDATA:-}" ]; then
    drive=${APPDATA%%:*}
    config="/${drive,,}${APPDATA#*:}"
    bs="\\"
    config="${config//"$bs"//}/notes/config.toml"
  else
    config="${XDG_CONFIG_HOME:-$HOME/.config}/notes/config.toml"
  fi
}

# The hub the CLI config names. There is no built-in hub, so without one the
# config identifies nothing and the cache stays off.
configured_hub=
config=
notes_config_path
if [ -e "$config" ]; then
  # Recognize simple top-level TOML hub strings without evaluating the file.
  # Unreadable/complex hub settings disable cache access conservatively.
  if [ ! -r "$config" ]; then
    configured_hub=
  else
    double_hub='^[[:space:]]*hub[[:space:]]*=[[:space:]]*"([^"\\]*)"[[:space:]]*(#.*)?$'
    single_hub="^[[:space:]]*hub[[:space:]]*=[[:space:]]*'([^']*)'[[:space:]]*(#.*)?$"
    double_token='^[[:space:]]*token[[:space:]]*=[[:space:]]*"[^"\\]*"[[:space:]]*(#.*)?$'
    single_token="^[[:space:]]*token[[:space:]]*=[[:space:]]*'[^']*'[[:space:]]*(#.*)?$"
    ignored_line='^[[:space:]]*(#.*)?$'
    hub_seen=0
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%$'\r'}
      [[ $line =~ ^[[:space:]]*\[ ]] && break
      if [[ $line =~ ^[[:space:]]*hub[[:space:]]*= ]]; then
        configured_hub=
        [ "$hub_seen" -eq 0 ] || break
        hub_seen=1
        if [[ $line =~ $double_hub || $line =~ $single_hub ]]; then
          configured_hub=${BASH_REMATCH[1]}
        else
          break
        fi
      elif [[ ! $line =~ $ignored_line && ! $line =~ $double_token && ! $line =~ $single_token ]]; then
        configured_hub=
        break
      fi
    done < "$config"
  fi
fi
effective_hub=${CLAUDE_PLUGIN_OPTION_HUB_URL:-$configured_hub}
hook_token=${CLAUDE_PLUGIN_OPTION_HUB_TOKEN:-${NOTES_TOKEN:-}}
cache_allowed=0
if [ -n "$configured_hub" ] && [ "${effective_hub%/}" = "${configured_hub%/}" ]; then
  cache_allowed=1
fi

run_notes() {
  local cap=()
  if [ -x /usr/bin/timeout ]; then cap=(/usr/bin/timeout 3); fi
  NOTES_HUB_URL="$effective_hub" NOTES_TOKEN="$hook_token" "${cap[@]}" notes "$@" 2>/dev/null
}

print_expired_memories() {
  local text="$1"
  local today
  today=$(date -u +%Y-%m-%d 2>/dev/null) || return 0
  local expired="" line lower mem_path exp_date
  while IFS= read -r line; do
    lower=${line,,}
    if [[ $lower =~ until[-_[:space:]]([0-9]{4}-[0-9]{2}-[0-9]{2}) ]]; then
      exp_date=${BASH_REMATCH[1]}
      if [[ $exp_date < $today ]]; then
        mem_path=${line#- }
        mem_path=${mem_path%% — *}
        mem_path=${mem_path%% *}
        [ -n "$mem_path" ] && expired="${expired}- ${mem_path} (expired ${exp_date})"$'\n'
      fi
    fi
  done <<< "$text"
  if [ -n "$expired" ]; then
    printf '\n# Expired memories (review/prune)\n%s' "$expired"
  fi
}

normalize_git_remote() {
  local url="$1"
  url=${url%.git}
  url=${url%/}
  if [[ $url =~ ^[A-Za-z0-9+.-]+://[^/]+/(.+)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  elif [[ $url =~ ^[^@[:space:]]+@[^:[:space:]]+:(.+)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  fi
}

find_first_project_row() {
  local out="$1"
  local line
  while IFS= read -r line; do
    if [[ $line =~ ^-[[:space:]]\*\*(.+)\*\*[[:space:]]\`([A-Za-z0-9]+)\`[[:space:]]·[[:space:]]in[[:space:]]Projects([[:space:]]|\[|$) ]]; then
      printf '%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
      return 0
    fi
  done <<< "$out"
  return 1
}

print_project_wiki() {
  local dir_name
  dir_name=$(basename "$PWD")
  local is_project=0
  if [ -d ".git" ] || [ -f ".git" ] || [ -f "package.json" ] || [ -f "Cargo.toml" ] || [ -f "pubspec.yaml" ] || [ -f "pyproject.toml" ] || [ -d "wiki" ] || [ -d "docs" ]; then
    is_project=1
  fi
  [ "$is_project" -eq 1 ] || return 0

  local repo_docs=""
  if [ -f "wiki/index.md" ]; then
    repo_docs="wiki/index.md"
  elif [ -d "wiki" ]; then
    repo_docs="wiki/"
  elif [ -f "docs/index.md" ]; then
    repo_docs="docs/index.md"
  elif [ -d "docs" ]; then
    repo_docs="docs/"
  fi

  local match="" remote="" slug="" search_out=""
  if command -v git >/dev/null 2>&1; then
    remote=$(git remote get-url origin 2>/dev/null || true)
    if [ -n "$remote" ]; then
      slug=$(normalize_git_remote "$remote")
      if [ -n "$slug" ]; then
        search_out=$(run_notes search "in:Projects/* \"Git remote\":${slug}" || true)
        match=$(find_first_project_row "$search_out" || true)
      fi
    fi
  fi

  if [ -z "$match" ] && [ -n "$dir_name" ]; then
    search_out=$(run_notes search "in:Projects/* \"Repo path\":${dir_name}" || true)
    match=$(find_first_project_row "$search_out" || true)
  fi

  if [ -z "$match" ] && [ -n "$dir_name" ]; then
    search_out=$(run_notes search "in:Projects/* title:${dir_name}" || true)
    match=$(find_first_project_row "$search_out" || true)
  fi

  if [ -z "$match" ]; then
    if [ -n "$repo_docs" ]; then
      printf '\n# Project wiki\nRepo docs: `%s` (no matching Projects row in vault)\n' "$repo_docs"
    fi
    return 0
  fi

  local proj_title proj_id
  proj_title=${match%%$'\t'*}
  proj_id=${match#*$'\t'}

  local page_text="" focus="" after_sep=0 line
  page_text=$(run_notes read "$proj_id" || true)
  while IFS= read -r line; do
    if [ "$line" = "---" ]; then
      after_sep=1
      continue
    fi
    [ "$after_sep" -eq 1 ] || continue
    [[ -n "${line//[[:space:]]/}" ]] || continue
    if [[ $line == "**Current focus"* ]]; then
      focus="$line"
      break
    elif [ -z "$focus" ]; then
      focus="$line"
    fi
  done <<< "$page_text"
  if [ "${#focus}" -gt 240 ]; then
    focus="${focus:0:237}..."
  fi

  local plans_out="" plans_lines="" plan_count=0 plan_title plan_status
  plans_out=$(run_notes search "in:[[${proj_id}]] title:\"Plan:\" status:approved,building,none" || true)
  while IFS= read -r line; do
    if [[ $line =~ ^-[[:space:]]\*\*(Plan:[^*]+)\*\* ]]; then
      plan_title=${BASH_REMATCH[1]}
      plan_status="none"
      if [[ $line =~ Status:[[:space:]]*([a-zA-Z0-9_-]+) ]]; then
        plan_status=${BASH_REMATCH[1]}
      fi
      plans_lines="${plans_lines}- ${plan_title} (${plan_status})"$'\n'
      plan_count=$((plan_count + 1))
      [ "$plan_count" -ge 8 ] && break
    fi
  done <<< "$plans_out"

  printf '\n# Project wiki (%s)\n' "$proj_title"
  printf 'Vault index: `%s` · id `%s`\n' "$proj_title" "$proj_id"
  if [ -n "$repo_docs" ]; then
    printf 'Repo docs: `%s`\n' "$repo_docs"
  fi
  if [ -n "$focus" ]; then
    printf '%s\n' "$focus"
  fi
  if [ -n "$plans_lines" ]; then
    printf 'Open/unstatused plans:\n%s' "$plans_lines"
  fi
}

index=$(
  # An empty token environment value leaves config token resolution to the CLI.
  # Global only. Cap the hub call at 3 s so an unreachable hub cannot hold up
  # session start (a healthy hub answers in 0.6-1.1 s). Git Bash's GNU timeout is
  # at a fixed path, which avoids picking up Windows' timeout.exe; without it the call is uncapped.
  run_notes memory index --project global --max-chars 8000
)
status=$?

print_rules

if [ "$status" -eq 0 ]; then
  echo "# Memory index (notes vault)"
  printf '%s\n' "$index"
  # Cache the good index for offline sessions. Failures here are ignored.
  if [ "$cache_allowed" -eq 1 ] && mkdir -p "$dir" 2>/dev/null; then
    tmp="$dir/.global.$$.tmp"
    if printf '%s\n' "$index" > "$tmp" 2>/dev/null; then
      mv -f "$tmp" "$cache_file" 2>/dev/null || rm -f "$tmp" 2>/dev/null
    fi
  fi
  print_expired_memories "$index"
  print_project_wiki
  exit 0
fi

if [ "$cache_allowed" -eq 1 ] && [ -f "$cache_file" ] && cached=$(cat "$cache_file" 2>/dev/null); then
  stamp=$(date -u -r "$cache_file" '+%Y-%m-%d %H:%M UTC' 2>/dev/null)
  echo "# Memory index (notes vault), cached from ${stamp:-an unknown time}. The hub is unreachable, so memory writes will fail until it is back."
  printf '%s\n' "$cached"
  print_expired_memories "$cached"
  exit 0
fi

echo "Memory index unavailable: \`notes memory index\` failed (hub unreachable or token rejected)."
exit 0
