#!/usr/bin/env bash
#
# pi_grid_popup.sh — open a popup with a live grid of every agent pane
# (rendered by pi_grid.py), most urgent first.
#
# Usage: pi_grid_popup.sh [client]   (#{client_name} from the key binding)
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

CLIENT="${1:-}"
GRID_WIDTH="95%"
GRID_HEIGHT="90%"

if ! has_cmd python3; then
  tmux display-message ${CLIENT:+-c "$CLIENT"} "Orbler grid view needs python3" 2>/dev/null || true
  echo "orbler: the live grid view needs python3 on PATH" >&2
  exit 1
fi

# One pane per cell, even if it runs two agents
panes=$("$CURRENT_DIR/pi_hud.sh" panes 2>/dev/null | awk '!seen[$0]++' || true)
if [ -z "$panes" ]; then
  tmux display-message ${CLIENT:+-c "$CLIENT"} "No agents found"
  exit 0
fi

load_orb_symbols
STATES_FILE="$(orbler_runtime_dir || echo /nonexistent)/$ORBLER_STATES_FILE"

# Pane ids (%N) need no quoting; the script path might
cmd="exec python3 $(printf '%q' "$CURRENT_DIR/pi_grid.py") ${panes//$'\n'/ }"

# No popup border: every cell draws its own box. -e (tmux 3.2+) hands the
# renderer the state file, the client to jump with and the user's orb symbols.
tmux display-popup ${CLIENT:+-c "$CLIENT"} -E -B -w "$GRID_WIDTH" -h "$GRID_HEIGHT" \
  -e "ORBLER_STATES_FILE=$STATES_FILE" \
  -e "ORBLER_CLIENT=$CLIENT" \
  -e "ORBLER_SYM_THINKING=$ORB_SYM_THINKING" \
  -e "ORBLER_SYM_WORKING=$ORB_SYM_WORKING" \
  -e "ORBLER_SYM_BACKGROUND=$ORB_SYM_BACKGROUND" \
  -e "ORBLER_SYM_IDLE=$ORB_SYM_IDLE" \
  -e "ORBLER_SYM_ERROR=$ORB_SYM_ERROR" \
  -e "ORBLER_SYM_NONE=$ORB_SYM_NONE" \
  "$cmd"
