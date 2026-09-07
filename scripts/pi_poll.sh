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
