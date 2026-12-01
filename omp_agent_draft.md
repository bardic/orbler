# Draft: First-class `omp` agent for orbler (hook-written state sidecar)

**Phase:** EGM draft (design pass after `concepts_brief.md`)
**Date:** 2026-11-10
**Status:** DRAFT — v1, ready for goldfish review
**Input:** `concepts_brief.md` (7-lens BRAINSTORM synthesis, decisions D1–D6)
**Spike evidence:** gathered live in this session against `omp://hooks.md` and
`omp://extensions.md`, plus the orbler source at the workspace root. Items the
spike could not settle are marked **PROBE** in §2 and §12.

---

## 1. What this draft does

Resolves every open question the brief left for the design pass, and corrects
three premises the spike disproved:

1. **`message_*` events do not exist.** omp's lifecycle surface has no
   `message_*` events (session, turn, agent, tool, reliability signals only;
   stream events are `input`/`assistant_message`/`message_update` and are
   payload, not state). The precedence table subscribes to nothing called
   `message_*`.
2. **`tool_approval_requested` is observability-only** — emitted by
   `wrapper.ts` *only when the tool requires approval and an approval handler
   is registered*. It is real, but best-effort; the module must treat its
   absence as normal.
3. **Naive timestamp TTL is wrong and would flap the status bar.**
   `idle` sessions legitimately stop writing (pid alive, old timestamp) and a
   long model call legitimately produces minutes with no events. A blanket
   "timestamp older than TTL → none" turns 20 s of thinking into a ghost-free
   but *blinking* orb. The crash guard belongs on **live-pid liveness**, with
   TTL demoted to a fallback for when liveness can't be confirmed (§4.4).

Two design decisions are made where the brief left them open:

- **`tool_approval_requested` → do NOT emit `idle`.** orbler's `idle` means
  "agent finished, waiting on you" (`scripts/lib.sh` `urgency_score` comment).
  A blocked mid-turn agent is not finished. Keep the current state, set
  `blocked: true` / `blockedBy: "tool_approval"` in the sidecar; the HUD can
  show the banner (Phase 2). No new state value, so `get_symbol` /
  `urgency_score` / `window_bg_color` stay untouched (brief D6).
- **Retries/compactions are transient → map to `working`, never flap.**
  `auto_retry_start/end`, `auto_compaction_start/end` set `working`; the end
  events return to `thinking` (model phase resumes).

---

## 2. Spike findings (Phase 0 de-risked here)

### 2.1 Confirmed (evidence-grounded)

| Question | Finding | Evidence |
|---|---|---|
| Hook runtime | omp ships as a **bun** binary (`omp/18.18.6` in this env); hooks are `.ts`/`.js` factories loaded into omp's own runtime. **`.ts` is safe** — orbler gains no Node dependency; its bash reads JSON only. | `omp://hooks.md` ("JS/TS hook factories … loaded as extension modules"); `~/.omp/agent/hooks/pre/` exists (empty) here |
| Hook location | `<agentDir>/hooks/pre/*.{ts,js}`; `agentDir` = `~/.omp/agent` | `omp://hooks.md`; dir observed |
| Factory shape | `export default ({ pi, ctx }) => { pi.on("session_start", …) }`, handlers bind via the event bus | `omp://extensions.md` §"extension shape" example |
| Event surface | `session_start` … `session_shutdown` (incl. `session_before_switch`/`session_switch`, branch/compact/tree pairs); `turn_start`/`turn_end`; `before_agent_start`/`agent_start`/`agent_end`; `tool_call`/`tool_result`; `tool_execution_start/update/end` (observability); `tool_approval_requested`/`tool_approval_resolved` (observability, approval handler required); `auto_compaction_start/end`, `auto_retry_start/end`, `retry_fallback_applied/succeeded`, `ttsr_triggered`, `todo_reminder`, `goal_updated` | `omp://hooks.md` "Event surfaces"; `omp://extensions.md` tool events |
| ctx API | `hasUI`, `cwd`, `sessionManager`, `modelRegistry`, `model`, `isIdle()`, `hasPendingMessages()`, `abort()` | `omp://hooks.md` + `omp://extensions.md` |
| Session identity | `ctx.sessionManager.getSessionId()` names the handler's own session | `omp://extensions.md` (file-write-fallback section) |
| Error isolation | Legacy `HookRunner.emit` catches handler errors, emits `HookError`, continues; extension runner isolates handlers | `omp://hooks.md` "Event-time" |
| Contract wiring | `detect_agents.sh` sources each `agents/*.sh`, calls `detect "$pids"` → `get_session "$pids"` → `get_state "$session" "$PANE_ID"`, prints `agent:session:state`; pids arrive **`sort -un`** (BFS order lost) | `scripts/detect_agents.sh` main |
| State vocabulary | `thinking|working|background|idle|error|none`; `background` = turn ended + background shell still running | `scripts/lib.sh` |

