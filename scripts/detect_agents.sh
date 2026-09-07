#!/usr/bin/env bash
#
# detect_agents.sh — detect coding agents in a process tree
#
# Usage: detect_agents.sh <pane_id>
# Output: agent_type:session_file:state (one line per agent found)
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENTS_DIR="$CURRENT_DIR/../agents"
PANE_ID="${1:-}"

if [ -z "$PANE_ID" ]; then
  exit 0
fi

# Get all PIDs in the pane's process tree
get_pane_pids() {
  local pane_pid
  pane_pid=$(tmux display-message -p -t "$PANE_ID" '#{pane_pid}' 2>/dev/null)
  if [ -z "$pane_pid" ] || [ "$pane_pid" -le 0 ] 2>/dev/null; then
    return
  fi
  
  # Use recursive function to get all child PIDs
  get_all_descendants() {
    local parent="$1"
    echo "$parent"
    
    # Try pgrep first (works on both Linux and macOS)
    if command -v pgrep >/dev/null 2>&1; then
      local children
      children=$(pgrep -P "$parent" 2>/dev/null || true)
      while read -r child; do
        [ -z "$child" ] && continue
        get_all_descendants "$child"
      done <<< "$children"
    else
      # Fallback to ps (Linux syntax)
      local children
      children=$(ps -o pid= --ppid "$parent" 2>/dev/null | grep -v '^$' || true)
      while read -r child; do
        [ -z "$child" ] && continue
        get_all_descendants "$child"
      done <<< "$children"
    fi
  }
  
  get_all_descendants "$pane_pid" | sort -u | grep -v '^$'
}

# Load agent modules and detect
main() {
  local pids
  pids=$(get_pane_pids)
  if [ -z "$pids" ]; then
    return
  fi
  
  # Iterate through available agent modules
  for module in "$AGENTS_DIR"/*.sh; do
    [ ! -f "$module" ] && continue
    [[ "$(basename "$module")" == "template.sh" ]] && continue
    
    # Source the module
    # shellcheck source=/dev/null
    source "$module"
    
    # Check if this agent type is detectable
    if type detect >/dev/null 2>&1; then
      if detect "$pids"; then
        local agent_name session state
        agent_name=$(get_name 2>/dev/null || echo "unknown")
        
        if type get_session >/dev/null 2>&1; then
          session=$(get_session "$pids" 2>/dev/null || echo "")
        else
          session=""
        fi
        
        if [ -n "$session" ] && type get_state >/dev/null 2>&1; then
          state=$(get_state "$session" 2>/dev/null || echo "none")
        else
          state="none"
        fi
        
        echo "${agent_name}:${session}:${state}"
      fi
    fi
  done
}

main
