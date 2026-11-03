#!/usr/bin/env bash
#
# pi_watcher.sh — background daemon that watches pi states and sends notifications
#
# Watches tmux panes for pi processes, tracks state transitions, and notifies
# when a pane transitions from busy (thinking/working) to idle.
#

set -uo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$CURRENT_DIR/lib.sh"


# Interval between polls (seconds)
INTERVAL=$(tmux_get "@pi_state_interval" "2")
NOTIFY_ENABLED=$(tmux_get "@pi_notify" "1")
NOTIFY_CMD=$(tmux_get "@pi_notify_cmd" "notify-send")
NOTIFY_COOLDOWN_FILE="/tmp/orbler-notify-cooldown"

# Rate-limit notification per pane to avoid spam (min 30s between
# notifications to the same pane).
notification_allowed() {
  local pane_id="$1"
  [ -f "$NOTIFY_COOLDOWN_FILE" ] || { touch "$NOTIFY_COOLDOWN_FILE"; return 0; }
  local ts
  ts=$(grep "^${pane_id}:" "$NOTIFY_COOLDOWN_FILE" 2>/dev/null | cut -d: -f2 || echo "0")
  local now
  now=$(date +%s 2>/dev/null || echo "0")
  local diff=$((now - ts))
  if [ "$diff" -lt 30 ]; then
    return 1; # within cooldown
  fi
  echo "${pane_id}:${now}" >> "$NOTIFY_COOLDOWN_FILE"
  # Trim file to last 100 entries
  tail -n 100 "$NOTIFY_COOLDOWN_FILE" > "${NOTIFY_COOLDOWN_FILE}.tmp" 2>/dev/null || true
  mv "${NOTIFY_COOLDOWN_FILE}.tmp" "$NOTIFY_COOLDOWN_FILE" 2>/dev/null || true
  return 0
}

# PID file to prevent multiple watchers
PID_FILE="/tmp/orbler-watcher.pid"

# Check if already running
if [ -f "$PID_FILE" ]; then
  old_pid=$(cat "$PID_FILE" 2>/dev/null || echo "")
  if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
    # Already running, exit silently
    exit 0
  fi
fi

echo $$ > "$PID_FILE"

# Cleanup on exit
cleanup() {
  rm -f "$PID_FILE"
  exit 0
}
trap cleanup EXIT INT TERM

# State file persists last known states across invocations
STATE_FILE="/tmp/orbler-states"
touch "$STATE_FILE" 2>/dev/null || true

# Get all tmux pane IDs
get_all_panes() {
  tmux list-panes -a -F '#{pane_id}' 2>/dev/null || true
}

# Send desktop notification for a pane
send_notification() {
  local pane_id="$1"
  local window_info
  window_info=$(tmux display-message -p -t "$pane_id" '#{window_name} (#{session_name})' 2>/dev/null || echo "tmux")

  local title="Pi Ready — $window_info"
  local body="The agent has finished and is waiting for input."

  # Prefer NOTIFY_CMD (user-configured, default notify-send)
  if command -v "${NOTIFY_CMD%% *}" >/dev/null 2>&1; then
    if "$NOTIFY_CMD" -a "orbler" "$title" "$body" 2>/dev/null; then
      return 0
    fi
  fi

  # macOS native fallback
  if command -v osascript >/dev/null 2>&1; then
    osascript -e "display notification \"$body\" with title \"$title\"" 2>/dev/null && return 0
  fi

  # Custom webhook hook
  if [ -n "${TMUX_AGENT_HUD_NOTIFY_HOOK:-}" ]; then
    eval "$TMUX_AGENT_HUD_NOTIFY_HOOK \"$window_info\"" 2>/dev/null && return 0
  fi

  # Email fallback (if mailx is available)
  if command -v mail >/dev/null 2>&1 && [ -n "${NOTIFY_EMAIL:-}" ]; then
    echo "$body" | mail -s "$title" "$NOTIFY_EMAIL" 2>/dev/null && return 0
  fi

  # Last resort: stderr + syslog
  logger -t orbler "$title — $body" 2>/dev/null || true
}

# Build orb string from current states and update tmux variable
update_orbs_tmux() {
  local max
  max=$(tmux_get "@pi_orbs_max" "5")
  local orbs
  orbs=$("$CURRENT_DIR/pi_orbs.sh" "$max" cached 2>/dev/null || true)
  
  # Get current orbs value
  local current_orbs
  current_orbs=$(tmux show-option -gqv "@pi_orbs" 2>/dev/null || echo "")
  
  # Only update if changed to avoid status bar blinking
  if [ "$orbs" != "$current_orbs" ]; then
    if [ -n "$orbs" ]; then
      tmux set-option -g "@pi_orbs" "$orbs" 2>/dev/null || true
    else
      tmux set-option -g "@pi_orbs" "" 2>/dev/null || true
    fi
  fi
}

