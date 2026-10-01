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
    local cmdline
    cmdline=$(pid_cmdline "$pid" 2>/dev/null || true)
    if echo "$cmdline" | grep -qiE "claude(-code)?|claude"; then
      return 0
    fi

    # Check environment for CLAUDE_CODE or similar (Linux only)
    local env_str
    env_str=$(pid_environ_all "$pid" 2>/dev/null || true)
    if [ -n "$env_str" ] && echo "$env_str" | grep -qE "^CLAUDE.*=|^ANTHROPIC.*="; then
      return 0
    fi
  done <<< "$pids"

  return 1
}

# Get the session file for Claude Code
get_session() {
  local pids="$1"
  local session_file=""

  # Method 1: Check for CLAUDE_PROJECT or CLAUDE_SESSION in environment (Linux only)
  while read -r pid; do
    [ -z "$pid" ] && continue
    local env_str
    env_str=$(pid_environ_all "$pid" 2>/dev/null || true)
    [ -z "$env_str" ] && continue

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
  done <<< "$pids"

  # Method 2: Claude Code keeps sessions centrally, not in a project-local
  # .claude/ dir — ~/.claude/projects/<encoded-cwd>/<session-id>.jsonl,
  # where encoded-cwd replaces every non-alphanumeric character with "-".
  # Prefer the exact session via CLAUDE_CODE_SESSION_ID (Linux only) since
  # multiple panes can share a cwd; fall back to most-recently-modified.
  while read -r pid; do
    [ -z "$pid" ] && continue
    local cwd
    cwd=$(pid_cwd "$pid" 2>/dev/null || true)
    [ -z "$cwd" ] && continue

    local encoded_cwd project_dir
    encoded_cwd=$(echo "$cwd" | sed 's/[^a-zA-Z0-9]/-/g')
    project_dir="$HOME/.claude/projects/$encoded_cwd"
    [ -d "$project_dir" ] || continue

    local session_id
    session_id=$(pid_env_var "$pid" "CLAUDE_CODE_SESSION_ID" 2>/dev/null || true)
    if [ -n "$session_id" ] && [ -f "$project_dir/$session_id.jsonl" ]; then
      echo "$project_dir/$session_id.jsonl"
      return 0
    fi

    session_file=$(ls -t "$project_dir"/*.jsonl 2>/dev/null | head -n1)
    if [ -n "$session_file" ] && [ -f "$session_file" ]; then
      echo "$session_file"
      return 0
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
  local pane_id="${2:-}"

  if [ ! -f "$session_file" ]; then
    echo "none"
    return 0
  fi

  local state
  # Use jq if available, otherwise grep
  if command -v jq >/dev/null 2>&1; then
    state=$(_claude_get_state_jq "$session_file")
  else
    state=$(_claude_get_state_grep "$session_file")
  fi

  # A background shell (fire-and-forget bash command) has no pending
  # tool_use in the transcript — the visible turn ends normally while it
  # keeps running, so the log alone says "idle" even though work is still
  # in flight. Claude Code prints "N shell(s) still running" in its own
  # status line footer when that's the case; that's the only place this
  # is currently observable, so check the pane's rendered screen for it.
  if [ "$state" = "idle" ] && [ -n "$pane_id" ] && _claude_has_background_shell "$pane_id"; then
    state="background"
  fi

  echo "$state"
}

_claude_has_background_shell() {
  local pane_id="$1"
  tmux capture-pane -t "$pane_id" -p 2>/dev/null | tail -15 | grep -qiE '[0-9]+ shells? still running'
}

_claude_get_state_jq() {
  local session_file="$1"
  local last_msg

  # Claude Code nests role/content under .message, not at the top level —
  # top-level .type is "user"/"assistant" for real turns, but also
  # "attachment"/"file-history-snapshot"/"permission-mode"/etc. for
  # bookkeeping entries interleaved in the log, which must be skipped or
  # the "last line" is often a bookkeeping entry, not the real last turn.
  last_msg=$(tail -n 50 "$session_file" 2>/dev/null | jq -s '
    [.[] | select(.type == "user" or .type == "assistant")] |
    sort_by(.timestamp // "") |
    last
  ')

  if [ -z "$last_msg" ] || [ "$last_msg" = "null" ]; then
    echo "idle"
    return 0
  fi

  local role
  role=$(echo "$last_msg" | jq -r '.message.role // .type // "none"')

  case "$role" in
    user)
      echo "thinking"
      ;;
    assistant)
      # A pending tool_use content block means a tool is currently running
      local has_tool_calls
      has_tool_calls=$(echo "$last_msg" | jq -r '[.message.content[]? | select(.type == "tool_use")] | length')

      if [ "$has_tool_calls" -gt 0 ] 2>/dev/null; then
        echo "working"
        return 0
      fi

      local stop_reason
      stop_reason=$(echo "$last_msg" | jq -r '.message.stop_reason // "none"')
      case "$stop_reason" in
        tool_use) echo "working" ;;
        refusal) echo "error" ;;
        *) echo "idle" ;;
      esac
      ;;
    *)
      echo "idle"
      ;;
  esac
}

_claude_get_state_grep() {
  local session_file="$1"
  local last_line

  # Only consider real turns (top-level "type":"user"/"assistant") — the
  # log also interleaves bookkeeping entries (attachment, permission-mode,
  # file-history-snapshot, ...) that would otherwise be mistaken for the
  # last turn just because they happen to be the last line.
  last_line=$(tail -n 50 "$session_file" 2>/dev/null | grep -E '"type":"user"|"type":"assistant"' | tail -n1)

  if [ -z "$last_line" ]; then
    echo "idle"
    return 0
  fi

  if echo "$last_line" | grep -q '"type":"user"'; then
    echo "thinking"
  elif echo "$last_line" | grep -q '"type":"assistant"'; then
    if echo "$last_line" | grep -q '"type":"tool_use"'; then
      echo "working"
    elif echo "$last_line" | grep -q '"stop_reason":"refusal"'; then
      echo "error"
    else
      echo "idle"
    fi
  else
    echo "idle"
  fi
}

# Get display name
get_name() {
  echo "claude"
}
