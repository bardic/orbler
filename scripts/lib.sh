#!/usr/bin/env bash
#
# lib.sh — shared constants and helpers for orbler scripts and agent modules.
#
# Sourced, never run:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
#
# Kept bash-3.2-safe (no associative arrays): agent modules are sourced via
# detect_agents.sh, which macOS may run under its stock /bin/bash.
#
# The constants below are used by the scripts that source this file.
# shellcheck disable=SC2034

ORBLER_VERSION=1.0.0

# ── Defaults ─────────────────────────────────────────────────────────────────
# Single source of truth. orbler.tmux seeds the @pi_* tmux options from these
# (without overriding user values); scripts fall back to them when run
# outside the plugin.

ORBLER_DEFAULT_INTERVAL=5          # @pi_state_interval: seconds between watcher polls
ORBLER_DEFAULT_ORBS_MAX=5          # @pi_orbs_max: orbs shown before a trailing "+"
ORBLER_DEFAULT_NOTIFY=1            # @pi_notify
ORBLER_DEFAULT_NOTIFY_CMD=notify-send
ORBLER_DEFAULT_HUD_KEY=a
ORBLER_DEFAULT_GRID_KEY=A
ORBLER_DEFAULT_HUD_MODE=popup      # popup (fzf) | menu
ORBLER_DEFAULT_HUD_HEIGHT=auto     # rows, or auto = fit rows up to 1/3 of the screen
ORBLER_DEFAULT_WINDOW_BG_MODE=unseen
ORBLER_DEFAULT_WINDOW_BG_ERROR="#fb4934"
ORBLER_DEFAULT_WINDOW_BG_IDLE="#fabd2f"
ORBLER_DEFAULT_WINDOW_BG_BACKGROUND="#83a598"
ORBLER_DEFAULT_OMP_STALE_AFTER=30  # @omp_stale_after: seconds a busy omp state file may go unwritten
ORBLER_DEFAULT_OPENCODE_STALE_AFTER=30  # @opencode_stale_after: same, for OpenCode sidecars

# State symbols — defaults for both @pi_state_symbol_<state> (status text)
# and @pi_orb_symbol_<state> (orbs, HUD, grid). Only "none" differs: the
# status text shows nothing, an orb shows a hollow dot.
ORBLER_DEFAULT_SYMBOL_THINKING="🔴"
ORBLER_DEFAULT_SYMBOL_WORKING="🟡"
ORBLER_DEFAULT_SYMBOL_BACKGROUND="🔵"
ORBLER_DEFAULT_SYMBOL_IDLE="🟢"
ORBLER_DEFAULT_SYMBOL_ERROR="⚠️"
ORBLER_DEFAULT_ORB_SYMBOL_NONE="⚪"

# Agent modules: how many trailing transcript lines to parse for the latest
# turn, and how long an unfinished subagent may go without writing before
# it's presumed dead (crash/kill) rather than running.
SESSION_TAIL_LINES=50
SUBAGENT_STALE_SEC=1800

# Files inside the per-server runtime dir (see orbler_runtime_dir)
ORBLER_PID_FILE=watcher.pid
ORBLER_STATES_FILE=states

has_cmd() {
  command -v "$1" >/dev/null 2>&1
}

# ── tmux ─────────────────────────────────────────────────────────────────────

# Get a global tmux option, or $2 if unset/empty
tmux_get() {
  local value
  value=$(tmux show-option -gqv "$1" 2>/dev/null)
  echo "${value:-$2}"
}

# Store a pane's state as pane options, so #{@pi_state} / #{@pi_state_symbol}
# in a status line resolve to each client's own active pane.
# Usage: set_pane_state <pane_id> <state> [symbol]
set_pane_state() {
  local pane_id="$1" state="$2" symbol="${3:-}"
  if [ "$state" = "none" ]; then
    tmux set-option -pqu -t "$pane_id" @pi_state \; \
         set-option -pqu -t "$pane_id" @pi_state_symbol 2>/dev/null || true
  else
    tmux set-option -pq -t "$pane_id" @pi_state "$state" \; \
         set-option -pq -t "$pane_id" @pi_state_symbol "$symbol" 2>/dev/null || true
  fi
}

