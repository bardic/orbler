# orbler

A tmux plugin that shows coding agent state (pi, Claude Code, OpenCode) in your status bar — **thinking**, **working**, **idle**, or **error** — at a glance.

TPM plugin (GitLab — use full URL): **`git@gitlab.com:openbracket/orbler.git`**

## Setup

```tmux
# ~/.tmux.conf — GitLab plugin, use full URL:
set -g @plugin 'git@gitlab.com:openbracket/orbler.git'
```

Then: `tmux source-file ~/.tmux.conf` → press `prefix + I` to install.

### Manual

```tmux
run-shell '~/path/to/orbler/orbler.tmux'
set -g status-right '#{@pi_orbs} | %H:%M'
```

## Usage

Add to `~/.tmux.conf`:

```tmux
set -g status-right '#{@pi_orbs} | %H:%M'
```

**Controls:**
- `prefix + a` — open HUD (all agents)
- `prefix + A` — open live grid view

**Config (optional):**

| Option | Default | Description |
|--------|---------|-------------|
| `@pi_state_interval` | `5` | Poll interval (seconds) |
| `@pi_orbs_max` | `5` | Max orbs in status bar |
| `@pi_hud_key` | `a` | HUD popup keybinding |
| `@pi_grid_key` | `A` | Grid popup keybinding |
| `@pi_notify` | `1` | Enable desktop notifications |
| `@pi_hud_mode` | `popup` | `popup` \| `menu` \| `window` \| `split` |

**Custom symbols:**

```tmux
set -g @pi_state_symbol_thinking "🧠"
set -g @pi_state_symbol_working "🔨"
set -g @pi_state_symbol_idle "✨"
set -g @pi_state_symbol_error "❌"
```

## Requirements

- tmux 3.2+, Bash 4+
- `jq` + `fzf` recommended (menu/popup fallbacks exist without them)
- Linux or macOS

## Development

Agent modules live in `agents/`. Copy `agents/template.sh`, implement `detect()`, `get_session()`, `get_state()`, `get_name()`, then test with `scripts/detect_agents.sh <pane_id>`.

MIT — do what you want.
