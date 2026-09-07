# Multi-Agent Support

tmux-agent-hud now supports multiple coding agent harnesses through a modular architecture.

## Architecture

```
tmux-agent-hud/
├── agents/
│   ├── template.sh    # Template for adding new agents
│   └── pi.sh          # Pi Coding Agent module (reference implementation)
├── scripts/
│   ├── detect_agents.sh  # Core detection logic (agent-agnostic)
│   ├── pi_state.sh       # Backwards-compatible state detection
│   ├── pi_hud.sh         # Multi-agent HUD generation
│   └── ...
└── AGENTS.md         # This file
```

## How It Works

1. **Agent Detection**: The `detect_agents.sh` script iterates through all modules in `agents/`
2. **Modular Parsers**: Each agent module implements detection, session lookup, and state parsing
3. **Unified Interface**: All agents report state in a common format (thinking/working/idle/error)
4. **Backwards Compatible**: Existing scripts continue to work with the pi agent

## Adding Support for a New Agent

1. Copy `agents/template.sh` to `agents/<agent-name>.sh`
2. Implement the four required functions
3. Test with `scripts/detect_agents.sh <pane_id>`

### Agent Module Interface

```bash
# agents/<agent-name>.sh

# Detect if agent is running in given PIDs
detect() {
  local pids="$1"
  # Check process cmdline, environment, or files
  # Return 0 if found, 1 otherwise
  return 0
}

# Get session file/identifier
get_session() {
  local pids="$1"
  # Return session file path or identifier
  echo "/path/to/session"
  return 0
}

# Parse state from session
get_state() {
  local session="$1"
  # Return: thinking | working | idle | error | none
  echo "thinking"
}

# Get display name
get_name() {
  echo "agent-name"
}
```

### Example: Adding Claude Code Support

```bash
# agents/claude.sh
detect() {
  local pids="$1"
  while read -r pid; do
    ps -p "$pid" -o args= 2>/dev/null | grep -q "claude-code" && return 0
  done <<< "$pids"
  return 1
}

get_session() {
  # Claude Code uses ~/.claude-code/sessions/
  ls -t ~/.claude-code/sessions/*.json 2>/dev/null | head -n1
}

get_state() {
  local session="$1"
  [ ! -f "$session" ] && echo "none" && return
  
  # Parse Claude's session JSON
  local last_role
  last_role=$(jq -r '.messages[-1].role' "$session" 2>/dev/null)
  
  case "$last_role" in
    user) echo "thinking" ;;
    assistant) echo "idle" ;;
    *) echo "working" ;;
  esac
}

get_name() {
  echo "claude"
}
```

## Current Agent Modules

| Agent | Module | Status |
|-------|--------|--------|
| Pi Coding Agent | `pi.sh` | ✅ Full support |
| Claude Code | _template_ | 📝 Needs implementation |
| Cursor | _template_ | 📝 Needs implementation |
| Aider | _template_ | 📝 Needs implementation |

## State Model

All agents map their internal state to a common model:

| State | Meaning | Example |
|-------|---------|---------|
| `thinking` | Waiting for LLM response | User sent message, awaiting reply |
| `working` | Executing tools/actions | Running bash, reading files |
| `idle` | Waiting for user input | Response complete, ready for next task |
| `error` | Error or aborted | Tool failure, connection lost |

## Testing Your Agent Module

```bash
# Get a pane ID with the agent running
tmux list-panes -F '#{pane_id}'

# Test detection
./scripts/detect_agents.sh %0

# Should output: agent-name:session-path:state
# Example: pi:/home/user/.pi/agent/sessions/xxx.jsonl:idle
```

## Contributing Agent Modules

Please submit agent modules as PRs to `agents/<name>.sh`. Include:
- Detection logic (process/env/file checks)
- Session file lookup (if applicable)
- State parsing (JSON, log files, or API)
- Test instructions


## Supported Agents

### ✅ Pi Coding Agent (`pi.sh`)
- **Detection**: `PI_CODING_AGENT` env var, `pi` process name
- **Sessions**: `~/.pi/agent/sessions/*.jsonl`
- **State**: Full support (thinking/working/idle/error)

### ✅ Claude Code (`claude.sh`)
- **Detection**: `claude-code` process, `CLAUDE_*` env vars
- **Sessions**: `~/.claude/projects/{id}/sessions/*.jsonl` or `~/.claude-code/sessions/*.jsonl`
- **State**: Parses role (user/assistant/tool_use) and tool calls

### ✅ OpenCode (`opencode.sh`)
- **Detection**: `opencode` process, `OPENCODE_*` env vars
- **Sessions**: `~/.opencode/sessions/*.jsonl`
- **State**: Parses role and stop_reason

### 📝 Template (`template.sh`)
- Copy and customize for your agent

## Testing Your Agent

```bash
# Test detection in a specific pane
./scripts/detect_agents.sh %0

# Expected output format:
# agent-name:session-path:state
# Example: pi:/home/user/.pi/agent/sessions/xxx.jsonl:idle
```
