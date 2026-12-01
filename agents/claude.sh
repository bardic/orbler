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

    pid_argv0_is "$pid" claude claude-code && return 0

    # Check environment for Claude Code's entrypoint marker (Linux only)
    local env_str
    env_str=$(pid_env_var "$pid" "CLAUDE_CODE_ENTRYPOINT" 2>/dev/null || true)
    [ "$env_str" = "cli" ] && return 0
  done <<< "$pids"

  return 1
}

# Get the session file for Claude Code
get_session() {
  local pids="$1"
  local session_file=""

  # Method 1: Check for CLAUDE_SESSION_FILE / CLAUDE_PROJECT in the
  # environment (Linux only) — one target var read per pid instead of
  # dumping and grepping the whole environ.
  while read -r pid; do
    [ -z "$pid" ] && continue

    local session_file
    session_file=$(pid_env_var "$pid" "CLAUDE_SESSION_FILE" 2>/dev/null || true)
    if [ -n "$session_file" ] && [ -f "$session_file" ]; then
      echo "$session_file"
      return 0
    fi

    local project_id
    project_id=$(pid_env_var "$pid" "CLAUDE_PROJECT" 2>/dev/null || true)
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
    encoded_cwd="${cwd//[^a-zA-Z0-9]/-}"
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

  # Background work the transcript can't see: the visible turn ends
  # normally ("idle") while it keeps running, so report "background"
  # instead — not "done, waiting on you".
  #  1. Background subagents (Agent tool, run_in_background) — checked
  #     first: it's a cheap file check.
  #  2. Background shells — Claude Code prints "N shell(s) still running"
  #     in its footer; that's the only place it's observable, so check the
  #     pane's rendered screen.
  if [ "$state" = "idle" ]; then
    if [ "$(_claude_running_subagents "$session_file")" -gt 0 ]; then
      state="background"
    elif [ -n "$pane_id" ] && _claude_has_background_shell "$pane_id"; then
      state="background"
    fi
  fi

  echo "$state"
}

# Optional module hook: short extra text for the HUD row (only called when
# ORBLER_DETAIL=1, i.e. by the HUD — not on every watcher poll).
get_detail() {
  format_subagent_count "$(_claude_running_subagents "$1")"
}

# Number of running subagents for a session.
#
# Claude Code writes each subagent's transcript to
#   <session-id>/subagents/agent-<id>.jsonl
# next to the session's own <session-id>.jsonl, plus agent-<id>.meta.json,
# which gains "finished":true when the subagent completes (the key is
# absent while it runs). The mtime guard (SUBAGENT_STALE_SEC) keeps a
# subagent from a crashed or killed session from counting as running
# forever: a live one appends to its transcript on every turn.
_claude_running_subagents() {
  local session_file="$1"
  local dir="${session_file%.jsonl}/subagents"
  local count=0 transcript meta
  if [ -d "$dir" ]; then
    while IFS= read -r transcript; do
      [ -z "$transcript" ] && continue
      meta="${transcript%.jsonl}.meta.json"
      [ -f "$meta" ] || continue
      grep -q '"finished"[[:space:]]*:[[:space:]]*true' "$meta" 2>/dev/null && continue
      count=$((count + 1))
    done < <(find "$dir" -maxdepth 1 -name 'agent-*.jsonl' -mmin "-$((SUBAGENT_STALE_SEC / 60))" 2>/dev/null)
  fi
  echo "$count"
}

# Claude Code's footer (status lines below the prompt) — where the
# "N shells still running" notice appears
CLAUDE_FOOTER_LINES=15
_claude_has_background_shell() {
  local pane_id="$1"
  tmux capture-pane -t "$pane_id" -p 2>/dev/null | tail -n "$CLAUDE_FOOTER_LINES" | grep -qiE '[0-9]+ shells? still running'
}

_claude_get_state_jq() {
  local session_file="$1"
  local last_msg

  # Claude Code nests role/content under .message, not at the top level —
  # top-level .type is "user"/"assistant" for real turns, but also
  # "attachment"/"file-history-snapshot"/"permission-mode"/etc. for
  # bookkeeping entries interleaved in the log, which must be skipped or
  # the "last line" is often a bookkeeping entry, not the real last turn.
  #
  # One jq pass extracting role / has-tool_use / stop_reason in a single
  # pass instead of forking jq 3 times over the same object.
  last_msg=$(tail -n "$SESSION_TAIL_LINES" "$session_file" 2>/dev/null | jq -rs '
    [.[] | select(.type == "user" or .type == "assistant")]
    | sort_by(.timestamp // "")
    | last
    | [
        (.message.role // .type // "none"),
        ([(.message.content[]? | select(.type == "tool_use"))] | length),
        (.message.stop_reason // "none")
      ]
    | @tsv
  ')

  if [ -z "$last_msg" ] || [ "$last_msg" = "null" ]; then
    echo "idle"
    return 0
  fi

  local role has_tool_calls stop_reason
  IFS=$'\t' read -r role has_tool_calls stop_reason <<< "$last_msg"

  case "$role" in
    user)
      echo "thinking"
      ;;
    assistant)
      # A pending tool_use content block means a tool is currently running
      if [ "${has_tool_calls:-0}" -gt 0 ] 2>/dev/null; then
        echo "working"
        return 0
      fi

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
  last_line=$(tail -n "$SESSION_TAIL_LINES" "$session_file" 2>/dev/null | grep -E '"type":"user"|"type":"assistant"' | tail -n1)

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
