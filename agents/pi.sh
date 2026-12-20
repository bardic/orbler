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

    # Main process
    pid_argv0_is "$pid" pi && return 0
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
    if pid_argv0_is "$pid" pi; then
      local pi_cwd
      pi_cwd=$(pid_cwd "$pid" 2>/dev/null || true)
      if [ -n "$pi_cwd" ] && [ -d "$pi_session_dir" ]; then
        local encoded_cwd
        encoded_cwd="${pi_cwd#/}"
        encoded_cwd="${encoded_cwd//\//-}"
        local session_subdir="$pi_session_dir/--${encoded_cwd}--"
        if [ -d "$session_subdir" ]; then
          local found
          found=$(newest_jsonl "$session_subdir")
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
  session_state "$1" _pi_state_jq _pi_state_grep
}

_pi_state_jq() {
  local session_file="$1"

  # One jq pass for type / role / stopReason
  local fields
  fields=$(tail -n "$SESSION_TAIL_LINES" "$session_file" 2>/dev/null | jq -rs '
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

_pi_state_grep() {
  local session_file="$1"
  local last_message
  last_message=$(tail -n "$SESSION_TAIL_LINES" "$session_file" 2>/dev/null | grep '"type":"message"' | tail -n1)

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
    elif echo "$last_message" | grep -qE '"stopReason":"(error|aborted)"'; then
      echo "error"
    else
      echo "thinking"
    fi
  elif echo "$last_message" | grep -qE '"role":"(toolResult|bashExecution)"'; then
    echo "thinking"
  else
    echo "idle"
  fi
}

# Get display name
get_name() {
  echo "pi"
}

# Optional module hook: context tokens of the last message.
get_tokens() {
  has_cmd jq || return 0
  tail -n "$SESSION_TAIL_LINES" "$1" 2>/dev/null | jq -rs '
    [ .[] | select(.message.usage != null) | .message.usage ] | last
    | if . == null then empty
      else (.totalTokens
            // ((.input // 0) + (.output // 0) + (.cacheRead // 0) + (.cacheWrite // 0)))
      end
    | select(. > 0)
  ' 2>/dev/null
}
