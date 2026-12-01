# Feature: First-class `omp` agent for orbler (hook-written state sidecar)

> **Historical — superseded.** This is the original brainstorm brief. The
> design that was built, and what changed once it met a live omp, is in
> [`omp-2-design.md`](omp-2-design.md); the running code (`agents/omp.sh`,
> `hooks/omp-state.ts`) is the source of truth. Kept for the reasoning
> behind decisions D1–D6.

**Author:** EGM Synthesizer (aggregating the 7-lens BRAINSTORM swarm)
**Date:** 2026-11-10
**Method note:** Parallel Goldfish spawning was hard-disabled for this run (environmental). All seven lenses (`egm-design`, `egm-codebase-details`, `egm-zoom-out`, `egm-comprehension`, `egm-implementation-readiness`, `egm-structural`, `egm-inventive-catalyst`) were therefore executed in-line by the synthesizer, each grounded in the actual orbler source at the workspace root. Status for all seven: **completed**. Findings labeled `[INFERENCE]` go beyond stated facts.

---

## Overview

**Plain-English summary.** orbler is a tmux/TPM plugin that shows what your coding agent is doing — thinking 🧠, working 🔨, idle ✨, error ⚠️ — in the status bar, per pane/window, with a HUD popup and desktop notifications. Today it infers that state by scanning process trees and parsing each tool's session logs (`pi.sh` → `~/.pi/agent/sessions`, `claude.sh` → JSONL sessions, `opencode.sh` → JSONL). The proposal adds a first-class `omp` agent using a different mechanism: orbler installs a **hook into omp itself** (`~/.omp/agent/hooks/pre/omp-state.ts`) that subscribes to omp's real lifecycle events (turn/agent/tool start-end, message, session_switch, auto_retry, tool_approval) and writes an exact `state.json` — so state is *reported by omp* instead of *guessed by orbler*.

**Target user.** A developer running `omp` (a coding-agent harness) inside tmux who wants live, accurate status — and ideally actionable signals (tool-approval, retries) — without thinking about plumbing.

**Core value.** Exactness when it can be, self-healing when it can't: a state hook makes omp's state *reported by omp* instead of guessed from journal logs, while TTL + live-process checks stop a crashed omp from leaving a ghost busy orb. One install probes which agents the user actually has and wires a state hook only where it pays (omp now, pi later via the shared `@oh-my-pi/pi-coding-agent` API); claude/opencode stay on their proven inference+JSONL path. It also unlocks signals inference can't see (tool approval requests, retries, sub-agent activity) for the HUD.

---

## Analysis

### The central inventive contradiction

> **Exactness (event-driven sidecar) is in direct tension with robustness (inference-based polling).**

This is the whole feature in one sentence. Event-driven state is *precise* but *fragile*:

- **Crash/`kill -9` staleness.** If omp dies without running `session_shutdown`, `state.json` is left frozen at `working`/`thinking` forever → orbler shows a permanent **ghost busy orb**. Inference models (pi/claude/opencode) self-heal automatically because they re-derive state from *live processes* on every poll. This is a *regression*, not a neutral change — orbler's most recent commit (`cb3bbaa fix HUD lag, phantom agents, dead watcher, broken menu`) shows ghost/stale state is a failure mode the project has been actively fighting. Reintroducing it via a single un-guarded file would be ironic.
- **API drift.** The hook is written against omp's event/`ctx` API. An omp update that renames an event or changes `ctx.isIdle()` semantics silently degrades or breaks the hook — and since the hook lives in *omp's* home, breaks happen out of orbler's sight.

**Ideal Final Result (how to resolve it):** get the *exactness of events* without losing the *self-healing of inference*. That is a **hybrid**: `state.json` is the preferred, precise signal, but orbler treats it as a *decaying hint* — if no matching `omp` process is alive, or the timestamp is older than a TTL (e.g. `@omp_stale_after`, default ~15–30s), the state degrades to `none`/`error`, and the module can fall back to journal inference. Both systems coexist; neither ever depends on the other. Exact when it can be, self-healing when it can't.

### Suggested catalog patterns (generalize, don't special-case)

1. **"Prefer exact sidecar, fall back to inference"** as the pattern for every agent, with omp as the *first adopter*, not the special case. Document `state.json` as a vendor-neutral, versioned schema any tool could emit; orbler reads it when present and falls back otherwise. This keeps the fleet uniform instead of two-tiered.
2. **"Read-only core, opt-in bridge."** orbler's core is currently pure observation — it never mutates another tool's config. Installing a hook into omp's home dir is orbler's first *write* into foreign config. Make that bridge an explicit, idempotent, *reversible* step (with real uninstall), not a silent TPM-install side effect.

### Secondary trade-offs

