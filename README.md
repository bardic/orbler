# orbler

A tmux plugin that shows coding agent state (pi, Claude Code, OpenCode, omp) in your status bar — **thinking**, **working**, **idle**, **background** (left a command running),
or **error** — at a glance.

TPM plugin (GitLab — use full URL): **`git@gitlab.com:openbracket/orbler.git`**

## Setup

```tmux
# ~/.tmux.conf — GitLab plugin, use full URL:
set -g @plugin 'git@gitlab.com:openbracket/orbler.git'
```

Then: `tmux source-file ~/.tmux.conf` → press `prefix + I` to install.

TPM has no install phase — it clones the plugin and runs its `*.tmux` file —
so orbler wires itself up on every load: `orbler.tmux` runs
`bin/install --quiet`, which probes for omp and (when present) installs the
state hook below. To see what it does, run `bin/install` by hand; `bin/uninstall`
reverses it.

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
| `@pi_notify_cmd` | `notify-send` | Notification command; may include args (`notify-send -u low`). Gets title and body as its last two args |
| `@pi_hud_mode` | `popup` | `popup` (fzf) \| `menu` (native tmux menu) |
| `@pi_hud_height` | `auto` | HUD popup max height in rows; `auto` = fit rows, capped at 1/3 of the screen (min 6 rows) |
| `@omp_stale_after` | `30` | omp sidecar TTL fallback (s) — used only when the writer's liveness can't be verified |

**Styling:** the HUD follows tmux's `popup-style`, `popup-border-style`,
`menu-style`, `menu-selected-style` and `menu-border-style`. To override just
for orbler, use tmux style strings in `@pi_hud_style`, `@pi_hud_border_style`,
`@pi_hud_menu_style`, `@pi_hud_menu_selected_style` and
`@pi_hud_menu_border_style`.

**Per-pane state:** `#{@pi_state}` and `#{@pi_state_symbol}` are pane
options, so in a status line they show the state of the active pane in each
client's current window, e.g. `set -g status-right '#{@pi_state_symbol} #{@pi_state}'`.

**Window tabs:** orbler sets the window option `@pi_window_bg` when a
window's most urgent agent is idle (finished, waiting on you), errored, or
left a background shell running, and unsets it otherwise.
`@pi_window_bg_mode` picks when: `unseen` (default: only if the agent
finished while you weren't looking at it, cleared when you focus the pane),
`always` (any idle/error/background agent), or `off`. Colours come from
`@pi_window_bg_idle` (default `#fabd2f`), `@pi_window_bg_error` (`#fb4934`)
and `@pi_window_bg_background` (`#83a598`). To tint tabs, use it in your
window format (set this after your theme):

```tmux
setw -g window-status-format "#{?@pi_window_bg,#[fg=black#,bg=#{@pi_window_bg}],} #I:#W "
```

**Subagents:** when an agent's own turn has ended but subagents it started
are still running (Claude Code background agents, omp `task` subagents), the
pane shows as `background` instead of `idle`, and the HUD row shows the count
(`claude +2 subagents`).

**HUD order:** `prefix + a` lists agents by who needs you most: error,
idle, background, working, thinking.

**Notify hook:** set `TMUX_AGENT_HUD_NOTIFY_HOOK` to a command; it is run
with the window info (`name (session)`) and pane id as arguments.

**Orb symbols** (status-bar orbs, HUD, grid) are separate from the status
text symbols: `@pi_orb_symbol_thinking` (🔴), `_working` (🟡), `_background`
(🔵), `_idle` (🟢), `_error` (⚠️), `_none` (⚪).

**Custom symbols:**

The `@pi_orb_symbol_*` options restyle the orbs (status bar, HUD, grid);
`@pi_state_symbol_*` restyles the status-line state text.

```tmux
set -g @pi_orb_symbol_thinking "🧠"
set -g @pi_orb_symbol_working "🔨"
set -g @pi_orb_symbol_background "📦"
set -g @pi_orb_symbol_idle "✨"
set -g @pi_orb_symbol_error "❌"
set -g @pi_orb_symbol_none "·"

set -g @pi_state_symbol_idle "●"
```

## omp state hook (optional but recommended)

omp gets **exact** state: `bin/install` (run by `orbler.tmux` on every load)
probes for omp and, when present, copies a small lifecycle hook into
`~/.omp/agent/hooks/pre/` that writes per-session sidecars
(`~/.omp/agent/state/omp-<sessionId>.json`). orbler reads those files; omp's
state is *reported* instead of guessed. Details:

- Works because omp ships its own bun runtime — orbler itself needs no Node.
- The hook is defensive (never throws, never affects omp) and **records
  everything in `~/.orbler/manifest.json`**; remove it with `bin/uninstall`.
- If omp is not installed at install time, nothing is written anywhere.
- Self-healing: if omp is killed (`kill -9`), the sidecar's writer-pid check
  makes the orb degrade to `none` — no ghost busy orb. `@omp_stale_after`
  covers platforms where writer liveness can't be verified.
- Override the agent dir for testing/sandboxes: `OMP_AGENT_DIR`.

## Requirements

- tmux 3.4+ (popup/menu styling flags), Bash 4+
- `jq` + `fzf` recommended (menu/popup fallbacks exist without them)
- `python3` for the live grid view (`prefix + A`); everything else runs without it
- Linux or macOS
- omp state hook needs a recent `omp` (bun-bundled); other agents need nothing

## Development

Agent modules live in `agents/`. Copy `agents/template.sh`, implement `detect()`, `get_session()`, `get_state()`, `get_name()` (and optionally `get_detail()`), then test with `scripts/detect_agents.sh <pane_id>`. Defaults and shared helpers are in `scripts/lib.sh`.

- `./lint.sh` — `bash -n` + shellcheck (`.shellcheckrc`) on every shell file, `tsc --strict` on the omp hook (falls back to a bun syntax check), python syntax.
- `tests/test_agent_modules.sh` — agent modules, plus the omp hook's reducer (`tests/test_omp_state_machine.ts`, run with `bun` or omp's embedded bun).

[Unlicense](UNLICENSE) (public domain) — do what you want.
