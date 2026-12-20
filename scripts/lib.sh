#!/usr/bin/env bash
#
# lib.sh — shared constants and helpers for orbler scripts and agent modules.
#
# Sourced, never run:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
#
# Kept bash-3.2-safe (no associative arrays): agent modules are sourced via
# detect_agents.sh, which macOS may run under its stock /bin/bash.
#
# The constants below are used by the scripts that source this file.
# shellcheck disable=SC2034

ORBLER_VERSION=1.0.0

# ── Defaults ─────────────────────────────────────────────────────────────────
# Single source of truth. orbler.tmux seeds the @pi_* tmux options from these
# (without overriding user values); scripts fall back to them when run
# outside the plugin.

ORBLER_DEFAULT_INTERVAL=5          # @pi_state_interval: seconds between watcher polls
ORBLER_DEFAULT_ORBS_MAX=5          # @pi_orbs_max: orbs shown before a trailing "+"
ORBLER_DEFAULT_NOTIFY=1            # @pi_notify
ORBLER_DEFAULT_NOTIFY_CMD=notify-send
ORBLER_DEFAULT_HUD_KEY=a
ORBLER_DEFAULT_GRID_KEY=A
ORBLER_DEFAULT_HUD_MODE=popup      # popup (fzf) | menu
ORBLER_DEFAULT_HUD_HEIGHT=auto     # rows, or auto = fit rows up to 1/3 of the screen
ORBLER_DEFAULT_SIDEBAR_KEY=S       # @pi_sidebar_key
ORBLER_DEFAULT_SIDEBAR_WIDTH=24    # @pi_sidebar_width: columns
ORBLER_DEFAULT_SIDEBAR_INTERVAL=2  # @pi_sidebar_interval: seconds between checks
ORBLER_DEFAULT_SIDEBAR_MODE=window # @pi_sidebar_mode: window | all
ORBLER_DEFAULT_FRAME_KEY=F         # @pi_frame_key: one global sidebar via a nested frame
ORBLER_DEFAULT_FRAME_PREFIX=auto   # @pi_frame_prefix: the frame's own prefix; auto = the unused one
ORBLER_DEFAULT_WINDOW_BG_MODE=unseen
ORBLER_DEFAULT_WINDOW_BG_ERROR="#fb4934"
ORBLER_DEFAULT_WINDOW_BG_IDLE="#fabd2f"
ORBLER_DEFAULT_WINDOW_BG_BACKGROUND="#83a598"
ORBLER_DEFAULT_OMP_STALE_AFTER=30  # @omp_stale_after: seconds a busy omp state file may go unwritten
ORBLER_DEFAULT_OPENCODE_STALE_AFTER=30  # @opencode_stale_after: same, for OpenCode sidecars

# State symbols — defaults for both @pi_state_symbol_<state> (status text)
# and @pi_orb_symbol_<state> (orbs, HUD, grid). Only "none" differs: the
# status text shows nothing, an orb shows a hollow dot.
ORBLER_DEFAULT_SYMBOL_THINKING="🔴"
ORBLER_DEFAULT_SYMBOL_WORKING="🟡"
ORBLER_DEFAULT_SYMBOL_BACKGROUND="🔵"
ORBLER_DEFAULT_SYMBOL_IDLE="🟢"
ORBLER_DEFAULT_SYMBOL_ERROR="⚠️"
ORBLER_DEFAULT_ORB_SYMBOL_NONE="⚪"

# Agent modules: how many trailing transcript lines to parse for the latest
# turn, and how long an unfinished subagent may go without writing before
# it's presumed dead (crash/kill) rather than running.
SESSION_TAIL_LINES=50
SUBAGENT_STALE_SEC=1800

# Files inside the per-server runtime dir (see orbler_runtime_dir)
ORBLER_PID_FILE=watcher.pid
ORBLER_STATES_FILE=states

has_cmd() {
  command -v "$1" >/dev/null 2>&1
}

# ── tmux ─────────────────────────────────────────────────────────────────────

# Get a global tmux option, or $2 if unset/empty
tmux_get() {
  local value
  value=$(tmux show-option -gqv "$1" 2>/dev/null)
  echo "${value:-$2}"
}

