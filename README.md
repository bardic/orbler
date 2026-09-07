# orbler

A tmux plugin that detects the [pi](https://pi.dev) coding agent's harness state and shows it in your status bar. Know at a glance whether pi is **thinking** (waiting for the LLM), **working** (executing tools), or **idle** (waiting for your input).

Inspired by [herdr.dev](https://herdr.dev), but built as a tmux plugin so you don't need to leave your terminal.

## Demo

### Status bar — single active pane
```
🔴 thinking | 14:32
🟡 working  | 14:33
🟢 idle     | 14:34
```

### Status bar — all agents (orbs)
```
🔴🟢🟡🟢🟢 | 14:32
```

### HUD popup (prefix + H)
```
┌─────────────────────────────────────────┐
│ Pi Agent HUD                            │
│ 🟢 idle | 0:1.1* | ~/dev/holster       │
│ 🟢 idle | 0:1.2  | ~/dev/holster       │
│ 🔴 thinking | 0:3.1* | ~/dev/hud       │
└─────────────────────────────────────────┘
```

### Attention popup (prefix + A)
```
┌─────────────────────────────────────────┐
│ Attention Needed                        │
│ 🟢 idle | 0:1.1* | ~/dev/holster       │  ← needs your input!
│ 🟢 idle | 0:1.2  | ~/dev/holster       │  ← needs your input!
└─────────────────────────────────────────┘
```

## Features

- **Status bar indicator** — shows the active pane's pi state in real-time
- **Full HUD popup** (`prefix + H`) — see all running pi agents across all panes, sorted by urgency
- **Attention-only popup** (`prefix + A`) — quickly jump to agents that finished and need your input
- **Desktop notifications** — get notified when an agent finishes work (busy → idle)
- **Per-pane detection** — works across multiple tmux sessions and windows

## Installation

### Using [TPM](https://github.com/tmux-plugins/tpm) (recommended)

1. Add plugin to your `~/.tmux.conf`:
   ```tmux
   set -g @plugin 'tj/orbler'
   ```

2. Reload tmux config: `tmux source-file ~/.tmux.conf`

3. Install plugin: press `prefix + I` (capital I)

**Supported agents:** pi, Claude Code, OpenCode (auto-detected)

### Manual

Clone this repo and add to your `~/.tmux.conf`:

```tmux
run-shell '~/path/to/orbler/orbler.tmux'
```

Then reload: `tmux source-file ~/.tmux.conf`

## Usage

### Status Bar — Active Pane

The plugin exposes two global tmux options that track the **currently active pane**:

- `#{@pi_state}` — raw state text: `thinking`, `working`, `idle`, `error`, or `none`
- `#{@pi_state_symbol}` — emoji symbol for the current state

Add them to your status format:

```tmux
set -g status-right '#{@pi_state_symbol} #{@pi_state} | %H:%M'
```

The state updates automatically when you focus a different pane or window.

### Status Bar — All Agents (Orbs)

Show a compact row of orbs for **all running pi agents** across all panes. Sorted by urgency (error → idle → working → thinking). Excess agents show as `+`.

**Option 1: Real-time via watcher** (updates every 2s, recommended):
```tmux
set -g status-right '#{@pi_orbs} | %H:%M'
```

**Option 2: Accurate via shell** (updates every `status-interval`, default 15s):
```tmux
set -g status-right '#(~/path/to/orbler/scripts/pi_orbs.sh 5) | %H:%M'
```

Both produce output like: `🔴🟢🟡🟢🟢+ | 14:32`

Change the max number of orbs:
```tmux
set -g @pi_orbs_max 6
```

### Per-Pane Status

If you want the status to reflect **each individual pane** (not just the active one), use the command directly in your status format:

```tmux
set -g status-right '#(~/path/to/orbler/scripts/pi_status.sh #{pane_id}) | %H:%M'
```

This evaluates once per `status-interval` (default 15s). Set it lower if you want faster updates:

```tmux
set -g status-interval 5
```

### HUD Popup — See All Agents

Press `prefix + H` to open a popup listing all pi agents across all tmux panes, sorted by urgency:

| State | Symbol | Meaning |
|-------|--------|---------|
| `idle` | 🟢 | Agent finished, waiting for your input |
| `error` | ⚠️ | Agent encountered an error |
| `working` | 🟡 | Agent is executing tools |
| `thinking` | 🔴 | Agent is waiting for LLM response |

Navigate with `↑/↓`, press `Enter` to jump to that pane, or `Ctrl-C` to close.

Requires **fzf** for the interactive popup. If fzf is not installed, falls back to a tmux menu.

**Mouse shortcut:** Click the orb area in the status bar (left-click on the orbs) to open the full HUD directly — no keyboard shortcut needed.

### Attention Popup — Agents Needing Input

Press `prefix + A` to open a popup showing only agents that are **idle** or **error** — the ones that need your attention. This is perfect when you have multiple agents running in background panes and want to quickly check which ones finished.

**Mouse shortcut:** Right-click the orb area in the status bar to open the attention-only popup.

### Notifications

When enabled (default), a background watcher polls all panes and sends a desktop notification when a pane transitions from `thinking` or `working` to `idle`.

Works on Linux with `notify-send` out of the box. You can also provide a custom hook:

```tmux
set -g @pi_notify_cmd "my-custom-notifier"
```

Or disable notifications entirely:

```tmux
set -g @pi_notify 0
```

## Configuration

All options use the `@` prefix convention:

| Option | Default | Description |
|--------|---------|-------------|
| `@pi_state_interval` | `2` | Polling interval in seconds (background watcher) |
| `@pi_state_symbol_thinking` | `🔴` | Symbol when pi is waiting for LLM response |
| `@pi_state_symbol_working` | `🟡` | Symbol when pi is executing tools |
| `@pi_state_symbol_idle` | `🟢` | Symbol when pi is waiting for user input |
| `@pi_state_symbol_error` | `⚠️` | Symbol when pi encountered an error |
| `@pi_state_symbol_none` | ` ` | Symbol when no pi is detected in the pane |
| `@pi_state_format` | `#{pi_symbol} #{pi_state}` | Format string for status bar |
| `@pi_orbs_max` | `5` | Max number of orbs to show in `#{@pi_orbs}` |
| `@pi_hud_mouse_click` | `1` | Enable left-click on status-right orbs to open HUD |
| `@pi_hud_mouse_right_click` | `1` | Enable right-click on status-right orbs for attention popup |
| `@pi_notify` | `1` | Enable desktop notifications on busy→idle transitions |
| `@pi_notify_cmd` | `notify-send` | Notification command |
| `@pi_hud_key` | `H` | Keybinding to open the full HUD popup (prefix + H) |
| `@pi_hud_attention_key` | `A` | Keybinding to open attention popup (prefix + A) |
| `@pi_hud_mode` | `popup` | Default HUD mode: `popup`, `menu`, `window`, or `split` |

Example `~/.tmux.conf` overrides:

```tmux
set -g @pi_state_symbol_thinking "⏳"
set -g @pi_state_symbol_idle "✅"
set -g @pi_hud_key "p"        # prefix + p for HUD
set -g @pi_hud_attention_key "n"  # prefix + n for attention
set -g @pi_notify 0
```

### HUD Modes

| Mode | Behavior |
|------|----------|
| `popup` | Opens a temporary popup overlay (default, requires fzf) |
| `menu` | Opens a tmux native menu (no fzf required) |
| `window` | Opens a new tmux window with a persistent live HUD |
| `split` | Opens a split pane with a persistent live HUD |

## How It Works

The plugin detects pi's state by:

1. **Finding the pi process** in each pane's process tree:
   - Checks child processes for `PI_CODING_AGENT=true` in `/proc/<pid>/environ`
   - Checks the main harness process by reading `/proc/<pid>/cmdline` for `argv[0] == "pi"`
2. **Reading the session file** from `PI_SESSION_FILE` (on child processes) or locating it via the harness's working directory
3. **Parsing the JSONL session** to find the current leaf entry on the active branch
4. **Mapping the leaf entry** to a state:
   - `user` message → **thinking** (waiting for LLM)
   - `assistant` with `stopReason: "toolUse"` → **working** (executing tools)
   - `assistant` with `stopReason: "stop"` / `"length"` → **idle** (waiting for input)
   - `toolResult` or `bashExecution` → **thinking** (results sent back to LLM)
   - `compaction` → **working**

The parser uses `jq` if available for accurate tree traversal; otherwise it falls back to a simpler grep-based heuristic.

## Requirements

- tmux 3.2+ (tested on 3.5–3.7)
- Bash 4.0+
- `fzf` (optional, for the interactive HUD popup — falls back to tmux menu without it)
- `jq` (optional, recommended for accurate session parsing)
- Linux: `notify-send` (libnotify) for notifications
- **Linux only** — relies on `/proc` for process inspection

## Troubleshooting

### State shows `none` even though pi is running

1. Check that pi is running inside the tmux pane (not in a separate terminal).
2. Verify the pi process is visible in the pane's process tree:
   ```bash
   tmux list-panes -t %4 -F '#{pane_pid}' | xargs -I{} ps -o pid,cmd --ppid {}
   ```
3. Make sure `jq` is installed for reliable parsing.

### Notifications not working

1. Check that `@pi_notify` is set to `1`.
2. Verify your notification command works standalone:
   ```bash
   notify-send "Test" "Message"
   ```
3. On some Linux setups, `notify-send` from a tmux background process may not reach the user's DBus session. Try setting a custom hook:
   ```tmux
   set -g @pi_notify_cmd "export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id - u)/bus; notify-send"
   ```

### Status updates feel slow

- For per-pane status, lower `status-interval`.
- For active-pane status, the hooks update instantly on pane focus. The background watcher also polls every 2s.

### HUD popup doesn't open

- Check that fzf is installed (`which fzf`). If not, the plugin falls back to a tmux menu.
- Some terminals may not support tmux popups. Try a different `@pi_hud_mode`:
  ```tmux
  set -g @pi_hud_mode menu
  ```

## License

MIT

## Theme Support

The plugin automatically detects your tmux theme colors and applies them to popups and menus.

### Auto-Detected Themes

- **Dracula** - Purple accent on dark background
- **Catppuccin** - Lavender accent on dark background  
- **Nord** - Purple accent on blue-gray background
- **Gruvbox** - Red accent on dark brown background
- **Tokyo Night** - Purple accent on dark blue background

### Manual Override

Add these to your `~/.tmux.conf` **before** loading the plugin:

```tmux
# Popup colors
set -g @pi_hud_bg "#282a36"        # Background
set -g @pi_hud_fg "#f8f8f2"        # Foreground

# Menu colors
set -g @pi_hud_menu_bg "#282a36"           # Menu background
set -g @pi_hud_menu_fg "#f8f8f2"           # Menu foreground
set -g @pi_hud_menu_highlight "#bd93f9"    # Selected row highlight

# Or use theme variables (works with popular themes)
# set -g @thm_bg "#282a36"
# set -g @thm_fg "#f8f8f2"
```

### Example: Dracula Theme

```tmux
set -g @theme "dracula"
set -g @pi_hud_bg "#282a36"
set -g @pi_hud_fg "#f8f8f2"
set -g @pi_hud_menu_highlight "#bd93f9"
set -g @plugin 'tj/orbler'
```

### Example: Catppuccin Mocha

```tmux
set -g @theme "catppuccin-mocha"
set -g @pi_hud_bg "#1e1e2e"
set -g @pi_hud_fg "#cdd6f4"
set -g @pi_hud_menu_highlight "#cba6f7"
set -g @plugin 'tj/orbler'
```

### Disable Theme Colors

Use tmux defaults:

```tmux
set -g @pi_hud_bg "default"
set -g @pi_hud_fg "default"
```


## Theme Customization

The plugin automatically detects your tmux theme colors and applies them to popups and menus.

### Auto-Detection

The plugin reads colors from:
- Popular themes: Dracula, Catppuccin, Nord, Gruvbox, TokyoNight
- tmux built-in options: `status-style`, `status-bg`, `status-fg`
- Theme variables: `@thm_*`, `@dracula_*`, `@catppuccin_*`, etc.

### Manual Override

Add these to your `~/.tmux.conf` **before** loading the plugin:

```tmux
# Popup colors
set -g @pi_hud_bg "#282a36"      # Background
set -g @pi_hud_fg "#f8f8f2"      # Foreground

# Menu colors
set -g @pi_hud_menu_bg "#282a36"        # Menu background
set -g @pi_hud_menu_fg "#f8f8f2"        # Menu foreground
set -g @pi_hud_menu_highlight "#bd93f9" # Selected row highlight

# Example: Dracula theme
set -g @pi_hud_bg "#282a36"
set -g @pi_hud_fg "#f8f8f2"
set -g @pi_hud_menu_bg "#282a36"
set -g @pi_hud_menu_fg "#f8f8f2"
set -g @pi_hud_menu_highlight "#bd93f9"

# Example: Catppuccin Mocha
set -g @pi_hud_bg "#1e1e2e"
set -g @pi_hud_fg "#cdd6f4"
set -g @pi_hud_menu_bg "#1e1e2e"
set -g @pi_hud_menu_fg "#cdd6f4"
set -g @pi_hud_menu_highlight "#cba6f7"

# Example: Nord
set -g @pi_hud_bg "#2e3440"
set -g @pi_hud_fg "#eceff4"
set -g @pi_hud_menu_bg "#2e3440"
set -g @pi_hud_menu_fg "#eceff4"
set -g @pi_hud_menu_highlight "#b48ead"
```

### Test Current Theme Detection

```bash
~/path/to/orbler/scripts/theme.sh
```

Outputs detected colors:
```
bg=#1e1e2e
fg=#cdd6f4
highlight=#cba6f7
border=#6c7086
```
