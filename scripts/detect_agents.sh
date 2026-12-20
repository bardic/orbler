#!/usr/bin/env bash
#
# detect_agents.sh — detect coding agents in a process tree
#
# Usage: detect_agents.sh [--first] <pane_id>
# Output: agent_type:session_file:state[:detail:subagents:tokens]
#   (one line per agent found; --first stops after the first, for callers
#   that only need one)
#   detail, subagents and tokens are only produced with ORBLER_DETAIL=1
#   (see get_detail / get_subagents / get_tokens in modules). subagents is
#   one record per running subagent, joined with \x1e; tokens is a count.
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENTS_DIR="$CURRENT_DIR/../agents"

# --first: stop after the first agent found (pi_state.sh only needs that
# one; it saves detecting the remaining modules for every pane poll).
FIRST_ONLY=0
if [ "${1:-}" = "--first" ]; then
  FIRST_ONLY=1
  shift
fi
PANE_ID="${1:-}"

# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

if [ -z "$PANE_ID" ]; then
  exit 0
fi

# Get all PIDs in the pane's process tree, from ONE `ps` snapshot walked in
# bash (not a fork per descendant: this runs for every pane on every
# watcher poll and focus change).
get_pane_pids() {
  local pane_pid="${ORBLER_PANE_PID:-}"
  if [ -z "$pane_pid" ]; then
    pane_pid=$(pane_pid_of "$PANE_ID" 2>/dev/null)
  fi
  if [ -z "$pane_pid" ] || [ "$pane_pid" -le 0 ] 2>/dev/null; then
    return
  fi

  # Indexed arrays only: bash-3.2-safe (see lib.sh)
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

# The module contract (agents/template.sh)
MODULE_FUNCS="detect get_session get_state get_name get_detail get_subagents get_tokens"

# One field for the caller: drop empty records, strip the separators the
# output format itself uses, and join the rest with \x1e.
_records() {
  local line out="" sep=""
  while IFS= read -r line; do
    line="${line//:/ }"
    line="${line//$'\036'/ }"
    [ -n "${line//[[:space:]]/}" ] || continue
    out+="$sep$line"
    sep=$'\036'
  done
  printf '%s' "$out"
}

main() {
  local pids module agent_name session state detail subagents tokens
  pids=$(get_pane_pids)
  [ -z "$pids" ] && return

  for module in "$AGENTS_DIR"/*.sh; do
    [ "$(basename "$module")" = "template.sh" ] && continue

    # Modules share this shell: drop the previous module's functions so a
    # missing one can't silently run another agent's
    # shellcheck disable=SC2086  # word-split the list
    unset -f $MODULE_FUNCS
    # shellcheck source=/dev/null  # modules are discovered at runtime
    source "$module"
    detect "$pids" 2>/dev/null || continue  # also skips a module without detect

    agent_name=$(get_name 2>/dev/null || echo "unknown")
    session=$(get_session "$pids" 2>/dev/null || true)
    state="none"
    detail=""
    subagents=""
    tokens=""
    if [ -n "$session" ]; then
      # The pane id lets a module read the rendered screen (e.g. Claude
      # Code's "N shells still running" footer)
      state=$(get_state "$session" "$PANE_ID" 2>/dev/null || echo "none")
      # Optional detail, subagent records and token count (the HUD, status
      # summary and sidebar's extra signal), only when the caller asks
      if [ "${ORBLER_DETAIL:-0}" = "1" ]; then
        if type get_detail >/dev/null 2>&1; then
          detail=$(get_detail "$session" "$PANE_ID" 2>/dev/null || true)
          detail="${detail//:/ }"
        fi
        if type get_subagents >/dev/null 2>&1; then
          subagents=$(get_subagents "$session" "$PANE_ID" 2>/dev/null | _records || true)
        fi
        if type get_tokens >/dev/null 2>&1; then
          tokens=$(get_tokens "$session" "$PANE_ID" 2>/dev/null || true)
          tokens="${tokens//[^0-9]/}"
        fi
      fi
    fi

    if [ "${ORBLER_DETAIL:-0}" = "1" ]; then
      # Fixed field count so an empty detail can't shift subagents into it.
      echo "${agent_name}:${session}:${state}:${detail}:${subagents}:${tokens}"
    else
      echo "${agent_name}:${session}:${state}"
    fi
    [ "$FIRST_ONLY" = "1" ] && break
  done
}

main
