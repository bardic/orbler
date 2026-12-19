# Agent Modules

| Agent        | Module          | Status |
|-------------|-----------------|--------|
| Pi          | `pi.sh`         | ✅     |
| Claude Code | `claude.sh`     | ✅     |
| Codex CLI   | `codex.sh`      | ✅     |
| Gemini CLI  | `gemini.sh`     | ✅     |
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
- The sidebar is the Bubble Tea app in `sidebar/` (`make -C sidebar build`,
  or a release binary from GitHub); `scripts/pi_sidebar_toggle.sh` opens it.
  `pi_watcher.sh` publishes `@pi_state`, `@pi_agent`, `@pi_detail` and
  `@pi_subagents` per pane and the `@pi_agents` status-line summary.
- One global sidebar comes from `scripts/pi_frame.sh`: a nested frame with
  the sidebar on the left and an inner tmux client on the right. The Go
  sidebar's jump targets the client attached to the agent's session (the
  inner one), never the outer frame client.
- OpenCode state comes from `hooks/opencode-*.js`, installed as
  `~/.config/opencode/plugins/orbler/{index.js,tui.js,opencode-state.js}`
  (`opencode-index.js` is installed as `index.js`): a TUI part for
  pane-accurate sidecars plus a server part for local `run`/`mini`.
  `agents/opencode.sh` only reads the sidecars.

## Check

```bash
./lint.sh                      # bash -n, shellcheck, gofmt/go vet, tsc --strict, node --check, python syntax
tests/test_agent_modules.sh    # modules + omp/opencode reducers + grid trimming
(cd sidebar && go test ./...)  # sidebar model/parsing tests
```
