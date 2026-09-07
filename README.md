# orbler

A tmux plugin that detects coding agent states (pi, Claude Code, OpenCode) and shows them in your status bar. Know at a glance whether your agent is **thinking** (waiting for LLM), **working** (executing tools), or **idle** (waiting for your input).

Inspired by [herdr.dev](https://herdr.dev), but built as a tmux plugin so you don't need to leave your terminal.

## Installation

### Using [TPM](https://github.com/tmux-plugins/tpm) (Recommended)

1. **Add plugin to your `~/.tmux.conf`:**
   ```tmux
   set -g @plugin 'tj/orbler'
   ```

2. **Reload tmux config:**
   ```bash
   tmux source-file ~/.tmux.conf
   ```

3. **Install plugin:** Press `prefix + I` (capital I)

### Manual Installation

Clone this repo and add to your `~/.tmux.conf`:

```tmux
run-shell '~/path/to/orbler/orbler.tmux'
```

Then reload: `tmux source-file ~/.tmux.conf`

### Requirements

- **tmux** 3.2+ (tested on 3.5–3.7)
- **Bash** 4.0+
- **fzf** (optional, for interactive HUD popup — falls back to tmux menu without it)
- **jq** (optional, recommended for accurate session parsing)
- **Linux or macOS**
  - Linux: `notify-send` (libnotify) for notifications
  - macOS: Native Notification Center support via `osascript`

**Supported agents:** pi, Claude Code, OpenCode (auto-detected)

---

## Quick Start

Add this minimal configuration to your `~/.tmux.conf`:

```tmux
# Load orbler
run-shell '~/.tmux/plugins/orbler/orbler.tmux'

# Show orbs in status bar (recommended)
set -g status-right '#{@pi_orbs} | %H:%M'
```

Then reload: `tmux source-file ~/.tmux.conf`

You'll now see colored orbs in your status bar showing all running agents!

### Default Keybindings

- **`prefix + a`** — Open HUD popup (all agents)
- **`prefix + A`** — Open attention popup (agents needing input)
- **Mouse click** on orbs — Open HUD popup
- **Right-click** on orbs — Open attention popup

---

## Demo

### Status Bar — All Agents (Orbs)
```
🔴🟢🟡🟢🟢 | 14:32
```

### Status Bar — Single Active Pane
```
🔴 thinking | 14:32
🟡 working  | 14:33
🟢 idle     | 14:34
```

### HUD Popup (prefix + a)
```
┌─────────────────────────────────────────┐
│ Pi Agent HUD                            │
│ 🟢 idle | 0:1.1* | ~/dev/holster       │
│ 🟢 idle | 0:1.2  | ~/dev/holster       │
│ 🔴 thinking | 0:3.1* | ~/dev/hud       │
└─────────────────────────────────────────┘
```

### Attention Popup (prefix + A)
```
┌─────────────────────────────────────────┐
│ Attention Needed                        │
│ 🟢 idle | 0:1.1* | ~/dev/holster       │  ← needs your input!
│ 🟢 idle | 0:1.2  | ~/dev/holster       │  ← needs your input!
└─────────────────────────────────────────┘
```

---

## Features

- **Status bar indicator** — Shows active pane's agent state in real-time
- **All agents view (orbs)** — Compact row of orbs for all running agents, sorted by urgency
- **Full HUD popup** (`prefix + a`) — See all running agents across all panes
- **Attention-only popup** (`prefix + A`) — Jump to agents that need your input
- **Desktop notifications** — Get notified when an agent finishes (busy → idle)
- **Mouse support** — Click orbs in status bar to open HUD
- **Cross-platform** — Works on Linux and macOS
- **Multi-agent support** — Detects pi, Claude Code, and OpenCode automatically

---

## Usage

### Status Bar — All Agents (Recommended)

Show a compact row of orbs for **all running agents** across all panes. Sorted by urgency (error → idle → working → thinking).

```tmux
set -g status-right '#{@pi_orbs} | %H:%M'
```

Output example: `🔴🟢🟡🟢🟢+ | 14:32`

**Change max orbs:**
```tmux
set -g @pi_orbs_max 6
```

### Status Bar — Active Pane

Track the **currently active pane's** agent state:

```tmux
set -g status-right '#{@pi_state_symbol} #{@pi_state} | %H:%M'
```

- `#{@pi_state}` — Raw state: `thinking`, `working`, `idle`, `error`, or `none`
- `#{@pi_state_symbol}` — Emoji symbol for current state

The state updates automatically when you focus a different pane or window.

### Per-Pane Status

Show each individual pane's state (updates every `status-interval`):

```tmux
set -g status-right '#(~/path/to/orbler/scripts/pi_status.sh #{pane_id}) | %H:%M'
```

For faster updates, lower the interval:
```tmux
set -g status-interval 5
```

---

## Configuration

All options use the `@` prefix:

| Option | Default | Description |
|--------|---------|-------------|
| `@pi_state_interval` | `5` | Polling interval in seconds |
| `@pi_orbs_max` | `5` | Max number of orbs to show |
| `@pi_hud_key` | `a` | HUD popup keybinding (prefix + a) |
| `@pi_hud_attention_key` | `A` | Attention popup keybinding (prefix + A) |
| `@pi_hud_mode` | `popup` | HUD mode: `popup`, `menu`, `window`, `split` |
| `@pi_notify` | `1` | Enable desktop notifications |
| `@pi_notify_cmd` | `notify-send` | Notification command |
| `@pi_hud_mouse_click` | `1` | Enable left-click on orbs for HUD |
| `@pi_hud_mouse_right_click` | `1` | Enable right-click for attention popup |

### Customizing Symbols

```tmux
set -g @pi_state_symbol_thinking "⏳"
set -g @pi_state_symbol_working "⚙️"
set -g @pi_state_symbol_idle "✅"
set -g @pi_state_symbol_error "❌"
```

### Example Configuration

```tmux
# Orbler settings
set -g @pi_orbs_max 6
set -g @pi_state_interval 5
set -g @pi_hud_key "a"
set -g @pi_hud_attention_key "A"
set -g @pi_notify 1

# Custom symbols
set -g @pi_state_symbol_thinking "🧠"
set -g @pi_state_symbol_working "🔨"
set -g @pi_state_symbol_idle "✨"

# Status bar
set -g status-right '#{@pi_orbs} | %H:%M'
```

---

## HUD Modes

| Mode | Behavior |
|------|----------|
| `popup` | Temporary popup overlay (default, requires fzf) |
| `menu` | Native tmux menu (no fzf required) |
| `window` | New tmux window with persistent live HUD |
| `split` | Split pane with persistent live HUD |

Change mode:
```tmux
set -g @pi_hud_mode menu
```

---

## Notifications

Background watcher sends desktop notifications when an agent transitions from busy → idle.

**Disable notifications:**
```tmux
set -g @pi_notify 0
```

**Custom notification command:**
```tmux
set -g @pi_notify_cmd "my-notifier"
```

**macOS:** Uses native `osascript` notifications automatically.

---

## Theme Support

The plugin auto-detects your tmux theme colors and applies them to popups and menus.

### Auto-Detected Themes

- Dracula, Catppuccin, Nord, Gruvbox, Tokyo Night

### Manual Override

Add to `~/.tmux.conf` **before** loading the plugin:

```tmux
# Popup colors
set -g @pi_hud_bg "#282a36"
set -g @pi_hud_fg "#f8f8f2"

# Menu colors
set -g @pi_hud_menu_bg "#282a36"
set -g @pi_hud_menu_fg "#f8f8f2"
set -g @pi_hud_menu_highlight "#bd93f9"
```

### Test Theme Detection

```bash
~/path/to/orbler/scripts/theme.sh
```

---

## How It Works

1. **Process detection** — Finds agent processes in each pane's process tree via `pgrep`
2. **Session file lookup** — Reads the agent's session file (JSONL format)
3. **State parsing** — Determines state from the last message:
   - `user` → **thinking** (waiting for LLM)
   - `assistant` + `toolUse` → **working** (executing tools)
   - `assistant` + `stop` → **idle** (waiting for input)
   - `error` → **error**
4. **State aggregation** — Combines all pane states into orbs for status bar

---

## Troubleshooting

### State shows `none` even though agent is running

1. Verify agent is running inside the tmux pane
2. Check process tree:
   ```bash
   tmux list-panes -t %4 -F '#{pane_pid}' | xargs -I{} ps -o pid,cmd --ppid {}
   ```
3. Install `jq` for reliable parsing

### Notifications not working

**Linux:**
```bash
notify-send "Test" "Message"
```

**macOS:** Should work automatically. Test with:
```bash
osascript -e 'display notification "Test" with title "orbler"'
```

### HUD popup doesn't open

- Install fzf: `brew install fzf` (macOS) or `sudo apt install fzf` (Linux)
- Or switch to menu mode: `set -g @pi_hud_mode menu`

### Status updates feel slow

- Lower `status-interval` for per-pane status
- Use `#{@pi_orbs}` for real-time updates (via background watcher)

---

## License

MIT

## Contributing

Agent modules live in `agents/`. See `agents/template.sh` for the interface.

To add support for a new agent:
1. Copy `agents/template.sh` to `agents/<agent-name>.sh`
2. Implement `detect()`, `get_session()`, `get_state()`, `get_name()`
3. Test with `scripts/detect_agents.sh <pane_id>`

See [AGENTS.md](AGENTS.md) for details.
