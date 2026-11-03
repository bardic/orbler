#!/usr/bin/env bash
#
# pi_poll.sh — update global tmux option with current active pane's pi state
#
# Called by tmux hooks (pane-focus-in, after-select-pane)
# Usage: pi_poll.sh <pane_id>
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$CURRENT_DIR/lib.sh"

PANE_ID="${1:-}"
[ -z "$PANE_ID" ] && exit 0

# Get state and symbol
state=$("$CURRENT_DIR/pi_state.sh" "$PANE_ID" 2>/dev/null || echo "none")
symbol=$(tmux_get "@pi_state_symbol_${state}" "")

# Update global tmux options
tmux set-option -g "@pi_state" "$state"
tmux set-option -g "@pi_state_symbol" "$symbol"

# Keep the background watcher alive. The watcher only updates @pi_orbs
# (the status bar), @pi_window_bg (tab colors) and sends notifications —
# but nothing restarted it if it died or lost its PID file (/tmp cleanup,
# reboot, crash), leaving the status bar frozen on stale orbs forever.
# This hook fires on every pane switch, so it's a cheap natural place to
# check: if the PID file is missing or dead, respawn the watcher. The
# watcher itself dedups via the PID file, so a benign race here is safe.
WATCHER_PID_FILE="/tmp/orbler-watcher.pid"
if [ ! -f "$WATCHER_PID_FILE" ]; then
  tmux run-shell -b "$CURRENT_DIR/pi_watcher.sh" 2>/dev/null || true
else
  watcher_pid=$(cat "$WATCHER_PID_FILE" 2>/dev/null || echo "")
  if [ -n "$watcher_pid" ] && ! kill -0 "$watcher_pid" 2>/dev/null; then
    rm -f "$WATCHER_PID_FILE"
    tmux run-shell -b "$CURRENT_DIR/pi_watcher.sh" 2>/dev/null || true
  fi
fi