# Store a pane's state as pane options, so #{@pi_state} / #{@pi_state_symbol}
# in a status line resolve to each client's own active pane.
# Usage: set_pane_state <pane_id> <state> [symbol]
set_pane_state() {
  local pane_id="$1" state="$2" symbol="${3:-}"
  if [ "$state" = "none" ]; then
    tmux set-option -pqu -t "$pane_id" @pi_state \; \
         set-option -pqu -t "$pane_id" @pi_state_symbol 2>/dev/null || true
  else
    tmux set-option -pq -t "$pane_id" @pi_state "$state" \; \
         set-option -pq -t "$pane_id" @pi_state_symbol "$symbol" 2>/dev/null || true
  fi
}

# Store a pane's agent name, HUD detail, running subagents and token count
# as @pi_agent / @pi_detail / @pi_subagents / @pi_tokens (one tmux call).
# Empty values are written as empty options: the pane's @pi_state is what
# marks it as an agent pane, so nothing reads them afterwards.
# @pi_subagents is \x1e-separated records. Written by the watcher; read by
# the sidebar.
set_pane_meta() {
  local pane_id="$1" agent="${2:-}" detail="${3:-}" subagents="${4:-}" tokens="${5:-}"
  tmux set-option -pq -t "$pane_id" @pi_agent "$agent" \; \
       set-option -pq -t "$pane_id" @pi_detail "$detail" \; \
       set-option -pq -t "$pane_id" @pi_subagents "$subagents" \; \
       set-option -pq -t "$pane_id" @pi_tokens "$tokens" 2>/dev/null || true
}

# ── Agent states ─────────────────────────────────────────────────────────────
# thinking   — waiting on the LLM
# working    — running a tool
# background — its turn ended, but work it started (background shell,
#              subagents) is still running
# idle       — finished, waiting on you
# error      — failed / refused
# none       — no agent

# Urgency (higher = needs you more): drives orb order, HUD order and which
# state tints a window tab.
urgency_score() {
  case "$1" in
    error)      echo 5 ;;
    idle)       echo 4 ;;
    background) echo 3 ;;
    working)    echo 2 ;;
    thinking)   echo 1 ;;
    *)          echo 0 ;;
  esac
}

is_busy() {
  case "$1" in thinking|working) return 0 ;; esac
  return 1
}

# The agent's turn is over (whether or not background work continues)
is_finished() {
  case "$1" in idle|error|background) return 0 ;; esac
  return 1
}

# Orb symbols, from @pi_orb_symbol_<state>. load_orb_symbols reads them all
# in ONE tmux call; get_symbol then needs no tmux. Call load_orb_symbols
# once near the top of a script — get_symbol runs in $(...) subshells,
# which can't populate a cache for the parent.
ORB_SYM_THINKING="$ORBLER_DEFAULT_SYMBOL_THINKING"
ORB_SYM_WORKING="$ORBLER_DEFAULT_SYMBOL_WORKING"
ORB_SYM_BACKGROUND="$ORBLER_DEFAULT_SYMBOL_BACKGROUND"
ORB_SYM_IDLE="$ORBLER_DEFAULT_SYMBOL_IDLE"
ORB_SYM_ERROR="$ORBLER_DEFAULT_SYMBOL_ERROR"
ORB_SYM_NONE="$ORBLER_DEFAULT_ORB_SYMBOL_NONE"
load_orb_symbols() {
  local t w b i e n
  IFS='|' read -r t w b i e n < <(
    tmux display-message -p '#{@pi_orb_symbol_thinking}|#{@pi_orb_symbol_working}|#{@pi_orb_symbol_background}|#{@pi_orb_symbol_idle}|#{@pi_orb_symbol_error}|#{@pi_orb_symbol_none}' 2>/dev/null || true
  )
  ORB_SYM_THINKING="${t:-$ORBLER_DEFAULT_SYMBOL_THINKING}"
  ORB_SYM_WORKING="${w:-$ORBLER_DEFAULT_SYMBOL_WORKING}"
  ORB_SYM_BACKGROUND="${b:-$ORBLER_DEFAULT_SYMBOL_BACKGROUND}"
  ORB_SYM_IDLE="${i:-$ORBLER_DEFAULT_SYMBOL_IDLE}"
  ORB_SYM_ERROR="${e:-$ORBLER_DEFAULT_SYMBOL_ERROR}"
  ORB_SYM_NONE="${n:-$ORBLER_DEFAULT_ORB_SYMBOL_NONE}"
}

