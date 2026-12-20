#!/usr/bin/env bash
#
# Agent Module Template
# Copy this file to agents/<name>.sh and implement the functions.
#
# Modules are sourced by scripts/detect_agents.sh with scripts/lib.sh
# already loaded, so its helpers are available: pid_argv0_is,
# pid_env_var, pid_cwd, pid_cmdline, pid_ppid, newest_jsonl,
# session_state, format_subagent_count, sidecar_field, has_cmd, and the
# constants SESSION_TAIL_LINES / SUBAGENT_STALE_SEC.
# Keep modules bash-3.2-safe (no associative arrays), and prefix private
# helpers with _<name>_: every module is sourced into the same shell.
#

# Detect if this agent is running in the given process tree
# Args: $1 = newline-separated PIDs of the pane's process tree
# Returns: 0 if agent found, 1 otherwise
detect() {
  local pids="$1" pid
  while read -r pid; do
    [ -z "$pid" ] && continue
    pid_argv0_is "$pid" my-agent && return 0
  done <<< "$pids"
  return 1
}

# Get the session file or identifier for this agent
# Args: $1 = newline-separated PIDs
# Output: session file path or identifier (must not contain ':')
# Returns: 0 if found, 1 otherwise
get_session() {
  return 1
}

# Parse the agent's state from its session
# Args: $1 = session (from get_session), $2 = pane id (optional; for
#       modules that need the pane's rendered screen)
# Output: thinking | working | background | idle | error | none
#   (background = the turn ended but work it started is still running)
# For a JSONL session: session_state "$1" _my_agent_state_jq _my_agent_state_grep
get_state() {
  echo "none"
}

# Short display name, e.g. "pi", "claude"
get_name() {
  echo "unknown"
}

# OPTIONAL: extra text for the HUD row, e.g. "+2 subagents". Only called
# when the caller asks for detail (ORBLER_DETAIL=1: the HUD and the
# watcher).
# Args: $1 = session, $2 = pane id
# get_detail() {
#   format_subagent_count 0
# }

# OPTIONAL: one line per running subagent, for the sidebar. Only called
# with ORBLER_DETAIL=1. Each record must stay free of ':' and \x1e.
# Args: $1 = session, $2 = pane id
# get_subagents() {
#   :
# }

# OPTIONAL: token count for the agent (context size, as the agent reports
# it). Only called with ORBLER_DETAIL=1; digits only reach the caller.
# Args: $1 = session, $2 = pane id
# get_tokens() {
#   :
# }
