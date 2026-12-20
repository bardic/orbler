# orbler

A tmux plugin that shows what your coding agents are doing — pi, Claude Code,
Codex CLI, Gemini CLI, OpenCode, and omp — with orbs in the status bar, a HUD
to jump to whichever one needs you, a live grid view, and an interactive
sidebar pane with per-agent details.

![Status bar with agent orbs](screenshots/status-bar.png)

> herdr and the ike are super cool, but I just needed a small tmux HUD.

## States

Most urgent first. Orbs, HUD order, and window tints all use this order.

| State | Orb | Meaning |
|-------|:---:|---------|
| `error` | ⚠️ | failed or refused |
| `idle` | 🟢 | finished, waiting on you |
| `background` | 🔵 | turn ended, work it started still running |
| `working` | 🟡 | running a tool |
| `thinking` | 🔴 | waiting on the model |
| `none` | ⚪ | no agent |

## Install

**TPM** (`~/.tmux.conf`):

```tmux
set -g @plugin 'bardic/orbler'
set -g status-right '#{@pi_orbs} | %H:%M'
```

Reload (`tmux source-file`) and press `prefix + I`.

**Without TPM:**

```tmux
run-shell '~/path/to/orbler/orbler.tmux'
set -g status-right '#{@pi_orbs} | %H:%M'
```

The first load runs `bin/install` once — it sets script permissions, reports
missing optional tools, and connects the state producers (omp hook, OpenCode
plugin) for any agent it finds. Run `bin/install` again after updating orbler
or installing a new agent.

Requirements: tmux 3.x and bash; the popups (`prefix + a` HUD, `prefix + A`
grid) need tmux 3.2+. Optional: fzf (popup HUD, a tmux menu is used without
it), python3 (grid), jq (faster session parsing), the runtime of each agent
you hook (bun for omp, node for OpenCode), and Go only for building the
sidebar yourself — `bin/install` otherwise downloads a release binary.

## Usage

| Key | What it does |
|-----|--------------|
| `prefix + a` | Open the HUD — every agent, most urgent first. Enter jumps to it. |
| `prefix + A` | Open the live grid — every agent pane in a box, `1`–`9` to jump, `q` to close. |
| `prefix + S` | Toggle the sidebar pane — one block per agent with its running subagents, token badge and cwd. Interactive: `j`/`k` or the mouse wheel move, `enter` jumps, `/` filters (live, with editing), `s` sorts, `x` hides (`H` shows all), `q` closes; while focused the selected agent's window tab is marked, otherwise the list follows the active tab. |
| `prefix + F` | One global sidebar: wrap your tmux in a nested frame; press again to leave. |
| `#{@pi_orbs}` | One orb per agent pane in the status bar (up to `@pi_orbs_max`, then `+`). |
| `#{@pi_state_symbol} #{@pi_state}` | The active pane's own state (pane option, per client). |

![HUD popup](screenshots/hud.png)

### Status line

`#{@pi_agents}` is a compact named summary (`🔴 pi · 🟢 claude +2 · 🟡 omp`,
most urgent first, updated by the watcher). With tmux 3.1+ it fits nicely on a
second status line that stays visible across windows:

```tmux
set -g status 2
set -g status-format[1] '#{@pi_agents}'
```

### One sidebar for every window

tmux panes belong to a window, so a single pane can't be shown in all of
them. `prefix + F` wraps the server in a frame instead: the sidebar on the
left, and on the right a nested tmux client running the session you came
from. You keep using tmux normally inside it, and the sidebar stays put
across windows.

