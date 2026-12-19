#!/usr/bin/env bash
#
# pi_sidebar_toggle.sh — open or close the agent sidebar.
#
# Usage: pi_sidebar_toggle.sh [window|all|sync] [client]
#   window  toggle the sidebar in the client's current window
#   all     open a sidebar in every window, or close them all if any is open
#   sync    open sidebars missing from windows while "all" mode is on and at
#           least one is open (the after-new-window hook; no-op otherwise)
#   client  #{client_name} from the key binding, so the pane opens in the
#           window that client is looking at. Without it tmux guesses.
#
# No action argument: @pi_sidebar_mode picks "window" (default) or "all"
# for the key.
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

ACTION=""
CLIENT=""
for arg in "$@"; do
  case "$arg" in
    window|all|sync) ACTION="$arg" ;;
    *) CLIENT="$arg" ;;
  esac
done
if [ -z "$ACTION" ]; then
  ACTION=$(tmux_get @pi_sidebar_mode "$ORBLER_DEFAULT_SIDEBAR_MODE")
fi
case "$ACTION" in
  all|sync) ;;
  *) ACTION=window ;;
esac

# The sidebar is the Go app; bin/install builds or downloads it.
SIDEBAR="$CURRENT_DIR/../sidebar/bin/orbler-sidebar"
if [ ! -x "$SIDEBAR" ]; then
  tmux display-message "orbler: sidebar not built - run bin/install" 2>/dev/null || true
  exit 0
fi

# The client's current window (a run-shell has no client of its own).
target=$(tmux display-message ${CLIENT:+-c "$CLIENT"} -p '#{session_name}:#{window_index}' 2>/dev/null || true)

# The sidebar pane in a window, if any.
pane_in() {
  tmux list-panes -t "$1" -F '#{pane_id} #{@pi_sidebar}' 2>/dev/null \
    | awk '$2 == "1" { print $1; exit }'
}

# Every sidebar pane, across all sessions.
sidebar_panes() {
  tmux list-panes -a -F '#{pane_id} #{@pi_sidebar}' 2>/dev/null \
    | awk '$2 == "1" { print $1 }'
}

# Every window, as a session:index target.
all_windows() {
  tmux list-windows -a -F '#{session_name}:#{window_index}'
}

# Open a sidebar in window $1 (or tmux's current window without it).
open_in() {
  local win="${1:-}" width pane
  width=$(tmux_get @pi_sidebar_width "$ORBLER_DEFAULT_SIDEBAR_WIDTH")
  case "$width" in
    ''|*[!0-9]*|0) width="$ORBLER_DEFAULT_SIDEBAR_WIDTH" ;;
  esac
  # -h horizontal, -b before (left), -f full window height, -l width.
  if [ -n "$win" ]; then
    pane=$(tmux split-window -hbf -l "$width" -t "$win" -P -F '#{pane_id}' "$SIDEBAR")
  else
    pane=$(tmux split-window -hbf -l "$width" -P -F '#{pane_id}' "$SIDEBAR")
  fi
  tmux set-option -p -t "$pane" @pi_sidebar 1
}

open_missing() {
  local win
  while IFS= read -r win; do
    if [ -z "$(pane_in "$win")" ]; then
      open_in "$win"
    fi
  done < <(all_windows)
}

toggle_all() {
  local pane existing
  existing=$(sidebar_panes)
  if [ -n "$existing" ]; then
    for pane in $existing; do
      tmux kill-pane -t "$pane" 2>/dev/null || true
    done
    return 0
  fi
  open_missing
}

sync_all() {
  [ "$(tmux_get @pi_sidebar_mode "$ORBLER_DEFAULT_SIDEBAR_MODE")" = "all" ] || exit 0
  [ -n "$(sidebar_panes)" ] || exit 0
  open_missing
}

case "$ACTION" in
  all)
    toggle_all
    ;;
  sync)
    sync_all
    ;;
  *)
    [ -n "$target" ] || exit 0
    existing=$(pane_in "$target")
    if [ -n "$existing" ]; then
      tmux kill-pane -t "$existing" 2>/dev/null || true
    else
      open_in "$target"
    fi
    ;;
esac