get_symbol() {
  case "$1" in
    thinking)   echo "$ORB_SYM_THINKING" ;;
    working)    echo "$ORB_SYM_WORKING" ;;
    background) echo "$ORB_SYM_BACKGROUND" ;;
    idle)       echo "$ORB_SYM_IDLE" ;;
    error)      echo "$ORB_SYM_ERROR" ;;
    *)          echo "$ORB_SYM_NONE" ;;
  esac
}

# HUD detail text for a running-subagent count ("" for 0)
format_subagent_count() {
  case "${1:-0}" in
    0) ;;
    1) echo "+1 subagent" ;;
    *) echo "+$1 subagents" ;;
  esac
}

# ── Session files (agent modules) ────────────────────────────────────────────

# Most recently modified *.jsonl in a directory (nothing if there is none)
newest_jsonl() {
  ls -t "$1"/*.jsonl 2>/dev/null | head -n1
}

# State from a session file: "none" if it's gone, else <jq_parser> when jq
# is installed, <grep_parser> otherwise. Both get the file as $1.
# Usage: session_state <file> <jq_parser> <grep_parser>
session_state() {
  if [ ! -f "$1" ]; then
    echo none
  elif has_cmd jq; then
    "$2" "$1"
  else
    "$3" "$1"
  fi
}

# ── Processes (Linux /proc, macOS ps/lsof fallback) ──────────────────────────

# Full command line for a pid, space-joined
pid_cmdline() {
  local pid="$1"
  if [ -r "/proc/$pid/cmdline" ]; then
    tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null
  else
    ps -o command= -p "$pid" 2>/dev/null
  fi
}

# First argv token (argv[0]) for a pid
pid_argv0() {
  local pid="$1"
  if [ -r "/proc/$pid/cmdline" ]; then
    tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | head -n1
  else
    ps -o comm= -p "$pid" 2>/dev/null
  fi
}

# True if the basename of the pid's argv[0] is one of the given names.
# Matches the executable, not the whole command line: a substring match
# also hits commands that merely mention the agent (paths, greps, editors)
# and produces phantom agents.
# Usage: pid_argv0_is <pid> <name>...
pid_argv0_is() {
  local argv0 name
  argv0=$(pid_argv0 "$1" 2>/dev/null) || return 1
  argv0="${argv0##*/}"
  shift
  for name in "$@"; do
    [ "$argv0" = "$name" ] && return 0
  done
  return 1
}

# Value of an environment variable for a pid.
# Linux only — macOS does not expose another process's environ without
# elevated privileges, so this returns empty (callers must treat that as
# "unknown", not "unset").
pid_env_var() {
  local pid="$1" name="$2"
  [ -r "/proc/$pid/environ" ] || return 1
  # -F: the name is data, not a regex
  tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -F "${name}=" | cut -d= -f2- | head -n1
}

# Current working directory for a pid
pid_cwd() {
  local pid="$1"
  if [ -L "/proc/$pid/cwd" ]; then
    readlink "/proc/$pid/cwd" 2>/dev/null
    return
  fi
  local line
  line=$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | grep '^n')
  echo "${line#n}"
}

# Parent pid for a pid. Used to walk an agent's process chain to its root.
pid_ppid() {
  local pid="$1"
  if [ -r "/proc/$pid/stat" ]; then
    # Format: pid (comm) state ppid … — comm may contain spaces/parens, so
    # find the token that closes the parens and take the field two after it.
    awk '{ for (i = 1; i <= NF; i++) if ($i ~ /\)$/) { print $(i + 2); exit } }' \
      "/proc/$pid/stat" 2>/dev/null
  else
    ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' '
  fi
}

# ── Pane ↔ pid (batch-friendly) ──────────────────────────────────────────────

# "pane_id pid" lines for every live pane — ONE tmux call. Callers can build
# a lookup table and pass individual pids to detect_agents.sh via ORBLER_PANE_PID,
# saving one `tmux display-message -p -t <pane> #{pane_pid}` per pane.
pane_pids() {
  tmux list-panes -a -F '#{pane_id} #{pane_pid}' 2>/dev/null
}

# The tmux-reported pid of a single pane.
#
# Usage: pane_pid_of <pane_id>
pane_pid_of() {
  local pane_id="$1"
  tmux display-message -p -t "$pane_id" '#{pane_pid}' 2>/dev/null
}

# ── Sidecar files (agent modules) ────────────────────────────────────────────

