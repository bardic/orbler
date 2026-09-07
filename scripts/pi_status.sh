#!/usr/bin/env bash
#
# pi_status.sh — return formatted status string for a pane
#
# Usage: pi_status.sh <pane_id>
# Output: formatted string like "🔴 thinking" or "🟢 idle"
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

# Get state
state=$("$CURRENT_DIR/pi_state.sh" "$PANE_ID" 2>/dev/null || echo "none")

# Read symbols from tmux options
PI_SYMBOL_THINKING=$(tmux_get "@pi_state_symbol_thinking" "🔴")
PI_SYMBOL_WORKING=$(tmux_get "@pi_state_symbol_working" "🟡")
PI_SYMBOL_IDLE=$(tmux_get "@pi_state_symbol_idle" "🟢")
PI_SYMBOL_ERROR=$(tmux_get "@pi_state_symbol_error" "⚠️")
PI_SYMBOL_NONE=$(tmux_get "@pi_state_symbol_none" "")
PI_FORMAT=$(tmux_get "@pi_state_format" "#{pi_symbol} #{pi_state}")

# Map state to symbol and text
symbol=""
text="$state"

case "$state" in
  thinking)
    symbol="$PI_SYMBOL_THINKING"
    text="thinking"
    ;;
  working)
    symbol="$PI_SYMBOL_WORKING"
    text="working"
    ;;
  idle)
    symbol="$PI_SYMBOL_IDLE"
    text="idle"
    ;;
  error)
    symbol="$PI_SYMBOL_ERROR"
    text="error"
    ;;
  none)
    symbol="$PI_SYMBOL_NONE"
    text=""
    ;;
  *)
    symbol=""
    text="$state"
    ;;
esac

# Format string
output=$(echo "$PI_FORMAT" | sed "s|#{pi_symbol}|$symbol|g; s|#{pi_state}|$text|g")

echo "$output"
