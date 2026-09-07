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
    
    # Check for PI_CODING_AGENT=true in environment (child processes)
    if [ -r "/proc/$pid/environ" ]; then
      if tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -q "^PI_CODING_AGENT=true"; then
        return 0
      fi
    fi
    
    # Check for pi in cmdline (main process)
    if [ -r "/proc/$pid/cmdline" ]; then
      local first_arg
      first_arg=$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | head -n 1 || true)
      if [ "$first_arg" = "pi" ]; then
        return 0
      fi
    fi
  done <<< "$pids"
  
  return 1
}

# Get the session file for pi
get_session() {
  local pids="$1"
  local pi_session_dir="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/sessions"
  
  # First: check child processes for PI_SESSION_FILE
  while read -r pid; do
    [ -z "$pid" ] && continue
    if [ -r "/proc/$pid/environ" ]; then
      local env_str
      env_str=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null || true)
      if echo "$env_str" | grep -q "^PI_CODING_AGENT=true"; then
        local session_file
        session_file=$(echo "$env_str" | grep "^PI_SESSION_FILE=" | cut -d= -f2- || true)
        if [ -n "$session_file" ] && [ -f "$session_file" ]; then
          echo "$session_file"
          return 0
        fi
      fi
    fi
  done <<< "$pids"
  
  # Second: check main pi process and find session by cwd
  while read -r pid; do
    [ -z "$pid" ] && continue
    if [ -r "/proc/$pid/cmdline" ]; then
      local first_arg
      first_arg=$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | head -n 1 || true)
      if [ "$first_arg" = "pi" ] && [ -L "/proc/$pid/cwd" ]; then
        local pi_cwd
        pi_cwd=$(readlink "/proc/$pid/cwd" 2>/dev/null || true)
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
  local last_entries
  
  last_entries=$(tail -n 50 "$session_file" 2>/dev/null | jq -s '
    [ .[] | select(type == "object") ]
    | sort_by(.timestamp // "")
    | last
  ')
  
  if [ -z "$last_entries" ] || [ "$last_entries" = "null" ]; then
    echo "idle"
    return 0
  fi
  
  local entry_type role stop_reason
  entry_type=$(echo "$last_entries" | jq -r '.type // "none"')
  
  case "$entry_type" in
    session) echo "idle" ;;
    message)
      role=$(echo "$last_entries" | jq -r '.message.role // "none"')
      case "$role" in
        user) echo "thinking" ;;
        assistant)
          stop_reason=$(echo "$last_entries" | jq -r '.message.stopReason // "none"')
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