### 2.2 Still to probe (Phase 0 remainder, needs a live omp session)

These are cheap, one-time observations; none blocks the module or installer,
which are written defensively against all answers:

1. **Event payload fields** — do `session_start`/`session_switch`/`turn_end`
   payloads carry `sessionId`/`cwd`, or must the handler rely on `ctx` alone?
   Design uses `ctx` only; payload is informational.
2. **`session_switch` delivery** — which session's handler fires (incoming,
   outgoing, or both)? §5.2 sweeps siblings on the handler side, so the design
   is correct either way; the probe just confirms the blast radius.
3. **Subagent sessions** — do task/child sessions fire their own
   `session_start`/`turn_start` through the hook, and is there a ctx tell to
   distinguish them? Known limitation §10 until answered.
4. **Factory export** — confirm exact export name/default shape by loading a
   spy hook that logs one event, then remove it.
5. **Env vars** — scan `pid_environ_all` of a running omp for a session
   var (like pi's `PI_SESSION_FILE`). If present, `get_session` gets a
   one-line shortcut; the root-pid algorithm in §6.2 works regardless.

Spy-hook probe source: `~/.omp/agent/hooks/pre/zz-probe.ts` writing every event
to a temp file; deleted after one session. Fully reversible; orbler keeps its
"read-only core, opt-in bridge" stance even for probes.

---

## 3. Architecture (decisions D1, D3, D4, D6 confirmed)

```
omp (bun runtime)                 orbler (bash, tmux)
┌───────────────────────┐         ┌──────────────────────────────┐
│ hooks/pre/omp-state.ts│  writes │ agents/omp.sh                │
│  pi.on(...) handlers  │ ──────► │  detect / get_session        │
│  pure reducer (no omp │ JSON    │  get_state / get_name        │
│  imports, unit-tested)│         │  jq or grep fallback         │
└───────────────────────┘         │  pid-liveness guard (crash)  │
  per-session sidecars            │  TTL fallback (macOS/blind)  │
  ~/.omp/agent/state/*.json       └──────────────────────────────┘
                                          │ 0|1, session path, state
                                          ▼
                              detect_agents.sh → status/watcher/HUD
```

- **Producer only** (D6): the hook never reads orbler config and orbler never
  writes omp config at runtime. The only write-path is the installer.
- **Sidecar-preferred, self-healing** (D1): exact state when the sidecar is
  fresh **and** its writer is verifiably alive; otherwise `none` (module-level
  fallback to journal inference is explicitly *not* built in v1 — §4.5).
- **Versioned, unknown-field-tolerant** (D3): `version` first field, reads via
  `.field // default`, unused fields ignored.

---

## 4. Sidecar schema v1 (`~/.omp/agent/state/omp-<sessionId>.json`)

One file **per session** (D2). Filename: `oid = sessionId` with
`/[^A-Za-z0-9._-]/` → `-`, prefixed `omp-`, suffix `.json`.
`state` dir is exclusively orbler's (`~/.omp/agent/state/`), glob-removable on
uninstall.

```jsonc
{
  "version": 1,
  "state": "thinking",        // "thinking" | "working" | "idle"  (hook emits only these)
  "timestamp": 1731312000,    // epoch SECONDS, last event (portable: GNU+BSD date, jq, bash)
  "sessionId": "-Development-projects-orbler",
  "pid": 12345,               // omp process.pid — liveness anchor (crash guard)
  "cwd": "/home/u/Development/projects/orbler",
  "active": true,             // pane-resolution tiebreak; §5.2
  "blocked": false,           // tool approval wait
  "blockedBy": null           // null | "tool_approval"
}
```

Decisions baked in:

- **`pid` is the primary staleness signal**; `timestamp` is secondary (§4.4).
  Both present, both required (D3).
- **Epoch seconds, not ms, not ISO**: bash `date +%s` is portable to BSD/macOS,
  jq arithmetic is trivial. 2 s poll cadence needs no sub-second precision.
- **`version` is a discriminator, not negotiator**: the hook writes 1; future
  majors bump it; orbler reads any `version` and only requires `state`,
  `timestamp`, `pid`. Unknown fields survive round-trips (hook preserves them).
- **`active`** is the answer to single-global-file collisions (brief §"Secondary
  trade-offs"): the pane shows the newest **active** sidecar for its omp process.

### 4.1 Write procedure (hook side)

Atomic, never torn: write `state/omp-<oid>.json.tmp` then `rename` over the
target (same dir ⇒ same filesystem). `mkdir -p state/` once at factory load and
on write failure. Handler never throws (run in try/catch; log first failure,
then stay silent). If the state dir is unwritable (sandbox), the hook quietly
no-ops — **omp's own operation is never affected** (D4 "no plugin change can
break the agent").

### 4.2 Read procedure (module side)

`get_state`: `jq -r '{version,state,timestamp,sessionId,pid,cwd,active,blocked}'`
→ prune `null`/empty → validate liveness (§4.4) → emit `state` filtered to the
known enum, else `none`. `jq` absent → grep fallback, consistent with the pi
module: extract `"state"`, `"timestamp"`, `"pid"` via
`grep -o '"field": *"[^"]*"'` / `[0-9]*`.

### 4.3 Pane → session resolution (D2, multi-session)

`get_session(pids)` walks the *sorted* pid list from `detect_agents.sh` (order
is meaningless — `sort -un`):

1. Find every pid whose **argv0 is `omp`** (`pid_argv0`, `scripts/lib.sh`).
   Empty argv0 (macOS) → skip; `/proc` unavailable → fall back to TTL-only
   (§4.4).
2. **Collapse to the root omp**: for each candidate, climb the ppid chain
   (`/proc/<pid>/stat` field 4 on Linux); the topmost `omp` ancestor is the
   pane's primary agent. Subagent *processes* (children of the root, also
   argv0 `omp`) collapse onto it. `get_session("$pids")` yields one root.
3. Scan `state/omp-*.json`, `jq`-filter `.pid == <root>`; among them prefer
   `.active == true` (absent field ⇒ treat as active for backward compat),
   then newest `.timestamp`. That path is the session identifier returned.
4. If `.pid == root` matches nothing (e.g. hook not yet loaded), return empty
   (exit 1) → `detect_agents.sh` prints `omp::none`.

Same-process child (task) sessions share the root pid; those sidecars are
handled by the `active` preference and the known limitation in §10.

### 4.4 Staleness & crash guard (the part every earlier draft got subtly wrong)

**Primary — writer liveness.** A sidecar is valid iff:
`kill -0 "$pid"` **and** `pid_argv0 "$pid" == omp` (when readable).
Covers `kill -9` (no `session_shutdown` → file remains; pid dead → `none`),
pid reuse (argv0 no longer `omp` → `none`), and stale files from dead sessions.
No false negatives: long model calls and idle stretches never expire, because
liveness has nothing to do with the file's age.

**Secondary — `@omp_stale_after` TTL (default 30 s), used only when liveness
cannot be confirmed on this platform**: argv0 unreadable or no `/proc`
(macOS blind). Then: `now - timestamp > TTL` ⇒ `none` **unless**
`state == idle` (idle legitimately stops writing; a live-idle agent must not
blink). This is the brief's "hard requirement" kept, but precisely scoped so it
cannot flap busy or idle states.

`get_state` result:

| condition | result |
|---|---|
| file missing / unparseable | `none` |
| pid dead or argv0 not omp | `none` |
| argv0 unreadable AND timestamp stale AND state ≠ idle | `none` |
| otherwise | sidecar `state` (enum-filtered) |

### 4.5 Fallback chain — deliberately terminated at `none`

The brief's "fall back to journal inference" is **not built in v1**. omp's
JSONL is exactly what the author's premise calls imprecise; re-parsing it would
reintroduce the guessed-state problem the hook exists to eliminate. Degradation
is graceful: stale/dead sidecar ⇒ `omp::none` ⇒ no orb, other agents
unaffected. Journal fallback returns to the table only if a signal gap shows up
in practice (Phase 3 conditional).

---

## 5. Hook design (`~/.omp/agent/hooks/pre/omp-state.ts`)

### 5.1 Structure

**Single file (`hooks/omp-state.ts`)** — verified live during Phase 1: omp's
loader discovers *every* `hooks/pre/*.ts` and requires a default factory, so a
separate reducer module errors the loader (`Extension does not export a valid
factory function`). The pure reducer `reduce()` therefore lives inside the
hook file, exported for headless tests (D4: CI-safe, §8); the factory is a
thin `export default function (pi: HookAPI) { pi.on(...) }` wrapper (matches
the convention in use by `catalyst-lock.ts`), copied by the installer. Never
throws; no omp-only imports beyond the `pi`/`ctx` the factory receives.

Also verified live: a `session_start` sweep deletes sidecars whose writer pid
is dead, because termination paths such as `omp -p` print mode exit without
emitting `session_shutdown`; orbler's liveness guard (and the sweep) make
orphaned files harmless.

### 5.2 Precedence table (D5 — every subscribed event decided)

Rule: **event drives the transition; `ctx` refines it.** All *change* events
write the sidecar (timestamp + cwd refreshed); ignored events may still refresh
timestamp on the same state so busy files stay fresh.

| # | Event | State after | Notes |
|---|---|---|---|
| 1 | `session_start` | `idle` if `ctx.isIdle()`, else `working` | initial write; `active = true` |
| 2 | `turn_start` | `thinking` | model generating |
| 3 | `tool_call` | `working` | tool executing |
| 4 | `tool_execution_start` / `_update` / `_end` | `working` (keep) | observability; no downgrade on `_end` |
| 5 | `tool_result` | `thinking` | back to model |
| 6 | `tool_approval_requested` | *unchanged*; `blocked=true, blockedBy="tool_approval"` | **not** `idle` (mid-turn; see §1). Fires only with an approval handler registered — best-effort |
| 7 | `tool_approval_resolved` | *unchanged*; `blocked=false` | |
| 8 | `agent_start` | `working` | subagent spawned = pane busy |
| 9 | `agent_end` | `thinking` if in turn (from `turn_start`, not yet `turn_end`) else keeps prior | parent resumes |
| 10 | `before_agent_start` | *unchanged* | context injection; payload only |
| 11 | `auto_retry_start` | `working` | transient — never flap thinking↔working |
| 12 | `auto_retry_end` | `thinking` | model resumes |
| 13 | `retry_fallback_applied` / `retry_fallback_succeeded` | *unchanged* | informational |
| 14 | `auto_compaction_start` / `_end` | `working` / `thinking` | mid-turn maintenance |
| 15 | `ttsr_triggered`, `todo_reminder`, `goal_updated` | *unchanged* | informational |
| 16 | `session_before_switch` / `_branch` / `_compact` / `_tree` | *unchanged* | |
| 17 | `session_switch` | same rule as #1; **sweep**: mark sibling sidecars (`pid == own pid`, `sessionId != own`) `active=false`, self `active=true` | new active session wins the pane (works whether the handler fires in incoming or outgoing session — sweep is idempotent both ways) |
| 18 | `session_shutdown` / `session_stop` | **delete** own sidecar | best-effort; crash path is covered by §4.4 instead |
| — | `message_*` (brief) | — | **does not exist** — see §1; stream events not subscribed in v1 |

Ordering collisions ("precedence" in the strict sense): there is no event
queue; each event writes its own outcome, last write wins, and the table above
is total (every subscribed event listed, every outcome stated). The only
refinement rule is at #1/#17 via `ctx.isIdle()` and at `turn_end`:

- **`turn_end`** → `idle`, **unless** `ctx.hasPendingMessages()` ⇒ `working`
  (queued turns continue). This is the one place ctx overrides the event, per
  the brief rule — ctx *refines* a transition event; it never creates one.

### 5.3 Uninstall / reversibility

Uninstall deletes the copied hook + `state/` dir. Because the hook is a pure
producer with zero orbler-round-trip, deleting it mid-session is safe: next
event writes nothing; existing sidecars age out via §4.4; reinstall restores
with the next event.

---

## 6. `agents/omp.sh` (module contract, D6)

| Function | Behavior |
|---|---|
| `detect "$pids"` | 0 if any pid's argv0 is `omp` (and not another agent); else 1 |
| `get_session "$pids"` | §4.3 root-pid collapse → newest active sidecar path; echo path, 0/1 |
| `get_state "$session" "$PANE_ID"` | §4.2 read + §4.4 liveness gate; echo `thinking\|working\|idle\|none`. Second arg accepted and ignored (no `background` screen-scrape in v1) |
| `get_name` | `omp` |

- Env override for tests/sandboxes: `OMP_AGENT_DIR` (mirrors
  `PI_CODING_AGENT_DIR`), default `$HOME/.omp/agent`; state dir =
  `$OMP_AGENT_DIR/state`.
- `background` is **out of v1**: the claude module detects it by screen-capture
  of "N shell(s) still running", which omp's TUI doesn't print. If omp later
  exposes a background-shell signal, it lands in the sidecar (`blocked` proved
  the pattern). Documented limitation, not a regression — omp panes report
  `idle` where they'd previously have no orb at all.
- `@omp_stale_after` (tmux option, default 30) — §4.4 TTL. No other new
  options; `@pi_*` namespace untouched.

---

## 7. Installer (D4 — probe-and-gate; reversible)

`bin/install` (extend the existing TPM hook) + new `bin/uninstall`:

1. **Probe** (single pass, decision (a)): `command -v omp` AND readable
   `~/.omp/agent` ⇒ omp present. Write the omp hook **only then**; claude /
   opencode / pi configs never touched (their modules stay on
   inference+JSONL).
2. **Write**: `mkdir -p ~/.omp/agent/hooks/pre ~/.omp/agent/state`; copy
   `hooks/omp-state.ts` + `hooks/omp-state-machine.ts` (idempotent: skip if
   content identical, else overwrite).
3. **Record** `~/.orbler/manifest.json`:
   `{"plugin":"orbler","version":"…","installed":[{"agent":"omp","hook":…,"stateDir":…,"files":[…],"dirs":[…]}],"at":"ISO"}`.
   Everything uninstall touches comes from the manifest — nothing else
   (`read-only core` preserved).
4. **Report**: extend the existing "Supported agents: pi, Claude Code,
   OpenCode" line with omp (and "state hook wired" when it was).
5. **Uninstall**: read manifest → delete listed files → delete `state/`
   (glob `omp-*.json` within) → delete manifest. Never touches omp config
   outside the recorded paths.

---

## 8. Tests (CI-safe, no omp required)

Follows `tests/test_agent_modules.sh` conventions plus one new harness:

| Test | What it proves | Runs without omp? |
|---|---|---|
| `tests/test_omp_state_machine.ts` | The pure reducer, fed fixture event sequences → expected states: every row of the §5.2 table, turn_end/pending-messages refinement, approval blocked→resolved, retry no-flap, switch sweep, shutdown delete, unknown event ignore | yes (bun or node; `bun test` when `command -v bun`, else skip with NOTE) |
| `test_get_state_parsing` (in `test_agent_modules.sh`) | `get_state` on fixture sidecars: thinking/working/idle/blocked/null-fields; missing file → `none`; **dead-pid fixture → `none`** (fixture pid = a self-spawned `sleep` that exits); stale+argv0-unreadable+non-idle → `none` | yes |
| `test_get_session_resolution` | Fixture dir `$OMP_AGENT_DIR/state/` with two sidecars, same pid, one `active:false`+newer → active wins; different pids → pid filter wins; empty dir → exit 1 | yes |
| `test_detect` | argv0-based detect against synthetic `bash -c 'exec -a omp sleep 3'` | yes (Linux) |

New fixtures live in `tests/fixtures/omp/`; module tests set `OMP_AGENT_DIR`
instead of touching `~/.omp` — no foreign-config writes in CI (the probe in
§2.2 stays a manual, one-time action).

---

## 9. Docs

- `README.md`: supported agents list + row for omp; `@omp_stale_after` option;
  "renamed/removed omp events degrade to `none`, never break omp" note.
- `AGENTS.md`: `| omp | omp.sh | 📝 |` → ✅ when shipped.

---

## 10. Staging update

**Phase 0 (de-risk) — mostly done by this draft.** Confirmed: runtime
(bun), hook dir/path, event surface, ctx API, session identity, no
`message_*`, approval observability. Remaining probes (§2.2) are post-hoc
confirmations, each with a designed-for-either-answer path.

**Phase 1 (v1 slice, the deliverable)** — frozen scope:
`agents/omp.sh` (§6), hook + reducer (§5), installer/uninstaller (§7),
tests (§8), docs (§9). **Ships module + hook + installer together** (brief's
⚠️: without the hook there is no state source; the §4.4 guard is what makes it
safe to ship at all).

**Phase 2 — enrichment:** per-session correctness already in v1 by design
(§4.3); remaining: richer schema (`toolName`, `model`), HUD approval banner
from `blocked`, `auto_retry` visual pulse, subagent flag from probe #3, deep
links (sessionId/cwd).

**Phase 3 — conditional (needs omp APIs):** bidirectional pause/approve from
tmux; generalize the sidecar pattern (pi via the shared extension API —
still deferred); journal fallback only if a real signal gap appears.

---

## 11. Decisions log (vs. `concepts_brief.md`)

| Decision | Brief | Draft |
|---|---|---|
| D1 hybrid | TTL + live-pid | **Refined**: liveness-first, TTL only when liveness unconfirmable (§4.4) — naive TTL would flap idle/busy states |
| D2 multi-session | per-session files | Confirmed + `active` flag for pane tiebreaks; root-pid collapse instead of env (sorted-pid reality) |
| D3 schema | versioned, timestamp, pid | Confirmed; epoch **seconds** for BSD-portable arithmetic |
| D4 install | probe-and-gate, manifest, reversible | Confirmed; hook runtime question answered (**bun**, `.ts` OK) |
| D5 precedence | write table | Done (§5.2); `message_*` removed, approval → `blocked` (not `idle`), retries → no-flap `working` |
| D6 uniform seam | producer-only, `@omp_*` | Confirmed; `background` explicitly out of v1 |

---

## 12. Risks (updated from the brief)

| # | Risk | Status / mitigation |
|---|---|---|
| 1 | Ghost busy orb after crash | **Resolved by design**: §4.4 — dead/replaced pid ⇒ `none`, no TTL dependence |
| 2 | Naive TTL blinking busy/idle states | **Resolved**: TTL only when liveness unconfirmable and state ≠ idle |
| 3 | Multi-session single-file collisions | **Resolved**: per-session files + `active` + root-pid collapse |
| 4 | Hook API drift (`[INFERENCE]` → now documented) | **Mitigated**: defensive hook (never throws, errors isolated by omp's runner), unknown-field-tolerant reads, `version` field, degradation = `none`. A renamed event degrades gracefully; orbler errors surface as `HookError` in omp, never break it |
| 5 | Silent cross-tool mutation | **Mitigated**: probe-and-gate, manifest-recorded, real uninstaller |
| 6 | Subagent sidecar confusion (new) | **Known limitation**: task-child sessions share root pid; `active` preference + truthful "busy = busy" value; deep-link identity lost until probe #3 answers |
| 7 | Pid reuse (new) | argv0 re-check on every liveness pass; residual window bounded by poll cadence |
| 8 | `tool_approval_requested` availability (new) | observability-only event — no banner when no approval handler; HUD treats `blocked` as best-effort |

---

## 13. Next step

Phase 1 implementation on a task branch: `agents/omp.sh` + reducer + hook +
installer/uninstaller + tests + docs, per the frozen scope above. Run the
§2.2 probes first (one spy-hook session) and fold answers into the reducer
tests. Green gate = `tests/test_agent_modules.sh` + `bun test
tests/test_omp_state_machine.ts` + `lint.sh`.
