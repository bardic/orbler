#!/usr/bin/env bash
#
# pi_hud_popup.sh — open a tmux popup HUD showing all pi agents
#
# Usage: pi_hud_popup.sh [mode]
#   mode=popup (default): open a tmux display-popup with fzf
#   mode=menu:            open a tmux display-menu
#   mode=window:          open a new tmux window with a persistent HUD
#   mode=split:           open a tmux split with a persistent HUD
#   mode=attention:       show only agents needing attention (idle after busy)
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-popup}"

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

# Check if fzf is available
has_fzf() {
  command -v fzf >/dev/null 2>&1
}

# Popup mode: use tmux display-popup with fzf
open_popup_fzf() {
  local header="Pi Agent HUD — ↑/↓ navigate, Enter to jump, Ctrl-C to close"
  local lines
  lines=$("$CURRENT_DIR/pi_hud.sh" fzf 2>/dev/null)

  if [ -z "$lines" ]; then
    tmux display-message "No pi agents found"
    return 0
  fi

  local count
  count=$(echo "$lines" | grep -c '^' || true)
  [ "$count" -lt 1 ] && count=1

  local popup_height
  popup_height=$(tmux_get "@pi_hud_height" "8")
  [ "$popup_height" -gt 15 ] && popup_height=15
  [ "$popup_height" -lt 3 ] && popup_height=3

  local tmpdir
  tmpdir=$(mktemp -d -t tmux-agent-hud-XXXXXX)
  local tmp_data="$tmpdir/agents"
  local tmp_script="$tmpdir/run"

  echo "$lines" > "$tmp_data"

  cat > "$tmp_script" <<'ENDSCRIPT'
#!/bin/bash
selected=$(fzf --header="HEADER" --height=80% --reverse --no-sort --delimiter="	" --with-nth=2 < "DATA_FILE" 2>/dev/null | cut -f1)
[ -n "$selected" ] && tmux switch-client -t "$selected"
rm -rf "TMP_DIR"
ENDSCRIPT

  sed -i "s|HEADER|${header}|g" "$tmp_script"
  sed -i "s|DATA_FILE|${tmp_data}|g" "$tmp_script"
  sed -i "s|TMP_DIR|${tmpdir}|g" "$tmp_script"
  chmod +x "$tmp_script"

  tmux display-popup -E -w 80% -h "${popup_height}" -T "Pi Agent HUD" "$tmp_script"
}

# Menu mode: use tmux display-menu directly
open_menu() {
  "$CURRENT_DIR/pi_hud_menu.sh" "$MODE"
}

# Window mode: open a new tmux window with a persistent HUD
open_window() {
  local window_name="pi-hud"
  if tmux list-windows -F '#{window_name}' 2>/dev/null | grep -q "^${window_name}$"; then
    tmux select-window -t "$window_name"
    return 0
  fi
  tmux new-window -n "$window_name" \
    "watch -n 2 -t 'bash -c \"cd $CURRENT_DIR/.. && ./scripts/pi_hud.sh default\"'"
}

# Split mode: open a split pane with a persistent HUD
open_split() {
  tmux split-window -v -l 10 \
    "watch -n 2 -t 'bash -c \"cd $CURRENT_DIR/.. && ./scripts/pi_hud.sh default\"'"
}

# Attention mode: show only panes that need attention (idle or error)
open_attention() {
  local header="Agents Needing Attention — Enter to jump"
  local lines
  lines=$("$CURRENT_DIR/pi_hud.sh" fzf 2>/dev/null | grep -E '(idle|error)' || true)

  if [ -z "$lines" ]; then
    tmux display-message "No agents need attention"
    return 0
  fi

  local count
  count=$(echo "$lines" | grep -c '^' || true)
  [ "$count" -lt 1 ] && count=1

  local popup_height
  popup_height=$(tmux_get "@pi_hud_height" "8")
  [ "$popup_height" -gt 15 ] && popup_height=15
  [ "$popup_height" -lt 3 ] && popup_height=3

  local tmpdir
  tmpdir=$(mktemp -d -t tmux-agent-hud-XXXXXX)
  local tmp_data="$tmpdir/agents"
  local tmp_script="$tmpdir/run"

  echo "$lines" > "$tmp_data"

  cat > "$tmp_script" <<'ENDSCRIPT'
#!/bin/bash
selected=$(fzf --header="HEADER" --height=80% --reverse --no-sort --delimiter="	" --with-nth=2 < "DATA_FILE" 2>/dev/null | cut -f1)
[ -n "$selected" ] && tmux switch-client -t "$selected"
rm -rf "TMP_DIR"
ENDSCRIPT

  sed -i "s|HEADER|${header}|g" "$tmp_script"
  sed -i "s|DATA_FILE|${tmp_data}|g" "$tmp_script"
  sed -i "s|TMP_DIR|${tmpdir}|g" "$tmp_script"
  chmod +x "$tmp_script"

  tmux display-popup -E -w 80% -h "${popup_height}" -T "Attention Needed" "$tmp_script"
}

case "$MODE" in
  menu)
    open_menu
    ;;
  window)
    open_window
    ;;
  split)
    open_split
    ;;
  attention)
    open_attention
    ;;
  *)
    if has_fzf; then
      open_popup_fzf
    else
      open_menu
    fi
    ;;
esac
