/**
 * Headless reducer tests — run with `bun run tests/test_omp_state_machine.ts`.
 * Pure TS, no omp installation required (CI-safe). Covers every row of the
 * event→state precedence table in docs/design/omp-2-design.md §5.2.
 */
import {
  parentSessionIdFromFile,
  reduce,
  type OmpSidecar,
  type ReduceMeta,
  type ReduceResult,
  type ReducerState,
  type Refinements,
} from "../hooks/omp-state";

let passed = 0;
let failed = 0;

function check(name: string, cond: boolean): void {
  if (cond) {
    passed += 1;
    console.log("  ✔ " + name);
  } else {
    failed += 1;
    console.error("  ✘ " + name);
  }
}

type Over = Partial<Omit<ReduceMeta, "refinements">>;

const BUSY: Refinements = { isIdle: false, hasPendingMessages: false };
const IDLE_REF: Refinements = { isIdle: true, hasPendingMessages: false };
const PENDING: Refinements = { isIdle: false, hasPendingMessages: true };

const BASE = { timestamp: 1000, sessionId: "s1", pid: 42, cwd: "/work" };

let st: ReducerState = { file: null, inTurn: false };
let last: ReduceResult = { file: null, inTurn: false, sweep: false };

function fresh(): void {
  st = { file: null, inTurn: false };
}

function go(
  event: string,
  refs: Refinements = BUSY,
  over: Over = {},
): ReduceResult {
  last = reduce(st, event, { ...BASE, ...over, refinements: refs });
  st = { file: last.file, inTurn: last.inTurn };
  return last;
}

const file = (): OmpSidecar | null => st.file;

// ── session lifecycle ────────────────────────────────────────────

fresh();
{
  const r = go("session_start", IDLE_REF);
  check("session_start idle → idle", file()?.state === "idle");
  check("session_start sets active", file()?.active === true);
  check(
    "session_start records sessionId/pid/cwd",
    file()?.sessionId === "s1" && file()?.pid === 42 && file()?.cwd === "/work",
  );
  check("session_start clears inTurn", st.inTurn === false);
  check("session_start has version 1", file()?.version === 1);
  check("session_start starts unblocked", file()?.blocked === false && file()?.blockedBy === null);
  check("session_start does not sweep", r.sweep === false);
}

fresh();
check("session_start busy → working", go("session_start").file?.state === "working");

// ── turn lifecycle ───────────────────────────────────────────────

fresh();
go("session_start", IDLE_REF);
go("turn_start");
check("turn_start → thinking", file()?.state === "thinking");
check("turn_start sets inTurn", st.inTurn === true);
go("tool_call");
check("tool_call → working", file()?.state === "working");
go("tool_result");
check("tool_result → thinking", file()?.state === "thinking");
go("turn_end", IDLE_REF);
check("turn_end → idle", file()?.state === "idle");
check("turn_end clears inTurn", st.inTurn === false);

fresh();
go("session_start", IDLE_REF);
go("turn_start");
go("tool_call");
go("tool_result");
go("turn_end", PENDING);
check("turn_end with pending messages → working", file()?.state === "working");

// tool_execution_* observability events keep working
fresh();
go("session_start", IDLE_REF);
go("turn_start");
go("tool_execution_start");
check("tool_execution_start → working", file()?.state === "working");
go("tool_execution_update");
check("tool_execution_update keeps working", file()?.state === "working");
go("tool_execution_end");
check("tool_execution_end keeps working (tool_result still pending)", file()?.state === "working");
go("tool_result");
check("after tool_execution_end, tool_result → thinking", file()?.state === "thinking");

// ── tool approval ────────────────────────────────────────────────

fresh();
go("session_start", IDLE_REF);
go("turn_start");
go("tool_call");
go("tool_approval_requested");
check("approval keeps working (never idle)", file()?.state === "working");
check("approval sets blocked flag", file()?.blocked === true && file()?.blockedBy === "tool_approval");
go("tool_approval_resolved");
check("approval resolution clears blocked", file()?.blocked === false && file()?.blockedBy === null);
check("approval resolution keeps state", file()?.state === "working");

// ── agent/subagent events ────────────────────────────────────────

fresh();
go("session_start", IDLE_REF);
go("turn_start");
go("agent_start");
check("agent_start → working", file()?.state === "working");
go("agent_end");
check("agent_end in turn → thinking", file()?.state === "thinking");
go("turn_end", IDLE_REF);
go("agent_end");
check("agent_end outside turn keeps idle", file()?.state === "idle");

// ── transient phases never flap ──────────────────────────────────

fresh();
go("session_start", IDLE_REF);
go("turn_start");
go("auto_retry_start");
check("auto_retry_start → working", file()?.state === "working");
go("auto_retry_end");
check("auto_retry_end → thinking", file()?.state === "thinking");
go("auto_compaction_start");
check("auto_compaction_start → working", file()?.state === "working");
go("auto_compaction_end");
check("auto_compaction_end → thinking", file()?.state === "thinking");

