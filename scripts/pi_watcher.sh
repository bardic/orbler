#!/usr/bin/env bash
#
# pi_watcher.sh — background daemon (one per tmux server) that polls agent
# panes and, on every cycle:
#   - stores each pane's state as pane options (@pi_state, @pi_state_symbol)
#   - updates the status-bar orbs (@pi_orbs)
#   - tints window tabs (@pi_window_bg — see update_window_colors)
#   - notifies when an agent finishes
#
# Started by orbler.tmux, respawned by pi_poll.sh if it dies. Exits when
# another watcher takes over the pid file or the tmux server goes away.
#

set -uo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$CURRENT_DIR/lib.sh"

# Between full scans only panes already known to run an agent are
# re-checked; a full scan picks up new agent panes. Kept small: a new agent
# is invisible for up to FULL_SCAN_EVERY x interval seconds.
FULL_SCAN_EVERY=2
# Minimum gap between two notifications for the same pane
NOTIFY_COOLDOWN_SEC=30
# Consecutive cycles without a reachable tmux server before giving up
SERVER_GONE_LIMIT=30

RUNTIME_DIR=$(orbler_runtime_dir) || exit 0
PID_FILE="$RUNTIME_DIR/$ORBLER_PID_FILE"
# pane:state lines, read by the grid popup (pi_grid_render.sh)
STATES_FILE="$RUNTIME_DIR/$ORBLER_STATES_FILE"

watcher_alive "$RUNTIME_DIR" && exit 0
echo $$ > "$PID_FILE"
cleanup() {
  # Only remove the pid file if it's still ours
  [ "$(cat "$PID_FILE" 2>/dev/null)" = "$$" ] && rm -f "$PID_FILE"
  exit 0
}
trap cleanup EXIT INT TERM
: > "$STATES_FILE"

INTERVAL=$(tmux_get @pi_state_interval "$ORBLER_DEFAULT_INTERVAL")

declare -A PANE_STATE=()     # pane_id → state, agent panes only
declare -A LAST_NOTIFIED=()  # pane_id → epoch seconds
declare -A STATE_SYMBOL=()   # state → @pi_state_symbol_<state>
declare -A WINDOW_BG=()      # state → @pi_window_bg_<state>
declare -A UNSEEN=()         # pane_id → 1, this cycle's snapshot
WINDOW_BG_MODE="$ORBLER_DEFAULT_WINDOW_BG_MODE"
ORBS_MAX="$ORBLER_DEFAULT_ORBS_MAX"
NOTIFY_ENABLED="$ORBLER_DEFAULT_NOTIFY"
NOTIFY_CMD="$ORBLER_DEFAULT_NOTIFY_CMD"
LAST_ORBS=$'\x01'            # sentinel: always write on the first cycle

# Re-read user settings every cycle (one tmux call) so changes apply live.
# notify_cmd is last: read gives it the rest of the line.
load_config() {
  local s_th s_wo s_id s_er s_bg b_er b_id b_bg mode max notify cmd
  IFS='|' read -r s_th s_wo s_id s_er s_bg b_er b_id b_bg mode max notify cmd < <(
    tmux display-message -p '#{@pi_state_symbol_thinking}|#{@pi_state_symbol_working}|#{@pi_state_symbol_idle}|#{@pi_state_symbol_error}|#{@pi_state_symbol_background}|#{@pi_window_bg_error}|#{@pi_window_bg_idle}|#{@pi_window_bg_background}|#{@pi_window_bg_mode}|#{@pi_orbs_max}|#{@pi_notify}|#{@pi_notify_cmd}' 2>/dev/null
  )
  STATE_SYMBOL=([thinking]="$s_th" [working]="$s_wo" [idle]="$s_id" [error]="$s_er" [background]="$s_bg")
  WINDOW_BG=([error]="$b_er" [idle]="$b_id" [background]="$b_bg")
  WINDOW_BG_MODE="${mode:-$ORBLER_DEFAULT_WINDOW_BG_MODE}"
  ORBS_MAX="${max:-$ORBLER_DEFAULT_ORBS_MAX}"
  NOTIFY_ENABLED="${notify:-$ORBLER_DEFAULT_NOTIFY}"
  NOTIFY_CMD="${cmd:-$ORBLER_DEFAULT_NOTIFY_CMD}"
  load_orb_symbols
}

