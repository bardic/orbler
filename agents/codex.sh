#!/usr/bin/env bash
#
# Codex CLI Agent Module
# Reads sessions written by OpenAI's Codex CLI (the Rust `codex` agent).
#
# Sessions: $CODEX_HOME/sessions/YYYY/MM/DD/rollout-*.jsonl (default
# ~/.codex), one JSONL per thread. The first line is session_meta: its
# payload.cwd is the project directory and payload.id the thread id.
# Subagent threads are rollouts of their own whose session_meta names the
# spawning thread in payload.parent_thread_id.
#

# How recent a rollout must be to belong to this pane: a running Codex
# appends to its file constantly, so an older one is another session.
CODEX_LOOKBACK_MIN=1440

detect() {
  local pids="$1" pid
  while read -r pid; do
    [ -z "$pid" ] && continue
    pid_argv0_is "$pid" codex && return 0
  done <<< "$pids"
  return 1
}

# One string field of a rollout's session_meta line (payload.<key>).
_codex_meta() {
  local line
  line=$(head -n1 "$1" 2>/dev/null || true)
  [ -n "$line" ] || return 0
  if has_cmd jq; then
    printf '%s' "$line" | jq -r --arg k "$2" '.payload[$k] // empty' 2>/dev/null
  else
    printf '%s' "$line" | sed -n 's/.*"'"$2"'":"\([^"]*\)".*/\1/p'
  fi
}

# Recently written rollout files, NUL-separated.
_codex_rollouts() {
  find "${CODEX_HOME:-$HOME/.codex}/sessions" -type f -name 'rollout-*.jsonl' \
    -mmin "-$CODEX_LOOKBACK_MIN" -print0 2>/dev/null
}

# Newest rollout of a thread started in cwd.
_codex_session_for() {
  local cwd="$1" f best=""
  while IFS= read -r -d '' f; do
    # A subagent thread belongs to its parent's pane, not to one of its own.
    [ -z "$(_codex_meta "$f" parent_thread_id)" ] || continue
    [ "$(_codex_meta "$f" cwd)" = "$cwd" ] || continue
    if [ -z "$best" ] || [ "$f" -nt "$best" ]; then
      best="$f"
    fi
  done < <(_codex_rollouts)
  [ -n "$best" ] && printf '%s' "$best"
}

get_session() {
  local pids="$1" pid cwd found
  while read -r pid; do
    [ -z "$pid" ] && continue
    cwd=$(pid_cwd "$pid" 2>/dev/null || true)
    [ -z "$cwd" ] && continue
    found=$(_codex_session_for "$cwd" || true)
    [ -n "$found" ] && { printf '%s\n' "$found"; return 0; }
  done <<< "$pids"
  return 1
}

# The turn state of a rollout: thinking | working | idle | error.
# jq turns the tail into facts (mark/call/done/note), the loop folds them:
# a turn is open after task_started until task_complete/turn_aborted, and a
# tool call is pending until its output arrives.
_codex_state() {
  local kind type extra
  local turn=0 pending=0 mark="" mark_err="" note=""
  while IFS=$'\t' read -r kind type extra; do
    case "$kind" in
      mark)
        case "$type" in
          started) turn=1; pending=0 ;;
          complete) turn=0; mark=complete; mark_err="$extra" ;;
          aborted) turn=0; mark=aborted ;;
        esac ;;
      call) pending=$((pending + 1)) ;;
      done) [ "$pending" -gt 0 ] && pending=$((pending - 1)) ;;
      note) note="$type" ;;
    esac
  done < <(_codex_facts "$1")

  if [ "$turn" = 1 ]; then
    if [ "$pending" -gt 0 ]; then echo working; else echo thinking; fi
  elif [ "$mark" = complete ]; then
    if [ "$mark_err" = err ]; then echo error; else echo idle; fi
  elif [ "$mark" = aborted ]; then
    echo idle
  elif [ "$pending" -gt 0 ]; then
    echo working
  elif [ "$note" = error ]; then
    echo error
  elif [ "$note" = user ] || [ "$note" = model ]; then
    echo thinking
  else
    echo idle
  fi
}

