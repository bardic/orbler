#!/usr/bin/env bash
#
# pi_hud_popup.sh — open a tmux popup HUD showing all coding agents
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

# Get theme colors (use "default" if not set)
THEME_BG=$(tmux_get "@pi_hud_bg" "default")
THEME_FG=$(tmux_get "@pi_hud_fg" "default")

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
  tmpdir=$(mktemp -d -t orbler-XXXXXX)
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

  # Build popup command properly
  if [ "$THEME_BG" != "default" ] && [ "$THEME_FG" != "default" ]; then
    tmux display-popup -E -w 80% -h "${popup_height}" -T "Pi Agent HUD" -b "$THEME_BG" -f "$THEME_FG" "$tmp_script"
  else
    tmux display-popup -E -w 80% -h "${popup_height}" -T "Pi Agent HUD" "$tmp_script"
  fi
}

# Attention mode
open_attention() {
  local header="Agents Needing Attention — Enter to jump"
  local lines
  lines=$("$CURRENT_DIR/pi_hud.sh" fzf 2>/dev/null | grep -E '(idle|error)' || true)

  if [ -z "$lines" ]; then
    tmux display-message "No agents need attention"
    return 0
  fi

  local popup_height
  popup_height=$(tmux_get "@pi_hud_height" "8")
  [ "$popup_height" -gt 15 ] && popup_height=15
  [ "$popup_height" -lt 3 ] && popup_height=3

  local tmpdir
  tmpdir=$(mktemp -d -t orbler-XXXXXX)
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

  # Build popup command properly
  if [ "$THEME_BG" != "default" ] && [ "$THEME_FG" != "default" ]; then
    tmux display-popup -E -w 80% -h "${popup_height}" -T "Attention Needed" -b "$THEME_BG" -f "$THEME_FG" "$tmp_script"
  else
    tmux display-popup -E -w 80% -h "${popup_height}" -T "Attention Needed" "$tmp_script"
  fi
}

case "$MODE" in
  attention)
    open_attention
    ;;
  *)
    if has_fzf; then
      open_popup_fzf
    else
      "$CURRENT_DIR/pi_hud_menu.sh" menu
    fi
    ;;
esac