# Read one field from a JSON sidecar (jq, else grep fallback). Output is
# single-line and empty when the field is absent. Uses has($f), not `// empty`:
# jq's `//` treats `false` as empty, which would misread an "active": false
# sidecar as active. Shared by agents/omp.sh and agents/opencode.sh.
#
# Usage: sidecar_field <file> <field>
sidecar_field() {
  local file="$1" field="$2" value=""
  if has_cmd jq; then
    value=$(jq -r --arg f "$field" 'if has($f) then .[$f] else empty end' "$file" 2>/dev/null || true)
  else
    value=$(grep -o "\"$field\"[[:space:]]*:[[:space:]]*[^,}]*" "$file" 2>/dev/null | head -n1 | sed -E 's/^.*:[[:space:]]*"?([^",}]*).*/\1/')
  fi
  printf '%s' "$value"
}

# Pick the best sidecar among candidates: active preferred, then newest.
# Echoes the winning "file active ts" line. Used by agents/omp.sh and
# agents/opencode.sh get_session so both pick the same way.
#
# Usage: read -r best best_active best_ts < <(sidecar_pick "$best" "$best_active" "$best_ts" "$f" "$factive" "$fts")
sidecar_pick() {
  local cf="$1" ca="$2" ct="$3" ff="$4" fa="$5" ft="$6"
  if [ -z "$cf" ]; then
    printf '%s %s %s\n' "$ff" "$fa" "$ft"
    return 0
  fi
  # An active candidate beats an inactive incumbent.
  if [ "$fa" = "true" ] && [ "$ca" != "true" ]; then
    printf '%s %s %s\n' "$ff" "$fa" "$ft"
    return 0
  fi
  # Same activeness: the newer timestamp wins.
  if [ "$fa" = "$ca" ] && [ "$ft" -gt "$ct" ] 2>/dev/null; then
    printf '%s %s %s\n' "$ff" "$fa" "$ft"
    return 0
  fi
  printf '%s %s %s\n' "$cf" "$ca" "$ct"
}

# Echoes "none" and returns 0 if the sidecar writer pid is missing or dead;
# returns 1 when the pid is alive. The crash / ghost-orb guard shared by
# agents/omp.sh and agents/opencode.sh.
#
# Usage: if sidecar_writer_dead "$pid"; then return 0; fi   # "none" echoed
sidecar_writer_dead() {
  local pid="$1"
  [ -n "$pid" ] && [ "$pid" -gt 0 ] 2>/dev/null || { echo none; return 0; }
  kill -0 "$pid" 2>/dev/null || { echo none; return 0; }
  return 1
}

# TTL fallback for sidecars whose writer's cmdline is unreadable (blind env).
# Echoes "none" and returns 0 when a non-idle sidecar's timestamp is stale;
# returns 1 otherwise so the caller echoes the real state. An idle session
# legitimately stops writing and is never expired here.
#
# Usage: if sidecar_ttl "$state" "$ts" "@opt" "$default"; then return 0; fi
sidecar_ttl() {
  local state="$1" ts="$2" stale_opt="$3" default_stale="$4" stale now
  [ "$state" = "idle" ] && return 1
  [ -n "$ts" ] || return 1
  [ "$ts" -eq "$ts" ] 2>/dev/null || return 1
  stale=$(tmux_get "$stale_opt" "$default_stale")
  now=$(date +%s)
  [ $((now - ts)) -gt "$stale" ] 2>/dev/null || return 1
  echo none
  return 0
}

# ── Runtime dir / watcher ────────────────────────────────────────────────────

# Per-server runtime directory for the watcher's pid and state files.
#
# Lives next to the tmux server's socket (normally /tmp/tmux-$UID/, which
# tmux creates 0700), named after the socket — so each tmux server (-L/-S)
# gets its own watcher and state, and other users can't read or pre-create
# the files.
orbler_runtime_dir() {
  local sock="${TMUX%%,*}"
  if [ -z "$sock" ] || [ ! -S "$sock" ]; then
    sock=$(tmux display-message -p '#{socket_path}' 2>/dev/null || true)
  fi
  [ -n "$sock" ] || return 1
  local dir
  dir="$(dirname "$sock")/orbler-$(basename "$sock")"
  [ -d "$dir" ] || mkdir -m 700 "$dir" 2>/dev/null || true
  # Refuse a directory someone else owns (custom -S socket in a shared dir)
  [ -d "$dir" ] && [ -O "$dir" ] || return 1
  echo "$dir"
}

# True if the watcher recorded in <runtime_dir> is alive
watcher_alive() {
  local pid
  pid=$(cat "$1/$ORBLER_PID_FILE" 2>/dev/null) || return 1
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}
