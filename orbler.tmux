#!/usr/bin/env bash
#
# orbler — show what your coding agents (pi, Claude Code, OpenCode, omp)
# are doing in the tmux status bar, with a HUD and a live grid to jump to
# whichever one needs you. Entry point: seeds defaults, hooks, keys and
# starts the watcher.
#
# Usage in ~/.tmux.conf:
#   run-shell '~/path/to/orbler/orbler.tmux'
#   set -g status-right '#{@pi_orbs} | %H:%M'
#   # or the active pane's own state:
#   set -g status-right '#{@pi_state_symbol} #{@pi_state} | %H:%M'
#

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$CURRENT_DIR/scripts/lib.sh"

# --- Defaults (values live in scripts/lib.sh) ---
# `set -o` only sets an option that isn't already set, so user values from
# ~/.tmux.conf win. Everything goes to the server in ONE tmux invocation.
tmux \
  set -goq @pi_state_interval "$ORBLER_DEFAULT_INTERVAL" \; \
  set -goq @pi_state_symbol_thinking "$ORBLER_DEFAULT_SYMBOL_THINKING" \; \
  set -goq @pi_state_symbol_working "$ORBLER_DEFAULT_SYMBOL_WORKING" \; \
  set -goq @pi_state_symbol_idle "$ORBLER_DEFAULT_SYMBOL_IDLE" \; \
  set -goq @pi_state_symbol_error "$ORBLER_DEFAULT_SYMBOL_ERROR" \; \
  set -goq @pi_state_symbol_background "$ORBLER_DEFAULT_SYMBOL_BACKGROUND" \; \
  set -goq @pi_state_symbol_none "" \; \
  set -goq @pi_notify "$ORBLER_DEFAULT_NOTIFY" \; \
  set -goq @pi_notify_cmd "$ORBLER_DEFAULT_NOTIFY_CMD" \; \
  set -goq @pi_hud_key "$ORBLER_DEFAULT_HUD_KEY" \; \
  set -goq @pi_grid_key "$ORBLER_DEFAULT_GRID_KEY" \; \
  set -goq @pi_sidebar_key "$ORBLER_DEFAULT_SIDEBAR_KEY" \; \
  set -goq @pi_sidebar_width "$ORBLER_DEFAULT_SIDEBAR_WIDTH" \; \
  set -goq @pi_sidebar_interval "$ORBLER_DEFAULT_SIDEBAR_INTERVAL" \; \
  set -goq @pi_sidebar_mode "$ORBLER_DEFAULT_SIDEBAR_MODE" \; \
  set -goq @pi_frame_key "$ORBLER_DEFAULT_FRAME_KEY" \; \
  set -goq @pi_frame_prefix "$ORBLER_DEFAULT_FRAME_PREFIX" \; \
  set -goq @pi_hud_mode "$ORBLER_DEFAULT_HUD_MODE" \; \
  set -goq @pi_hud_height "$ORBLER_DEFAULT_HUD_HEIGHT" \; \
  set -goq @pi_orbs_max "$ORBLER_DEFAULT_ORBS_MAX" \; \
  set -goq @pi_window_bg_mode "$ORBLER_DEFAULT_WINDOW_BG_MODE" \; \
  set -goq @pi_window_bg_error "$ORBLER_DEFAULT_WINDOW_BG_ERROR" \; \
  set -goq @pi_window_bg_idle "$ORBLER_DEFAULT_WINDOW_BG_IDLE" \; \
  set -goq @pi_window_bg_background "$ORBLER_DEFAULT_WINDOW_BG_BACKGROUND" \; \
  set -goq @omp_stale_after "$ORBLER_DEFAULT_OMP_STALE_AFTER" \; \
  set -goq @opencode_stale_after "$ORBLER_DEFAULT_OPENCODE_STALE_AFTER" \; \
  set -gq @pi_state_symbol "" \; \
  set -gq @pi_state none
# ^ Global fallbacks. The real values are PANE options (set -p) written by
#   the watcher and pi_poll.sh, so #{@pi_state} in a status line resolves to
#   the active pane of each client's current window.

IFS='|' read -r PI_HUD_KEY PI_GRID_KEY PI_HUD_MODE PI_SIDEBAR_KEY PI_FRAME_KEY < <(
  tmux display-message -p '#{@pi_hud_key}|#{@pi_grid_key}|#{@pi_hud_mode}|#{@pi_sidebar_key}|#{@pi_frame_key}'
)

