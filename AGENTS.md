# Agent Modules

| Agent        | Module          | Status |
|-------------|-----------------|--------|
| Pi          | `pi.sh`         | ✅     |
| Claude Code | `claude.sh`     | ✅     |
| OpenCode    | `opencode.sh`   | ✅     |
| Template    | `template.sh`   | 📝     |

## State Model

`thinking` → waiting for LLM · `working` → tool execution · `idle` → awaiting input · `error` → failed

## Test

```bash
scripts/detect_agents.sh %0
```