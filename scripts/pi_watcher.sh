#!/usr/bin/env bash
#
# pi_watcher.sh — background daemon (one per tmux server) that polls agent
# panes and, on every cycle:
#   - stores each pane's state as pane options (@pi_state, @pi_state_symbol)
#     plus agent/detail (@pi_agent, @pi_detail)
#   - updates the status-bar orbs (@pi_orbs) and agent summary (@pi_agents)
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
# Snapshot field meaning "this window has no @pi_window_bg"
NO_WINDOW_BG="-"
# Compares unequal to any real value, so the first cycle always writes
SENTINEL=$'\x01'

# $1 if it is a positive integer, else $2 (a bad tmux option must not turn
# the poll loop into a busy spin or break head/arith below). 10# avoids
# bash reading "08" as an invalid octal number.
int_or() {
  case "${1:-}" in
    ''|*[!0-9]*) echo "$2" ;;
    *)
      local n=$((10#${1}))
      if [ "$n" -gt 0 ]; then echo "$n"; else echo "$2"; fi
      ;;
  esac
}

# Is a tmux-style boolean option on?
enabled() {
  case "${1:-}" in
    1|true|on|yes) return 0 ;;
  esac
  return 1
}

RUNTIME_DIR=$(orbler_runtime_dir) || exit 0
PID_FILE="$RUNTIME_DIR/$ORBLER_PID_FILE"
# pane:state lines, read by the grid view (pi_grid.py)
STATES_FILE="$RUNTIME_DIR/$ORBLER_STATES_FILE"

watcher_alive "$RUNTIME_DIR" && exit 0
echo $$ > "$PID_FILE"
cleanup() {
  # Only remove the pid file if it's still ours
  [ "$(cat "$PID_FILE" 2>/dev/null)" = "$$" ] && rm -f "$PID_FILE"
}
trap cleanup EXIT
trap 'exit 0' INT TERM

INTERVAL=$(int_or "$(tmux_get @pi_state_interval "$ORBLER_DEFAULT_INTERVAL")" "$ORBLER_DEFAULT_INTERVAL")

declare -A PANE_STATE=()      # pane_id → state, agent panes only
declare -A PANE_AGENT=()      # pane_id → agent name
declare -A PANE_DETAIL=()     # pane_id → HUD detail ("" when not computed)
declare -A PANE_SUBAGENTS=()  # pane_id → \x1e-joined running subagent records
declare -A PANE_TOKENS=()     # pane_id → token count
declare -A LAST_NOTIFIED=()   # pane_id → epoch seconds
declare -A STATE_SYMBOL=()   # state → @pi_state_symbol_<state>
declare -A WINDOW_BG=()      # state → @pi_window_bg_<state>
declare -A UNSEEN=()         # pane_id → 1, this cycle's snapshot
WINDOW_BG_MODE="$ORBLER_DEFAULT_WINDOW_BG_MODE"
ORBS_MAX="$ORBLER_DEFAULT_ORBS_MAX"
NOTIFY_ENABLED="$ORBLER_DEFAULT_NOTIFY"
NOTIFY_CMD="$ORBLER_DEFAULT_NOTIFY_CMD"
LAST_ORBS=$SENTINEL
LAST_AGENTS=$SENTINEL
LAST_STATES=$SENTINEL
# 0 until the first poll wrote every agent pane's meta: pane options survive a
# watcher restart, so the first cycle must refresh (and clear stale) them even
# when the new value equals the empty in-memory default.
PANE_META_INIT=0

# Re-read user settings every cycle (one tmux call) so changes apply live.
# notify_cmd is last: read gives it the rest of the line.
load_config() {
  local s_th s_wo s_id s_er s_bg b_er b_id b_bg mode max notify cmd interval
  IFS='|' read -r s_th s_wo s_id s_er s_bg b_er b_id b_bg mode max notify cmd interval < <(
    tmux display-message -p '#{@pi_state_symbol_thinking}|#{@pi_state_symbol_working}|#{@pi_state_symbol_idle}|#{@pi_state_symbol_error}|#{@pi_state_symbol_background}|#{@pi_window_bg_error}|#{@pi_window_bg_idle}|#{@pi_window_bg_background}|#{@pi_window_bg_mode}|#{@pi_orbs_max}|#{@pi_notify}|#{@pi_notify_cmd}|#{@pi_state_interval}' 2>/dev/null
  )
  STATE_SYMBOL=([thinking]="$s_th" [working]="$s_wo" [idle]="$s_id" [error]="$s_er" [background]="$s_bg")
  WINDOW_BG=([error]="$b_er" [idle]="$b_id" [background]="$b_bg")
  WINDOW_BG_MODE="${mode:-$ORBLER_DEFAULT_WINDOW_BG_MODE}"
  ORBS_MAX=$(int_or "$max" "$ORBLER_DEFAULT_ORBS_MAX")
  INTERVAL=$(int_or "$interval" "$ORBLER_DEFAULT_INTERVAL")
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
  if [ "${#notify_cmd[@]}" -gt 0 ] && has_cmd "${notify_cmd[0]}"; then
    if [ "$(basename "${notify_cmd[0]}")" = "notify-send" ]; then
      "${notify_cmd[@]}" -a orbler "$title" "$body" 2>/dev/null && return 0
    else
      "${notify_cmd[@]}" "$title" "$body" 2>/dev/null && return 0
    fi
  fi

  # macOS — strings go in as argv, not AppleScript source
  if has_cmd osascript; then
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

  if has_cmd mail && [ -n "${NOTIFY_EMAIL:-}" ]; then
    echo "$body" | mail -s "$title" "$NOTIFY_EMAIL" 2>/dev/null && return 0
  fi

  logger -t orbler -- "$title — $body" 2>/dev/null || true
}