# Recolor each window's tab based on the most urgent agent state among its
# panes, so a window whose agent has completed (idle) or errored stands out
# in the tab bar even when it isn't the active window.
update_window_colors() {
  local windows
  windows=$(tmux list-windows -a -F '#{window_id}' 2>/dev/null || true)
  [ -z "$windows" ] && return

  local window_id
  while read -r window_id; do
    [ -z "$window_id" ] && continue

    local best="none" best_score=0 pane_id state score
    while read -r pane_id; do
      [ -z "$pane_id" ] && continue
      state=$(grep "^${pane_id}:" "$STATE_FILE" 2>/dev/null | cut -d: -f2- || true)
      [ -z "$state" ] && state="none"
      score=$(urgency_score "$state")
      if [ "$score" -gt "$best_score" ]; then
        best_score="$score"
        best="$state"
      fi
    done < <(tmux list-panes -t "$window_id" -F '#{pane_id}' 2>/dev/null)

    local bg current_bg
    bg=$(window_bg_color "$best")
    current_bg=$(tmux show-options -wqv -t "$window_id" "@pi_window_bg" 2>/dev/null || echo "")

    if [ "$bg" != "$current_bg" ]; then
      tmux set-option -w -t "$window_id" "@pi_window_bg" "$bg" 2>/dev/null || true
    fi
  done <<< "$windows"
}

# Main monitoring loop
main_loop() {
  # Full scan every N cycles to discover new panes. Kept small: a new
  # agent pane is otherwise invisible for up to N x INTERVAL seconds
  # after it's created.
  local scan_counter=0
  local full_scan_interval=2

  local watched_panes=""

  local tmux_fail_count=0

  while true; do
    # Check if we are still the active watcher (PID file matches our PID)
    if [ -f "$PID_FILE" ]; then
      local current_pid
      current_pid=$(cat "$PID_FILE" 2>/dev/null || echo "")
      if [ "$current_pid" != "$$" ]; then
        exit 0
      fi
    else
      exit 0
    fi

    # Check if tmux server is still alive
    if ! tmux has-session 2>/dev/null; then
      tmux_fail_count=$((tmux_fail_count + 1))
      if [ "$tmux_fail_count" -ge 30 ]; then
        exit 0
      fi
      sleep "$INTERVAL"
      continue
    fi
    tmux_fail_count=0

    # Build list of panes to check this cycle
    local check_panes=""

    # Capture the full pane list ONCE per cycle — checking pane existence
    # used to fork `tmux list-panes -a | grep -q` per pane per cycle
    # (O(panes) forks every 2-5s for all of tmux lifetime).
    local all_panes
    all_panes=$(get_all_panes)

    if [ -z "$watched_panes" ] || [ "$scan_counter" -ge "$full_scan_interval" ]; then
      # Full scan: check all panes
      check_panes="$all_panes"
      watched_panes=""
      scan_counter=0
    else
      # Partial scan: only check previously known panes, filtered to
      # those still present in this cycle's snapshot (no per-pane
      # tmux/grep forks)
      check_panes=$(comm -12 <(echo "$watched_panes" | sort -u) <(echo "$all_panes" | sort -u) 2>/dev/null || echo "$watched_panes")
    fi

    local new_watched_panes=""
    local new_state_entries=""

    while read -r pane_id; do
      [ -z "$pane_id" ] && continue

      # Pane existence is already covered by the check_panes set built
      # from this cycle's single `tmux list-panes -a` snapshot — no
      # per-pane fork needed.

      local state
      state=$("$CURRENT_DIR/pi_state.sh" "$pane_id" 2>/dev/null || echo "none")

      if [ "$state" != "none" ]; then
        # This pane has pi running, add to watched list
        new_watched_panes="$new_watched_panes
$pane_id"

        # Check previous state
        local prev_state="none"
        if [ -f "$STATE_FILE" ]; then
          prev_state=$(grep "^${pane_id}:" "$STATE_FILE" 2>/dev/null | cut -d: -f2- || echo "none")
        fi

        # Detect transition from busy to idle
        if [ "$NOTIFY_ENABLED" = "1" ] || [ "$NOTIFY_ENABLED" = "true" ]; then
          if [ "$state" = "idle" ] && { [ "$prev_state" = "thinking" ] || [ "$prev_state" = "working" ]; }; then
            # Duplicate prevention + cooldown
            if notification_allowed "$pane_id"; then
              send_notification "$pane_id"
            fi
          fi
        fi

        # Accumulate state entry
        new_state_entries="$new_state_entries
${pane_id}:${state}"
      fi
    done <<< "$check_panes"

    # Update state file and watched list
    if [ -n "$new_state_entries" ]; then
      echo "$new_state_entries" | grep -v '^$' > "$STATE_FILE"
    else
      : > "$STATE_FILE"
    fi

    watched_panes=$(echo "$new_watched_panes" | grep -v '^$' || true)

    # Update the global tmux orb variable for real-time status bar
    update_orbs_tmux
    update_window_colors

    scan_counter=$((scan_counter + 1))

    sleep "$INTERVAL"
  done
}

main_loop