# Send a desktop notification for a pane.
#
# Window/session names are controlled by whatever runs in the pane (escape
# sequences can rename windows), so they are only ever passed as separate
# argv entries — never spliced into code.
send_notification() {
  local pane_id="$1"
  local window_info
  window_info=$(tmux display-message -p -t "$pane_id" '#{window_name} (#{session_name})' 2>/dev/null || echo "tmux")

  local title="Agent ready — $window_info"
  local body="The agent has finished and is waiting for input."

  # User command; may carry its own args ("notify-send -u low")
  local -a notify_cmd
  read -r -a notify_cmd <<< "$NOTIFY_CMD"
  if [ "${#notify_cmd[@]}" -gt 0 ] && command -v "${notify_cmd[0]}" >/dev/null 2>&1; then
    if [ "$(basename "${notify_cmd[0]}")" = "notify-send" ]; then
      "${notify_cmd[@]}" -a orbler "$title" "$body" 2>/dev/null && return 0
    else
      "${notify_cmd[@]}" "$title" "$body" 2>/dev/null && return 0
    fi
  fi

  # macOS — strings go in as argv, not AppleScript source
  if command -v osascript >/dev/null 2>&1; then
    osascript \
      -e 'on run argv' \
      -e 'display notification (item 2 of argv) with title (item 1 of argv)' \
      -e 'end run' \
      "$title" "$body" 2>/dev/null && return 0
  fi

  # User hook from the environment: gets window info and pane id as args
  if [ -n "${TMUX_AGENT_HUD_NOTIFY_HOOK:-}" ]; then
    bash -c "$TMUX_AGENT_HUD_NOTIFY_HOOK \"\$@\"" orbler-notify \
      "$window_info" "$pane_id" 2>/dev/null && return 0
  fi

  if command -v mail >/dev/null 2>&1 && [ -n "${NOTIFY_EMAIL:-}" ]; then
    echo "$body" | mail -s "$title" "$NOTIFY_EMAIL" 2>/dev/null && return 0
  fi

  logger -t orbler -- "$title — $body" 2>/dev/null || true
}

# An agent went from busy to finished.
on_finished() {
  local pane_id="$1" state="$2"

  # Nobody looking at it: mark unseen so its window tab stays tinted until
  # the pane gets focus (pi_poll.sh clears the mark).
  if [ "$(tmux display-message -p -t "$pane_id" '#{&&:#{pane_active},#{&&:#{window_active},#{session_attached}}}' 2>/dev/null)" != "1" ]; then
    tmux set-option -pq -t "$pane_id" @pi_unseen 1 2>/dev/null || true
    UNSEEN[$pane_id]=1
  fi

  # Notify only for "waiting on you" — not background work still running
  case "$NOTIFY_ENABLED" in 1|true|on) ;; *) return 0 ;; esac
  [ "$state" = "idle" ] || return 0
  local now
  now=$(date +%s)
  [ $((now - ${LAST_NOTIFIED[$pane_id]:-0})) -ge "$NOTIFY_COOLDOWN_SEC" ] || return 0
  LAST_NOTIFIED[$pane_id]="$now"
  send_notification "$pane_id"
}

# Status-bar orbs: one symbol per agent pane, most urgent first, at most
# ORBS_MAX, then "+" if there are more.
update_orbs() {
  local lines="" pane state orbs
  for pane in "${!PANE_STATE[@]}"; do
    state="${PANE_STATE[$pane]}"
    lines+="$(urgency_score "$state")"$'\t'"$(get_symbol "$state")"$'\n'
  done
  orbs=$(printf '%s' "$lines" | sort -s -t$'\t' -k1,1nr | head -n "$ORBS_MAX" | cut -f2 | tr -d '\n')
  [ "${#PANE_STATE[@]}" -gt "$ORBS_MAX" ] && orbs+="+"

  [ "$orbs" = "$LAST_ORBS" ] && return 0
  tmux set-option -gq @pi_orbs "$orbs" 2>/dev/null || true
  LAST_ORBS="$orbs"
}

