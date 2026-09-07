#!/usr/bin/env bash
#
# pi_orbs.sh — output a compact row of state orbs for all coding agents
#
# Usage: pi_orbs.sh [max] [cached|accurate]
#   max: maximum number of orbs to display (default 5)
#   cached: use cached watcher data (fast, may be stale)
#   accurate: rescan all panes (slower, accurate)
#
# Output: a compact string like "🔴🟡🟢" or "" if no agents
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAX="${1:-5}"
MODE="${2:-accurate}"

# State priority for sorting (higher = more urgent)
urgency_score() {
  case "$1" in
    error)    echo 4 ;;
    idle)     echo 3 ;;
    working)  echo 2 ;;
    thinking) echo 1 ;;
    *)        echo 0 ;;
  esac
}

# Get symbol for state
get_symbol() {
  case "$1" in
    thinking) echo "🔴" ;;
    working)  echo "🟡" ;;
    idle)     echo "🟢" ;;
    error)    echo "⚠️" ;;
    *)        echo "" ;;
  esac
}

# Fast cached path: read from watcher state file
cached_orbs() {
  local STATE_FILE="/tmp/tmux-agent-hud-states"
  
  if [ ! -f "$STATE_FILE" ] || [ ! -s "$STATE_FILE" ]; then
    return 1
  fi
  
  local orbs=""
  local count=0
  
  while IFS=':' read -r pane_id state; do
    [ -z "$pane_id" ] && continue
    
    if ! tmux list-panes -a -F '#{pane_id}' 2>/dev/null | grep -q "^${pane_id}$"; then
      continue
    fi
    
    if [ "$state" != "none" ]; then
      orbs="${orbs}$(get_symbol "$state")"
      count=$((count + 1))
      if [ "$count" -ge "$MAX" ]; then
        break
      fi
    fi
  done < <(grep -v ':none$' "$STATE_FILE" 2>/dev/null | sort -t: -k2 -r 2>/dev/null || true)
  
  local total
  total=$(grep -cv ':none$' "$STATE_FILE" 2>/dev/null || echo 0)
  if [ "$total" -gt "$MAX" ]; then
    orbs="${orbs}+"
  fi
  
  echo "$orbs"
}

# Accurate path: rescan all panes using modular agent detection
accurate_orbs() {
  local output=""
  local all_panes
  all_panes=$(tmux list-panes -a -F '#{pane_id}')
  
  while read -r pane_id; do
    [ -z "$pane_id" ] && continue
    
    # Detect agents using modular system
    local agents
    agents=$("$CURRENT_DIR/detect_agents.sh" "$pane_id" 2>/dev/null || true)
    [ -z "$agents" ] && continue
    
    # Get state from first agent
    local state
    state=$(echo "$agents" | head -n1 | cut -d: -f3)
    
    if [ -n "$state" ] && [ "$state" != "none" ]; then
      local urgency
      urgency=$(urgency_score "$state")
      output="$output${urgency}"$'\t'"$(get_symbol "$state")"$'\n'
    fi
  done <<< "$all_panes"
  
  if [ -z "$output" ]; then
    echo ""
    return 0
  fi
  
  local orbs
  orbs=$(echo "$output" | grep -v '^$' | sort -t$'\t' -k1,1nr | head -n "$MAX" | cut -f2 | tr -d '\n')
  
  local total
  total=$(echo "$output" | grep -c '^' || echo 0)
  if [ "$total" -gt "$MAX" ]; then
    orbs="${orbs}+"
  fi
  
  echo "$orbs"
}

# Main
if [ "$MODE" = "cached" ]; then
  cached_orbs || accurate_orbs
else
  accurate_orbs
fi
