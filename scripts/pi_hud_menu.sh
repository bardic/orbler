#!/usr/bin/env bash
#
# pi_hud_menu.sh — the HUD as a native tmux menu (no fzf, or @pi_hud_mode menu)
#
# Usage: pi_hud_menu.sh [client]
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

CLIENT="${1:-}"

items=$("$CURRENT_DIR/pi_hud.sh" menu 2>/dev/null || true)
if [ -z "$items" ]; then
  tmux display-message ${CLIENT:+-c "$CLIENT"} "No agents found"
  exit 0
fi

# tmux's menu-style / menu-selected-style / menu-border-style apply by
# default; @pi_hud_menu_* (tmux style strings) override them for this menu.
IFS='|' read -r style selected_style border_style < <(
  tmux display-message -p '#{@pi_hud_menu_style}|#{@pi_hud_menu_selected_style}|#{@pi_hud_menu_border_style}' 2>/dev/null || true
)

# display-menu takes one "name key command" triple per item; built as an
# argv array, so no eval and no quoting hazards.
args=(-T "Orbler")
[ -n "$CLIENT" ] && args+=(-c "$CLIENT")
[ -n "$style" ] && args+=(-s "$style")
[ -n "$selected_style" ] && args+=(-H "$selected_style")
[ -n "$border_style" ] && args+=(-S "$border_style")

while IFS=$'\t' read -r label action; do
  [ -z "$label" ] && continue
  # Item names are formats: escape '#' (paths, session names) as '##'
  args+=("${label//#/##}" "" "$action")
done <<< "$items"

# Separator + cancel (Escape/q also close the menu)
args+=("" "Cancel" "q" "")

tmux display-menu "${args[@]}"