# Tint each window's tab by its most urgent pane, so a window whose agent
# finished, errored or left background work running stands out.
#
# Sets the window option @pi_window_bg to @pi_window_bg_<state>, and
# UNSETS it otherwise, so window-status-format can fall back to the theme
# with #{?@pi_window_bg,…,…}. @pi_window_bg_mode picks which panes count:
#   unseen (default) — only panes that finished while you weren't looking
#                      (@pi_unseen; cleared when the pane gets focus)
#   always           — any pane that is idle/error/background
#   off              — none (clears existing tints)
#
# Input: this cycle's snapshot lines "pane window unseen current_bg".
update_window_colors() {
  local -A best_score=() best_state=() current_bg=()
  local pane wid unseen cur state score
  while read -r pane wid unseen cur; do
    [ -z "$wid" ] && continue
    [ "$cur" = "-" ] && cur=""
    current_bg[$wid]="$cur"
    state="${PANE_STATE[$pane]:-none}"
    case "$WINDOW_BG_MODE" in
      off) state="none" ;;
      always) ;;
      *) [ "${UNSEEN[$pane]:-$unseen}" = "1" ] || state="none" ;;
    esac
    score=$(urgency_score "$state")
    if [ "$score" -gt "${best_score[$wid]:-0}" ]; then
      best_score[$wid]="$score"
      best_state[$wid]="$state"
    fi
  done <<< "$1"

  # One batched tmux call for every window that changed
  local cmds=() want
  for wid in "${!current_bg[@]}"; do
    want="${WINDOW_BG[${best_state[$wid]:-none}]:-}"
    [ "$want" = "${current_bg[$wid]}" ] && continue
    [ "${#cmds[@]}" -gt 0 ] && cmds+=(';')
    if [ -n "$want" ]; then
      cmds+=(set-option -wq -t "$wid" @pi_window_bg "$want")
    else
      cmds+=(set-option -wqu -t "$wid" @pi_window_bg)
    fi
  done
  [ "${#cmds[@]}" -gt 0 ] && tmux "${cmds[@]}" 2>/dev/null
  return 0
}

# One poll of the panes in $1 (snapshot lines). Full scan = every pane;
# otherwise only panes already known to run an agent.
poll() {
  local snapshot="$1" full="$2"
  local -A next=()
  local pane _wid unseen _bg state prev
  UNSEEN=()
  while read -r pane _wid unseen _bg; do
    [ -z "$pane" ] && continue
    [ "$unseen" = "1" ] && UNSEEN[$pane]=1
    [ "$full" = "1" ] || [ -n "${PANE_STATE[$pane]:-}" ] || continue

    state=$("$CURRENT_DIR/pi_state.sh" "$pane" 2>/dev/null || echo none)
    prev="${PANE_STATE[$pane]:-none}"
    if [ "$state" != "$prev" ]; then
      set_pane_state "$pane" "$state" "${STATE_SYMBOL[$state]:-}"
      is_busy "$prev" && is_finished "$state" && on_finished "$pane" "$state"
    fi
    [ "$state" != "none" ] && next[$pane]="$state"
  done <<< "$snapshot"

  PANE_STATE=()
  for pane in "${!next[@]}"; do PANE_STATE[$pane]="${next[$pane]}"; done
}

write_states_file() {
  local pane
  for pane in "${!PANE_STATE[@]}"; do
    echo "$pane:${PANE_STATE[$pane]}"
  done > "$STATES_FILE.tmp" && mv "$STATES_FILE.tmp" "$STATES_FILE"
}

main() {
  local cycle=0 gone=0 snapshot full
  while true; do
    # Another watcher took over (or our pid file was removed)
    [ "$(cat "$PID_FILE" 2>/dev/null)" = "$$" ] || exit 0

    if ! snapshot=$(tmux list-panes -a -F '#{pane_id} #{window_id} #{?@pi_unseen,1,0} #{?@pi_window_bg,#{@pi_window_bg},-}' 2>/dev/null); then
      gone=$((gone + 1))
      [ "$gone" -ge "$SERVER_GONE_LIMIT" ] && exit 0
      sleep "$INTERVAL"
      continue
    fi
    gone=0

    load_config
    full=0
    if [ "${#PANE_STATE[@]}" -eq 0 ] || [ $((cycle % FULL_SCAN_EVERY)) -eq 0 ]; then
      full=1
    fi
    poll "$snapshot" "$full"
    write_states_file
    update_orbs
    update_window_colors "$snapshot"

    cycle=$((cycle + 1))
    sleep "$INTERVAL"
  done
}

main
