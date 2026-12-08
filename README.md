# orbler

A tmux plugin that shows what your coding agents are doing. It supports
pi, Claude Code, OpenCode and omp, puts an orb per agent in the status bar,
and gives you a HUD to jump to whichever one needs you.

| State | Default orb | Meaning |
|-------|:-----------:|---------|
| `error`      | ⚠️ | failed or refused |
| `idle`       | 🟢 | finished, waiting on you |
| `background` | 🔵 | turn ended, but work it started is still running |
| `working`    | 🟡 | running a tool |
| `thinking`   | 🔴 | waiting on the model |

Most urgent first. Orbs, the HUD and window tints all use that order.

## Install

With [TPM](https://github.com/tmux-plugins/tpm) (orbler lives on GitLab, so
use the full URL):

```tmux
set -g @plugin 'git@gitlab.com:openbracket/orbler.git'
set -g status-right '#{@pi_orbs} | %H:%M'
```

Reload (`tmux source-file ~/.tmux.conf`) and press `prefix + I`.

Without TPM:

```tmux
run-shell '~/path/to/orbler/orbler.tmux'
set -g status-right '#{@pi_orbs} | %H:%M'
```

The first load runs `bin/install` once. It sets script permissions, reports
missing optional tools, and connects the state producers for any supported
agent it finds (the [omp hook](#agents) and the [OpenCode plugin](#agents)).
After that, run `bin/install` yourself after updating orbler or installing a
new agent.

**Uninstall:** run `bin/uninstall`, then remove the `@plugin` line. It removes
exactly what `bin/install` recorded in `~/.orbler/manifest.json`.

## Usage

### Status bar

`#{@pi_orbs}` shows one orb per agent pane, most urgent first, up to
`@pi_orbs_max`, then `+`.

The active pane's own state is available too. `#{@pi_state}` and
`#{@pi_state_symbol}` are pane options, so each client sees its own pane:

```tmux
set -g status-right '#{@pi_state_symbol} #{@pi_state} | #{@pi_orbs} | %H:%M'
```

### HUD: `prefix + a`

A popup listing every agent, most urgent first, with its name,
`session:window.pane` and directory. Enter jumps to it. Rows show running
subagents, e.g. `🔵 background (claude +2 subagents)`. It uses fzf, or a
native tmux menu without fzf (or with `@pi_hud_mode menu`).

### Grid: `prefix + A`

A popup with a live, read-only view of every agent pane, each in a box whose
border and title show its state. `1`-`9` jump to that pane, `q` closes. Needs
`python3`. Colours follow your tmux theme.

### Window tabs

orbler sets the window option `@pi_window_bg` when a window needs you, and
unsets it otherwise. Use it in your window format (after your theme):

```tmux
setw -g window-status-format "#{?@pi_window_bg,#[fg=black#,bg=#{@pi_window_bg}],} #I:#W "
```

With the default `@pi_window_bg_mode unseen`, a tab is tinted only when its
agent finished while you weren't looking, and clears once you focus the pane.
`always` tints any finished agent; `off` disables it.

### Notifications

When an agent goes from busy to `idle`, orbler sends a desktop notification
(at most one per pane per 30 s). It tries, in order:

1. `@pi_notify_cmd` (default `notify-send`, may include arguments)
2. macOS `osascript`
3. `$TMUX_AGENT_HUD_NOTIFY_HOOK` (run with the window info and pane id)
4. `mail` to `$NOTIFY_EMAIL`
5. syslog (`logger`)

## Configuration

All optional. Set them in `~/.tmux.conf` before the plugin loads.

| Option | Default | |
|--------|---------|-|
| `@pi_state_interval` | `5` | seconds between polls |
| `@pi_orbs_max` | `5` | orbs shown before `+` |
| `@pi_hud_key` | `a` | HUD key (after prefix) |
| `@pi_grid_key` | `A` | grid key (after prefix) |
| `@pi_hud_mode` | `popup` | `popup` (fzf) or `menu` (tmux menu) |
| `@pi_hud_height` | `auto` | max HUD rows; `auto` fits the list, up to 1/3 of the screen |
| `@pi_notify` | `1` | `0` disables notifications |
| `@pi_notify_cmd` | `notify-send` | see [Notifications](#notifications) |
| `@pi_window_bg_mode` | `unseen` | `unseen`, `always` or `off` |
| `@pi_window_bg_idle` | `#fabd2f` | tab colour: finished |
| `@pi_window_bg_error` | `#fb4934` | tab colour: error |
| `@pi_window_bg_background` | `#83a598` | tab colour: background work |
| `@pi_orb_symbol_<state>` | see [table](#orbler) | orbs, HUD and grid; `<state>` is `thinking`, `working`, `background`, `idle`, `error` or `none` (default ⚪) |
| `@pi_state_symbol_<state>` | same as the orbs | `#{@pi_state_symbol}`; `none` shows nothing |
| `@omp_stale_after` | `30` | omp: seconds before a busy state file is stale |
| `@opencode_stale_after` | `30` | OpenCode: same, for its sidecars |

Styling follows tmux's `popup-style`, `popup-border-style`, `menu-style`,
`menu-selected-style` and `menu-border-style`. Override orbler's alone with
`@pi_hud_style`, `@pi_hud_border_style`, `@pi_hud_menu_style`,
`@pi_hud_menu_selected_style` and `@pi_hud_menu_border_style`.

Example:

```tmux
set -g @pi_orb_symbol_thinking "🧠"
set -g @pi_orb_symbol_working "🔨"
set -g @pi_orb_symbol_idle "✨"
set -g @pi_orb_symbol_error "❌"
set -g @pi_window_bg_idle "#EBCB8B"
```

## Agents

orbler walks each pane's process tree, then reads state from where each
agent records it:

| Agent | Detected by | State from |
|-------|-------------|------------|
| pi | `pi` executable or `PI_CODING_AGENT=true` | session JSONL (`$PI_SESSION_FILE`, else `~/.pi/agent/sessions/`) |
| Claude Code | `claude` executable or `CLAUDE_CODE_ENTRYPOINT=cli` | session JSONL in `~/.claude/projects/`; background shells and subagents from its session files |
| OpenCode | `opencode` executable | sidecars written by orbler's OpenCode plugin |
| omp | `omp` in the command line | state files written by orbler's omp hook |

Reading another process's environment needs Linux `/proc`; on macOS
detection falls back to the executable name.

**OpenCode:** `bin/install` copies `hooks/opencode-*.js` into
`~/.config/opencode/plugins/orbler/`. The TUI part writes one sidecar per
process under `~/.orbler/opencode/state/`; a server part covers local
`run`/`mini`. A dead writer pid means no orb, so a crashed session can't
leave a stuck orb. `ORBLER_STATE_DIR` relocates the sidecars.

**omp:** `bin/install` copies `hooks/omp-state.ts` into
`~/.omp/agent/hooks/pre/`; it writes one state file per session under
`~/.omp/agent/state/`. Subagent sessions are linked to their parent, so an
idle parent with running subagents shows as `background`. Restart running omp
sessions after installing or updating the hook. `OMP_AGENT_DIR` overrides the
location.

Design notes are in [`docs/design/`](docs/design/).

## Requirements

- tmux 3.4+
- bash 4+ (macOS ships bash 3.2; use a newer one, e.g. from Homebrew)
- recommended: `jq` (better session parsing; grep fallback) and `fzf` (HUD
  popup; otherwise a tmux menu)
- `python3` for the grid view
- Linux or macOS

## How it works

A watcher (`scripts/pi_watcher.sh`, one per tmux server) polls the panes every
`@pi_state_interval` seconds, stores each pane's state as pane options,
updates `@pi_orbs` and window tints, and sends notifications. Pane-change
hooks refresh the focused pane immediately and restart the watcher if it
died. Runtime files live next to the tmux socket, so tmux servers don't
interfere.

## Development

```
orbler.tmux           entry point: defaults, hooks, keys, starts the watcher
scripts/lib.sh        shared defaults, state rules and helpers
scripts/              watcher, HUD, grid (pi_grid.py), per-pane detection
agents/*.sh           one module per agent (template.sh to start a new one)
hooks/                omp hook and OpenCode plugin (+ their pure reducers)
bin/                  install / uninstall
docs/design/          design notes
```

To add an agent, copy `agents/template.sh`, implement `detect`,
`get_session`, `get_state`, `get_name` (optionally `get_detail`) using
`scripts/lib.sh`, then try `scripts/detect_agents.sh <pane_id>`.
`scripts/pi_hud.sh` prints what the HUD sees.

```bash
./lint.sh                     # shellcheck, tsc --strict, node --check, python syntax
tests/test_agent_modules.sh   # modules, reducers, grid trimming
```

See [CHANGELOG.md](CHANGELOG.md) for releases.

[Unlicense](UNLICENSE) (public domain) — do what you want.
