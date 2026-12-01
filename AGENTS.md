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

Shared defaults, state rules and helpers live in `scripts/lib.sh` — use them, don't re-declare.

## Check

```bash
./lint.sh                      # bash -n, shellcheck, tsc --strict, python syntax
tests/test_agent_modules.sh    # modules + omp reducer (via bun, or omp's embedded bun)
```