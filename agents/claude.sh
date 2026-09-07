#!/usr/bin/env bash
#
# Claude Code Agent Module
# Detects Claude Code CLI processes and parses session state
#
# Session format: ~/.claude/projects/{project_id}/sessions/{session_id}.jsonl
# Or: ~/.claude-code/sessions/*.jsonl
#

# Detect if Claude Code is running in the given process tree
detect() {
  local pids="$1"
  
  while read -r pid; do
    [ -z "$pid" ] && continue
    
    # Check process name/args for claude-code
    if [ -r "/proc/$pid/cmdline" ]; then
      local cmdline
      cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
      if echo "$cmdline" | grep -qiE "claude(-code)?|claude"; then
        return 0
      fi
    fi
    
    # Check environment for CLAUDE_CODE or similar
    if [ -r "/proc/$pid/environ" ]; then
      if tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -qE "^CLAUDE.*=|^ANTHROPIC.*="; then
        return 0
      fi
    fi
  done <<< "$pids"
  
  return 1
}

# Get the session file for Claude Code
get_session() {
  local pids="$1"
  local session_file=""
  
  # Method 1: Check for CLAUDE_PROJECT or CLAUDE_SESSION in environment
  while read -r pid; do
    [ -z "$pid" ] && continue
    if [ -r "/proc/$pid/environ" ]; then
      local env_str
      env_str=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null || true)
      
      session_file=$(echo "$env_str" | grep "^CLAUDE_SESSION_FILE=" | cut -d= -f2- | head -n1)
      if [ -n "$session_file" ] && [ -f "$session_file" ]; then
        echo "$session_file"
        return 0
      fi
      
      local project_id
      project_id=$(echo "$env_str" | grep "^CLAUDE_PROJECT=" | cut -d= -f2- | head -n1)
      if [ -n "$project_id" ]; then
        session_file=$(ls -t "$HOME/.claude/projects/$project_id/sessions/"*.jsonl 2>/dev/null | head -n1)
        if [ -n "$session_file" ] && [ -f "$session_file" ]; then
          echo "$session_file"
          return 0
        fi
      fi
    fi
  done <<< "$pids"
  
  # Method 2: Check cwd and find most recent session
  while read -r pid; do
    [ -z "$pid" ] && continue
    if [ -L "/proc/$pid/cwd" ]; then
      local cwd
      cwd=$(readlink "/proc/$pid/cwd" 2>/dev/null || true)
      
      # Check for .claude directory in project
      if [ -d "$cwd/.claude" ]; then
        session_file=$(ls -t "$cwd/.claude/"**"/sessions/"*.jsonl 2>/dev/null | head -n1)
        if [ -n "$session_file" ] && [ -f "$session_file" ]; then
          echo "$session_file"
          return 0
        fi
      fi
    fi
  done <<< "$pids"
  
  # Method 3: Global search
  session_file=$(ls -t "$HOME/.claude-code/sessions/"*.jsonl 2>/dev/null | head -n1)
  if [ -n "$session_file" ] && [ -f "$session_file" ]; then
    echo "$session_file"
    return 0
  fi
  
  return 1
}

# Parse Claude Code state from session file
get_state() {
  local session_file="$1"
  
  if [ ! -f "$session_file" ]; then
    echo "none"
    return 0
  fi
  
  # Use jq if available, otherwise grep
  if command -v jq >/dev/null 2>&1; then
    _claude_get_state_jq "$session_file"
  else
    _claude_get_state_grep "$session_file"
  fi
}

_claude_get_state_jq() {
  local session_file="$1"
  local last_msg
  
  # Read last non-system message
  last_msg=$(tail -n 50 "$session_file" 2>/dev/null | jq -s '
    [.[] | select(.type == "message" or .role != null)] | 
    sort_by(.timestamp // .created_at // "") | 
    last
  ')
  
  if [ -z "$last_msg" ] || [ "$last_msg" = "null" ]; then
    echo "idle"
    return 0
  fi
  
  local role
  role=$(echo "$last_msg" | jq -r '.role // .type // "none"')
  
  case "$role" in
    user)
      echo "thinking"
      ;;
    assistant)
      # Check if there are tool calls pending
      local has_tool_calls
      has_tool_calls=$(echo "$last_msg" | jq -r '.content[]? | select(.type == "tool_use" or .tool_use_id) | .type' 2>/dev/null | head -n1)
      
      if [ -n "$has_tool_calls" ]; then
        echo "working"
      else
        echo "idle"
      fi
      ;;
    tool_result|tool_use)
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

_claude_get_state_grep() {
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
    if echo "$last_line" | grep -qE 'tool_use|tool_call'; then
      echo "working"
    else
      echo "idle"
    fi
  elif echo "$last_line" | grep -qE 'tool_result|tool_use'; then
    echo "thinking"
  else
    echo "idle"
  fi
}

# Get display name
get_name() {
  echo "claude"
}