# --- First-load install ---
# TPM never runs install scripts, so wire the omp state hook on the first
# load only (bin/install leaves ~/.orbler/installed). After that it's a
# manual step: bin/install. Detached: a load never waits on it.
if [ ! -f "${ORBLER_STATE_DIR:-$HOME/.orbler}/installed" ]; then
  tmux run-shell -b "$CURRENT_DIR/bin/install --quiet"
fi

# --- Hooks: update state when the visible pane changes ---
# window-pane-changed / session-window-changed / client-session-changed fire
# for ANY cause (keys, mouse, switch-client from the HUD), unlike the old
# after-select-pane/after-select-window, which only fired for those two
# commands. A fixed array index keeps reloads idempotent and leaves the
# user's own hooks (index 0, or -a appends) alone. `run-shell -b` so the
# detection scan never blocks the client while switching panes.
POLL="run-shell -b '$CURRENT_DIR/scripts/pi_poll.sh #{pane_id}'"
ORBLER_HOOK_IDX=42
for hook in window-pane-changed session-window-changed client-session-changed; do
  tmux set-hook -g "${hook}[$ORBLER_HOOK_IDX]" "$POLL"
done

# --- Keybindings ---
# #{client_name} is expanded at key-press time, so popups/menus open on the
# client that pressed the key — not whichever client tmux guesses from a
# background shell (wrong with several attached clients).
# prefix + a: open the full HUD (all agents)
tmux bind-key "$PI_HUD_KEY" run-shell "$CURRENT_DIR/scripts/pi_hud_popup.sh $PI_HUD_MODE '#{client_name}'"

# prefix + A: open a live grid popup tiling every agent pane at once
tmux bind-key "$PI_GRID_KEY" run-shell "$CURRENT_DIR/scripts/pi_grid_popup.sh '#{client_name}'"

# prefix + S: toggle a narrow sidebar pane with per-agent details
tmux bind-key "$PI_SIDEBAR_KEY" run-shell "$CURRENT_DIR/scripts/pi_sidebar_toggle.sh '#{client_name}'"

# prefix + F: one global sidebar — wrap the session in a nested frame
tmux bind-key "$PI_FRAME_KEY" run-shell "$CURRENT_DIR/scripts/pi_frame.sh toggle '#{client_name}'"

# In @pi_sidebar_mode "all", keep new windows populated with a sidebar while
# at least one is open (pi_sidebar_toggle.sh sync is a no-op otherwise).
tmux set-hook -g "after-new-window[$ORBLER_HOOK_IDX]" \
  "run-shell -b '$CURRENT_DIR/scripts/pi_sidebar_toggle.sh sync'"

# --- Migrations from older orbler versions ---
# Hooks they put in slot 0
for hook in after-select-pane after-select-window pane-focus-in; do
  if tmux show-hooks -g "$hook" 2>/dev/null | grep -q 'orbler/scripts/pi_poll.sh'; then
    tmux set-hook -gu "${hook}[0]"
  fi
done
# Their single watcher + state in /tmp, shared by every tmux server: stop
# that watcher (only if it's ours and really is pi_watcher.sh), drop files.
if [ -O /tmp/orbler-watcher.pid ]; then
  old_pid=$(cat /tmp/orbler-watcher.pid 2>/dev/null || true)
  if [ -n "$old_pid" ] && ps -o command= -p "$old_pid" 2>/dev/null | grep -q 'pi_watcher\.sh'; then
    kill "$old_pid" 2>/dev/null || true
  fi
fi
for f in /tmp/orbler-watcher.pid /tmp/orbler-states /tmp/orbler-notify-cooldown /tmp/orbler-notify-cooldown.tmp; do
  [ -O "$f" ] && rm -f "$f"
done

# --- Watcher (one per server; refuses to start twice) ---
tmux run-shell -b "$CURRENT_DIR/scripts/pi_watcher.sh"

# Styling: popups and menus follow tmux's own popup-style,
# popup-border-style, menu-style, menu-selected-style and menu-border-style
# options. Orbler-only overrides (tmux style strings):
#   set -g @pi_hud_style "bg=#282a36,fg=#f8f8f2"        # HUD popup body
#   set -g @pi_hud_border_style "fg=#6272a4"            # HUD popup border
#   set -g @pi_hud_menu_style "bg=#282a36,fg=#f8f8f2"   # menu mode
#   set -g @pi_hud_menu_selected_style "bg=#bd93f9,fg=#ffffff"