# ── Agent states ─────────────────────────────────────────────────────────────
# thinking   — waiting on the LLM
# working    — running a tool
# background — its turn ended, but work it started (background shell,
#              subagents) is still running
# idle       — finished, waiting on you
# error      — failed / refused
# none       — no agent

# Urgency (higher = needs you more): drives orb order, HUD order and which
# state tints a window tab.
urgency_score() {
  case "$1" in
    error)      echo 5 ;;
    idle)       echo 4 ;;
    background) echo 3 ;;
    working)    echo 2 ;;
    thinking)   echo 1 ;;
    *)          echo 0 ;;
  esac
}

is_busy() {
  case "$1" in thinking|working) return 0 ;; esac
  return 1
}

# The agent's turn is over (whether or not background work continues)
is_finished() {
  case "$1" in idle|error|background) return 0 ;; esac
  return 1
}

# Orb symbols, from @pi_orb_symbol_<state>. load_orb_symbols reads them all
# in ONE tmux call; get_symbol then needs no tmux. Call load_orb_symbols
# once near the top of a script — get_symbol runs in $(...) subshells,
# which can't populate a cache for the parent.
ORB_SYM_THINKING="$ORBLER_DEFAULT_SYMBOL_THINKING"
ORB_SYM_WORKING="$ORBLER_DEFAULT_SYMBOL_WORKING"
ORB_SYM_BACKGROUND="$ORBLER_DEFAULT_SYMBOL_BACKGROUND"
ORB_SYM_IDLE="$ORBLER_DEFAULT_SYMBOL_IDLE"
ORB_SYM_ERROR="$ORBLER_DEFAULT_SYMBOL_ERROR"
ORB_SYM_NONE="$ORBLER_DEFAULT_ORB_SYMBOL_NONE"
load_orb_symbols() {
  local t w b i e n
  IFS='|' read -r t w b i e n < <(
    tmux display-message -p '#{@pi_orb_symbol_thinking}|#{@pi_orb_symbol_working}|#{@pi_orb_symbol_background}|#{@pi_orb_symbol_idle}|#{@pi_orb_symbol_error}|#{@pi_orb_symbol_none}' 2>/dev/null || true
  )
  ORB_SYM_THINKING="${t:-$ORBLER_DEFAULT_SYMBOL_THINKING}"
  ORB_SYM_WORKING="${w:-$ORBLER_DEFAULT_SYMBOL_WORKING}"
  ORB_SYM_BACKGROUND="${b:-$ORBLER_DEFAULT_SYMBOL_BACKGROUND}"
  ORB_SYM_IDLE="${i:-$ORBLER_DEFAULT_SYMBOL_IDLE}"
  ORB_SYM_ERROR="${e:-$ORBLER_DEFAULT_SYMBOL_ERROR}"
  ORB_SYM_NONE="${n:-$ORBLER_DEFAULT_ORB_SYMBOL_NONE}"
}

get_symbol() {
  case "$1" in
    thinking)   echo "$ORB_SYM_THINKING" ;;
    working)    echo "$ORB_SYM_WORKING" ;;
    background) echo "$ORB_SYM_BACKGROUND" ;;
    idle)       echo "$ORB_SYM_IDLE" ;;
    error)      echo "$ORB_SYM_ERROR" ;;
    *)          echo "$ORB_SYM_NONE" ;;
  esac
}

# HUD detail text for a running-subagent count ("" for 0)
format_subagent_count() {
  case "${1:-0}" in
    0) ;;
    1) echo "+1 subagent" ;;
    *) echo "+$1 subagents" ;;
  esac
}

# ── Session files (agent modules) ────────────────────────────────────────────

