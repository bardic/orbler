#!/usr/bin/env bash
#
# detect_agents.sh — detect coding agents in a process tree
#
# Usage: detect_agents.sh <pane_id>
# Output: agent_type:session_file:state[:detail] (one line per agent found)
#   detail is only produced with ORBLER_DETAIL=1 (see get_detail in modules)
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENTS_DIR="$CURRENT_DIR/../agents"
PANE_ID="${1:-}"

# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

if [ -z "$PANE_ID" ]; then
  exit 0
fi

# Get all PIDs in the pane's process tree.
#
# Takes a single `ps` snapshot of the whole process table and walks it in
# bash, instead of forking one `pgrep`/`ps` call per descendant — that
# recursive-fork approach costs O(processes in tree) forks per invocation,
# which adds up fast since this script runs on every focus change and every
# watcher poll, for every pane.
get_pane_pids() {
  local pane_pid
  pane_pid=$(tmux display-message -p -t "$PANE_ID" '#{pane_pid}' 2>/dev/null)
  if [ -z "$pane_pid" ] || [ "$pane_pid" -le 0 ] 2>/dev/null; then
    return
  fi

  # Plain indexed arrays, not associative arrays: macOS's default
  # `/usr/bin/env bash` is still 3.2 (no `local -A` support) unless the
  # user has put a newer bash earlier on PATH.
  local all_pids=() all_ppids=()
  local pid ppid
  while read -r pid ppid; do
    [ -z "$pid" ] && continue
    all_pids+=("$pid")
    all_ppids+=("$ppid")
  done < <(ps -eo pid=,ppid= 2>/dev/null)

  local result=() queue=("$pane_pid")
  local qi=0 i current
  while [ "$qi" -lt "${#queue[@]}" ]; do
    current="${queue[$qi]}"
    qi=$((qi + 1))
    result+=("$current")
    for i in "${!all_pids[@]}"; do
      [ "${all_ppids[$i]}" = "$current" ] && queue+=("${all_pids[$i]}")
    done
  done

  printf '%s\n' "${result[@]}" | sort -un
}

# Load agent modules and detect
main() {
  local pids
  pids=$(get_pane_pids)
  if [ -z "$pids" ]; then
    return
  fi
  
  # Iterate through available agent modules
  for module in "$AGENTS_DIR"/*.sh; do
    [ ! -f "$module" ] && continue
    [[ "$(basename "$module")" == "template.sh" ]] && continue
    
    # Source the module (and drop the previous module's optional hooks so
    # one agent's get_detail never leaks into the next)
    unset -f get_detail 2>/dev/null || true
    # shellcheck source=/dev/null  # modules are discovered at runtime
    source "$module"
    
    # Check if this agent type is detectable
    if type detect >/dev/null 2>&1; then
      if detect "$pids"; then
        local agent_name session state
        agent_name=$(get_name 2>/dev/null || echo "unknown")
        
        if type get_session >/dev/null 2>&1; then
          session=$(get_session "$pids" 2>/dev/null || echo "")
        else
          session=""
        fi
        
        if [ -n "$session" ] && type get_state >/dev/null 2>&1; then
          # PANE_ID is passed as an optional 2nd arg — modules that need
          # to inspect the pane's actual rendered screen (e.g. to catch
          # background shells with no session-log signal) can use it;
          # others just ignore it.
          state=$(get_state "$session" "$PANE_ID" 2>/dev/null || echo "none")
        else
          state="none"
        fi
        
        # Optional 4th field: module-provided detail (e.g. "+2 subagents"),
        # only computed when the caller asks (ORBLER_DETAIL=1, the HUD) —
        # the watcher polls every pane every few seconds and doesn't need it.
        local detail=""
        if [ "${ORBLER_DETAIL:-0}" = "1" ] && [ -n "$session" ] && type get_detail >/dev/null 2>&1; then
          detail=$(get_detail "$session" "$PANE_ID" 2>/dev/null || true)
          detail="${detail//:/ }"
        fi

        echo "${agent_name}:${session}:${state}${detail:+:$detail}"
      fi
    fi
  done
}

main
