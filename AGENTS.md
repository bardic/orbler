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
- Agent modules stay bash-3.2-safe (no associative arrays); see `agents/template.sh` for the contract.
- The omp hook's design and the live-probe findings: `docs/design/omp-2-design.md` (§0).

## Check

```bash
./lint.sh                      # bash -n, shellcheck, tsc --strict, python syntax
tests/test_agent_modules.sh    # modules + omp reducer (via bun, or omp's embedded bun)
```
