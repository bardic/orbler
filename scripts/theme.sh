#!/usr/bin/env bash
#
# theme.sh — auto-detect tmux theme colors for HUD popups and menus
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$CURRENT_DIR/lib.sh"

# Named color constants for popular themes
# Dracula theme
DRACULA_BG="#282a36"
DRACULA_FG="#f8f8f2"
DRACULA_HIGHLIGHT="#bd93f9"
DRACULA_BORDER="#6272a4"

# Catppuccin Mocha
CATPPUCCIN_BG="#1e1e2e"
CATPPUCCIN_FG="#cdd6f4"
CATPPUCCIN_HIGHLIGHT="#cba6f7"
CATPPUCCIN_BORDER="#6c7086"

# Nord
NORD_BG="#2e3440"
NORD_FG="#eceff4"
NORD_HIGHLIGHT="#b48ead"
NORD_BORDER="#4c566a"

# Gruvbox
GRUVBOX_BG="#282828"
GRUVBOX_FG="#ebdbb2"
GRUVBOX_HIGHLIGHT="#d3869b"
GRUVBOX_BORDER="#504945"

# Tokyonight
TOKYO_BG="#1a1b26"
TOKYO_FG="#c0caf5"
TOKYO_HIGHLIGHT="#bb9af7"
TOKYO_BORDER="#414868"


# Read tmux option with fallback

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
      bg="$DRACULA_BG"
      fg="$DRACULA_FG"
      highlight="$DRACULA_HIGHLIGHT"
      border="$DRACULA_BORDER"
      ;;
    *catppuccin*|*mocha*)
      bg="$CATPPUCCIN_BG"
      fg="$CATPPUCCIN_FG"
      highlight="$CATPPUCCIN_HIGHLIGHT"
      border="$CATPPUCCIN_BORDER"
      ;;
    *nord*)
      bg="$NORD_BG"
      fg="$NORD_FG"
      highlight="$NORD_HIGHLIGHT"
      border="$NORD_BORDER"
      ;;
    *gruvbox*)
      bg="$GRUVBOX_BG"
      fg="$GRUVBOX_FG"
      highlight="$GRUVBOX_HIGHLIGHT"
      border="$GRUVBOX_BORDER"
      ;;
    *tokyonight*)
      bg="$TOKYO_BG"
      fg="$TOKYO_FG"
      highlight="$TOKYO_HIGHLIGHT"
      border="$TOKYO_BORDER"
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
