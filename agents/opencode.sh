#!/usr/bin/env bash
#
# OpenCode Agent Module
# Detects OpenCode CLI processes and reads state sidecars written by the
# orbler OpenCode plugin (hooks/opencode-state.js):
#   <ORBLER_STATE_DIR>/opencode/state/opencode-<pid>.json
#
# The plugin is the reliable source: current OpenCode keeps sessions in
# SQLite, not the JSONL files this module used to guess at. Sidecars carry
# the writer pid, so a pane resolves its own TUI process exactly.
#

# Absolute state dir (ORBLER_STATE_DIR lets tests/sandboxes relocate it)
opencode_state_dir() {
  echo "${ORBLER_STATE_DIR:-$HOME/.orbler}/opencode/state"
}

# Is this pid an OpenCode process?
_is_opencode_pid() {
  local pid="$1" cmdline tok
  pid_argv0_is "$pid" opencode open-code && return 0
  cmdline=$(pid_cmdline "$pid" 2>/dev/null || true)
  [ -z "$cmdline" ] && return 1
  for tok in $cmdline; do
    case "${tok##*/}" in
      opencode) return 0 ;;
    esac
  done
  return 1
}

# Is pid $1 one of the newline-separated pids in $2?
_pid_in_list() {
  local needle="$1" pid
  while read -r pid; do
    [ "$pid" = "$needle" ] && return 0
  done <<< "$2"
  return 1
}

# Detect if OpenCode is running in the given process tree
detect() {
  local pids="$1" pid
  while read -r pid; do
    [ -z "$pid" ] && continue
    _is_opencode_pid "$pid" && return 0
  done <<< "$pids"
  return 1
}

# Read one field from a sidecar (jq, else grep fallback). Output is
# single-line. Uses has($f), not `// empty`: jq's `//` treats `false` as
# empty, which would misread an "active": false sidecar as active.
_opencode_field() {
  local file="$1" field="$2" value=""
  if has_cmd jq; then
    value=$(jq -r --arg f "$field" 'if has($f) then .[$f] else empty end' "$file" 2>/dev/null || true)
  else
    value=$(grep -o "\"$field\"[[:space:]]*:[[:space:]]*[^,}]*" "$file" 2>/dev/null | head -n1 | sed -E 's/^.*:[[:space:]]*"?([^",}]*).*/\1/')
  fi
  printf '%s' "$value"
}

# Get the sidecar for the pane's OpenCode process: files whose .pid is in
# the pane's process tree, newest first, preferring .active == true (an
# absent field counts as active).
get_session() {
  local pids="$1" state_dir f fpid factive fts
  local best="" best_active="" best_ts="-1"
  state_dir=$(opencode_state_dir)
  [ -d "$state_dir" ] || return 1

  for f in "$state_dir"/opencode-*.json; do
    [ -f "$f" ] || continue
    fpid=$(_opencode_field "$f" "pid")
    [ -n "$fpid" ] || continue
    _pid_in_list "$fpid" "$pids" || continue
    factive=$(_opencode_field "$f" "active")
    [ -n "$factive" ] || factive="true"
    fts=$(_opencode_field "$f" "timestamp")
    [ -n "$fts" ] || fts="0"
    if [ -z "$best" ] \
      || { [ "$factive" = "true" ] && [ "$best_active" != "true" ]; } \
      || { [ "$factive" = "$best_active" ] && [ "$fts" -gt "$best_ts" ] 2>/dev/null; }; then
      best="$f"; best_active="$factive"; best_ts="$fts"
    fi
  done

  [ -n "$best" ] || return 1
  echo "$best"
}

# Parse state from the sidecar; validates writer liveness.
# Args: $1 = sidecar path ($2, the pane id, is unused)
# Output: thinking | working | background | idle | error | none
get_state() {
  local session_file="$1"
  local state pid ts now stale cmdline

  if [ ! -f "$session_file" ]; then
    echo "none"
    return 0
  fi

  state=$(_opencode_field "$session_file" "state")
  pid=$(_opencode_field "$session_file" "pid")
  ts=$(_opencode_field "$session_file" "timestamp")

  case "$state" in
    thinking|working|background|idle|error) ;;
    *) echo "none"; return 0 ;;
  esac

  # Liveness guard: a dead or reused pid means a stale sidecar.
  if [ -z "$pid" ] || [ "$pid" -le 0 ] 2>/dev/null; then
    echo "none"; return 0
  fi
  kill -0 "$pid" 2>/dev/null || { echo "none"; return 0; }

  cmdline=$(pid_cmdline "$pid" 2>/dev/null || true)
  if [ -n "$cmdline" ]; then
    _is_opencode_pid "$pid" || { echo "none"; return 0; }
    echo "$state"
    return 0
  fi

  # cmdline unreadable (blind env): TTL fallback for busy states only —
  # an idle session legitimately stops writing.
  if [ "$state" != "idle" ] && [ -n "$ts" ] && [ "$ts" -eq "$ts" ] 2>/dev/null; then
    stale=$(tmux_get "@opencode_stale_after" "$ORBLER_DEFAULT_OPENCODE_STALE_AFTER")
    now=$(date +%s)
    if [ $((now - ts)) -gt "$stale" ] 2>/dev/null; then
      echo "none"; return 0
    fi
  fi
  echo "$state"
}

# Get display name
get_name() {
  echo "opencode"
}
