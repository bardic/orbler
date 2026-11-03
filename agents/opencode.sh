#!/usr/bin/env bash
#
# OpenCode Agent Module
# Detects OpenCode CLI processes and parses session state
#
# OpenCode is the underlying provider for pi and other agents.
# Session format: ~/.opencode/sessions/*.jsonl or similar
#

# Detect if OpenCode is running
detect() {
  local pids="$1"

  while read -r pid; do
    [ -z "$pid" ] && continue

    # Match the executable name (argv[0] basename), not the full
    # cmdline — a substring grep over the whole command line matches
    # any command that merely mentions "opencode" (paths, greps,
    # editors), producing phantom agents.
    local argv0
    argv0=$(pid_argv0 "$pid" 2>/dev/null || true)
    case "${argv0##*/}" in
      opencode|open-code) return 0 ;;
    esac

    # Check environment (Linux only)
    local env_flag
    env_flag=$(pid_env_var "$pid" "OPENCODE_ENTRYPOINT" 2>/dev/null || true)
    [ "$env_flag" = "cli" ] && return 0
  done <<< "$pids"

  return 1
}

# Get session file
get_session() {
  local pids="$1"
  local session_file=""

  # Method 1: Check environment for session file (Linux only)
  while read -r pid; do
    [ -z "$pid" ] && continue
    session_file=$(pid_env_var "$pid" "OPENCODE_SESSION_FILE" 2>/dev/null || true)
    if [ -n "$session_file" ] && [ -f "$session_file" ]; then
      echo "$session_file"
      return 0
    fi
    session_file=$(pid_env_var "$pid" "OPEN_CODE_SESSION" 2>/dev/null || true)
    if [ -n "$session_file" ] && [ -f "$session_file" ]; then
      echo "$session_file"
      return 0
    fi
  done <<< "$pids"

  # Method 2: Check standard locations
  session_file=$(ls -t "$HOME/.opencode/sessions/"*.jsonl 2>/dev/null | head -n1)
  if [ -n "$session_file" ] && [ -f "$session_file" ]; then
    echo "$session_file"
    return 0
  fi

  # Method 3: Check current directory
  while read -r pid; do
    [ -z "$pid" ] && continue
    local cwd
    cwd=$(pid_cwd "$pid" 2>/dev/null || true)
    [ -z "$cwd" ] && continue

    if [ -d "$cwd/.opencode" ]; then
      session_file=$(ls -t "$cwd/.opencode/"**"/sessions/"*.jsonl 2>/dev/null | head -n1)
      if [ -n "$session_file" ] && [ -f "$session_file" ]; then
        echo "$session_file"
        return 0
      fi
    fi
  done <<< "$pids"

  return 1
}

# Parse OpenCode state
get_state() {
  local session_file="$1"

  if [ ! -f "$session_file" ]; then
    echo "none"
    return 0
  fi

  # Use jq if available
  if command -v jq >/dev/null 2>&1; then
    _opencode_get_state_jq "$session_file"
  else
    _opencode_get_state_grep "$session_file"
  fi
}

_opencode_get_state_jq() {
  local session_file="$1"
  local last_msg

  last_msg=$(tail -n 50 "$session_file" 2>/dev/null | jq -s '
    [.[] | select(.role != null or .type == "message")] |
    sort_by(.timestamp // .created_at // "") |
    last
  ')

  if [ -z "$last_msg" ] || [ "$last_msg" = "null" ]; then
    echo "idle"
    return 0
  fi

  local role stop_reason
  role=$(echo "$last_msg" | jq -r '.role // .type // "none"')
  stop_reason=$(echo "$last_msg" | jq -r '.stop_reason // .stopReason // "none"')

  case "$role" in
    user)
      echo "thinking"
      ;;
    assistant)
      case "$stop_reason" in
        tool_calls|tool_use|tool_calls_pending)
          echo "working"
          ;;
        stop|end|complete)
          echo "idle"
          ;;
        error)
          echo "error"
          ;;
        *)
          echo "thinking"
          ;;
      esac
      ;;
    tool|tool_result)
      echo "thinking"
      ;;
    system)
      echo "idle"
      ;;
    *)
      echo "idle"
      ;;
  esac
}

_opencode_get_state_grep() {
  local session_file="$1"
  local last_line

  last_line=$(tail -n 50 "$session_file" 2>/dev/null | grep -E '"role":|"type":' | tail -n1)

  if [ -z "$last_line" ]; then
    echo "idle"
    return 0
  fi

  if echo "$last_line" | grep -q '"role":"user"'; then
    echo "thinking"
  elif echo "$last_line" | grep -q '"role":"assistant"'; then
    if echo "$last_line" | grep -qE 'tool_call|tool_use'; then
      echo "working"
    elif echo "$last_line" | grep -qE '"stop_reason":"stop"|"stopReason":"stop"'; then
      echo "idle"
    else
      echo "thinking"
    fi
  elif echo "$last_line" | grep -qE '"role":"tool"'; then
    echo "thinking"
  else
    echo "idle"
  fi
}

# Get display name
get_name() {
  echo "opencode"
}
