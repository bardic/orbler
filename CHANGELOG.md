# Changelog

## Unreleased

- The frame gets its own prefix (`@pi_frame_prefix`, `auto` picks the one
  you don't use), so your prefix reaches the inner tmux with one press.
- Sidebar look and feel: state-coloured names, a rule under the header and
  a header summary (errors, waiting, hidden, sort order), a token badge
  (`@pi_tokens`, reported by pi, Claude Code, Codex and Gemini), `s` to
  cycle sort (urgency/name/path) and `x`/`H` to hide and restore agents.
- MIT license (was the Unlicense).
- Codex CLI and Gemini CLI agent modules: state from their session
  recordings, subagent labels for the sidebar, and project-directory
  session lookup.
- Sidebar release binaries: tagged releases ship `orbler-sidebar` for
  Linux/macOS on amd64/arm64 with checksums, and `bin/install` downloads the
  matching one (or builds from source when Go is available). The bash
  sidebar renderer is gone; the sidebar is the Go app.
- Sidebar polish: full-height layout with the help line pinned to the
  bottom, a real cursor and editing keys (arrows, ctrl+u/ctrl+w, paste) in
  the live filter, selection that follows its agent across refreshes and
  marks its window tab (`@pi_sidebar_sel`, for `window-status-format`),
  mouse wheel/click, paging keys, an immediate refresh when the terminal
  regains focus, and the last good list kept when a tmux read fails. When the
  sidebar loses focus it drops the tab marker and follows the active tab.
  Blocks drop the pane target, and long paths keep their tail. Running
  subagents get one line each (`@pi_subagents`, reported by the Claude Code
  and omp modules).
- OpenCode state now comes from an orbler OpenCode plugin
  (`hooks/opencode-*.js`) instead of the obsolete JSONL session guess:
  pane-accurate sidecars from the TUI, plus local `run`/`mini` through the
  server part. `bin/install` wires the plugin when OpenCode is present;
  `bin/uninstall` removes it.
- `bin/install`/`bin/uninstall` handle several agents in one manifest
  (omp + OpenCode), and uninstall clears every recorded sidecar dir.
- New `@opencode_stale_after` option.
- Grid: trim OpenCode's bottom UI (input box with its typed text, model row,
  bottom rule, key hints) so small cells show conversation, not chrome.
- Watcher: `@pi_state_interval` now applies live (it was read once at
  startup), numeric options are sanitized so a bad value can't busy-spin the
  poll loop, and the grid state file is only rewritten when it changes.
- `detect_agents.sh --first` stops after the first agent; the watcher's
  per-pane poll no longer detects the remaining modules it would discard.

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
