#!/usr/bin/env bash
#
# pi_hud.sh — scan all tmux panes and list all coding agents with state
#
# Usage: pi_hud.sh [format] [max_agents]
#   format=default:  "symbol state | session:window.pane | working_dir | last_activity"
#   format=menu:     "label\taction"  for tmux display-menu
#   format=fzf:      "pane_id\tsymbol state | session:window.pane | cwd"
#   format=raw:      "agent|state|symbol|session|window|window_name|pane|cwd|active"
#   max_agents:      maximum number of agents to show (default: unlimited)
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$CURRENT_DIR/lib.sh"

FORMAT="${1:-default}"
MAX_AGENTS="${2:-0}"

# tmux format string with pipe delimiter
TMUX_DELIM="|"
TMUX_FMT="#{pane_id}${TMUX_DELIM}#{session_name}${TMUX_DELIM}#{window_index}${TMUX_DELIM}#{window_name}${TMUX_DELIM}#{pane_index}${TMUX_DELIM}#{pane_pid}${TMUX_DELIM}#{pane_current_path}${TMUX_DELIM}#{pane_active}"
  fi
}

# Get all panes and detect agents
main() {
  local output=""
  local now
  now=$(date +%s)
  local count=0
  
  while IFS="${TMUX_DELIM}" read -r pane_id session_name window_index window_name pane_index pane_pid cwd active; do
    [ -z "$pane_id" ] && continue
    [ "$MAX_AGENTS" -gt 0 ] && [ "$count" -ge "$MAX_AGENTS" ] && break
    
    # Detect agents in this pane using the modular system
    local agents
    agents=$("$CURRENT_DIR/detect_agents.sh" "$pane_id" 2>/dev/null || true)
    
    [ -z "$agents" ] && continue
    
    # Process each detected agent
    while IFS=: read -r agent_name session state; do
      [ -z "$agent_name" ] && continue
      [ "$MAX_AGENTS" -gt 0 ] && [ "$count" -ge "$MAX_AGENTS" ] && break
      
      local symbol urgency
      symbol=$(get_symbol "$state")
      urgency=$(urgency_score "$state")
      
      # Get last activity time (cross-platform)
      local activity_str=""
      local start_time
      if [ -d "/proc/$pane_pid" ]; then
        # Linux
        start_time=$(stat -c %Y "/proc/$pane_pid" 2>/dev/null || echo "$now")
      elif command -v stat >/dev/null 2>&1; then
        # macOS - try BSD stat
        start_time=$(stat -f %m -t %S "$pane_pid" 2>/dev/null || ps -o lstart= -p "$pane_pid" 2>/dev/null | xargs -I {} date -j -f "%a %b %d %H:%M:%S %Y" "{}" +%s 2>/dev/null || echo "$now")
      fi
      start_time=${start_time:-$now}
      local elapsed=$((now - start_time))
      activity_str=$(format_duration "$elapsed")
      
      # Active indicator
      local active_marker=""
      [ "$active" = "1" ] && active_marker="*"
      
      # Compact cwd
      local short_cwd
      short_cwd=$(echo "$cwd" | sed "s|^$HOME|~|")
      
      case "$FORMAT" in
        fzf)
          output="$output
${pane_id}	${symbol} ${state} (${agent_name}) | ${session_name}:${window_index}.${pane_index}${active_marker} | ${short_cwd}"
          ;;
        menu)
          local target="${session_name}:${window_index}.${pane_index}"
          output="$output
${symbol} ${state} ${agent_name} | ${target}${active_marker} | ${short_cwd}	switch-client -t ${target}"
          ;;
        raw)
          output="$output
${urgency}	${agent_name}|${state}|${symbol}|${session_name}|${window_index}|${window_name}|${pane_index}|${cwd}|${active}"
          ;;
        *)
          output="$output
${urgency}	${symbol} ${state} (${agent_name}) | ${session_name}:${window_index}.${pane_index}${active_marker} | ${short_cwd} | ${activity_str}"
          ;;
      esac
      
      count=$((count + 1))
    done <<< "$agents"
  done <<< "$(tmux list-panes -a -F "$TMUX_FMT")"
  
  # Sort and output
  if [ "$FORMAT" = "default" ] || [ "$FORMAT" = "raw" ]; then
    echo "$output" | grep -v '^$' | sort -t$'\t' -k1,1nr -k2,2 | cut -f2-
  else
    echo "$output" | grep -v '^$'
  fi
}

main
