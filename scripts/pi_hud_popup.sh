#!/usr/bin/env bash
#
# pi_hud_popup.sh — open a tmux popup HUD showing all coding agents
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"
MODE="${1:-popup}"
# Client that pressed the key (passed as #{client_name} by the binding).
# Without it, tmux guesses the client from a background shell — wrong as
# soon as more than one client is attached.
CLIENT="${2:-}"

HUD_WIDTH="80%"
# Lines around the rows: fzf prompt + info + header (3) + popup border (2)
HUD_CHROME_LINES=5
# auto height: at most 1/HUD_MAX_SCREEN_FRACTION of the client, never below
# HUD_MIN_HEIGHT (chrome + one row)
HUD_MAX_SCREEN_FRACTION=3
HUD_MIN_HEIGHT=6
FALLBACK_CLIENT_HEIGHT=24

has_fzf() {
  command -v fzf >/dev/null 2>&1
}

# Helper: create fzf popup with given data and title
create_fzf_popup() {
  local header="$1"
  local lines="$2"
  local title="$3"
  
  local count
  count=$(echo "$lines" | grep -c '^' || true)
  [ "$count" -lt 1 ] && count=1

  # Fit the rows; cap at @pi_hud_height if numeric, else a fraction of the
  # client's height.
  local popup_height max_height client_height
  popup_height=$((count + HUD_CHROME_LINES))
  max_height=$(tmux_get @pi_hud_height "$ORBLER_DEFAULT_HUD_HEIGHT")
  if ! [[ "$max_height" =~ ^[0-9]+$ ]]; then
    client_height=$(tmux display-message ${CLIENT:+-c "$CLIENT"} -p '#{client_height}' 2>/dev/null || true)
    [[ "$client_height" =~ ^[0-9]+$ ]] || client_height=$FALLBACK_CLIENT_HEIGHT
    max_height=$((client_height / HUD_MAX_SCREEN_FRACTION))
  fi
  [ "$max_height" -lt "$HUD_MIN_HEIGHT" ] && max_height=$HUD_MIN_HEIGHT
  [ "$popup_height" -gt "$max_height" ] && popup_height=$max_height
  
  local tmpdir
  tmpdir=$(mktemp -d -t orbler-XXXXXX)
  local tmp_data="$tmpdir/agents"
  local tmp_script="$tmpdir/run"
  
  echo "$lines" > "$tmp_data"

  # Interpolate variables directly instead of writing a placeholder
  # template and rewriting it with `sed -i` — GNU and BSD sed disagree on
  # -i's syntax, and the BSD form errors under `set -e`, which silently
  # killed the popup on macOS instead of opening it.
  # shellcheck disable=SC2016  # $selected must expand in the generated script
  {
    printf '#!/bin/bash\n'
    printf 'selected=$(fzf --header=%q --height=100%% --reverse --no-sort --delimiter=%q --with-nth=2 < %q 2>/dev/null | cut -f1)\n' \
      "$header" $'\t' "$tmp_data"
    printf '[ -n "$selected" ] && tmux switch-client %s -t "$selected"\n' \
      "$([ -n "$CLIENT" ] && printf -- '-c %q' "$CLIENT")"
    printf 'rm -rf %q\n' "$tmpdir"
  } > "$tmp_script"
  chmod +x "$tmp_script"
  
  # Styling: tmux's popup-style / popup-border-style apply by default;
  # @pi_hud_style / @pi_hud_border_style override them for the HUD only.
  # Legacy @pi_hud_bg/@pi_hud_fg are folded into a style string.
  local style border legacy_bg legacy_fg
  IFS='|' read -r style border legacy_bg legacy_fg < <(
    tmux display-message -p '#{@pi_hud_style}|#{@pi_hud_border_style}|#{@pi_hud_bg}|#{@pi_hud_fg}' 2>/dev/null || true
  )
  if [ -z "$style" ]; then
    [ -n "$legacy_bg" ] && style="bg=$legacy_bg"
    [ -n "$legacy_fg" ] && style="${style:+$style,}fg=$legacy_fg"
  fi

  tmux display-popup ${CLIENT:+-c "$CLIENT"} ${style:+-s "$style"} ${border:+-S "$border"} -E -w "$HUD_WIDTH" -h "$popup_height" -T "$title" "$tmp_script"
}

# Popup mode: use tmux display-popup with fzf
open_popup_fzf() {
  local header="Agents — most urgent first · ↑/↓ navigate · Enter jump · Esc close"
  local lines
  lines=$("$CURRENT_DIR/pi_hud.sh" fzf 2>/dev/null)
  
  if [ -z "$lines" ]; then
    tmux display-message ${CLIENT:+-c "$CLIENT"} "No agents found"
    return 0
  fi
  
  create_fzf_popup "$header" "$lines" "Orbler"
}

case "$MODE" in
  menu)
    "$CURRENT_DIR/pi_hud_menu.sh" menu "$CLIENT"
    ;;
  *)
    if has_fzf; then
      open_popup_fzf
    else
      "$CURRENT_DIR/pi_hud_menu.sh" menu "$CLIENT"
    fi
    ;;
esac
