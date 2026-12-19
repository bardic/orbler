#!/usr/bin/env bash
#
# pi_sidebar.sh — narrow, always-updating agent summary for a dedicated
# full-height pane (toggled with prefix + S, see pi_sidebar_toggle.sh).
#
# One block per agent, most urgent first:
#   🔵 claude +2 subagents
#     main:1.0
#     ~/src/orbler
#
# A check is ONE tmux call: it reads the pane options the watcher already
# maintains (@pi_state, @pi_state_symbol, @pi_agent, @pi_detail), and only
# re-renders when they change. Updates are line-diffed and wrapped in a
# synchronized update (DECSET 2026), so unchanged rows never flicker.
# Checks every @pi_sidebar_interval seconds (default 2), redraws immediately
# on resize.
#
# Usage: pi_sidebar.sh [interval]
#

set -uo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

INTERVAL="${1:-}"
LAST_DATA=""
FORCE=1
PREV_LINES=()

# Print at most <cols> characters of <text>, ellipsized when cut.
fit() {
  local text="$1" cols="$2"
  [ "$cols" -le 0 ] && return 0
  if [ "${#text}" -le "$cols" ]; then
    printf '%s' "$text"
  elif [ "$cols" -eq 1 ]; then
    printf '…'
  else
    printf '%s…' "${text:0:$((cols - 1))}"
  fi
}

# Like fit, but keeps the END of <text>: a path's tail says more than its root.
fit_tail() {
  local text="$1" cols="$2" keep
  [ "$cols" -le 0 ] && return 0
  if [ "${#text}" -le "$cols" ]; then
    printf '%s' "$text"
    return 0
  fi
  [ "$cols" -eq 1 ] && { printf '…'; return 0; }
  keep=$((cols - 1))
  printf '…%s' "${text: -$keep}"
}

# One frame. Returns 1 when tmux is gone (the pane should close).
draw() {
  local cols rows data sorted clear=0 out seg plain
  local -a new_lines=()
  local i line

  cols=$(tput cols 2>/dev/null || echo 80)
  rows=$(tput lines 2>/dev/null || echo 24)

  # Unit separator, not a tab: a tab is IFS whitespace, so the empty fields
  # of a pane without @pi_state would collapse and shift every other field.
  if ! data=$(tmux list-panes -a -F $'#{@pi_state}\037#{@pi_state_symbol}\037#{@pi_agent}\037#{@pi_detail}\037#{pane_current_path}\037#{@pi_subagents}' 2>/dev/null); then
    return 1
  fi
  # Nothing changed since the last check (and no resize): leave the screen.
  if [ "$data" = "$LAST_DATA" ] && [ "$FORCE" = "0" ]; then
    return 0
  fi
  LAST_DATA="$data"
  if [ "$FORCE" = "1" ]; then
    # A resize reflowed the old content: repaint from scratch.
    clear=1
    PREV_LINES=()
    FORCE=0
  fi

  # Most urgent first, stable within a state (like the HUD).
  sorted=$(
    while IFS=$'\037' read -r state symbol agent detail cwd subagents; do
      # orbler.tmux leaves a global @pi_state fallback ("none"): it is not
      # an agent pane.
      case "$state" in ''|none) continue ;; esac
      printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\n' \
        "$(urgency_score "$state")" "$state" "$symbol" "$agent" "$detail" "$cwd" "$subagents"
    done <<< "$data" | sort -s -t$'\037' -k1,1nr | cut -d$'\037' -f2-
  )

  if [ -z "$sorted" ]; then
    new_lines=("no agents")
  else
    while IFS=$'\037' read -r state symbol agent detail cwd subagents; do
      [ -z "$state" ] && continue
      # Sub-minute ages change on every watcher cycle; round them so only
      # the minute mark causes a repaint.
      case "$detail" in *"s ago") detail="<1m ago" ;; esac

      # cols - 1: the leading orb emoji is two columns but one character.
      plain="${symbol:-$(get_symbol "$state")} $agent${detail:+ $detail}"
      printf -v seg '\033[1m%s\033[0m' "$(fit "$plain" "$((cols - 1))")"
      new_lines+=("$seg")
      if [ -n "$cwd" ]; then
        printf -v seg '\033[2m  %s\033[0m' "$(fit_tail "${cwd/#"$HOME"/"~"}" "$((cols - 2))")"
        new_lines+=("$seg")
      fi
      if [ -n "$subagents" ]; then
        local -a subs=()
        local sub conn si subs_text
        subs_text=$(printf '%s' "$subagents" | tr '\036' '\n')
        while IFS= read -r sub; do
          [ -n "$sub" ] && subs+=("$sub")
        done <<< "$subs_text"
        for (( si = 0; si < ${#subs[@]}; si++ )); do
          conn="├"
          [ "$si" -eq "$(( ${#subs[@]} - 1 ))" ] && conn="└"
          printf -v seg '\033[2m  %s %s\033[0m' "$conn" "$(fit "${subs[$si]}" "$((cols - 4))")"
          new_lines+=("$seg")
        done
      fi
      new_lines+=("")
    done <<< "$sorted"
  fi

  # Paint only the rows that changed, ending each with erase-to-end-of-line
  # (no width math needed), and let the terminal apply the batch atomically.
  # Rows past the pane height are never written: that would scroll it.
  out=""
  [ "$clear" = "1" ] && out+=$'\033[2J'
  for (( i = 0; i < ${#new_lines[@]} && i < rows; i++ )); do
    line="${new_lines[$i]}"
    [ "${PREV_LINES[$i]:-}" = "$line" ] && continue
    printf -v seg '\033[%d;1H%s\033[K' "$((i + 1))" "$line"
    out+=$seg
  done
  for (( i = ${#new_lines[@]}; i < ${#PREV_LINES[@]} && i < rows; i++ )); do
    printf -v seg '\033[%d;1H\033[K' "$((i + 1))"
    out+=$seg
  done
  [ -n "$out" ] && printf '\033[?2026h%s\033[?2026l' "$out"

  PREV_LINES=("${new_lines[@]}")
}

main() {
  if [ -z "$INTERVAL" ]; then
    INTERVAL=$(tmux_get @pi_sidebar_interval "$ORBLER_DEFAULT_SIDEBAR_INTERVAL")
  fi
  case "$INTERVAL" in
    ''|*[!0-9]*|0) INTERVAL="$ORBLER_DEFAULT_SIDEBAR_INTERVAL" ;;
  esac

  load_orb_symbols

  if [ -t 1 ]; then
    tput smcup 2>/dev/null || true   # alternate screen: clean on close
    tput civis 2>/dev/null || true   # hide the cursor
    trap 'tput cnorm 2>/dev/null; tput rmcup 2>/dev/null' EXIT
    trap 'exit 0' INT TERM
    # A resize forces a redraw and interrupts the sleep that follows.
    trap 'FORCE=1' WINCH
  fi

  while :; do
    draw || exit 0
    sleep "$INTERVAL" || true
  done
}

main "$@"
