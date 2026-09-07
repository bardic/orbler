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
    thinking) echo "🔴" ;;
    working)  echo "🟡" ;;
    idle)     echo "🟢" ;;
    error)    echo "⚠️" ;;
    *)        echo "⚪" ;;
  esac
}

# Get urgency score for sorting (higher = more urgent)
urgency_score() {
  case "$1" in
    error)    echo 4 ;;
    idle)     echo 3 ;;
    working)  echo 2 ;;
    thinking) echo 1 ;;
    *)        echo 0 ;;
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
  echo "$path" | sed "s|^$HOME|~|" | cut -c1-"$max_length"
}
