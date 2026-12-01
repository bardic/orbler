# Agent Modules

| Agent        | Module          | Status |
|-------------|-----------------|--------|
| Pi          | `pi.sh`         | ✅     |
| Claude Code | `claude.sh`     | ✅     |
| OpenCode    | `opencode.sh`   | ✅     |
| omp         | `omp.sh`        | ✅     |
| Template    | `template.sh`   | 📝     |

## State Model

`thinking` → waiting for LLM · `working` → tool execution · `idle` → awaiting input · `error` → failed

## Test

```bash
tests/test_agent_modules.sh
```