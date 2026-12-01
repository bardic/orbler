# Changelog

## 1.0.0 — 2026-12-01

First tagged release.

- Status-bar orbs, a HUD (`prefix + a`) and window-tab tints for pi, Claude
  Code, OpenCode and omp, ranked by who needs you most.
- Live grid view (`prefix + A`): every agent pane in colour, boxed and
  titled by state, themed from your tmux colours, `1`-`9` to jump. One
  python3 process per popup (`scripts/pi_grid.py`), replacing the old
  bash renderer.
- omp state hook (`bin/install` / `bin/uninstall`), subagent-aware
  `background` state for Claude Code and omp, desktop notifications.
- One parallel agent scan (`scripts/pi_hud.sh`) shared by the HUD, menu
  and grid; shared session helpers in `scripts/lib.sh`.
- Fixes: agent module functions no longer leak between modules; HUD paths
  shorten to `~` again; the missing-session test now actually tests.
