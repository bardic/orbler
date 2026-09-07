#!/usr/bin/env bash
#
# pi_hud_menu.sh — open a native tmux menu for agent navigation
#
# Usage: pi_hud_menu.sh [mode]
#   mode=menu (default):       show all agents
#   mode=attention:            show only agents needing attention
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-menu}"

# Read tmux option with fallback
tmux_get() {
  local option=$1
  local default_value=$2
  local value
  value=$(tmux show-option -gqv "$option" 2>/dev/null)
  if [ -z "$value" ]; then
    echo "$default_value"
  else
    echo "$value"
  fi
}

# Get theme colors for menu styling
MENU_BG=$(tmux_get "@pi_hud_menu_bg" "$(tmux show-option -gqv status-style 2>/dev/null | grep -oP 'bg=#\K[0-9a-fA-F]{6}' || echo "")")
MENU_FG=$(tmux_get "@pi_hud_menu_fg" "$(tmux show-option -gqv status-style 2>/dev/null | grep -oP 'fg=#\K[0-9a-fA-F]{6}' || echo "")")
MENU_HIGHLIGHT=$(tmux_get "@pi_hud_menu_highlight" "$(tmux show-option -gqv status-style 2>/dev/null | grep -oP 'fg=#\K[0-9a-fA-F]{6}' || echo "")")

# Build menu style string
build_menu_style() {
  local style=""
  
  # Background color
  if [ -n "$MENU_BG" ]; then
    style="bg=$MENU_BG"
  fi
  
  # Foreground color  
  if [ -n "$MENU_FG" ]; then
    [ -n "$style" ] && style="$style,"
    style="${style}fg=$MENU_FG"
  fi
  
  # Default style
  [ -z "$style" ] && style="default"
  
  echo "$style"
}

# Build menu highlight style
build_menu_highlight() {
  local style=""
  
  if [ -n "$MENU_HIGHLIGHT" ]; then
    style="fg=$MENU_HIGHLIGHT"
  elif [ -n "$MENU_FG" ]; then
    style="fg=$MENU_FG"
  fi
  
  if [ -n "$MENU_BG" ]; then
    [ -n "$style" ] && style="$style,"
    style="${style}bg=$MENU_BG"
  fi
  
  [ -z "$style" ] && style="default"
  
  echo "$style"
}

# Generate menu items from HUD data
generate_menu_items() {
  local filter="${1:-}"
  local lines
  
  if [ -n "$filter" ]; then
    lines=$("$CURRENT_DIR/pi_hud.sh" menu 2>/dev/null | grep -E "$filter" || true)
  else
    lines=$("$CURRENT_DIR/pi_hud.sh" menu 2>/dev/null)
  fi
  
  [ -z "$lines" ] && return 1
  
  echo "$lines"
}

# Open the menu
open_menu() {
  local filter="${1:-}"
  local title="${2:-Pi Agent HUD}"
  
  local items
  items=$(generate_menu_items "$filter")
  
  if [ -z "$items" ]; then
    tmux display-message "No agents found"
    return 0
  fi
  
  local menu_style
  menu_style=$(build_menu_style)
  
  local highlight_style
  highlight_style=$(build_menu_highlight)
  
  # Build tmux display-menu command
  local menu_cmd="tmux display-menu -T \"$title\""
  
  # Add styling if available
  [ "$menu_style" != "default" ] && menu_cmd="$menu_cmd -S \"$menu_style\""
  [ "$highlight_style" != "default" ] && menu_cmd="$menu_cmd -s \"$highlight_style\""
  
  # Add menu items
  while IFS=$'\t' read -r label action; do
    [ -z "$label" ] && continue
    # Escape special characters in label
    label=$(echo "$label" | sed "s/'/''/g")
    menu_cmd="$menu_cmd \"\" '' { $action } \"$label\""
  done <<< "$items"
  
  # Add cancel option
  menu_cmd="$menu_cmd '' '' { } \"Cancel\""
  
  eval "$menu_cmd"
}

case "$MODE" in
  attention)
    open_menu "(idle|error)" "Attention Needed"
    ;;
  *)
    open_menu
    ;;
esac
