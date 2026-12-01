#!/usr/bin/env bash
#
# omp Coding Agent Module
# Reads state sidecars written by the orbler omp hook
# (~/.omp/agent/state/omp-<sessionId>.json).
#
# Detection note: the omp binary runs as `bun /path/to/omp`, so argv[0] is
# "bun", not "omp". Match any cmdline token whose basename is exactly "omp";
# omp's worker children (cli.js __omp_worker_*) never match.
#

# Absolute state dir (mirrors pi's PI_CODING_AGENT_DIR env override)
omp_state_dir() {
  echo "${OMP_AGENT_DIR:-$HOME/.omp/agent}/state"
}

# Is this pid an omp process?
_is_omp_pid() {
  local pid="$1" cmdline tok
  cmdline=$(pid_cmdline "$pid" 2>/dev/null || true)
  [ -z "$cmdline" ] && return 1
  for tok in $cmdline; do
    case "${tok##*/}" in
      omp) return 0 ;;
    esac
  done
  return 1
}

# Topmost omp ancestor of a given omp pid — the pane's primary agent.
# Collapses subagent/task omp processes onto the root so the pane resolves
# exactly one sidecar set. Needs pid_ppid (lib.sh).
_omp_root_pid() {
  local pid="$1" ppid root=""
  while [ -n "$pid" ] && _is_omp_pid "$pid"; do
    root="$pid"
    ppid=$(pid_ppid "$pid" 2>/dev/null || true)
    case "$ppid" in
      *[!0-9]*|"") pid="" ;;
      *) pid="$ppid" ;;
    esac
  done
  printf '%s' "$root"
}

# Detect if omp is running in the given process tree
detect() {
  local pids="$1" pid
  while read -r pid; do
    [ -z "$pid" ] && continue
    if _is_omp_pid "$pid"; then
      return 0
    fi
  done <<< "$pids"
  return 1
}

# Read one field from a sidecar (jq, else grep fallback — consistent with
# the pi module). Output is single-line. Uses has($f), not `// empty`:
# jq's `//` operator treats `false` as empty, which would misread an
# "active": false sidecar as active.
_omp_field() {
  local file="$1" field="$2" value=""
  if command -v jq >/dev/null 2>&1; then
    value=$(jq -r --arg f "$field" 'if has($f) then .[$f] else empty end' "$file" 2>/dev/null || true)
  else
    value=$(grep -o "\"$field\"[[:space:]]*:[[:space:]]*[^,}]*" "$file" 2>/dev/null | head -n1 | sed -E 's/^.*:[[:space:]]*"?([^",}]*).*/\1/')
  fi
  printf '%s' "$value"
}

# Resolve the sidecar for a root omp pid: files whose .pid matches, newest
# first, preferring .active == true (absent field counts as active).
_omp_resolve_sidecar() {
  local root_pid="$1" state_dir="$2" f fpid factive fts
  local best="" best_active="" best_ts="-1"
  for f in "$state_dir"/omp-*.json; do
    [ -f "$f" ] || continue
    fpid=$(_omp_field "$f" "pid")
    [ "$fpid" = "$root_pid" ] || continue
    factive=$(_omp_field "$f" "active")
    [ -n "$factive" ] || factive="true"
    fts=$(_omp_field "$f" "timestamp")
    [ -n "$fts" ] || fts="0"
    if [ -n "$best" ]; then
      if [ "$factive" = "true" ] && [ "$best_active" != "true" ]; then
        best="$f"; best_active="$factive"; best_ts="$fts"
      elif [ "$factive" = "$best_active" ] && [ "$fts" -gt "$best_ts" ] 2>/dev/null; then
        best="$f"; best_ts="$fts"
      fi
    else
      best="$f"; best_active="$factive"; best_ts="$fts"
    fi
  done
  printf '%s' "$best"
}

# Get the sidecar path for the pane's primary omp session
get_session() {
  local pids="$1" state_dir pid root picked
  state_dir=$(omp_state_dir)
  [ -d "$state_dir" ] || return 1

  while read -r pid; do
    [ -z "$pid" ] && continue
    _is_omp_pid "$pid" || continue
    root=$(_omp_root_pid "$pid")
    [ -n "$root" ] || continue
    picked=$(_omp_resolve_sidecar "$root" "$state_dir")
    if [ -n "$picked" ]; then
      echo "$picked"
      return 0
    fi
  done <<< "$pids"
  return 1
}

# Parse the agent's state from its sidecar; validates writer liveness.
# Args: $1 = sidecar path, $2 = pane id (unused — no screen scraping in v1)
# Output: thinking | working | idle | background | error | none
get_state() {
  local session_file="$1"
  local state pid ts now stale cmdline

  if [ ! -f "$session_file" ]; then
    echo "none"
    return 0
  fi

  state=$(_omp_field "$session_file" "state")
  pid=$(_omp_field "$session_file" "pid")
  ts=$(_omp_field "$session_file" "timestamp")

  # Unknown/absent state string → none
  case "$state" in
    thinking|working|idle|background|error) ;;
    *) echo "none"; return 0 ;;
  esac

  # Liveness guard — the crash / ghost-orb protection. The hook writes the
  # writer's pid; if it is gone (kill -9 without session_shutdown) or reused
  # by a non-omp process, the sidecar is stale and the state is none.
  if [ -z "$pid" ] || [ "$pid" -le 0 ] 2>/dev/null; then
    echo "none"; return 0
  fi
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "none"; return 0
  fi

  cmdline=$(pid_cmdline "$pid" 2>/dev/null || true)
  if [ -n "$cmdline" ]; then
    if _is_omp_pid "$pid"; then
      echo "$state"
    else
      echo "none"
    fi
    return 0
  fi

  # cmdline unreadable (blind env): TTL fallback — but never expire a live
  # idle session, which legitimately stops writing.
  if [ "$state" != "idle" ] && [ -n "$ts" ] && [ "$ts" -eq "$ts" ] 2>/dev/null; then
    stale=$(tmux_get "@omp_stale_after" "30")
    now=$(date +%s)
    if [ $((now - ts)) -gt "$stale" ] 2>/dev/null; then
      echo "none"; return 0
    fi
  fi
  echo "$state"
}

# Get display name
get_name() {
  echo "omp"
}
