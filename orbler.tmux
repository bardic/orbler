#!/usr/bin/env bash
#
# orbler — detect pi harness state and display in tmux status bar
#
# Monitors pi coding agent sessions to detect when the LLM is thinking,
# tools are running, or the agent is idle waiting for user input.
#
# Provides a HUD popup to see all running agents and jump to them.
#
# Usage in ~/.tmux.conf:
#   run-shell '~/path/to/orbler/orbler.tmux'
#   set -g status-right '#{@pi_state_symbol} #{@pi_state} | %H:%M'
#
# Or per-pane status (updates every status-interval seconds):
#   set -g status-right '#(~/path/to/orbler/scripts/pi_status.sh #{pane_id}) | %H:%M'
#

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Helper: read tmux option with fallback ---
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

# --- Default options ---
pi_state_interval_default=5
pi_state_symbol_thinking_default="🔴"
pi_state_symbol_working_default="🟡"
pi_state_symbol_idle_default="🟢"
pi_state_symbol_error_default="⚠️"
pi_state_symbol_none_default=""
pi_state_format_default="#{pi_symbol} #{pi_state}"
pi_notify_default=1
pi_notify_cmd_default="notify-send"
pi_hud_key_default="H"
pi_hud_attention_key_default="A"
pi_hud_mode_default="popup"
pi_hud_height_default=8
pi_orbs_max_default="5"
pi_hud_mouse_click_default=0
pi_hud_mouse_right_click_default=0

# --- Read user overrides ---
PI_STATE_INTERVAL=$(tmux_get "@pi_state_interval" "$pi_state_interval_default")
PI_SYMBOL_THINKING=$(tmux_get "@pi_state_symbol_thinking" "$pi_state_symbol_thinking_default")
PI_SYMBOL_WORKING=$(tmux_get "@pi_state_symbol_working" "$pi_state_symbol_working_default")
PI_SYMBOL_IDLE=$(tmux_get "@pi_state_symbol_idle" "$pi_state_symbol_idle_default")
PI_SYMBOL_ERROR=$(tmux_get "@pi_state_symbol_error" "$pi_state_symbol_error_default")
PI_SYMBOL_NONE=$(tmux_get "@pi_state_symbol_none" "$pi_state_symbol_none_default")
PI_FORMAT=$(tmux_get "@pi_state_format" "$pi_state_format_default")
PI_NOTIFY=$(tmux_get "@pi_notify" "$pi_notify_default")
PI_NOTIFY_CMD=$(tmux_get "@pi_notify_cmd" "$pi_notify_cmd_default")
PI_HUD_KEY=$(tmux_get "@pi_hud_key" "$pi_hud_key_default")
PI_HUD_ATTENTION_KEY=$(tmux_get "@pi_hud_attention_key" "$pi_hud_attention_key_default")
PI_HUD_MODE=$(tmux_get "@pi_hud_mode" "$pi_hud_mode_default")
PI_HUD_HEIGHT=$(tmux_get "@pi_hud_height" "$pi_hud_height_default")
PI_ORBS_MAX=$(tmux_get "@pi_orbs_max" "$pi_orbs_max_default")
PI_HUD_MOUSE_CLICK=$(tmux_get "@pi_hud_mouse_click" "$pi_hud_mouse_click_default")
PI_HUD_MOUSE_RIGHT_CLICK=$(tmux_get "@pi_hud_mouse_right_click" "$pi_hud_mouse_right_click_default")

