# Agent Modules

| Agent        | Module          | Status |
|-------------|-----------------|--------|
| Pi          | `pi.sh`         | ✅     |
| Claude Code | `claude.sh`     | ✅     |
| OpenCode    | `opencode.sh`   | ✅     |
| omp         | `omp.sh`        | ✅     |
| Template    | `template.sh`   | 📝     |

## State Model

`thinking` → waiting for LLM · `working` → tool execution · `background` → turn ended, subagents/shells still running · `idle` → awaiting input · `error` → failed

## Conventions

- Defaults, state rules and helpers live in `scripts/lib.sh` — use them, don't re-declare. A new default goes there, in `orbler.tmux`'s `set -goq` block, and in README's Configuration table.
- Agent modules stay bash-3.2-safe (no associative arrays) and prefix private helpers `_<agent>_` (all modules are sourced into one shell); see `agents/template.sh` for the contract and the `lib.sh` helpers they get (`session_state`, `newest_jsonl`, `pid_*`).
- `scripts/pi_hud.sh` is the one agent scan (parallel, urgency-sorted); the HUD, menu and grid all read it.
- The omp hook's design and the live-probe findings: `docs/design/omp-2-design.md` (§0).
- OpenCode state comes from `hooks/opencode-*.js` (installed as an OpenCode plugin dir): a TUI part for pane-accurate sidecars plus a server part for local `run`/`mini`. `agents/opencode.sh` only reads the sidecars.

## Check

```bash
./lint.sh                      # bash -n, shellcheck, tsc --strict, node --check, python syntax
tests/test_agent_modules.sh    # modules + omp/opencode reducers + grid trimming
```
