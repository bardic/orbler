#!/usr/bin/env bash
#
# pi_state.sh — state of the first agent in a pane
#
# Usage: pi_state.sh <pane_id>
# Output: thinking | working | background | idle | error | none
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[ -z "${1:-}" ] && { echo none; exit 0; }

# detect_agents.sh lines: agent:session:state[:detail] (--first: only the
# first agent is detected, which is all this script reports)
state=$("$CURRENT_DIR/detect_agents.sh" --first "$1" 2>/dev/null | head -n1 | cut -d: -f3 || true)
echo "${state:-none}"
