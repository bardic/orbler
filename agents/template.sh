#!/usr/bin/env bash
#
# Agent Module Template
# Copy this file to agents/<name>.sh and implement the functions
#

# Detect if this agent is running in the given process tree
# Args: $1 = space-separated list of PIDs to check
# Returns: 0 if agent found, 1 otherwise
detect() {
  local pids="$1"
  # Implement agent-specific detection logic
  return 1
}

# Get the session file or identifier for this agent
# Args: $1 = space-separated list of PIDs
# Output: session file path or identifier
# Returns: 0 if found, 1 otherwise
get_session() {
  local pids="$1"
  # Implement agent-specific session lookup
  return 1
}

# Parse the agent's state from its session/file
# Args: $1 = session file or identifier
# Output: one of: thinking | working | idle | error | none
get_state() {
  local session="$1"
  # Implement agent-specific state parsing
  echo "none"
}

# Get a short display name for this agent
# Output: agent name (e.g., "pi", "claude", "aider")
get_name() {
  echo "unknown"
}
