# orbler

A tmux plugin that shows what your coding agents are doing — pi, Claude
Code, OpenCode and omp — as orbs in the status bar, with a HUD to jump to
whichever one needs you.

| State | Default orb | Meaning |
|-------|:-----------:|---------|
| `error`      | ⚠️ | failed or refused |
| `idle`       | 🟢 | finished, waiting on you |
| `background` | 🔵 | its turn ended, but work it started (a background shell, subagents) is still running |
| `working`    | 🟡 | running a tool |
| `thinking`   | 🔴 | waiting on the model |

States are listed most-urgent first; orbs, the HUD and window tints all use
that order.

## Install

With [TPM](https://github.com/tmux-plugins/tpm) — orbler lives on GitLab, so
use the full URL:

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

On its first load orbler runs `bin/install` once (TPM never runs install
scripts itself). That sets script permissions, reports missing optional
tools, and — only if omp is installed — adds the [omp state hook](#omp).
It leaves `~/.orbler/installed`; after that, run `bin/install` yourself when
needed (after updating orbler, or after installing omp).

**Uninstall:** run `bin/uninstall` (removes exactly what `bin/install`
recorded in `~/.orbler/manifest.json`, plus omp's state files), then delete
the `@plugin` line.

## Usage

### Status bar

`#{@pi_orbs}` is one orb per agent pane, most urgent first, up to
`@pi_orbs_max`, then `+`.

The state of the pane you're looking at is also available: `#{@pi_state}`
and `#{@pi_state_symbol}` are *pane* options, so each attached client sees
its own active pane:

```tmux
set -g status-right '#{@pi_state_symbol} #{@pi_state} | #{@pi_orbs} | %H:%M'
```

### HUD — `prefix + a`

A popup listing every agent, most urgent first (error, idle, background,
working, thinking), with the agent name, `session:window.pane` and working
directory. Enter jumps to it. Rows show running subagents, e.g.
`🔵 background (claude +2 subagents)`. The popup sizes itself to the list,
up to a third of the screen.

Uses fzf; without fzf (or with `@pi_hud_mode menu`) it's a native tmux menu.

### Grid — `prefix + A`

A popup tiling a live, read-only view of every agent pane, most urgent
first, in colour, each in a box whose border and title show its state.
`1`-`9` jump to that cell's pane, `q` closes it. Needs `python3`.

Colours follow your tmux theme: error, idle and background use
`@pi_window_bg_<state>` (the window-tab tints), thinking and working use
`pane-active-border-style`, no-state cells use `pane-border-style` and the
footer uses `status-style`.

### Window tabs

orbler sets the window option `@pi_window_bg` to a colour when a window
needs you, and unsets it otherwise, so you can use it in your window format
(after your theme, so the theme doesn't overwrite it):

```tmux
setw -g window-status-format "#{?@pi_window_bg,#[fg=black#,bg=#{@pi_window_bg}],} #I:#W "
```

With the default `@pi_window_bg_mode unseen`, a tab is tinted only when its
agent finished (idle, error or background) **while you weren't looking at
it**, and clears once you focus that pane. `always` tints any
idle/error/background agent; `off` disables it.

### Notifications

When an agent goes from busy to `idle`, orbler sends a desktop notification
(at most one per pane per 30 s), trying in order:

1. `@pi_notify_cmd` (default `notify-send`; may include arguments, e.g.
   `notify-send -u low`) — called with the title and body as its last two
   arguments
2. macOS `osascript`
3. `$TMUX_AGENT_HUD_NOTIFY_HOOK` — a command run with the window info
   (`name (session)`) and pane id as arguments
4. `mail` to `$NOTIFY_EMAIL`
5. syslog (`logger`)

## Configuration

All optional; set them in `~/.tmux.conf` before the plugin loads.

| Option | Default | |
|--------|---------|-|
| `@pi_state_interval` | `5` | seconds between polls |
| `@pi_orbs_max` | `5` | orbs shown before `+` |
| `@pi_hud_key` | `a` | HUD key (after prefix) |
| `@pi_grid_key` | `A` | grid key (after prefix) |
| `@pi_hud_mode` | `popup` | `popup` (fzf) or `menu` (tmux menu) |
| `@pi_hud_height` | `auto` | max HUD height in rows; `auto` = fit the list, up to 1/3 of the screen |
| `@pi_notify` | `1` | `0` disables notifications |
| `@pi_notify_cmd` | `notify-send` | see [Notifications](#notifications) |
| `@pi_window_bg_mode` | `unseen` | `unseen`, `always` or `off` |
| `@pi_window_bg_idle` | `#fabd2f` | tab colour: finished |
| `@pi_window_bg_error` | `#fb4934` | tab colour: error |
| `@pi_window_bg_background` | `#83a598` | tab colour: background work running |
| `@pi_orb_symbol_<state>` | see [table](#orbler) | orbs, HUD and grid; `<state>` is `thinking`, `working`, `background`, `idle`, `error` or `none` (default ⚪) |
| `@pi_state_symbol_<state>` | same as the orbs | `#{@pi_state_symbol}` in the status line; `none` shows nothing |
| `@omp_stale_after` | `30` | omp only: seconds before a busy state file counts as stale (only where omp's process can't be checked) |

**Styling.** Popups and menus follow tmux's own `popup-style`,
`popup-border-style`, `menu-style`, `menu-selected-style` and
`menu-border-style`. To style just orbler's, set tmux style strings in
`@pi_hud_style`, `@pi_hud_border_style` (HUD popup) and
`@pi_hud_menu_style`, `@pi_hud_menu_selected_style`,
`@pi_hud_menu_border_style` (menu mode).

Example:

```tmux
set -g @pi_orb_symbol_thinking "🧠"
set -g @pi_orb_symbol_working "🔨"
set -g @pi_orb_symbol_idle "✨"
set -g @pi_orb_symbol_error "❌"
set -g @pi_window_bg_idle "#EBCB8B"
```

## Agents

orbler finds agents by walking each pane's process tree, then reads state
from where each agent records it:

| Agent | Detected by | State from |
|-------|-------------|------------|
| pi | `pi` executable or `PI_CODING_AGENT=true` | session JSONL (`$PI_SESSION_FILE`, else `~/.pi/agent/sessions/`) |
| Claude Code | `claude` executable or `CLAUDE_CODE_ENTRYPOINT=cli` | session JSONL in `~/.claude/projects/`; background shells from the "N shells still running" footer; subagents from `<session>/subagents/*.meta.json` |
| OpenCode | `opencode` executable | session JSONL (best effort) |
| omp | `omp` in the command line | state files written by orbler's omp hook (below) |

Reading environment variables of another process needs Linux `/proc`; on
macOS detection falls back to the executable name.

### omp

omp state is reported by omp itself rather than inferred: `bin/install`
copies a small hook (`hooks/omp-state.ts`) into `~/.omp/agent/hooks/pre/`,
which writes one state file per session to
`~/.omp/agent/state/omp-<sessionId>.json`.

- Runs in omp's own bun runtime — orbler needs no Node.
- Never throws and never affects omp; everything it installs is recorded in
  `~/.orbler/manifest.json` and removed by `bin/uninstall`.
- Not installed at all if omp isn't on the machine.
- Self-healing: if omp is killed, the file's writer pid is dead and the
  pane shows no orb (no stuck "busy" orb).
- `task` subagents get their own state files, linked to their parent; while
  any are running, an idle parent shows as `background`.
- Hooks load when omp starts: restart running omp sessions after installing
  or updating the hook.
- `OMP_AGENT_DIR` overrides `~/.omp/agent` (tests, sandboxes).

Design notes: [`docs/design/`](docs/design/).

## Requirements

- tmux 3.4+
- bash 4+ (on macOS, a newer bash than the stock 3.2, e.g. from Homebrew)
- recommended: `jq` (faster, more exact session parsing; there's a grep
  fallback) and `fzf` (HUD popup; otherwise a tmux menu)
- `python3` for the grid view
- Linux or macOS

## How it works

A background watcher (`scripts/pi_watcher.sh`, one per tmux server) polls
the panes every `@pi_state_interval` seconds, stores each pane's state as
pane options, updates `@pi_orbs` and the window tints, and sends
notifications. Pane-change hooks refresh the newly focused pane immediately
and restart the watcher if it died. Its pid and state files live next to the
tmux socket (`/tmp/tmux-$UID/orbler-<socket>/`), so separate tmux servers
don't interfere.

## Development

```
orbler.tmux          entry point: defaults, hooks, keys, starts the watcher
scripts/lib.sh       shared defaults, state rules and helpers
scripts/             watcher, HUD, grid (pi_grid.py), per-pane detection
agents/*.sh          one module per agent (template.sh to start a new one)
hooks/omp-state.ts   the omp hook (+ its pure reducer)
bin/                 install / uninstall
docs/design/         design notes
```

To add an agent, copy `agents/template.sh`, implement `detect`,
`get_session`, `get_state`, `get_name` (and optionally `get_detail`) using
the helpers in `scripts/lib.sh`, and try it with
`scripts/detect_agents.sh <pane_id>`. `scripts/pi_hud.sh` prints what the
HUD sees.

```bash
./lint.sh                     # bash -n + shellcheck, tsc --strict (omp hook), python syntax
tests/test_agent_modules.sh   # agent modules + omp reducer (bun, or omp's embedded bun)
```

See [CHANGELOG.md](CHANGELOG.md) for releases.

[Unlicense](UNLICENSE) (public domain) — do what you want.
