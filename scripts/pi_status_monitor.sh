#!/usr/bin/env bash
#
# pi_status_monitor.sh — popup showing live status of all agents
#
# Usage: pi_status_monitor.sh
# Shows a popup with all running agents, their states, and locations
# Original panes remain untouched!
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Get symbol for state
get_symbol() {
  case "$1" in
    thinking) echo "🔴" ;;
    working)  echo "🟡" ;;
    idle)     echo "🟢" ;;
    error)    echo "⚠️" ;;
    *)        echo "⚪" ;;
  esac
}

# Build agent status list
build_agent_list() {
  local found=false
  local output=""
  local all_panes
  all_panes=$(tmux list-panes -a -F '#{pane_id}|#{session_name}:#{window_index}.#{pane_index}|#{pane_current_path}' 2>/dev/null || true)
  
  while IFS='|' read -r pane_id location cwd; do
    [ -z "$pane_id" ] && continue
    
    # Check if this pane has an agent
    local agent_info
    agent_info=$("$CURRENT_DIR/detect_agents.sh" "$pane_id" 2>/dev/null || true)
    
    if [ -n "$agent_info" ]; then
      found=true
      local agent_name state symbol short_path
      agent_name=$(echo "$agent_info" | head -n1 | cut -d: -f1)
      state=$(echo "$agent_info" | head -n1 | cut -d: -f3)
      symbol=$(get_symbol "$state")
      short_path=$(echo "$cwd" | sed "s|^$HOME|~|" | cut -c1-30)
      
      output="$output  $symbol  $state    $location    $short_path\n"
    fi
  done <<< "$all_panes"
  
  if [ "$found" = false ]; then
    echo "  (No agents currently running)"
  else
    echo -e "$output"
  fi
}

# Create popup content
generate_content() {
  local agent_list
  agent_list=$(build_agent_list)
  
  cat <<EOF
┌─────────────────────────────────────────────────────────┐
│  👀  AGENT STATUS                        Ctrl+C close  │
├─────────────────────────────────────────────────────────┤
│  🔴 thinking  Waiting for LLM                          │
│  🟡 working   Executing tools                           │
│  🟢 idle      Waiting for input                         │
├─────────────────────────────────────────────────────────┤
$agent_list└─────────────────────────────────────────────────────────┘
  Original panes untouched • Updates every 3s
EOF
}

# Main: show in popup
main() {
  # Generate content
  local content
  content=$(generate_content)
  
  # Calculate popup size based on terminal
  local width=70
  local height=12
  
  # Show popup (E = exit on click/Enter)
  echo "$content" | tmux display-popup -E -w "$width" -h "$height" -T "👀 Agent Status"
}

main
