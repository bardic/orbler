#!/usr/bin/env bash
#
# pi_state.sh — detect agent state for a given pane
# Backwards-compatible wrapper for detect_agents.sh
#
# Usage: pi_state.sh <pane_id>
# Output: one of: thinking | working | idle | error | none
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANE_ID="${1:-}"

if [ -z "$PANE_ID" ]; then
  echo "none"
  exit 0
fi

# Use the new modular detection
result=$("$CURRENT_DIR/detect_agents.sh" "$PANE_ID" 2>/dev/null || true)

if [ -z "$result" ]; then
  echo "none"
  exit 0
fi

# Extract state from first agent found (for backwards compatibility)
# Format: agent_name:session:state
state=$(echo "$result" | head -n1 | cut -d: -f3)

if [ -z "$state" ]; then
  echo "none"
else
  echo "$state"
fi