# Most recently modified *.jsonl in a directory (nothing if there is none)
newest_jsonl() {
  ls -t "$1"/*.jsonl 2>/dev/null | head -n1
}

# State from a session file: "none" if it's gone, else <jq_parser> when jq
# is installed, <grep_parser> otherwise. Both get the file as $1.
# Usage: session_state <file> <jq_parser> <grep_parser>
session_state() {
  if [ ! -f "$1" ]; then
    echo none
  elif has_cmd jq; then
    "$2" "$1"
  else
    "$3" "$1"
  fi
}

# ── Processes (Linux /proc, macOS ps/lsof fallback) ──────────────────────────

# Full command line for a pid, space-joined
pid_cmdline() {
  local pid="$1"
  if [ -r "/proc/$pid/cmdline" ]; then
    tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null
  else
    ps -o command= -p "$pid" 2>/dev/null
  fi
}

# First argv token (argv[0]) for a pid
pid_argv0() {
  local pid="$1"
  if [ -r "/proc/$pid/cmdline" ]; then
    tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | head -n1
  else
    ps -o comm= -p "$pid" 2>/dev/null
  fi
}

# True if the basename of the pid's argv[0] is one of the given names.
# Matches the executable, not the whole command line: a substring match
# also hits commands that merely mention the agent (paths, greps, editors)
# and produces phantom agents.
# Usage: pid_argv0_is <pid> <name>...
pid_argv0_is() {
  local argv0 name
  argv0=$(pid_argv0 "$1" 2>/dev/null) || return 1
  argv0="${argv0##*/}"
  shift
  for name in "$@"; do
    [ "$argv0" = "$name" ] && return 0
  done
  return 1
}

# Value of an environment variable for a pid.
# Linux only — macOS does not expose another process's environ without
# elevated privileges, so this returns empty (callers must treat that as
# "unknown", not "unset").
pid_env_var() {
  local pid="$1" name="$2"
  [ -r "/proc/$pid/environ" ] || return 1
  # -F: the name is data, not a regex
  tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -F "${name}=" | cut -d= -f2- | head -n1
}

# Current working directory for a pid
pid_cwd() {
  local pid="$1"
  if [ -L "/proc/$pid/cwd" ]; then
    readlink "/proc/$pid/cwd" 2>/dev/null
    return
  fi
  local line
  line=$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | grep '^n')
  echo "${line#n}"
}

# Parent pid for a pid. Used to walk an agent's process chain to its root.
pid_ppid() {
  local pid="$1"
  if [ -r "/proc/$pid/stat" ]; then
    # Format: pid (comm) state ppid … — comm may contain spaces/parens, so
    # find the token that closes the parens and take the field two after it.
    awk '{ for (i = 1; i <= NF; i++) if ($i ~ /\)$/) { print $(i + 2); exit } }' \
      "/proc/$pid/stat" 2>/dev/null
  else
    ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' '
  fi
}

# ── Runtime dir / watcher ────────────────────────────────────────────────────

# Per-server runtime directory for the watcher's pid and state files.
#
# Lives next to the tmux server's socket (normally /tmp/tmux-$UID/, which
# tmux creates 0700), named after the socket — so each tmux server (-L/-S)
# gets its own watcher and state, and other users can't read or pre-create
# the files.
orbler_runtime_dir() {
  local sock="${TMUX%%,*}"
  if [ -z "$sock" ] || [ ! -S "$sock" ]; then
    sock=$(tmux display-message -p '#{socket_path}' 2>/dev/null || true)
  fi
  [ -n "$sock" ] || return 1
  local dir
  dir="$(dirname "$sock")/orbler-$(basename "$sock")"
  [ -d "$dir" ] || mkdir -m 700 "$dir" 2>/dev/null || true
  # Refuse a directory someone else owns (custom -S socket in a shared dir)
  [ -d "$dir" ] && [ -O "$dir" ] || return 1
  echo "$dir"
}

# True if the watcher recorded in <runtime_dir> is alive
watcher_alive() {
  local pid
  pid=$(cat "$1/$ORBLER_PID_FILE" 2>/dev/null) || return 1
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}