- **Single-file state, multi-session collision.** `~/.omp/agent/state.json` is one global file, but users may run several omp sessions in different panes. All hooks write to the same file → last-writer-wins, and orbler's per-pane `get_session()` can't tell *which* session's state to read. The pitch claims this "mirrors pi's file-based model" — but pi uses **per-session** files (`~/.pi/agent/sessions`), so the mirror is only surface-deep. Correct fix: per-session state files (`~/.omp/agent/sessions/<sessionId>.json`) or a single file keyed by `sessionId` that `omp.sh` filters against the pane's matched omp session.
- **Exact write vs. polled display.** orbler's status bar/watcher still polls on `@pi_state_interval` (default 2s). So the "exact" state is refreshed at poll cadence for the status bar anyway; the precision mostly pays off in the HUD. Acceptable — just set expectations.
- **Event→state mapping is incomplete.** The subscribed list has events with *no* stated mapping: `tool_approval_requested` (agent is blocked waiting on the user — arguably `idle`, or a new distinct state), `auto_retry_*` (transient — stay in previous state, or pulse), `agent_start/end` (nested sub-agents — which one owns the pane state?), `message_*` (subscribed but has no state effect — what's it for?), `session_switch` (subscription present, behavior unspecified vs. `session_shutdown`). These need a precedence table or an explicit "ignore" callout.
- **`ctx.isIdle()`/`hasPendingMessages()` can contradict events.** e.g. `turn_end` fires while `hasPendingMessages()` is true. The hook must define precedence: *event drives the transition; ctx refines it* — not the reverse.
- **New runtime.** A `.ts` hook file in a bash/tmux plugin only works if *omp* executes hooks with its own node runtime. If not, orbler silently gains a Node dependency, breaking its "Bash 4+, jq optional" footprint. Must be confirmed before committing to `.ts`.

### Ideal Final Result (restated, consolidated)

orbler renders every agent uniformly; a small set of agents emit a *standardized, versioned* sidecar that orbler prefers but never depends on; stale/crashed sidecars self-heal via TTL + live-process checks; install is one idempotent, reversible, opt-in step; the schema's ownership and versioning are explicit; no plugin change can ever break an agent's own operation.

---

## Goals vs Non-Goals

### In-Scope (v1 vertical slice)

- `agents/omp.sh` implementing the agent-module contract (`detect`, `get_session`, `get_state`, `get_name`), reading `state.json` via jq with grep fallback (consistent with existing modules).
- **Staleness + crash guard as a hard requirement**, not an afterthought: TTL on the sidecar + live-pid check + missing-file → `none`. This is the failure-mode-prevention that makes the concept safe.
- Schema documented, **versioned**, unknown-field-tolerant: `{version, state, timestamp, cwd, sessionId, pid}`.
- **Multi-session correctness**: per-session state files (or session-scoped writes), so per-pane display resolves the right session.
- Explicit **event→state precedence table** covering every subscribed event (including decide-then-document `tool_approval_requested`, `auto_retry_*`, `agent_*`, `session_switch`, `message_*`).
- **Idempotent, reversible hook installer** (install + uninstall), defensive hook code that never throws on missing/renamed omp APIs.
- **Probe-and-gate installer (single install, decision (a))**: `bin/install` probes which supported agents are actually present (`command -v omp` / `~/.omp/agent`, `command -v pi` / `~/.pi/agent`, `~/.claude`, `~/.config/opencode`) and wires a **state hook only for omp now** (pi later via the shared `@oh-my-pi/pi-coding-agent` API); claude/opencode stay on inference+JSONL. Never writes into a config for an agent that isn't installed. A `~/.orbler/manifest.json` records what was installed for clean reversal. This resolves the Alternative #4 "silent cross-tool mutation" objection by making the write conditional on the tool's actual presence rather than unconditional-on-install.
- Test fixtures for `state.json` in each state + a pure-function test of the event→state mapping that runs **without omp installed** (CI-safe), plus `get_state` parsing tests, following `tests/test_agent_modules.sh` patterns.
- README + `AGENTS.md` table row for `omp`.

### Out-of-Scope (phase later, called out)

- **Bidirectional control** (tmux → omp: pause/resume/interrupt) — needs omp-side API; conditional, not v1.
- **Interactive HUD approval** for `tool_approval_requested` — needs an omp write/approve channel; conditional.
- **Richer payload** (current tool, model, token counters) in the sidecar — optional phase-2 extension of the schema.
- **State-hook wiring for claude/opencode** — rejected in decision (a): their existing hooks (e.g. `PreToolUse`) are for changing tool behavior, not a clean state bus, so hooking them adds risk against JSONL inference that already works. **Rejected** until a clear signal gap is shown.
- **State-hook wiring for pi** — pi and omp share the `@oh-my-pi/pi-coding-agent` extension API, so a reusable hook is possible, but pi's existing `agents/pi.sh` + session-file inference is battle-tested and it's already on the robustness side. Deferred, not built now.
- **Renaming the pervasive `@pi_*` option namespace** to something generic — separate cleanup, orthogonal to this feature.

---

## Alternatives Weighed

1. **Pure inference (status quo, like pi/claude/opencode)** — parse omp's JSONL journal heuristically, no hook. **Rejected as the primary mechanism** because the author's motivating claim is exactly that this is imprecise ("state is exact, not inferred") — `[attribution: author's stated premise in the anchor hypothesis]`. **Retained as the fallback** inside the hybrid, giving crash-safety.
2. **Pure event-driven hook, no orbler poll/inference guard.** **Rejected**: loses self-healing; reintroduces ghost-state risk that the project just fixed (`commit cb3bbaa`). The whole point of inference was that it recovers from dead processes.
3. **Single global `state.json` (as pitched).** **Rejected as-specified for multi-session** because one file can't represent concurrent omp sessions and per-pane resolution (`[reasoning]` — pi's actual model is per-session files). **Replaced** by per-session files / session-scoped writes.
4. **Silent one-install wiring (hook installed by TPM `bin/install`, unconditionally).** **Rejected/split**: keep "one install," but install is now **probe-and-gate** (decision (a)) — `bin/install` detects which supported agents are present and writes a hook only for those it actually installs into an existing config, recording in `~/.orbler/manifest.json`. Silent *unconditional* mutation breaks on omp updates and surprises sandboxed/containerized setups, so the write is conditional on real presence and always reversible, defensive hook code.
5. **Don't add omp at all (stay inference-only).** **Rejected**: users run omp and want the status integration; the hybrid neutralizes the added risk rather than ignoring the ask.
6. **Standardize a generic "agent status sidecar" spec independent of omp.** **Attractive, deferred**: adopt the schema informally with a `version` field and document it as the pattern, opening it for other agents — without building a formal spec in v1.

