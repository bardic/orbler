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
source "$CURRENT_DIR/lib.sh"

MAX="${1:-5}"
MODE="${2:-accurate}"

# Fast cached path: read from watcher state file
cached_orbs() {
  local state_file="/tmp/orbler-states"
  
  [ ! -f "$state_file" ] || [ ! -s "$state_file" ] && return 1
  
  local orbs="" count=0

  # Capture the live pane list once — the old loop forked
  # `tmux list-panes -a | grep -q` per cached pane per render.
  local live_panes
  live_panes=$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null)

  # Rank by urgency (error > idle > working > thinking), matching the
  # ordering accurate_orbs and pi_hud.sh use — sorting the raw "state"
  # string alphabetically would put them in the wrong order.
  while IFS=$'\t' read -r _ pane_id state; do
    [ -z "$pane_id" ] && continue

    # Verify pane still exists (grep -F against the single snapshot)
    echo "$live_panes" | grep -qxF "$pane_id" || continue

    orbs="${orbs}$(get_symbol "$state")"
    count=$((count + 1))
    [ "$count" -ge "$MAX" ] && break
  done < <(
    while IFS=':' read -r pane_id state; do
      [ -z "$pane_id" ] && continue
      printf '%s\t%s\t%s\n' "$(urgency_score "$state")" "$pane_id" "$state"
    done < <(grep -v ':none$' "$state_file" 2>/dev/null) | sort -t $'\t' -k1,1nr
  )
  
  # Add "+" if more agents than displayed
  local total
  total=$(grep -cv ':none$' "$state_file" 2>/dev/null || echo 0)
  [ "$total" -gt "$MAX" ] && orbs="${orbs}+"
  
  echo "$orbs"
}

# Accurate path: rescan all panes using modular agent detection
accurate_orbs() {
  local output=""
  local all_panes
  all_panes=$(tmux list-panes -a -F '#{pane_id}')
  
  while read -r pane_id; do
    [ -z "$pane_id" ] && continue
    
    # Detect agents in this pane
    local agents state urgency symbol
    agents=$("$CURRENT_DIR/detect_agents.sh" "$pane_id" 2>/dev/null || true)
    [ -z "$agents" ] && continue
    
    state=$(echo "$agents" | head -n1 | cut -d: -f3)
    
    if [ -n "$state" ] && [ "$state" != "none" ]; then
      urgency=$(urgency_score "$state")
      symbol=$(get_symbol "$state")
      output="${output}${urgency}"$'\t'"${symbol}"$'\n'
    fi
  done <<< "$all_panes"
  
  [ -z "$output" ] && echo "" && return 0
  
  # Sort by urgency and take top MAX
  local orbs
  orbs=$(echo "$output" | grep -v '^$' | sort -t$'\t' -k1,1nr | head -n "$MAX" | cut -f2 | tr -d '\n')
  
  # Add "+" if more agents than displayed
  local total
  total=$(echo "$output" | grep -c '^' || echo 0)
  [ "$total" -gt "$MAX" ] && orbs="${orbs}+"
  
  echo "$orbs"
}

# Main execution
if [ "$MODE" = "cached" ]; then
  cached_orbs || accurate_orbs
else
  accurate_orbs
fi
