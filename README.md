# orbler

A tmux plugin that shows coding agent state (pi, Claude Code, OpenCode, omp) in your status bar — **thinking**, **working**, **idle**, or **error** — at a glance.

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
| `@omp_stale_after` | `30` | omp sidecar TTL fallback (s) — used only when the writer's liveness can't be verified |

**Custom symbols:**

```tmux
set -g @pi_state_symbol_thinking "🧠"
set -g @pi_state_symbol_working "🔨"
set -g @pi_state_symbol_idle "✨"
set -g @pi_state_symbol_error "❌"
```

## omp state hook (optional but recommended)

omp gets **exact** state: `bin/install` (run by TPM's `prefix + I`) probes for
omp and, when present, copies a small lifecycle hook into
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

- tmux 3.2+, Bash 4+
- `jq` + `fzf` recommended (menu/popup fallbacks exist without them)
- Linux or macOS
- omp state hook needs a recent `omp` (bun-bundled); other agents need nothing

## Development

Agent modules live in `agents/`. Copy `agents/template.sh`, implement `detect()`, `get_session()`, `get_state()`, `get_name()`, then test with `scripts/detect_agents.sh <pane_id>`.

Tests: `tests/test_agent_modules.sh` (bash modules) and `bun run tests/test_omp_state_machine.ts` (the omp hook's event→state reducer — pure TS, no omp required).

MIT — do what you want.
