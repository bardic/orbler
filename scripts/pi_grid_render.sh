#!/usr/bin/env bash
#
# pi_grid_render.sh — render a live-refreshing grid of tmux pane snapshots
#
# Usage: pi_grid_render.sh <pane-list-file>
#   pane-list-file: one pane_id per line
#
# Runs inside a tmux popup (see pi_grid_popup.sh). Tiles a text snapshot of
# each pane into a grid, refreshing roughly once a second, until 'q' is
# pressed. This is a read-only, capture-based preview — not a live PTY —
# so colors are dropped in favor of reliable, ANSI-safe width padding.
#

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"
load_orb_symbols

# Smallest readable cell, and how often the grid redraws
MIN_CELL_COLS=10
MIN_CELL_LINES=4
REFRESH_SEC=1

PANE_LIST_FILE="${1:-}"
STATE_FILE="$(orbler_runtime_dir || echo /nonexistent)/$ORBLER_STATES_FILE"
if [ -z "$PANE_LIST_FILE" ] || [ ! -f "$PANE_LIST_FILE" ]; then
  echo "No pane list given"
  sleep 2
  exit 0
fi

PANES=()
while read -r p; do
  [ -z "$p" ] && continue
  PANES+=("$p")
done < "$PANE_LIST_FILE"

N=${#PANES[@]}
if [ "$N" -eq 0 ]; then
  echo "No agents found"
  sleep 2
  exit 0
fi

# Pick cols/rows that best fit the popup's actual dimensions, instead of
# a fixed ceil(sqrt(N)) — a wide-but-short popup and a narrow-but-tall one
# shouldn't get the same grid shape for the same N panes.
#
# Score is min(cell_w, cell_h * 2), not raw cell_w * cell_h — a terminal
# character cell is roughly twice as tall as it is wide in real pixels,
# so plain area-maximizing tends to pick absurdly shaped cells (e.g. 8
# panes crammed into one 23-column-wide row, "because" the total char
# count is technically highest). Scaling height by 2 before taking the
# min rewards proportioned cells instead of long thin slivers.
compute_grid_dims() {
  local n="$1" w="$2" h="$3"
  local best_cols=1 best_rows="$n" best_score=-1
  local c r cw ch score
  for ((c = 1; c <= n; c++)); do
    r=$(((n + c - 1) / c))
    # -1 char per column gap for the "│" divider, -1 line per row gap for
    # the "─" divider between row bands
    cw=$(((w - (c - 1)) / c))
    ch=$(((h - (r - 1)) / r))
    [ "$cw" -lt 1 ] && continue
    [ "$ch" -lt 1 ] && continue
    score=$((cw < ch * 2 ? cw : ch * 2))
    if [ "$score" -gt "$best_score" ]; then
      best_score=$score
      best_cols=$c
      best_rows=$r
    fi
  done
  echo "$best_cols $best_rows"
}

# Build a horizontal divider row matching the grid's column widths, with a
# "┼" wherever it crosses a vertical "│" column divider.
build_hdivider() {
  local cell_w="$1" cols="$2"
  local seg="" i out=""
  for ((i = 0; i < cell_w; i++)); do seg+="─"; done
  for ((i = 0; i < cols; i++)); do
    [ "$i" -gt 0 ] && out+="┼"
    out+="$seg"
  done
  echo "$out"
}

render_once() {
  local term_cols term_lines
  # NOT `tput cols`/`tput lines` — those query the terminal via their own
  # stdout, which command substitution replaces with a pipe, so inside
  # $(...) they can't see the real terminal and silently fall back to a
  # default (80x24). `stty size` reads via stdin instead, which is left
  # untouched, so it reports the real size even when captured this way.
  read -r term_lines term_cols < <(stty size 2>/dev/null || echo "24 80")

  local cols rows
  read -r cols rows <<< "$(compute_grid_dims "$N" "$term_cols" "$term_lines")"

  local cell_w=$(((term_cols - (cols - 1)) / cols))
  local cell_h=$(((term_lines - (rows - 1)) / rows))
  [ "$cell_w" -lt "$MIN_CELL_COLS" ] && cell_w=$MIN_CELL_COLS
  [ "$cell_h" -lt "$MIN_CELL_LINES" ] && cell_h=$MIN_CELL_LINES

  local tmp
  tmp=$(mktemp -d -t orbler-grid-cells-XXXXXX)

  local i=0 pane_id
  for pane_id in "${PANES[@]}"; do
    local info state symbol label cellfile
    info=$(tmux display-message -p -t "$pane_id" '#{session_name}:#{window_index}.#{pane_index} #{pane_current_command}' 2>/dev/null || echo "$pane_id")
    state=$(grep "^${pane_id}:" "$STATE_FILE" 2>/dev/null | cut -d: -f2- || echo "none")
    [ -z "$state" ] && state="none"
    symbol=$(get_symbol "$state")
    label="${symbol} ${info}"

    cellfile="$tmp/cell_$i"
    # One python call per cell (not per line) — batches the display-width
    # padding and chrome-stripping cheaply instead of forking per line.
    # Full capture (no pre-tail here) so the chrome-stripper can see the
    # true bottom of the pane before deciding what "last N lines" means.
    { printf '%s\n' "$label"; tmux capture-pane -p -t "$pane_id" 2>/dev/null; } \
      | python3 "$CURRENT_DIR/pi_grid_fit.py" "$cell_w" "$cell_h" > "$cellfile"

    i=$((i + 1))
  done

  local hdivider
  hdivider=$(build_hdivider "$cell_w" "$cols")

  clear
  local r c idx files
  idx=0
  for ((r = 0; r < rows; r++)); do
    [ "$r" -gt 0 ] && echo "$hdivider"
    files=()
    for ((c = 0; c < cols; c++)); do
      if [ "$idx" -lt "$N" ]; then
        files+=("$tmp/cell_$idx")
      fi
      idx=$((idx + 1))
    done
    if [ "${#files[@]}" -gt 0 ]; then
      paste -d '│' "${files[@]}"
    fi
  done

  rm -rf "$tmp"
}

while true; do
  render_once
  if read -r -t "$REFRESH_SEC" -n 1 key; then
    [ "$key" = "q" ] && break
  fi
done
