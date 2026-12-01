#!/usr/bin/env bash
#
# pi_hud_menu.sh — open a native tmux menu for agent navigation
#
# Usage: pi_hud_menu.sh menu [client]
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"


CLIENT="${2:-}"

# Styling: tmux's own menu-style / menu-selected-style / menu-border-style
# apply by default. @pi_hud_menu_* (tmux style strings) override them for
# this menu only. (The old code scraped hex colours out of status-style with
# GNU-only `grep -P` and dropped the leading '#', producing invalid styles,
# and passed them to -S/-s, which are border/body style — not highlight.)
MENU_STYLE=$(tmux_get "@pi_hud_menu_style" "")
MENU_SELECTED_STYLE=$(tmux_get "@pi_hud_menu_selected_style" "")
MENU_BORDER_STYLE=$(tmux_get "@pi_hud_menu_border_style" "")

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
    tmux display-message ${CLIENT:+-c "$CLIENT"} "No agents found"
    return 0
  fi
  
  # tmux display-menu takes one triple per item: name key command.
  # Built as an argv array — no eval, no quoting hazards.
  local args=(-T "$title")
  [ -n "$CLIENT" ] && args+=(-c "$CLIENT")
  [ -n "$MENU_STYLE" ] && args+=(-s "$MENU_STYLE")
  [ -n "$MENU_SELECTED_STYLE" ] && args+=(-H "$MENU_SELECTED_STYLE")
  [ -n "$MENU_BORDER_STYLE" ] && args+=(-S "$MENU_BORDER_STYLE")

  local label action
  while IFS=$'\t' read -r label action; do
    [ -z "$label" ] && continue
    # Item names are formats: escape '#' (paths, session names) as '##'.
    # Action comes from pi_hud.sh menu format: "switch-client -t <target>"
    args+=("${label//#/##}" "" "$action")
  done <<< "$items"

  # Separator + cancel (Escape/q also close the menu)
  args+=("" "Cancel" "q" "")

  tmux display-menu "${args[@]}"
}

open_menu