# --- Store configuration as tmux options (child scripts read these back) ---
tmux set-option -g "@pi_state_interval" "$PI_STATE_INTERVAL"
tmux set-option -g "@pi_state_symbol_thinking" "$PI_SYMBOL_THINKING"
tmux set-option -g "@pi_state_symbol_working" "$PI_SYMBOL_WORKING"
tmux set-option -g "@pi_state_symbol_idle" "$PI_SYMBOL_IDLE"
tmux set-option -g "@pi_state_symbol_error" "$PI_SYMBOL_ERROR"
tmux set-option -g "@pi_state_symbol_none" "$PI_SYMBOL_NONE"
tmux set-option -g "@pi_state_format" "$PI_FORMAT"
tmux set-option -g "@pi_notify" "$PI_NOTIFY"
tmux set-option -g "@pi_notify_cmd" "$PI_NOTIFY_CMD"
tmux set-option -g "@pi_hud_key" "$PI_HUD_KEY"
tmux set-option -g "@pi_hud_attention_key" "$PI_HUD_ATTENTION_KEY"
tmux set-option -g "@pi_hud_mode" "$PI_HUD_MODE"
tmux set-option -g "@pi_hud_height" "$PI_HUD_HEIGHT"
tmux set-option -g "@pi_orbs_max" "$PI_ORBS_MAX"
tmux set-option -g "@pi_hud_mouse_click" "$PI_HUD_MOUSE_CLICK"
tmux set-option -g "@pi_hud_mouse_right_click" "$PI_HUD_MOUSE_RIGHT_CLICK"

# --- Initialize global state options ---
tmux set-option -g "@pi_state_symbol" "$PI_SYMBOL_NONE"
tmux set-option -g "@pi_state" "none"

# --- Hooks: update state when active pane changes ---
tmux set-hook -g after-select-pane "run-shell '$CURRENT_DIR/scripts/pi_poll.sh #{pane_id}'"
tmux set-hook -g after-select-window "run-shell '$CURRENT_DIR/scripts/pi_poll.sh #{pane_id}'"
tmux set-hook -g pane-focus-in "run-shell '$CURRENT_DIR/scripts/pi_poll.sh #{pane_id}'"

# --- Keybindings ---
# prefix + H: open the full HUD (all agents)
tmux bind-key "$PI_HUD_KEY" run-shell "$CURRENT_DIR/scripts/pi_hud_popup.sh $PI_HUD_MODE"

# prefix + A: open attention-only HUD (agents needing input)
tmux bind-key "$PI_HUD_ATTENTION_KEY" run-shell "$CURRENT_DIR/scripts/pi_hud_popup.sh attention"

# prefix + M: create a monitoring window with live pane captures
tmux bind-key "M" run-shell -b "$CURRENT_DIR/scripts/pi_monitor_window.sh"

# --- Mouse bindings ---
# Click on the status-right orb area to open a native tmux menu with all agents.
# Each row is a clickable item that jumps to that agent.
# Left click → full menu | Right click → attention-only menu
if [ "$PI_HUD_MOUSE_CLICK" = "1" ] || [ "$PI_HUD_MOUSE_CLICK" = "true" ]; then
  tmux bind -n MouseDown1StatusRight run-shell "$CURRENT_DIR/scripts/pi_hud_menu.sh full"
fi
if [ "$PI_HUD_MOUSE_RIGHT_CLICK" = "1" ] || [ "$PI_HUD_MOUSE_RIGHT_CLICK" = "true" ]; then
  tmux bind -n MouseDown3StatusRight run-shell "$CURRENT_DIR/scripts/pi_hud_menu.sh attention"
fi

# --- Start background watcher for notifications ---
# The watcher runs continuously and sends desktop notifications when
# a pane transitions from busy (thinking/working) to idle.
# It self-checks to avoid spawning duplicates.
tmux run-shell -b "$CURRENT_DIR/scripts/pi_watcher.sh"

# Theme colors (auto-detected, but can be overridden)
# Set these in your .tmux.conf before loading the plugin:
#   set -g @pi_hud_bg "#282a36"
#   set -g @pi_hud_fg "#f8f8f2"
#   set -g @pi_hud_menu_bg "#282a36"
#   set -g @pi_hud_menu_fg "#f8f8f2"
#   set -g @pi_hud_menu_selected_bg "#bd93f9"
#   set -g @pi_hud_menu_selected_fg "#ffffff"
