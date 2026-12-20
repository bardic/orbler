#!/usr/bin/env bash
#
# pi_states.sh — state of every agent pane given on the command line.
#
# Usage: pi_states.sh <pane_id>...
# Output: pane_id:agent:state:detail:subagents:tokens (one line per pane
#   that runs an agent), nothing for panes without an agent. detail is
#   empty unless ORBLER_DETAIL=1; subagents is \x1e-joined records of
#   running subagents; tokens is the agent's token count.
#
# One bash process for all panes: avoids the fork+lib.sh+agent-module
# load that pi_state.sh repeats per pane.
#
# ORBLER_PANE_PIDS may be set to space-separated "pane_id:pid" pairs so
# each pane skips its own `tmux display-message -p -t <pane> #{pane_pid}`
# round-trip (the watcher already batch-looked them up in list-panes).
#
set -uo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

[ "$#" -gt 0 ] || exit 0

# pane_id -> pid lookup from ORBLER_PANE_PIDS (bash-3.2-safe:
# two parallel indexed arrays).
_pp_panes=() _pp_pids=()
_pid_of() {
  local pane="$1" i
  for i in "${!_pp_panes[@]}"; do
    [ "${_pp_panes[$i]}" = "$pane" ] && { printf '%s' "${_pp_pids[$i]}"; return 0; }
  done
  return 1
}

pair=""
pane=""
pid=""
if [ -n "${ORBLER_PANE_PIDS:-}" ]; then
  for pair in ${ORBLER_PANE_PIDS}; do
    pane=${pair%%:*}
    pid=${pair#*:}
    _pp_panes+=("$pane")
    _pp_pids+=("$pid")
  done
fi

line=""
agent=""
state=""
detail=""
subagents=""
tokens=""
for pane in "$@"; do
  pid=$(_pid_of "$pane")
  if [ -z "$pid" ]; then
    pid=$(pane_pid_of "$pane" 2>/dev/null)
  fi
  ORBLER_PANE_PID="$pid"
  export ORBLER_PANE_PID
  # detect_agents.sh: agent:session:state[:detail:subagents:tokens]. The
  # session path is dropped; detail, subagents and tokens are
  # separator-free, see detect_agents.sh.
  line=$("$CURRENT_DIR/detect_agents.sh" --first "$pane" 2>/dev/null | head -n1 || true)
  unset ORBLER_PANE_PID
  [ -z "$line" ] && continue
  IFS=: read -r agent _ state detail subagents tokens <<< "$line"
  [ "${state:-none}" != "none" ] || continue
  printf '%s:%s:%s:%s:%s:%s\n' "$pane" "$agent" "$state" "$detail" "$subagents" "$tokens"
done

exit 0
