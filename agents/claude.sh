#!/usr/bin/env bash
#
# Claude Code Agent Module
# Detects Claude Code CLI processes and parses session state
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

# Get the session file for Claude Code.
#
# Sessions live centrally in ~/.claude/projects/<encoded-cwd>/<id>.jsonl,
# where encoded-cwd is the cwd with every non-alphanumeric character
# replaced by "-". Prefer the exact session via CLAUDE_CODE_SESSION_ID
# (Linux only), since several panes can share a cwd; else the newest.
get_session() {
  local pids="$1" pid cwd project_dir session_id session_file

  while read -r pid; do
    [ -z "$pid" ] && continue
    cwd=$(pid_cwd "$pid" 2>/dev/null || true)
    [ -z "$cwd" ] && continue

    project_dir="$HOME/.claude/projects/${cwd//[^a-zA-Z0-9]/-}"
    [ -d "$project_dir" ] || continue

    session_id=$(pid_env_var "$pid" "CLAUDE_CODE_SESSION_ID" 2>/dev/null || true)
    if [ -n "$session_id" ] && [ -f "$project_dir/$session_id.jsonl" ]; then
      echo "$project_dir/$session_id.jsonl"
      return 0
    fi

    session_file=$(newest_jsonl "$project_dir")
    if [ -n "$session_file" ]; then
      echo "$session_file"
      return 0
    fi
  done <<< "$pids"

  return 1
}

# Parse Claude Code state from session file
get_state() {
  local session_file="$1"
  local pane_id="${2:-}"
  local state
  state=$(session_state "$session_file" _claude_get_state_jq _claude_get_state_grep)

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
# the caller asks for detail, ORBLER_DETAIL=1: the HUD and the watcher).
get_detail() {
  format_subagent_count "$(_claude_running_subagents "$1")"
}

# Optional module hook: context tokens of the last assistant turn.
get_tokens() {
  has_cmd jq || return 0
  tail -n "$SESSION_TAIL_LINES" "$1" 2>/dev/null | jq -rs '
    [ .[] | select(.type == "assistant") | .message.usage // empty ] | last
    | if . == null then empty
      else ((.input_tokens // 0) + (.cache_creation_input_tokens // 0)
            + (.cache_read_input_tokens // 0) + (.output_tokens // 0))
      end
  ' 2>/dev/null
}

# Optional module hook: one line per running subagent (the sidebar lists
# them). The meta file names it when Claude Code records a description
# there; otherwise its id is all there is.
get_subagents() {
  local transcript label
  while IFS= read -r transcript; do
    label=$(_claude_subagent_label "${transcript%.jsonl}.meta.json")
    [ -n "$label" ] || label="${transcript##*/agent-}"
    printf '%s\n' "${label%.jsonl}"
  done < <(_claude_running_subagent_files "$1")
}

# A subagent's label from its meta JSON: "description", else "agentType".
_claude_subagent_label() {
  local meta="$1" key label=""
  for key in description agentType; do
    label=$(grep -o "\"$key\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" "$meta" 2>/dev/null \
      | head -n1 | sed 's/.*"\([^"]*\)"$/\1/')
    [ -n "$label" ] && break
  done
  printf '%s' "$label"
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
  _claude_running_subagent_files "$1" | grep -c . || true
}

# Running subagent transcripts of a session, one path per line.
_claude_running_subagent_files() {
  local dir="${1%.jsonl}/subagents"
  local transcript meta
  [ -d "$dir" ] || return 0
  while IFS= read -r transcript; do
    [ -z "$transcript" ] && continue
    meta="${transcript%.jsonl}.meta.json"
    [ -f "$meta" ] || continue
    grep -q '"finished"[[:space:]]*:[[:space:]]*true' "$meta" 2>/dev/null && continue
    printf '%s\n' "$transcript"
  done < <(find "$dir" -maxdepth 1 -name 'agent-*.jsonl' -mmin "-$((SUBAGENT_STALE_SEC / 60))" 2>/dev/null)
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
  # One jq pass for role / has-tool_use / stop_reason.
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
