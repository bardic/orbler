# Agent Development Guide

## Overview

`orbler` is a tmux plugin that monitors coding agent states (Pi Coding Agent, Claude Code, OpenCode) and displays them in your status bar and HUD.

## Adding a New Agent

### Step 1: Copy the Template

Copy the agent template to your project:

```bash
cp /home/tj/Development/orbler/orbler/agents/claude.sh /home/tj/Development/orbler/orbler/agents/my-agent.sh
```

### Step 2: Implement Required Functions

The agent module must implement four functions:

#### `detect(pids)`
Detect if an agent is running in the given process tree.

**Parameters:**
- `$1` – Space-separated list of pids (or empty for all panes)

**Returns:**
- `0` – Agent found
- `1` – Agent not found

**Implementation tips:**
- Check for `pi` process name (`pi`, `pi-server`, `pi-worker`)
- Check for `CLAUDE_*` environment variables (Claude Code)
- Check for `OPENCODE_*` environment variables (OpenCode)
- Look for session files in `~/.claude-code/sessions/` or `~/.opencode/sessions/`

#### `get_session(pids)`
Find the session file for a given pane.

**Parameters:**
- `$1` – Space-separated list of pids

**Returns:**
- Path to the session JSONL file (empty if not found)

**Implementation tips:**
- Primary location: `~/.claude-code/projects/{project_id}/sessions/*.jsonl`
- Fallback: `~/.opencode/projects/{project_id}/sessions/*.jsonl`
- Use `ls -t` to pick the newest file

#### `get_state(session_file)`
Parse the session file and determine the agent's current state.

**Parameters:**
- `$1` – Path to session file

**Returns:**
- `thinking` – Agent is waiting for LLM response
- `working` – Agent is executing tools or generating code
- `idle` – Agent is waiting for user input
- `error` – Agent encountered an error
- `none` – No session found

**How it works:**
1. Read the last message from the session file
2. Determine state from the message role:
   - `user` → `thinking`
   - `assistant` + `toolUse` → `working`
   - `assistant` + `stop` → `idle`
   - `error` → `error`
3. Handle edge cases (corrupted file, missing file, agent shutdown)

#### `get_name()`
Return the display name for the agent.

**Returns:**
- `pi` – Pi Coding Agent
- `claude` – Claude Code
- `opencode` – OpenCode
- `unknown` – Unknown agent

### Step 3: Test Your Agent

Run the test suite:

```bash
./tests/test_agent_modules.sh
```

### Step 4: Deploy

Ensure the agent module is loaded:

```bash
# In ~/.tmux.conf
tmux run-shell '~/Development/orbler/orbler/orbler.tmux'
```

Then reload:

```bash
tmux source-file ~/.tmux.conf
```

## Configuration Reference

### Core Settings (in `~/.tmux.conf`)

| Setting | Default | Description |
|---------|---------|--------------|
| `@pi_state_interval` | `5` | Polling interval in seconds (seconds between status updates) |
| `@pi_orbs_max` | `5` | Maximum orbs shown in status bar |
| `@pi_hud_key` | `a` | Key to open HUD popup (prefix + a) |
| `@pi_hud_attention_key` | `A` | Key to jump to an agent needing input (prefix + A) |
| `@pi_notify` | `1` | Enable notifications (0 = disable) |
| `@pi_notify_cmd` | `notify-send` | Command to send desktop notifications |

### Environment Variables

| Variable | Purpose |
|----------|----------|
| `CLAUDE_PROJECT_ID` | Project ID for Claude Code sessions |
| `OPENCODE_PROJECT_ID` | Project ID for OpenCode sessions |
| `ORBLER_PI_STATE_INTERVAL` | Custom polling interval (override default) |

## Common Issues

### Agent not detected
- Ensure the agent process is actually running in the tmux pane
- Check that the process name matches (e.g., `pi`, `pi-server`)
- Verify the session file exists at the expected location

### State shows `none`
- The session file may be corrupted or empty
- The agent may have crashed or shut down
- Try restarting the agent and re-running the test suite

### Notifications not firing
- Ensure `notify-send` is available (Linux) or `osascript` is available (macOS)
- Check that the agent transitions from `working` → `idle` (this triggers notifications)

## Architecture

### State Flow

```
Pause → (detect_agents) → get_state() → update_status()
```

1. **Pause** – Agent is paused/waiting for input
2. **Working** – Agent is executing tools/code generation
3. **Thinking** – Agent is waiting for LLM response
4. **Idle** – Agent is waiting for user input after completion
5. **Error** – Agent encountered an error

### Event Sources

- **Pause** – After selecting a pane (via `pane-focus-in` hook)
- **Working** – When an agent transitions to `working` state
- **Idle** – When an agent transitions to `idle` state
- **Error** – When an agent enters `error` state

## Quick Start

1. Clone the repo
2. Add `orbler.tmux` to `~/.tmux.conf`
3. Run `./tests/test_agent_modules.sh` to verify all agents work
4. Start your first agent (e.g., `pi`)
5. Watch the status bar and HUD popup

## Troubleshooting

### Status bar shows `none`
```bash
# Debug: check if any agents are running
ls -la ~/.claude-code/sessions/  # or ~/.opencode/sessions/

# Check if the agent process is actually running
ps aux | grep -i pi
```

### HUD popup not opening
- Install `fzf` for faster search: `brew install fzf` (macOS) or `sudo apt install fzf` (Linux)
- Switch to menu mode: `set -g @pi_hud_mode menu`

### Slow status updates
- Reduce polling frequency: `set -g @pi_state_interval 10`
- Use `#{@pi_orbs}` for real-time updates (already handled by background watcher)

## Migration

To migrate an existing project to use `orbler`:

1. Install the plugin via TPM or by sourcing `orbler.tmux`
2. Ensure each agent has a corresponding `*.sh` module in `agents/`
3. Verify each module implements the four required functions
4. Run the test suite to confirm everything works
5. Adjust configuration in `~/.tmux.conf` as needed

## License

This project is licensed under the Unlicense — see UNLICENSE for details.