// ── keep events: refresh timestamp/cwd, never change state ───────

fresh();
go("session_start", IDLE_REF);
for (const ev of [
  "before_agent_start",
  "retry_fallback_applied",
  "retry_fallback_succeeded",
  "ttsr_triggered",
  "todo_reminder",
  "goal_updated",
  "session_before_switch",
  "session_before_branch",
  "session_before_compact",
  "session_before_tree",
]) {
  const r = go(ev, BUSY, { timestamp: 2000 });
  check(`keep event ${ev} leaves state idle`, file()?.state === "idle");
  check(`keep event ${ev} refreshes timestamp`, file()?.timestamp === 2000);
  check(`keep event ${ev} does not sweep`, r.sweep === false);
}

// ── session switch ───────────────────────────────────────────────

fresh();
go("session_start", IDLE_REF);
{
  const r = go("session_switch", IDLE_REF, { timestamp: 2000 });
  check("session_switch idle → idle", file()?.state === "idle");
  check("session_switch sets active", file()?.active === true);
  check("session_switch demands sibling sweep", r.sweep === true);
}
{
  const r = go("session_switch", BUSY, { timestamp: 3000 });
  check("session_switch busy → working", file()?.state === "working");
  check("session_switch still screens (sweep every switch)", r.sweep === true);
}

// ── shutdown / stop delete the sidecar ───────────────────────────

fresh();
go("session_start", IDLE_REF);
go("turn_start");
check("session_shutdown → file null", go("session_shutdown").file === null);
check("session_shutdown clears inTurn", st.inTurn === false);

fresh();
go("session_start", IDLE_REF);
go("turn_start");
{
  // session_stop = the RUN ended (omp still open); observed followed by
  // agent_end. Must not delete the sidecar.
  const r = go("session_stop");
  check("session_stop keeps the sidecar", r.file !== null);
  check("session_stop → idle", r.file?.state === "idle");
  check("session_stop clears inTurn", st.inTurn === false);
  go("agent_end");
  check("agent_end after session_stop stays idle", file()?.state === "idle");
}

// ── before first session: nothing is written; unknown events inert ─

fresh();
check("keep event before session_start keeps null", go("todo_reminder").file === null);
fresh();
check("unknown event before session_start keeps null", go("bogus_event").file === null);

fresh();
go("session_start", IDLE_REF);
const before = JSON.stringify(file());
go("totally_unknown_event");
check("unknown event leaves sidecar untouched", JSON.stringify(file()) === before);

// ── full scenario ────────────────────────────────────────────────

fresh();
go("session_start", IDLE_REF);
go("turn_start");
go("tool_call");
go("tool_approval_requested");
go("auto_retry_start");
go("auto_retry_end");
go("tool_approval_resolved");
go("tool_result");
go("turn_end", IDLE_REF);
check("scenario ends idle", file()?.state === "idle");
check("scenario leaves unblocked", file()?.blocked === false && file()?.blockedBy === null);
check("scenario clears inTurn", st.inTurn === false);
check("scenario keeps version 1", file()?.version === 1);

// ── subagent (task) sessions ─────────────────────────────────────

check(
  "parentSessionIdFromFile: subagent file → parent id",
  parentSessionIdFromFile(
    "/h/.omp/agent/sessions/-proj/2026-12-01T13-46-24-981Z_01a231db-4b55-7214-9dae-5348cab47f54/ReadmeAccuracy.jsonl",
  ) === "01a231db-4b55-7214-9dae-5348cab47f54",
);
check(
  "parentSessionIdFromFile: top-level file → null",
  parentSessionIdFromFile(
    "/h/.omp/agent/sessions/-proj/2026-12-01T13-46-24-981Z_01a231db-4b55-7214-9dae-5348cab47f54.jsonl",
  ) === null,
);
check("parentSessionIdFromFile: undefined → null", parentSessionIdFromFile(undefined) === null);

fresh();
{
  const SUB = { sessionId: "sub1", parentSessionId: "s1" };
  go("session_start", BUSY, SUB);
  check("subagent sidecar records parentSessionId", file()?.parentSessionId === "s1");
  go("agent_start", BUSY, SUB);
  go("turn_start", BUSY, SUB);
  check("subagent turn → thinking", file()?.state === "thinking");
  go("turn_end", IDLE_REF, SUB);
  const r = go("agent_end", IDLE_REF, SUB);
  check("subagent agent_end → sidecar removed", r.file === null);
  check("subagent agent_end clears inTurn", st.inTurn === false);
  const again = go("agent_start", BUSY, SUB);
  check("reactivated subagent (agent_start) recreates sidecar", again.file?.state === "working");
  check("reactivated subagent keeps parent link", again.file?.parentSessionId === "s1");
}

fresh();
{
  go("session_start", IDLE_REF);
  check("top-level sidecar has parentSessionId null", file()?.parentSessionId === null);
  go("agent_end");
  check("top-level agent_end keeps sidecar", file() !== null);
}

console.log(`\nomp state machine: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
