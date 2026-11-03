#!/usr/bin/env bash
#
# Pi Coding Agent Module
# Detects pi processes and parses session state
#

# Detect if pi is running in the given process tree
detect() {
  local pids="$1"

  while read -r pid; do
    [ -z "$pid" ] && continue

    # Check for PI_CODING_AGENT=true in environment (child processes).
    # Only reliable on Linux — macOS does not expose another process's
    # environ without elevated privileges.
    local flag
    flag=$(pid_env_var "$pid" "PI_CODING_AGENT" 2>/dev/null || true)
    [ "$flag" = "true" ] && return 0

    # Check for pi in argv[0] (main process)
    local first_arg
    first_arg=$(pid_argv0 "$pid" 2>/dev/null || true)
    if [ "$first_arg" = "pi" ]; then
      return 0
    fi
  done <<< "$pids"

  return 1
}

# Get the session file for pi
get_session() {
  local pids="$1"
  local pi_session_dir="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/sessions"

  # First: check child processes for PI_SESSION_FILE (Linux only)
  while read -r pid; do
    [ -z "$pid" ] && continue
    local flag
    flag=$(pid_env_var "$pid" "PI_CODING_AGENT" 2>/dev/null || true)
    if [ "$flag" = "true" ]; then
      local session_file
      session_file=$(pid_env_var "$pid" "PI_SESSION_FILE" 2>/dev/null || true)
      if [ -n "$session_file" ] && [ -f "$session_file" ]; then
        echo "$session_file"
        return 0
      fi
    fi
  done <<< "$pids"

  # Second: check main pi process and find session by cwd
  while read -r pid; do
    [ -z "$pid" ] && continue
    local first_arg
    first_arg=$(pid_argv0 "$pid" 2>/dev/null || true)
    if [ "$first_arg" = "pi" ]; then
      local pi_cwd
      pi_cwd=$(pid_cwd "$pid" 2>/dev/null || true)
      if [ -n "$pi_cwd" ] && [ -d "$pi_session_dir" ]; then
        local encoded_cwd
        encoded_cwd=$(echo "$pi_cwd" | sed 's|^/||; s|/|-|g')
        local session_subdir="$pi_session_dir/--${encoded_cwd}--"
        if [ -d "$session_subdir" ]; then
          local found
          found=$(ls -t "$session_subdir"/*.jsonl 2>/dev/null | head -n1)
          if [ -n "$found" ] && [ -f "$found" ]; then
            echo "$found"
            return 0
          fi
        fi
      fi
    fi
  done <<< "$pids"

  return 1
}

# Parse pi's state from session file
get_state() {
  local session_file="$1"

  if [ ! -f "$session_file" ]; then
    echo "none"
    return 0
  fi

  # Use jq if available, otherwise fall back to grep
  if command -v jq >/dev/null 2>&1; then
    _get_state_jq "$session_file"
  else
    _get_state_grep "$session_file"
  fi
}

_get_state_jq() {
  local session_file="$1"

  # One jq invocation extracting type/role/stopReason in a single pass
  # — the previous version forked jq 4 times (tail|jq -s, then three
  # echo|jq reads of the same object), which dominated per-pane scan cost
  # on the prefix+a hot path.
  local fields
  fields=$(tail -n 50 "$session_file" 2>/dev/null | jq -rs '
    [ .[] | select(type == "object") ]
    | sort_by(.timestamp // "")
    | last
    | [ .type // "none", .message.role // "none", .message.stopReason // "none" ]
    | @tsv
  ')

  if [ -z "$fields" ]; then
    echo "idle"
    return 0
  fi

  local entry_type role stop_reason
  IFS=$'\t' read -r entry_type role stop_reason <<< "$fields"

  case "$entry_type" in
    session) echo "idle" ;;
    message)
      case "$role" in
        user) echo "thinking" ;;
        assistant)
          case "$stop_reason" in
            toolUse) echo "working" ;;
            stop|length) echo "idle" ;;
            error|aborted) echo "error" ;;
            *) echo "thinking" ;;
          esac
          ;;
        toolResult|bashExecution|custom) echo "thinking" ;;
        *) echo "idle" ;;
      esac
      ;;
    compaction) echo "working" ;;
    branch_summary|model_change|thinking_level_change|session_info|label) echo "idle" ;;
    *) echo "idle" ;;
  esac
}

_get_state_grep() {
  local session_file="$1"
  local last_message
  last_message=$(tail -n 50 "$session_file" 2>/dev/null | grep '"type":"message"' | tail -n1)

  if [ -z "$last_message" ]; then
    echo "idle"
    return 0
  fi

  if echo "$last_message" | grep -q '"role":"user"'; then
    echo "thinking"
  elif echo "$last_message" | grep -q '"role":"assistant"'; then
    if echo "$last_message" | grep -q '"stopReason":"toolUse"'; then
      echo "working"
    elif echo "$last_message" | grep -q '"stopReason":"stop"'; then
      echo "idle"
    elif echo "$last_message" | grep -q '"stopReason":"error\|"stopReason":"aborted"'; then
      echo "error"
    else
      echo "thinking"
    fi
  elif echo "$last_message" | grep -q '"role":"toolResult\|"role":"bashExecution"'; then
    echo "thinking"
  else
    echo "idle"
  fi
}

# Get display name
get_name() {
  echo "pi"
}
