#!/usr/bin/env bash
#
# pi_poll.sh — refresh the focused pane right away (instead of waiting for
# the watcher's next cycle) and keep the watcher alive.
#
# Called by the window-pane-changed / session-window-changed /
# client-session-changed hooks (see orbler.tmux).
# Usage: pi_poll.sh <pane_id>
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

PANE_ID="${1:-}"
[ -z "$PANE_ID" ] && exit 0

# You're looking at it now: clear the "finished while you were away" mark
# (@pi_window_bg_mode unseen). The tab tint follows on the next cycle.
tmux set-option -pqu -t "$PANE_ID" @pi_unseen 2>/dev/null || true

state=$("$CURRENT_DIR/pi_state.sh" "$PANE_ID" 2>/dev/null || echo none)
set_pane_state "$PANE_ID" "$state" "$(tmux_get "@pi_state_symbol_${state}" "")"

# Nothing else restarts a dead watcher (crash, /tmp cleanup, reboot), which
# would freeze the orbs. This runs on every pane switch, so check here; the
# watcher itself refuses to start twice, so a race is harmless.
RUNTIME_DIR=$(orbler_runtime_dir) || exit 0
watcher_alive "$RUNTIME_DIR" || tmux run-shell -b "$CURRENT_DIR/pi_watcher.sh" 2>/dev/null || true
