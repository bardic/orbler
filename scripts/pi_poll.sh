#!/usr/bin/env bash
#
# pi_poll.sh — update global tmux option with current active pane's pi state
#
# Called by tmux hooks (pane-focus-in, after-select-pane)
# Usage: pi_poll.sh <pane_id>
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANE_ID="${1:-}"

if [ -z "$PANE_ID" ]; then
  exit 0
fi

# Read tmux option with fallback
tmux_get() {
  local option=$1
  local default_value=$2
  local value
  value=$(tmux show-option -gqv "$option" 2>/dev/null)
  if [ -z "$value" ]; then
    echo "$default_value"
  else
    echo "$value"
  fi
}

state=$("$CURRENT_DIR/pi_state.sh" "$PANE_ID" 2>/dev/null || echo "none")

# Read symbols from tmux options
PI_SYMBOL_THINKING=$(tmux_get "@pi_state_symbol_thinking" "🔴")
PI_SYMBOL_WORKING=$(tmux_get "@pi_state_symbol_working" "🟡")
PI_SYMBOL_IDLE=$(tmux_get "@pi_state_symbol_idle" "🟢")
PI_SYMBOL_ERROR=$(tmux_get "@pi_state_symbol_error" "⚠️")
PI_SYMBOL_NONE=$(tmux_get "@pi_state_symbol_none" "")

symbol=""
case "$state" in
  thinking)
    symbol="$PI_SYMBOL_THINKING"
    ;;
  working)
    symbol="$PI_SYMBOL_WORKING"
    ;;
  idle)
    symbol="$PI_SYMBOL_IDLE"
    ;;
  error)
    symbol="$PI_SYMBOL_ERROR"
    ;;
  none)
    symbol="$PI_SYMBOL_NONE"
    ;;
esac

# Update global tmux options for status bar reference
tmux set-option -g "@pi_state" "$state"
tmux set-option -g "@pi_state_symbol" "$symbol"
