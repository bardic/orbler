#!/usr/bin/env bash
#
# theme.sh — detect and return tmux theme colors
#
# Usage: theme.sh <color-name>
#   bg        - background color
#   fg        - foreground color
#   highlight - highlight/accent color
#   border    - border color
#

set -euo pipefail

# Read tmux option with fallback
tmux_get() {
  local option="$1"
  local default="$2"
  local value
  value=$(tmux show-option -gqv "$option" 2>/dev/null || true)
  if [ -z "$value" ]; then
    echo "$default"
  else
    echo "$value"
  fi
}

# Try to get a color from various sources
get_color() {
  local name="$1"
  local default="$2"
  
  # Check plugin-specific overrides first
  local plugin_color
  plugin_color=$(tmux_get "@pi_hud_${name}" "")
  if [ -n "$plugin_color" ]; then
    echo "$plugin_color"
    return 0
  fi
  
  # Check common theme variables
  local themed_vars=(
    "@thm_${name}"
    "@dracula_${name}"
    "@catppuccin_${name}"
    "@nord_${name}"
    "@gruvbox_${name}"
    "@tokyonight_${name}"
    "theme_${name}"
  )
  
  for var in "${themed_vars[@]}"; do
    local value
    value=$(tmux show-option -gqv "$var" 2>/dev/null || true)
    if [ -n "$value" ]; then
      echo "$value"
      return 0
    fi
  done
  
  # Check tmux built-in styles
  case "$name" in
    fg)
      local style
      style=$(tmux show-options -gq status-style 2>/dev/null || true)
      if [ -n "$style" ]; then
        # Extract fg from style like "fg=#xxxxxx,bg=#xxxxxx"
        local fg
        fg=$(echo "$style" | grep -oP 'fg=#\K[0-9a-fA-F]{6}' || true)
        if [ -n "$fg" ]; then
          echo "#$fg"
          return 0
        fi
      fi
      ;;
    bg)
      local style
      style=$(tmux show-options -gq status-style 2>/dev/null || true)
      if [ -n "$style" ]; then
        local bg
        bg=$(echo "$style" | grep -oP 'bg=#\K[0-9a-fA-F]{6}' || true)
        if [ -n "$bg" ]; then
          echo "#$bg"
          return 0
        fi
      fi
      ;;
  esac
  
  # Return default
  echo "$default"
}

# Get all theme colors as associative output
get_theme() {
  local bg fg highlight border
  
  # Auto-detect based on common themes
  local theme_name
  theme_name=$(tmux show-option -gqv "@theme" 2>/dev/null || true)
  
  # Set defaults based on detected theme
  case "$theme_name" in
    *dracula*)
      bg="#282a36"
      fg="#f8f8f2"
      highlight="#bd93f9"
      border="#6272a4"
      ;;
    *catppuccin*|*mocha*)
      bg="#1e1e2e"
      fg="#cdd6f4"
      highlight="#cba6f7"
      border="#6c7086"
      ;;
    *nord*)
      bg="#2e3440"
      fg="#eceff4"
      highlight="#b48ead"
      border="#4c566a"
      ;;
    *gruvbox*)
      bg="#282828"
      fg="#ebdbb2"
      highlight="#d3869b"
      border="#504945"
      ;;
    *tokyonight*)
      bg="#1a1b26"
      fg="#c0caf5"
      highlight="#bb9af7"
      border="#414868"
      ;;
    *)
      # Generic dark theme defaults
      bg="#1a1a1a"
      fg="#ffffff"
      highlight="#4a9eff"
      border="#404040"
      ;;
  esac
  
  # Override with detected/user-specified values
  bg=$(get_color "bg" "$bg")
  fg=$(get_color "fg" "$fg")
  highlight=$(get_color "highlight" "$highlight")
  border=$(get_color "border" "$border")
  
  case "${1:-all}" in
    bg) echo "$bg" ;;
    fg) echo "$fg" ;;
    highlight) echo "$highlight" ;;
    border) echo "$border" ;;
    *)
      echo "bg=$bg"
      echo "fg=$fg"
      echo "highlight=$highlight"
      echo "border=$border"
      ;;
  esac
}

# Main
case "${1:-all}" in
  bg|fg|highlight|border)
    get_color "$1" "$(get_theme "$1")"
    ;;
  all|*)
    get_theme
    ;;
esac