---

## Key Decisions & Staging for Next Steps

**Decisions (design pass before building):**
- **D1 — Architecture: Hybrid.** `state.json` is the preferred exact signal; TTL + live-pid inference is the self-healing guard and fallback. Non-negotiable.
- **D2 — Multi-session.** Per-session state files (or session-scoped writes keyed by `sessionId`); `omp.sh` resolves the pane's matched session. Do not ship the single-global-file as-is.
- **D3 — Schema.** Versioned, unknown-field-tolerant, with `timestamp` and `pid` (both required — timestamp for TTL, pid for pane matching).
- **D4 — Installation (decision (a) probe-and-gate).** Single `bin/install` probes which supported agents are present and wires a state hook only for **omp now** (pi later via shared API); claude/opencode stay on inference+JSONL. Write only into an existing config; record in `~/.orbler/manifest.json`; idempotent + reversible uninstaller; defensive hook (never throws); confirm whether omp supplies the hook runtime (else use `.js`/`.sh`, not `.ts`).
- **D5 — Event precedence.** Write the full event→state precedence table, including explicit decisions for `tool_approval_requested`, `auto_retry_*`, `agent_*`, `session_switch`, `message_*`; rule: *event drives the transition, `ctx` refines it*.
- **D6 — Uniform seam.** Hook is a *producer only*; everything flows through the standard `detect/get_session/get_state/get_name` contract. Extend `lib.sh` `get_symbol`/`urgency_score` only if new states are introduced. Keep `@pi_*` legacy; add discrete `@omp_*` options.

**Staging:**
- **Phase 0 — De-risk spike** (small): confirm omp's hook runtime + exact event object shape + `ctx.isIdle()`/`hasPendingMessages()` semantics; freeze the schema version and precedence table. If the spike is blocked by missing omp API, do Phase 1's module + TTL fallback anyway.
- **Phase 1 — Vertical slice** (the deliverable): `agents/omp.sh` (contract + TTL guard + jq/grep), hook installer + uninstaller, precedence table implemented, CI-safe event→state mapping test + `state.json` fixtures, README/`AGENTS.md` row. ⚠️ Without a hook there is no state source, so ship module + installer together; the module's TTL guard is what makes this safe.
- **Phase 2 — Enrichment:** per-session file correctness (D2) if not in slice, richer schema (tool/model), HUD/grid context (deep-link to session/cwd), `auto_retry_*` visual pulse.
- **Phase 3 — Conditional** (needs omp-side APIs): bidirectional pause/approve from tmux; generalize the sidecar pattern to other agents.

**Top risks to carry into design:** (1) crash/TTL staleness → ghost busy orbs; (2) multi-session single-file collisions; (3) omp hook-API drift + runtime (`[INFERENCE]` until the spike confirms); (4) incomplete/incoherent event→state mapping; (5) silent cross-tool config mutation erupting in sandboxes or after omp updates.