Trade-offs: the frame takes the *other* common prefix (`@pi_frame_prefix`,
`auto`: the one you don't use), so one press of your prefix goes straight to
the inner tmux and the frame is reached with its own (with `C-a` as yours:
`C-b + F` leaves again). The frame hides its own status line so you don't get
two. `@pi_sidebar_mode all` is the no-nesting alternative (one sidebar per
window).

### Sidebar selection on the tab

The sidebar marks the window of its selected agent with the window option
`@pi_sidebar_sel`, so the tab shows where `enter` would jump. Add it to
`window-status-format` in front of the state tint:

```tmux
setw -g window-status-format "#{?@pi_sidebar_sel,#[bg=#A3BE8C,fg=#2E3440,bold],#{?@pi_window_bg,#[fg=#2E3440,bg=#{@pi_window_bg},bold],#[fg=#4C566A,bg=#2E3440]}} #I:#W "
```

Pick a colour distinct from your current-window tab (`window-status-current-format`):
the sidebar marker and "this is the active window" should not look alike.

The marker holds the sidebar's pane id. It is set only while the sidebar has
focus and is removed when the selection moves or the sidebar exits; while it
is blurred, the list follows the active tab instead.

![Live grid view](screenshots/grid.png)

## Configuration

All optional. Set in `~/.tmux.conf` before the plugin loads.

| Option | Default | |
|--------|---------|---|
| `@pi_state_interval` | `5` | seconds between watcher polls |
| `@pi_orbs_max` | `5` | orbs shown before `+` |
| `@pi_hud_key` | `a` | HUD key (after prefix) |
| `@pi_grid_key` | `A` | grid key (after prefix) |
| `@pi_sidebar_key` | `S` | sidebar toggle key (after prefix) |
| `@pi_sidebar_width` | `24` | sidebar width in columns |
| `@pi_sidebar_interval` | `2` | seconds between sidebar checks |
| `@pi_sidebar_mode` | `window` | `window` toggles the current window; `all` opens/closes every window and keeps new windows populated |
| `@pi_frame_key` | `F` | global-sidebar (nested frame) key (after prefix) |
| `@pi_frame_prefix` | `auto` | the frame's own prefix; `auto` = the one you don't use |
| `@pi_hud_mode` | `popup` | `popup` (fzf) or `menu` (tmux menu) |
| `@pi_hud_height` | `auto` | max HUD rows; `auto` fits up to 1/3 of screen |
| `@pi_notify` | `1` | `0` disables desktop notifications |
| `@pi_notify_cmd` | `notify-send` | notification command (may include args) |
| `@pi_window_bg_mode` | `unseen` | `unseen`, `always`, or `off` |
| `@pi_window_bg_idle` | `#fabd2f` | tab colour: finished |
| `@pi_window_bg_error` | `#fb4934` | tab colour: error |
| `@pi_window_bg_background` | `#83a598` | tab colour: background work |
| `@omp_stale_after` | `30` | omp: seconds before a busy state file is stale |
| `@opencode_stale_after` | `30` | OpenCode: same, for sidecars |
| `@pi_orb_symbol_<state>` | see table | orb symbol per state |
| `@pi_state_symbol_<state>` | same as orbs | `#{@pi_state_symbol}` per state |

Override popup/menu styling with `@pi_hud_style`, `@pi_hud_border_style`,
`@pi_hud_menu_style`, `@pi_hud_menu_selected_style`,
`@pi_hud_menu_border_style`.

## Agents

orbler walks each pane's process tree, then reads state from where each agent
records it:

| Agent | Detected by | State from |
|-------|-------------|------------|
| pi | `pi` executable or `PI_CODING_AGENT=true` | session JSONL |
| Claude Code | `claude` executable or `CLAUDE_CODE_ENTRYPOINT=cli` | session JSONL in `~/.claude/projects/` |
| Codex CLI | `codex` executable | rollout JSONL in `~/.codex/sessions/` |
| Gemini CLI | `gemini` executable or argv token | chat JSONL in `~/.gemini/tmp/` |
| OpenCode | `opencode` executable | sidecars from orbler's OpenCode plugin |
| omp | `omp` in the command line | state files from orbler's omp hook |

Reading another process's environment needs Linux `/proc`; on macOS detection
falls back to the executable name.

## How it works

A watcher (`scripts/pi_watcher.sh`, one per tmux server) polls panes every
`@pi_state_interval` seconds, stores each pane's state as pane options, updates
`@pi_orbs` and window tints, and sends notifications. Pane-change hooks refresh
the focused pane immediately and restart the watcher if it died. Runtime files
live next to the tmux socket, so tmux servers don't interfere.

## Development

```
./lint.sh                      # bash -n, shellcheck, gofmt/go vet, tsc --strict, node --check, python syntax
tests/test_agent_modules.sh    # modules + omp/opencode reducers + grid trimming
(cd sidebar && go test ./...)  # sidebar model/parsing tests
```

The sidebar is a small Bubble Tea app in `sidebar/`. `make -C sidebar build`
produces `sidebar/bin/orbler-sidebar`; `bin/install` builds it when Go is
available, or downloads a release binary for your platform, and
`prefix + S` runs it.

To add an agent, copy `agents/template.sh`, implement `detect`, `get_session`,
`get_state`, `get_name` (optionally `get_detail` and `get_subagents`) using
`scripts/lib.sh`, then try `scripts/detect_agents.sh <pane_id>`.

## License

[MIT](LICENSE).
