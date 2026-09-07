#!/usr/bin/env bash
#
# pi_monitor_window.sh — create a monitoring window with pane captures
#
# Creates a new window showing captured output from all agent panes
# Refreshes every 3 seconds
# Original panes are untouched!
#

set -uo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Get all agent panes and their info
get_agent_panes() {
  tmux list-panes -a -F '#{pane_id}|#{session_name}:#{window_index}.#{pane_index}|#{pane_current_path}' 2>/dev/null | while IFS='|' read -r pane_id location cwd; do
    [ -z "$pane_id" ] && continue
    
    # Check if this pane has an agent
    agent_info=$("$CURRENT_DIR/detect_agents.sh" "$pane_id" 2>/dev/null || true)
    if [ -n "$agent_info" ]; then
      state=$(echo "$agent_info" | cut -d: -f3)
      case "$state" in
        thinking) sym="🔴" ;;
        working)  sym="🟡" ;;
        idle)     sym="🟢" ;;
        *)        sym="⚪" ;;
      esac
      short_path=$(echo "$cwd" | sed "s|^$HOME|~|" | cut -c1-25)
      echo "$pane_id|$location|$sym|$state|$short_path"
    fi
  done
}

# Capture recent output from a pane
capture_pane_output() {
  local pane_id="$1"
  local label="$2"
  
  echo "╭──────────────────────────────────────────────────────────────"
  echo "│ $label"
  echo "├──────────────────────────────────────────────────────────────"
  tmux capture-pane -p -t "$pane_id" -S -8 2>/dev/null | head -8 | while read -r line; do
    echo "│ ${line:0:60}"
  done
  echo "╰──────────────────────────────────────────────────────────────"
  echo ""
}

# Main function
main() {
  local panes
  panes=$(get_agent_panes)
  
  if [ -z "$panes" ]; then
    tmux display-message "No agents running"
    return 0
  fi
  
  local count
  count=$(echo "$panes" | wc -l | tr -d ' ')
  
  # Kill existing monitor window if it exists
  tmux kill-window -t "@monitor" 2>/dev/null || true
  
  # Create new monitor window
  tmux new-window -n "📊 Agents($count)"
  local monitor_win
  monitor_win=$(tmux display-message -p '#{session_name}:#{window_index}')
  
  # Set window option to prevent automatic renaming
  tmux set-window-option -t "$monitor_win" automatic-rename off
  
  # Generate initial content
  generate_content() {
    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│  👀  AGENT MONITOR                           Ctrl+C exits  │"
    echo "│  $count agents monitoring • Refreshes every 3s              │"
    echo "└─────────────────────────────────────────────────────────────┘"
    echo ""
    
    echo "$panes" | while IFS='|' read -r pane_id location sym state path; do
      label="$sym $state | $location | $path"
      capture_pane_output "$pane_id" "$label"
    done
    
    echo "Press Ctrl+C or close this window to exit"
    echo "Original panes are untouched!"
  }
  
  # Clear the window and show content
  tmux send-keys -t "$monitor_win" "cat <<'EOF'" C-m
  generate_content
  tmux send-keys "EOF" C-m
  
  # Set up auto-refresh loop
  tmux send-keys -t "$monitor_win" "
  while true; do
    clear
    cat <<'EOF'
$(generate_content)
EOF
    sleep 3
  done
" C-m
  
  # Switch to monitor window
  tmux select-window -t "$monitor_win"
  
  tmux display-message "Agent monitor created in $monitor_win"
}

main
