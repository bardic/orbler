#!/usr/bin/env bash
#
# pi_hud.sh — scan all tmux panes and list every coding agent with its
# state, most urgent first (error, idle, background, working, thinking).
#
# Usage: pi_hud.sh [format]
#   default  "symbol state (agent) | session:window.pane | cwd"
#   fzf      "pane_id<TAB>label"           (HUD popup)
#   menu     "label<TAB>switch-client …"   (tmux display-menu)
#   panes    "pane_id"                     (grid view)
#   fields   "pane_id<TAB>state<TAB>agent<TAB>detail<TAB>target<TAB>active<TAB>cwd"
#            (sidebar; detail is "-" when empty, so no field collapses)
#   label = the default format's line. Stable sort: agents with the same
#   state keep tmux's pane order.
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"
load_orb_symbols

FORMAT="${1:-default}"

main() {
  local panes tmpdir
  panes=$(tmux list-panes -a -F '#{pane_id}|#{session_name}:#{window_index}.#{pane_index}|#{pane_active}|#{pane_current_path}|#{pane_pid}')
  tmpdir=$(mktemp -d -t orbler-hud-XXXXXX)
  # shellcheck disable=SC2064  # expand tmpdir now
  trap "rm -rf '$tmpdir'" EXIT

  # Detection is the slow part (~50-100ms of forks per pane): run one
  # detect_agents.sh per pane in parallel, so the wait is the slowest pane,
  # not the sum. `wait` returns the last job's status; a pane dying
  # mid-scan must not kill us under set -e.
  # pane_pid (field 5) is passed via ORBLER_PANE_PID so each detect_agents.sh
  # skips its own `tmux display-message -p -t <pane> #{pane_pid}` round-trip:
  # one list-panes call above replaces N tmux calls.
  local pane_id target active cwd pane_pid
  while IFS='|' read -r pane_id target active cwd pane_pid; do
    [ -z "$pane_id" ] && continue
    ORBLER_PANE_PID="$pane_pid" ORBLER_DETAIL=1 "$CURRENT_DIR/detect_agents.sh" "$pane_id" > "$tmpdir/$pane_id" 2>/dev/null &
  done <<< "$panes"
  wait || true

  local agent_name state detail mark label
  while IFS='|' read -r pane_id target active cwd _; do
    [ -s "$tmpdir/$pane_id" ] || continue
    mark=""
    [ "$active" = "1" ] && mark="*"
    while IFS=: read -r agent_name _ state detail _subagents _tokens; do
      [ -z "$agent_name" ] && continue
      # e.g. "🔵 background (claude +2 subagents) | main:1.0* | ~/src"
      label="$(get_symbol "$state") $state ($agent_name${detail:+ $detail}) | $target$mark | ${cwd/#"$HOME"/"~"}"
      printf '%s\t' "$(urgency_score "$state")"
      case "$FORMAT" in
        fzf)   printf '%s\t%s\n' "$pane_id" "$label" ;;
        menu)  printf '%s\tswitch-client -t %s\n' "$label" "$target" ;;
        panes) printf '%s\n' "$pane_id" ;;
        fields)
          # Tab-separated for scripts; "-" keeps an empty detail from
          # collapsing (read treats runs of tab as one delimiter).
          printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$pane_id" "$state" "$agent_name" "${detail:--}" "$target" "$active" \
            "${cwd/#"$HOME"/"~"}"
          ;;
        *)     printf '%s\n' "$label" ;;
      esac
    done < "$tmpdir/$pane_id"
  done <<< "$panes"
}

main | sort -s -t$'\t' -k1,1nr | cut -f2-
