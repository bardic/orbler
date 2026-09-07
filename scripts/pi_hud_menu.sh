#!/usr/bin/env bash
#
# pi_hud_menu.sh — open a tmux display-menu with all agents as clickable items
#
# Usage: pi_hud_menu.sh [mode]
#   mode=full (default): all agents, sorted by urgency
#   mode=attention: only agents needing attention (idle or error)
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-full}"

# Get symbol for state
get_symbol() {
  case "$1" in
    thinking) echo "🔴" ;;
    working)  echo "🟡" ;;
    idle)     echo "🟢" ;;
    error)    echo "⚠️" ;;
    *)        echo "?" ;;
  esac
}

# Main
main() {
  local lines
  lines=$("$CURRENT_DIR/pi_hud.sh" raw 2>/dev/null)

  if [ -z "$lines" ]; then
    tmux display-message "No pi agents found"
    return 0
  fi

  # Filter to attention-only if requested
  if [ "$MODE" = "attention" ]; then
    lines=$(echo "$lines" | grep -E '^\S*\|(idle|error)\|' || true)
    if [ -z "$lines" ]; then
      tmux display-message "No agents need attention"
      return 0
    fi
  fi

  # Build menu command
  local cmd="tmux display-menu -T 'Pi Agents' -x W -y 0"
  local i=1

  while IFS='|' read -r pane_id state symbol session window window_name pane_id_short cwd active; do
    [ -z "$pane_id" ] && continue

    local target="${session}:${window}.${pane_id_short}"

    # Compact cwd
    local short_cwd
    short_cwd=$(echo "$cwd" | sed "s|^$HOME|~|")
    if [ "${#short_cwd}" -gt 20 ]; then
      short_cwd="...${short_cwd: -17}"
    fi

    # Build label
    local label="${symbol} ${state}  ${target}  ${short_cwd}"

    # Escape single quotes for the shell command
    label=$(echo "$label" | sed "s/'/'\"'\"'/g")

    cmd="$cmd \"${label}\" \"$i\" \"switch-client -t ${target}\""
    i=$((i + 1))
  done <<< "$lines"

  # Add a Close button
  cmd="$cmd \"Close\" \"q\" \"\""

  eval "$cmd"
}

main
