#!/usr/bin/env bash
#
# Gemini CLI Agent Module
# Reads chat recordings written by Google's Gemini CLI.
#
# Sessions: ${GEMINI_CLI_HOME:-$HOME}/.gemini/tmp/<project-slug>/chats/
# session-*.jsonl, append-only JSONL. The slug comes from projects.json
# ({"/abs/path": "slug"}); the first line of a session is metadata, later
# lines are messages (type user|gemini|info|error|warning) and control
# records ($set, $patch, $rewindTo). Subagent sessions live one directory
# deeper, under their parent's session id, with kind "subagent".
#

# Gemini CLI's config dir. GEMINI_CLI_HOME replaces the home dir entirely.
_gemini_home() {
  printf '%s' "${GEMINI_CLI_HOME:-$HOME}/.gemini"
}

_is_gemini_pid() {
  local pid="$1" cmdline tok
  pid_argv0_is "$pid" gemini && return 0
  # npm installs a node shim: the binary name is an argv token, not argv0.
  cmdline=$(pid_cmdline "$pid" 2>/dev/null || true)
  for tok in $cmdline; do
    case "${tok##*/}" in
      gemini|gemini.js) return 0 ;;
    esac
  done
  return 1
}

detect() {
  local pids="$1" pid
  while read -r pid; do
    [ -z "$pid" ] && continue
    _is_gemini_pid "$pid" && return 0
  done <<< "$pids"
  return 1
}

# One string field of a JSONL file's first line ("" when absent).
_gemini_first() {
  head -n1 "$1" 2>/dev/null \
    | sed -n 's/.*"'"$2"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

# The chats dir of cwd: projects.json maps the absolute path to a slug.
_gemini_chats_dir() {
  local home="$1" cwd="$2" registry="$1/projects.json" slug=""
  [ -f "$registry" ] || return 1
  if has_cmd jq; then
    slug=$(jq -r --arg c "$cwd" '.projects[$c] // empty' "$registry" 2>/dev/null || true)
  else
    slug=$(grep -F "\"$cwd\"" "$registry" 2>/dev/null | head -n1 \
      | sed 's/.*:[[:space:]]*"\([^"]*\)".*/\1/')
  fi
  [ -n "$slug" ] || return 1
  printf '%s' "$home/tmp/$slug/chats"
}

get_session() {
  local pids="$1" pid cwd chats f best=""
  while read -r pid; do
    [ -z "$pid" ] && continue
    cwd=$(pid_cwd "$pid" 2>/dev/null || true)
    [ -z "$cwd" ] && continue
    chats=$(_gemini_chats_dir "$(_gemini_home)" "$cwd" || true)
    [ -n "$chats" ] && [ -d "$chats" ] || continue
    while IFS= read -r -d '' f; do
      # Subagent sessions are their own files, marked in the metadata.
      [ "$(_gemini_first "$f" kind)" = "subagent" ] && continue
      if [ -z "$best" ] || [ "$f" -nt "$best" ]; then
        best="$f"
      fi
    done < <(find "$chats" -maxdepth 1 -type f -name 'session-*.jsonl' -print0 2>/dev/null)
    [ -n "$best" ] && { printf '%s\n' "$best"; return 0; }
  done <<< "$pids"
  return 1
}

# The chat state: thinking | working | idle | error.
#
# A message is only recorded once its stream finishes, so the last effective
# message says it all: user (a prompt or a tool response submitted) means the
# model is being waited on; a gemini message with a tool call that has no
# result yet means a tool is running; a gemini message without one means the
# turn is over. Control records replay: $rewindTo truncates, $patch carries
# late tool results. Legacy single-object .json sessions are not parsed.
_gemini_state() {
  local file="$1" out
  if ! has_cmd jq; then
    _gemini_state_grep "$file"
    return 0
  fi
  out=$(tail -n "$SESSION_TAIL_LINES" "$file" 2>/dev/null | jq -R -s -r '
    def msgs:
      reduce .[] as $r (
        [];
        if $r["$rewindTo"] != null then
          ([.[].id] | index($r["$rewindTo"])) as $i
          | if $i == null then . else .[0:$i + 1] end
        elif $r.id != null
             and ($r.type == "user" or $r.type == "gemini" or $r.type == "error") then
          . + [$r]
        else . end
      );
    # A tool call resolved by a later $patch counts as done.
    def resolved($all; $id):
      [$all[] | (.["$patch"].toolCalls // [])[] | select(.id == $id and .result != null)]
      | length > 0;
    def pending($all):
      [ (.toolCalls // [])[]
        | select(.result == null)
        | select(.status != "success" and .status != "error" and .status != "cancelled")
        | .id
        | select((resolved($all; .)) | not)
      ] | length;

    [ split("\n")[] | fromjson? // empty ] as $all
    | ($all | msgs | last) as $last
    | if $last == null then "idle"
      elif $last.type == "error" then "error"
      elif $last.type == "user" then "thinking"
      elif ($last | pending($all)) > 0 then "working"
      else "idle"
      end
  ' 2>/dev/null | tail -n1)
  printf '%s' "${out:-idle}"
}

# Without jq: the last message-ish line, as a rough guess.
_gemini_state_grep() {
  local last
  last=$(tail -n "$SESSION_TAIL_LINES" "$1" 2>/dev/null \
    | grep -E '"type":"(user|gemini|error)"' | tail -n1)
  case "$last" in
    *'"type":"error"'*) echo error ;;
    *'"type":"user"'*) echo thinking ;;
    *'"toolCalls"'*) echo working ;;
    *'"type":"gemini"'*) echo idle ;;
    *) echo idle ;;
  esac
}

get_state() {
  local file="$1" state
  [ -f "$file" ] || { echo none; return 0; }
  state=$(_gemini_state "$file")
  # Turn over but subagents still running: not "done, waiting on you".
  if [ "$state" = idle ] && [ -n "$(_gemini_running_subagents "$file")" ]; then
    state=background
  fi
  echo "$state"
}

# One label per running subagent of the session in $1. Subagent sessions
# live under <chats>/<parent session id>/; the metadata names them and
# gains a terminateReason when they finish.
_gemini_running_subagents() {
  local session_file="$1" parent dir f label
  parent=$(_gemini_first "$session_file" sessionId)
  [ -n "$parent" ] || return 0
  dir="$(dirname "$session_file")/$parent"
  [ -d "$dir" ] || return 0
  while IFS= read -r -d '' f; do
    grep -q '"terminateReason"' "$f" 2>/dev/null && continue
    label=$(_gemini_first "$f" agentName)
    [ -n "$label" ] || label=$(_gemini_first "$f" objective)
    [ -n "$label" ] || label=subagent
    printf '%s\n' "$label"
  done < <(find "$dir" -maxdepth 1 -type f -name '*.jsonl' \
              -mmin "-$((SUBAGENT_STALE_SEC / 60))" -print0 2>/dev/null)
}

# Optional module hook: one line per running subagent (the sidebar lists
# them).
get_subagents() {
  _gemini_running_subagents "$1"
}

# Optional module hook: context tokens of the last model message.
get_tokens() {
  has_cmd jq || return 0
  tail -n "$SESSION_TAIL_LINES" "$1" 2>/dev/null | jq -R -r '
    fromjson? // empty
    | select(.type == "gemini")
    | .tokens
    | select(. != null)
    | (.total // ((.input // 0) + (.output // 0)))
  ' 2>/dev/null | tail -n1
}

get_name() {
  echo "gemini"
}
