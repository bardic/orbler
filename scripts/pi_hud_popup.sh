#!/usr/bin/env bash
#
# pi_hud_popup.sh — open the HUD: an fzf popup listing every coding agent,
# or a tmux menu (pi_hud_menu.sh) in menu mode or without fzf.
#
# Usage: pi_hud_popup.sh [popup|menu] [client]
#   client: #{client_name} from the key binding. Without it tmux guesses
#           the client from a background shell — wrong as soon as more than
#           one client is attached.
#

set -euo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"
MODE="${1:-$ORBLER_DEFAULT_HUD_MODE}"
CLIENT="${2:-}"

HUD_WIDTH="80%"
# Lines around the rows: fzf prompt + info + header (3) + popup border (2)
HUD_CHROME_LINES=5
# auto height: at most 1/HUD_MAX_SCREEN_FRACTION of the client, never below
# HUD_MIN_HEIGHT (chrome + one row)
HUD_MAX_SCREEN_FRACTION=3
HUD_MIN_HEIGHT=6
FALLBACK_CLIENT_HEIGHT=24
HUD_HEADER="Agents — most urgent first · ↑/↓ navigate · Enter jump · Esc close"

if [ "$MODE" = "menu" ] || ! has_cmd fzf; then
  exec "$CURRENT_DIR/pi_hud_menu.sh" "$CLIENT"
fi

lines=$("$CURRENT_DIR/pi_hud.sh" fzf 2>/dev/null || true)
if [ -z "$lines" ]; then
  tmux display-message ${CLIENT:+-c "$CLIENT"} "No agents found"
  exit 0
fi

# Fit the rows; cap at @pi_hud_height if numeric, else a fraction of the
# client's height.
count=$(grep -c '^' <<< "$lines")
height=$((count + HUD_CHROME_LINES))
max_height=$(tmux_get @pi_hud_height "$ORBLER_DEFAULT_HUD_HEIGHT")
if ! [[ "$max_height" =~ ^[0-9]+$ ]]; then
  client_height=$(tmux display-message ${CLIENT:+-c "$CLIENT"} -p '#{client_height}' 2>/dev/null || true)
  [[ "$client_height" =~ ^[0-9]+$ ]] || client_height=$FALLBACK_CLIENT_HEIGHT
  max_height=$((client_height / HUD_MAX_SCREEN_FRACTION))
fi
[ "$max_height" -lt "$HUD_MIN_HEIGHT" ] && max_height=$HUD_MIN_HEIGHT
[ "$height" -gt "$max_height" ] && height=$max_height

tmpdir=$(mktemp -d -t orbler-hud-XXXXXX)
echo "$lines" > "$tmpdir/agents"

# A generated runner (no sed -i templating: GNU and BSD sed disagree on
# -i, which once silently broke the popup on macOS). Field 1 is the pane id
# to jump to; only field 2 is shown.
# shellcheck disable=SC2016  # $selected must expand in the generated script
{
  printf '#!/bin/bash\n'
  printf 'selected=$(fzf --header=%q --height=100%% --reverse --no-sort --delimiter=%q --with-nth=2 < %q 2>/dev/null | cut -f1)\n' \
    "$HUD_HEADER" $'\t' "$tmpdir/agents"
  printf '[ -n "$selected" ] && tmux switch-client %s -t "$selected"\n' \
    "${CLIENT:+-c $(printf '%q' "$CLIENT")}"
  printf 'rm -rf %q\n' "$tmpdir"
} > "$tmpdir/run"
chmod +x "$tmpdir/run"

# tmux's popup-style / popup-border-style apply by default; @pi_hud_style /
# @pi_hud_border_style override them for the HUD. Legacy @pi_hud_bg /
# @pi_hud_fg are folded into a style string.
IFS='|' read -r style border legacy_bg legacy_fg < <(
  tmux display-message -p '#{@pi_hud_style}|#{@pi_hud_border_style}|#{@pi_hud_bg}|#{@pi_hud_fg}' 2>/dev/null || true
)
if [ -z "$style" ]; then
  [ -n "$legacy_bg" ] && style="bg=$legacy_bg"
  [ -n "$legacy_fg" ] && style="${style:+$style,}fg=$legacy_fg"
fi

tmux display-popup ${CLIENT:+-c "$CLIENT"} ${style:+-s "$style"} ${border:+-S "$border"} \
  -E -w "$HUD_WIDTH" -h "$height" -T "Orbler" "$tmpdir/run"
