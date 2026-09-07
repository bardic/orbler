#!/usr/bin/env bash
#
# pi_status.sh — return formatted status string for a pane
#
# Usage: pi_status.sh <pane_id>
# Output: formatted string like "🔴 thinking" or "🟢 idle"
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$CURRENT_DIR/lib.sh"

PANE_ID="${1:-}"
[ -z "$PANE_ID" ] && exit 0

# Get state
state=$("$CURRENT_DIR/pi_state.sh" "$PANE_ID" 2>/dev/null || echo "none")

# Read symbols from tmux options
symbol=$(tmux_get "@pi_state_symbol_${state}" "")
text="$state"

# Handle special cases
[ "$state" = "none" ] && text=""

# Format output
format=$(tmux_get "@pi_state_format" "#{pi_symbol} #{pi_state}")
echo "$format" | sed "s|#{pi_symbol}|$symbol|g; s|#{pi_state}|$text|g"