# True if an attached client is looking at this pane right now.
pane_is_viewed() {
  local visible
  visible=$(tmux display-message -p -t "$1" \
    '#{&&:#{pane_active},#{&&:#{window_active},#{session_attached}}}' 2>/dev/null)
  [ "$visible" = "1" ]
}

# An agent went from busy to finished.
on_finished() {
  local pane_id="$1" state="$2"

  # Nobody looking at it: mark unseen so its window tab stays tinted until
  # the pane gets focus (pi_poll.sh clears the mark).
  if ! pane_is_viewed "$pane_id"; then
    tmux set-option -pq -t "$pane_id" @pi_unseen 1 2>/dev/null || true
    UNSEEN[$pane_id]=1
  fi

  # Notify only for "waiting on you" — not background work still running
  enabled "$NOTIFY_ENABLED" || return 0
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
  local pane state orbs
  orbs=$(for pane in "${!PANE_STATE[@]}"; do
    state="${PANE_STATE[$pane]}"
    printf '%s\t%s\n' "$(urgency_score "$state")" "$(get_symbol "$state")"
  done | sort -s -t$'\t' -k1,1nr | head -n "$ORBS_MAX" | cut -f2 | tr -d '\n')
  [ "${#PANE_STATE[@]}" -gt "$ORBS_MAX" ] && orbs+="+"

  [ "$orbs" = "$LAST_ORBS" ] && return 0
  tmux set-option -gq @pi_orbs "$orbs" 2>/dev/null || true
  LAST_ORBS="$orbs"
}