# The tail as TSV facts, oldest first. jq knows JSON; a short line (still
# being written) is skipped, not fatal.
_codex_facts() {
  local file="$1"
  if has_cmd jq; then
    tail -n "$SESSION_TAIL_LINES" "$file" 2>/dev/null | jq -R -r '
      fromjson? // empty
      | select(.type == "event_msg" or .type == "response_item")
      | (.payload // {}) as $p
      | if .type == "event_msg" then
          if $p.type == "task_started" then "mark\tstarted"
          elif $p.type == "task_complete" then
            "mark\tcomplete\t\(if $p.error == null then "ok" else "err" end)"
          elif $p.type == "turn_aborted" then "mark\taborted"
          elif ($p.type == "exec_command_begin" or $p.type == "patch_apply_begin"
                or $p.type == "mcp_tool_call_begin") then "call\t\($p.call_id)"
          elif ($p.type == "exec_command_end" or $p.type == "patch_apply_end"
                or $p.type == "mcp_tool_call_end") then "done\t\($p.call_id)"
          elif $p.type == "user_message" then "note\tuser"
          elif ($p.type == "agent_message" or $p.type == "agent_reasoning") then "note\tmodel"
          elif ($p.type == "error" or $p.type == "stream_error") then "note\terror"
          else empty end
        else
          if ($p.type == "function_call" or $p.type == "custom_tool_call"
              or $p.type == "local_shell_call") then "call\t\($p.call_id)"
          elif ($p.type == "function_call_output" or $p.type == "custom_tool_call_output") then "done\t\($p.call_id)"
          else empty end
        end
    ' 2>/dev/null
  else
    _codex_facts_grep "$file"
  fi
}

# Without jq: the last interesting line, as one approximating fact.
_codex_facts_grep() {
  local last
  last=$(tail -n "$SESSION_TAIL_LINES" "$1" 2>/dev/null | grep -E \
    'task_complete|turn_aborted|task_started|exec_command_begin|patch_apply_begin|mcp_tool_call_begin|"function_call"|"custom_tool_call"|"local_shell_call"|user_message|agent_message|agent_reasoning|"error"' \
    | tail -n1)
  case "$last" in
    *'"error":'*'null'*) echo $'mark\tcomplete\tok' ;;
    *task_complete*) echo $'mark\tcomplete\terr' ;;
    *turn_aborted*) echo $'mark\taborted' ;;
    *task_started*) echo $'mark\tstarted' ;;
    *_begin*|*'"function_call"'*|*'"custom_tool_call"'*|*'"local_shell_call"'*) echo $'call\t' ;;
    *user_message*) echo $'note\tuser' ;;
    *agent_message*|*agent_reasoning*) echo $'note\tmodel' ;;
    *'"error"'*) echo $'note\terror' ;;
  esac
}

get_state() {
  local file="$1" state
  [ -f "$file" ] || { echo none; return 0; }
  state=$(_codex_state "$file")
  # Turn over but subagents still running: not "done, waiting on you".
  if [ "$state" = idle ] && [ -n "$(_codex_running_subagents "$file")" ]; then
    state=background
  fi
  echo "$state"
}

# One label per running subagent thread of the session in $1: a child
# rollout whose session_meta names this thread as its parent, still in a
# turn of its own.
_codex_running_subagents() {
  local parent f state label
  parent=$(_codex_meta "$1" id)
  [ -n "$parent" ] || return 0
  while IFS= read -r -d '' f; do
    [ "$f" = "$1" ] && continue
    [ "$(_codex_meta "$f" parent_thread_id)" = "$parent" ] || continue
    state=$(_codex_state "$f")
    case "$state" in idle|error) continue ;; esac
    label=$(_codex_meta "$f" agent_nickname)
    [ -n "$label" ] || label=$(_codex_meta "$f" agent_role)
    [ -n "$label" ] || label=$(_codex_meta "$f" agent_path)
    [ -n "$label" ] || label=subagent
    printf '%s\n' "$label"
  done < <(_codex_rollouts)
}

# Optional module hook: one line per running subagent (the sidebar lists
# them).
get_subagents() {
  _codex_running_subagents "$1"
}

# Optional module hook: tokens of the last model request.
get_tokens() {
  has_cmd jq || return 0
  tail -n "$SESSION_TAIL_LINES" "$1" 2>/dev/null | jq -R -r '
    fromjson? // empty
    | select(.type == "event_msg" and .payload.type == "token_count")
    | .payload.info
    | select(. != null)
    | (.last_token_usage.total_tokens // .total_token_usage.total_tokens // empty)
  ' 2>/dev/null | tail -n1
}

get_name() {
  echo "codex"
}
