#!/usr/bin/env bash
#
# lib.sh — Shared utility functions for orbler scripts
#
# Source this file in other scripts:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
#

# Get tmux option with fallback
tmux_get() {
  local option="$1"
  local default="$2"
  local value
  value=$(tmux show-option -gqv "$option" 2>/dev/null)
  if [ -z "$value" ]; then
    echo "$default"
  else
    echo "$value"
  fi
}

# Get emoji symbol for agent state
get_symbol() {
  case "$1" in
    thinking)   echo "🔴" ;;
    working)    echo "🟡" ;;
    background) echo "🔵" ;;
    idle)       echo "🟢" ;;
    error)      echo "⚠️" ;;
    *)          echo "⚪" ;;
  esac
}

# Get urgency score for sorting (higher = more urgent).
# background = the visible turn ended, but a background shell the agent
# started is still running (not caught by session-log state alone) — less
# urgent than idle (which is genuinely waiting on you), more than working.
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

# Get a gruvbox-accent background color for a window tab, based on the
# most urgent agent state among its panes. idle = agent finished and is
# waiting on you ("completed"); error = needs attention even more;
# background = turn ended but a background shell is still running.
# Anything still busy (working/thinking) or with no agent keeps the
# theme's normal inactive-tab color.
window_bg_color() {
  case "$1" in
    error)      echo "#fb4934" ;;
    idle)       echo "#fabd2f" ;;
    background) echo "#83a598" ;;
    *)          echo "#504945" ;;
  esac
}

# Format seconds as human-readable duration
format_duration() {
  local seconds="${1:-0}"
  
  if [ "$seconds" -lt 60 ]; then
    echo "${seconds}s"
  elif [ "$seconds" -lt 3600 ]; then
    echo "$((seconds / 60))m"
  else
    echo "$((seconds / 3600))h"
  fi
}

# Compact path (replace $HOME with ~)
compact_path() {
  local path="$1"
  local max_length="${2:-30}"
  echo "${path/#$HOME/\~}" | cut -c1-"$max_length"
}

# --- Portable process introspection (Linux /proc, macOS ps/lsof fallback) ---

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

# Value of an environment variable for a pid.
# Linux only — macOS does not reliably expose another process's environ
# without elevated privileges, so this returns empty (callers must treat
# that as "unknown", not "unset").
pid_env_var() {
  local pid="$1" name="$2"
  [ -r "/proc/$pid/environ" ] || return 1
  # -F: the name is data, not a regex — a name containing regex metachars
  # would otherwise misbehave or match unintended variables.
  tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -F "${name}=" | cut -d= -f2- | head -n1
}

# Full environment (one VAR=value per line) for a pid, Linux only.
# Empty output on macOS — callers should treat that as "unknown", not "unset".
pid_environ_all() {
  local pid="$1"
  [ -r "/proc/$pid/environ" ] || return 1
  tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null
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

# Parent pid for a pid (Linux /proc/stat, macOS ps fallback). Used to walk
# an agent's process chain to its root (e.g. omp subagent processes).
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