# Status-line summary: symbol, agent and detail per agent, most urgent
# first, at most ORBS_MAX then "+N". @pi_agents is the textual sibling of
# @pi_orbs, for a second status line or status-left/right.
update_agents() {
  local pane state summary count
  summary=$(for pane in "${!PANE_STATE[@]}"; do
    state="${PANE_STATE[$pane]}"
    printf '%s\t%s\t%s\t%s\n' \
      "$(urgency_score "$state")" "$(get_symbol "$state")" \
      "${PANE_AGENT[$pane]:-}" "${PANE_DETAIL[$pane]:-}"
  done | sort -s -t$'\t' -k1,1nr | head -n "$ORBS_MAX" \
    | awk -F'\t' '{ printf "%s%s %s", sep, $2, $3; if ($4 != "") printf " %s", $4; sep = " · " }')

  count=${#PANE_STATE[@]}
  [ "$count" -gt "$ORBS_MAX" ] && summary+=" · +$((count - ORBS_MAX))"

  [ "$summary" = "$LAST_AGENTS" ] && return 0
  tmux set-option -gq @pi_agents "$summary" 2>/dev/null || true
  LAST_AGENTS="$summary"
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
  while read -r pane wid unseen cur _; do
    [ -z "$wid" ] && continue
    [ "$cur" = "$NO_WINDOW_BG" ] && cur=""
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

# One poll of the panes in $1 (snapshot lines), $2 = full | incremental.
# Full scans every pane; incremental only panes already known to run an agent.
# All pane states are resolved in ONE pi_states.sh process (instead of one
# pi_state.sh process per pane); pane_pids come from the batched snapshot.
# pi_states.sh only emits panes that run an agent, so checked panes absent
# from its output transitioned to "none".
poll() {
  local snapshot="$1" mode="$2"
  local -A next=() next_agent=() next_detail=() next_sub=() next_tokens=() states=() agents=() details=() subs=() toks=()
  local pane _wid unseen _bg pane_pid state prev agent detail subagents tokens
  local -a check_panes=() check_pids=()
  UNSEEN=()
  while read -r pane _wid unseen _bg pane_pid; do
    [ -z "$pane" ] && continue
    [ "$unseen" = "1" ] && UNSEEN[$pane]=1
    [ "$mode" = "full" ] || [ -n "${PANE_STATE[$pane]:-}" ] || continue
    check_panes+=("$pane")
    check_pids+=("$pane:$pane_pid")
  done <<< "$snapshot"

  [ "${#check_panes[@]}" -eq 0 ] && return 0

  local pair
  for pair in "${check_pids[@]}"; do
    ORBLER_PANE_PIDS="${ORBLER_PANE_PIDS:+$ORBLER_PANE_PIDS }$pair"
  done

  while IFS=: read -r pane agent state detail subagents tokens; do
    [ -z "$pane" ] && continue
    states[$pane]="$state"
    agents[$pane]="$agent"
    details[$pane]="$detail"
    subs[$pane]="$subagents"
    toks[$pane]="$tokens"
  done < <(ORBLER_DETAIL=1 "$CURRENT_DIR/pi_states.sh" "${check_panes[@]}" 2>/dev/null || true)

  local pane
  for pane in "${check_panes[@]}"; do
    state="${states[$pane]:-none}"
    agent="${agents[$pane]:-}"
    detail="${details[$pane]:-}"
    subagents="${subs[$pane]:-}"
    tokens="${toks[$pane]:-}"
    prev="${PANE_STATE[$pane]:-none}"
    if [ "$state" != "$prev" ]; then
      set_pane_state "$pane" "$state" "${STATE_SYMBOL[$state]:-}"
      is_busy "$prev" && is_finished "$state" && on_finished "$pane" "$state"
    fi
    if [ "$PANE_META_INIT" -eq 0 ] \
      || [ "$agent" != "${PANE_AGENT[$pane]:-}" ] \
      || [ "$detail" != "${PANE_DETAIL[$pane]:-}" ] \
      || [ "$subagents" != "${PANE_SUBAGENTS[$pane]:-}" ] \
      || [ "$tokens" != "${PANE_TOKENS[$pane]:-}" ]; then
      set_pane_meta "$pane" "$agent" "$detail" "$subagents" "$tokens"
    fi
    if [ "$state" != "none" ]; then
      next[$pane]="$state"
      next_agent[$pane]="$agent"
      next_detail[$pane]="$detail"
      next_sub[$pane]="$subagents"
      next_tokens[$pane]="$tokens"
    fi
  done

  # Build the new set first (a pane can die mid-cycle), then swap it in.
  PANE_STATE=()
  PANE_AGENT=()
  PANE_DETAIL=()
  PANE_SUBAGENTS=()
  PANE_TOKENS=()
  for pane in "${!next[@]}"; do
    PANE_STATE[$pane]="${next[$pane]}"
    PANE_AGENT[$pane]="${next_agent[$pane]}"
    PANE_DETAIL[$pane]="${next_detail[$pane]}"
    PANE_SUBAGENTS[$pane]="${next_sub[$pane]}"
    PANE_TOKENS[$pane]="${next_tokens[$pane]}"
  done
  PANE_META_INIT=1
}

# Rewrite the grid's state file only when its content changed. Sorted so an
# arbitrary associative-array order can't look like a change.
write_states_file() {
  local pane content
  content=$(for pane in "${!PANE_STATE[@]}"; do
    echo "$pane:${PANE_STATE[$pane]}"
  done | sort)
  [ "$content" = "$LAST_STATES" ] && return 0
  if [ -n "$content" ]; then
    printf '%s\n' "$content" > "$STATES_FILE.tmp" && mv "$STATES_FILE.tmp" "$STATES_FILE"
  else
    : > "$STATES_FILE"
  fi
  LAST_STATES="$content"
}

main() {
  local cycle=0 gone=0 snapshot mode
  while true; do
    # Another watcher took over (or our pid file was removed)
    [ "$(cat "$PID_FILE" 2>/dev/null)" = "$$" ] || exit 0

    if ! snapshot=$(tmux list-panes -a -F "#{pane_id} #{window_id} #{?@pi_unseen,1,0} #{?@pi_window_bg,#{@pi_window_bg},$NO_WINDOW_BG} #{pane_pid}" 2>/dev/null); then
      gone=$((gone + 1))
      [ "$gone" -ge "$SERVER_GONE_LIMIT" ] && exit 0
      sleep "$INTERVAL"
      continue
    fi
    gone=0

    load_config
    mode=incremental
    if [ "${#PANE_STATE[@]}" -eq 0 ] || [ $((cycle % FULL_SCAN_EVERY)) -eq 0 ]; then
      mode=full
    fi
    poll "$snapshot" "$mode"
    write_states_file
    update_orbs
    update_agents
    update_window_colors "$snapshot"

    cycle=$((cycle + 1))
    sleep "$INTERVAL"
  done
}

main
