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

# Get the sidecar for the pane's OpenCode process: files whose .pid is in
# the pane's process tree, newest first, preferring .active == true (an
# absent field counts as active).
get_session() {
  local pids="$1" state_dir f fpid factive fts best="" best_active="" best_ts=""
  state_dir=$(opencode_state_dir)
  [ -d "$state_dir" ] || return 1

  for f in "$state_dir"/opencode-*.json; do
    [ -f "$f" ] || continue
    fpid=$(sidecar_field "$f" "pid")
    [ -n "$fpid" ] || continue
    _pid_in_list "$fpid" "$pids" || continue
    factive=$(sidecar_field "$f" "active")
    [ -n "$factive" ] || factive="true"
    fts=$(sidecar_field "$f" "timestamp")
    [ -n "$fts" ] || fts="0"
    read -r best best_active best_ts < <(sidecar_pick "$best" "$best_active" "$best_ts" "$f" "$factive" "$fts")
  done

  [ -n "$best" ] || return 1
  echo "$best"
}

# Parse state from the sidecar; validates writer liveness.
# Args: $1 = sidecar path ($2, the pane id, is unused)
# Output: thinking | working | background | idle | error | none
get_state() {
  local session_file="$1" state pid ts cmdline

  if [ ! -f "$session_file" ]; then
    echo "none"
    return 0
  fi

  state=$(sidecar_field "$session_file" "state")
  pid=$(sidecar_field "$session_file" "pid")
  ts=$(sidecar_field "$session_file" "timestamp")

  case "$state" in
    thinking|working|background|idle|error) ;;
    *) echo "none"; return 0 ;;
  esac

  # Liveness guard: a dead or reused pid means a stale sidecar.
  if sidecar_writer_dead "$pid"; then
    return 0   # "none" echoed
  fi

  cmdline=$(pid_cmdline "$pid" 2>/dev/null || true)
  if [ -n "$cmdline" ]; then
    _is_opencode_pid "$pid" || { echo "none"; return 0; }
    echo "$state"
    return 0
  fi

  # cmdline unreadable (blind env): TTL fallback for busy states only —
  # an idle session legitimately stops writing.
  if sidecar_ttl "$state" "$ts" "@opencode_stale_after" "$ORBLER_DEFAULT_OPENCODE_STALE_AFTER"; then
    return 0   # "none" echoed
  fi
  echo "$state"
}

# Optional module hook: HUD detail text (only with ORBLER_DETAIL=1).
# Shows how long ago the sidecar was last written, e.g. "45s ago" / "3m ago".
# OpenCode sidecars carry no subagent/blocked detail in v1, so age is the
# only extra signal — it tells you whether a "thinking" session is stuck.
get_detail() {
  local session_file="$1" ts now age
  ts=$(sidecar_field "$session_file" "timestamp")
  [ -n "$ts" ] || return 0
  now=$(date +%s)
  age=$((now - ts))
  if [ "$age" -lt 60 ]; then
    echo "${age}s ago"
  else
    echo "$((age / 60))m ago"
  fi
}

# Get display name
get_name() {
  echo "opencode"
}
