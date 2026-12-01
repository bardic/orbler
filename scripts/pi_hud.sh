#!/usr/bin/env bash
#
# pi_hud.sh — scan all tmux panes and list all coding agents with state
#
# Usage: pi_hud.sh [format] [max_agents]
#   format=default:  "symbol state | session:window.pane | working_dir"
#   format=menu:     "label\taction"  for tmux display-menu
#   format=fzf:      "pane_id\tsymbol state | session:window.pane | cwd"
#   format=raw:      "agent|state|symbol|session|window|window_name|pane|cwd|active"
#   max_agents:      maximum number of agents to show (default: unlimited)
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"
load_orb_symbols

FORMAT="${1:-default}"
MAX_AGENTS="${2:-0}"

# tmux format string with pipe delimiter
TMUX_DELIM="|"
TMUX_FMT="#{pane_id}${TMUX_DELIM}#{session_name}${TMUX_DELIM}#{window_index}${TMUX_DELIM}#{window_name}${TMUX_DELIM}#{pane_index}${TMUX_DELIM}#{pane_pid}${TMUX_DELIM}#{pane_current_path}${TMUX_DELIM}#{pane_active}"

# Format one agent row. Kept as a function so the parallel scan pass and
# the row-building pass stay decoupled (see main).
format_row() {
  local pane_id="$1" session_name="$2" window_index="$3" window_name="$4" pane_index="$5" active="$6" cwd="$7" agent_name="$8" state="$9" detail="${10:-}"
  # e.g. "claude +2 subagents"
  local who="$agent_name${detail:+ $detail}"

  local symbol urgency
  symbol=$(get_symbol "$state")
  urgency=$(urgency_score "$state")

  # Active indicator
  local active_marker=""
  [ "$active" = "1" ] && active_marker="*"

  # Compact cwd (pure bash, no fork)
  local short_cwd="${cwd/#$HOME/~}"

  case "$FORMAT" in
    fzf)
      printf '%s\t%s\t%s %s (%s) | %s:%s.%s%s | %s\n' \
        "$urgency" "$pane_id" "$symbol" "$state" "$who" \
        "$session_name" "$window_index" "$pane_index" "$active_marker" "$short_cwd"
      ;;
    menu)
      local target="${session_name}:${window_index}.${pane_index}"
      printf '%s\t%s %s %s | %s%s | %s\tswitch-client -t %s\n' \
        "$urgency" "$symbol" "$state" "$who" "$target" "$active_marker" "$short_cwd" "$target"
      ;;
    raw)
      printf '%s\t%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
        "$urgency" "$agent_name" "$state" "$symbol" "$session_name" \
        "$window_index" "$window_name" "$pane_index" "$cwd" "$active"
      ;;
    *)
      printf '%s\t%s %s (%s) | %s:%s.%s%s | %s\n' \
        "$urgency" "$symbol" "$state" "$who" \
        "$session_name" "$window_index" "$pane_index" "$active_marker" "$short_cwd"
      ;;
  esac
}

main() {
  # Detection is by far the slow part (~50-100ms of process-tree and
  # session-parsing forks per pane). Scanning panes serially means the
  # popup on prefix+a is blocked for N x 60ms, which is exactly the lag
  # users feel. Instead: launch one detect_agents.sh per pane in the
  # background, wait once, then build rows from the results — the wall
  # time becomes that of the single slowest pane.
  local tmpdir
  tmpdir=$(mktemp -d -t orbler-hud-XXXXXX)

  while IFS="${TMUX_DELIM}" read -r pane_id _; do
    [ -z "$pane_id" ] && continue
    ORBLER_DETAIL=1 "$CURRENT_DIR/detect_agents.sh" "$pane_id" > "$tmpdir/$pane_id" 2>/dev/null &
  done <<< "$(tmux list-panes -a -F "$TMUX_FMT")"
  # `wait` propagates the last job's status; a pane dying mid-scan makes
  # detect_agents exit non-zero, which must not kill us under set -e.
  wait || true

  local output=""
  local count=0

  while IFS="${TMUX_DELIM}" read -r pane_id session_name window_index window_name pane_index _pane_pid cwd active; do
    [ -z "$pane_id" ] && continue
    [ "$MAX_AGENTS" -gt 0 ] && [ "$count" -ge "$MAX_AGENTS" ] && break

    # Read this pane's agents from the parallel scan result
    local agents
    agents=$(cat "$tmpdir/$pane_id" 2>/dev/null || true)
    [ -z "$agents" ] && continue

    while IFS=: read -r agent_name _session state detail; do
      [ -z "$agent_name" ] && continue
      [ "$MAX_AGENTS" -gt 0 ] && [ "$count" -ge "$MAX_AGENTS" ] && break

      output="$output
$(format_row "$pane_id" "$session_name" "$window_index" "$window_name" "$pane_index" "$active" "$cwd" "$agent_name" "$state" "$detail")"
      count=$((count + 1))
    done <<< "$agents"
  done <<< "$(tmux list-panes -a -F "$TMUX_FMT")"

  rm -rf "$tmpdir"

  # Every format is ranked by who needs you most: error, idle (finished,
  # waiting on input), background, working, thinking. Stable sort, so
  # agents with the same state keep tmux's pane order.
  echo "$output" | grep -v '^$' | sort -s -t$'\t' -k1,1nr | cut -f2-
}

main
