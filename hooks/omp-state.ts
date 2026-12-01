/**
 * omp state hook for orbler — installed at ~/.omp/agent/hooks/pre/omp-state.ts
 * by orbler's bin/install (probe-and-gate) and removed by bin/uninstall.
 *
 * SINGLE FILE on purpose: omp's hook loader discovers every hooks/pre/*.ts
 * and requires a default factory, so the pure reducer lives here too, not in
 * a sibling module. tests/test_omp_state_machine.ts imports reduce() from
 * this file headlessly (bun; no omp installation required).
 *
 * Producer only: subscribes to omp's lifecycle events and writes one sidecar
 * per session into <agentDir>/state/omp-<sessionId>.json. orbler's
 * agents/omp.sh reads those files; orbler never writes into omp config at
 * runtime.
 *
 * Defensive by contract: never throws, never affects omp's own operation.
 * If the state dir is unwritable the hook logs one error and then no-ops.
 */
import {
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { join } from "node:path";

// ── Pure event → state reducer (exported for headless tests) ────────────────
// State model: one sidecar per omp session; the pane module resolves the
// newest ACTIVE sidecar for the pane's root omp process. Events drive the
// transition; ctx refinements (isIdle / hasPendingMessages) refine it.

export type OmpState = "thinking" | "working" | "idle";

export interface OmpSidecar {
  version: 1;
  state: OmpState;
  /** epoch seconds — last event time */
  timestamp: number;
  sessionId: string;
  pid: number;
  cwd: string;
  active: boolean;
  blocked: boolean;
  blockedBy: string | null;
  /**
   * Set on subagent (task) sessions: the session id of the session that
   * spawned it. Subagents run in the same omp process (same pid) and fire
   * their own session_start/agent_start/turn_*; they never fire
   * session_shutdown, only agent_end when done. null = top-level session.
   * Additive field — readers that ignore it keep working (version stays 1).
   */
  parentSessionId: string | null;
}

export interface Refinements {
  isIdle: boolean;
  hasPendingMessages: boolean;
}

export interface ReduceMeta {
  timestamp: number;
  sessionId: string;
  pid: number;
  cwd: string;
  refinements: Refinements;
  parentSessionId?: string | null;
}

export interface ReducerState {
  file: OmpSidecar | null;
  inTurn: boolean;
}

export interface ReduceResult {
  file: OmpSidecar | null;
  inTurn: boolean;
  /** caller should mark same-pid, different-session sidecars inactive */
  sweep: boolean;
}

const IDLE: OmpState = "idle";
const THINKING: OmpState = "thinking";
const WORKING: OmpState = "working";

/** Subscribed events that change no state; timestamp/cwd still refresh. */
const KEEP_EVENTS: Record<string, true> = {
  before_agent_start: true,
  retry_fallback_applied: true,
  retry_fallback_succeeded: true,
  ttsr_triggered: true,
  todo_reminder: true,
  goal_updated: true,
  session_before_switch: true,
  session_before_branch: true,
  session_before_compact: true,
  session_before_tree: true,
};

function makeSidecar(meta: ReduceMeta): OmpSidecar {
  return {
    version: 1,
    state: IDLE,
    timestamp: meta.timestamp,
    sessionId: meta.sessionId,
    pid: meta.pid,
    cwd: meta.cwd,
    active: true,
    blocked: false,
    blockedBy: null,
    parentSessionId: meta.parentSessionId ?? null,
  };
}

export function reduce(
  prev: ReducerState,
  event: string,
  meta: ReduceMeta,
): ReduceResult {
  const { file, inTurn } = prev;
  const { timestamp, sessionId, pid, cwd, refinements } = meta;

  // No sidecar yet and this event does not create one → stay empty.
  // agent_start creates too: a finished subagent's sidecar is removed on
  // agent_end, and omp can reactivate a subagent without a new
  // session_start.
  if (
    file === null &&
    event !== "session_start" &&
    event !== "session_switch" &&
    event !== "agent_start"
  ) {
    return { file: null, inTurn, sweep: false };
  }

  if (file === null) {
    const base = makeSidecar(meta);
    base.state = event === "agent_start" ? WORKING : refinements.isIdle ? IDLE : WORKING;
    return { file: base, inTurn: false, sweep: event === "session_switch" };
  }

  const next: OmpSidecar = {
    ...file,
    timestamp,
    sessionId,
    pid,
    cwd,
    parentSessionId: meta.parentSessionId ?? file.parentSessionId ?? null,
  };

  switch (event) {
    case "session_start":
      next.state = refinements.isIdle ? IDLE : WORKING;
      next.active = true;
      return { file: next, inTurn: false, sweep: false };

    case "session_switch":
      // The newly active session wins the pane; siblings are demoted by
      // the caller via sweep.
      next.state = refinements.isIdle ? IDLE : WORKING;
      next.active = true;
      return { file: next, inTurn, sweep: true };

    case "session_shutdown":
      return { file: null, inTurn: false, sweep: false };

    case "session_stop":
      // The agent's RUN stopped (fires at the end of every prompt, followed
      // by agent_end) — omp itself is still open. Observed with a live
      // probe; it used to be treated like shutdown, deleting the sidecar
      // and blanking the pane after every run.
      next.state = IDLE;
      return { file: next, inTurn: false, sweep: false };

    case "turn_start":
      next.state = THINKING;
      return { file: next, inTurn: true, sweep: false };

    case "turn_end":
      // Queued turns mean the agent keeps working past the visible turn.
      next.state = refinements.hasPendingMessages ? WORKING : IDLE;
      return { file: next, inTurn: false, sweep: false };

    case "tool_call":
    case "tool_execution_start":
    case "tool_execution_update":
    case "tool_execution_end":
      next.state = WORKING;
      return { file: next, inTurn, sweep: false };

    case "tool_result":
      next.state = THINKING;
      return { file: next, inTurn, sweep: false };

    case "tool_approval_requested":
      // Mid-turn block waiting on the user. NOT idle — idle means the
      // agent finished and is waiting on you. State unchanged; the HUD can
      // surface blocked (Phase 2).
      next.blocked = true;
      next.blockedBy = "tool_approval";
      return { file: next, inTurn, sweep: false };

    case "tool_approval_resolved":
      next.blocked = false;
      next.blockedBy = null;
      return { file: next, inTurn, sweep: false };

    case "agent_start":
      // The agent loop started (for this session — top-level or subagent).
      next.state = WORKING;
      return { file: next, inTurn, sweep: false };

    case "agent_end":
      // A subagent is finished at agent_end (it never gets
      // session_shutdown) — drop its sidecar so it stops counting.
      if (next.parentSessionId) return { file: null, inTurn: false, sweep: false };
      if (inTurn) next.state = THINKING;
      return { file: next, inTurn, sweep: false };

    case "auto_retry_start":
    case "auto_compaction_start":
      // Transient phases — map to WORKING so the orb never flaps.
      next.state = WORKING;
      return { file: next, inTurn, sweep: false };

    case "auto_retry_end":
    case "auto_compaction_end":
      next.state = THINKING;
      return { file: next, inTurn, sweep: false };

    default:
      if (KEEP_EVENTS[event]) {
        return { file: next, inTurn, sweep: false };
      }
      // Truly unknown event: leave the sidecar untouched.
      return { file, inTurn, sweep: false };
  }
}

// ── Factory ──────────────────────────────────────────────────────────────────

/**
 * omp ctx surface this hook reads. The real type lives in
 * @oh-my-pi/pi-coding-agent (available to hooks at runtime); this file is
 * deliberately dependency-free, so the shape is re-established here and
 * every member is re-checked with typeof before use — a malformed ctx
 * degrades to fallbacks, never throws.
 */
interface SessionCtx {
  isIdle?: () => boolean;
  hasPendingMessages?: () => boolean;
  cwd?: string;
  sessionId?: string;
  sessionFile?: string;
}

/** Call an optional zero-arg method on obj, bound, never throwing. */
function callStr(obj: unknown, method: string): string | undefined {
  try {
    const f = (obj as Record<string, unknown> | null)?.[method];
    if (typeof f !== "function") return undefined;
    const v = (f as () => unknown).call(obj);
    return v === undefined || v === null ? undefined : String(v);
  } catch {
    return undefined;
  }
}

/**
 * Sanitize the raw ctx payload into a safely-typed view.
 *
 * Methods are called BOUND to their owner: the old code pulled
 * sessionManager.getSessionId off as a bare value (and then looked up
 * `.getSessionId` on the function itself), so every session fell back to
 * the process pid — the parent and all its subagents shared one sidecar
 * and overwrote each other's state.
 */
function sessionOf(ctx: unknown): SessionCtx | null {
  if (typeof ctx !== "object" || ctx === null) return null;
  const o = ctx as Record<string, unknown>;
  const sm = o.sessionManager;
  return {
    isIdle:
      typeof o.isIdle === "function"
        ? () => Boolean((o.isIdle as () => unknown).call(o))
        : undefined,
    hasPendingMessages:
      typeof o.hasPendingMessages === "function"
        ? () => Boolean((o.hasPendingMessages as () => unknown).call(o))
        : undefined,
    cwd: typeof o.cwd === "string" ? o.cwd : undefined,
    sessionId: callStr(sm, "getSessionId"),
    sessionFile: callStr(sm, "getSessionFile"),
  };
}

/**
 * A subagent's transcript lives inside its parent's session directory:
 *   sessions/<cwd>/<ts>_<parentId>.jsonl            ← parent
 *   sessions/<cwd>/<ts>_<parentId>/<TaskName>.jsonl ← subagent
 * so the parent id is the "_<id>" suffix of the containing directory.
 * Returns null for top-level sessions.
 */
export function parentSessionIdFromFile(sessionFile: string | undefined): string | null {
  if (!sessionFile) return null;
  const parts = sessionFile.split("/");
  if (parts.length < 2) return null;
  const dir = parts[parts.length - 2];
  const m = /_([0-9a-fA-F]{8}-[0-9a-fA-F-]{27,})$/.exec(dir);
  return m ? m[1] : null;
}

/** Full subscribed event surface (see omp hooks/extensions docs). */
const EVENTS: readonly string[] = [
  "session_start",
  "session_switch",
  "session_before_switch",
  "session_before_branch",
  "session_before_compact",
  "session_before_tree",
  "session_shutdown",
  "session_stop",
  "turn_start",
  "turn_end",
  "tool_call",
  "tool_result",
  "tool_execution_start",
  "tool_execution_update",
  "tool_execution_end",
  "tool_approval_requested",
  "tool_approval_resolved",
  "before_agent_start",
  "agent_start",
  "agent_end",
  "auto_retry_start",
  "auto_retry_end",
  "retry_fallback_applied",
  "retry_fallback_succeeded",
  "auto_compaction_start",
  "auto_compaction_end",
  "ttsr_triggered",
  "todo_reminder",
  "goal_updated",
];

/** The slice of ExtensionAPI this hook uses. */
interface HookAPI {
  on(event: string, handler: (ev: unknown, ctx: unknown) => void): unknown;
}

export default function (pi: HookAPI) {
  // Probe-API guard: a renamed/missing pi surface must never crash the
  // extension loader.
  if (!pi || typeof pi.on !== "function") {
    console.error("[orbler-omp] pi.on missing — hook not registered");
    return;
  }

  const agentDir =
    process.env.OMP_AGENT_DIR ||
    join(process.env.HOME || ".", ".omp", "agent");
  const stateDir = join(agentDir, "state");

  // Reducer state PER SESSION. Subagent (task) sessions fire their events
  // through the same process — keying by session id keeps their turns from
  // clobbering the parent's state whether omp hands each session its own
  // factory instance or shares one.
  const reducers = new Map<string, ReducerState>();
  const lastWritten = new Map<string, string>();
  let loggedError = false;

  const sidecarName = (sessionId: string) =>
    "omp-" + String(sessionId).replace(/[^A-Za-z0-9._-]/g, "-") + ".json";

  const fallbackMeta = (): { sessionId: string; cwd: string } => {
    try {
      return { sessionId: String(process.pid), cwd: process.cwd() };
    } catch {
      return { sessionId: String(process.pid), cwd: "" };
    }
  };

  // sessionId is passed explicitly: the old version looked up the file to
  // delete from reducer state that the caller had ALREADY reset to null, so
  // session_shutdown never removed anything.
  const persist = (sessionId: string, file: OmpSidecar | null): void => {
    try {
      if (file === null) {
        if (lastWritten.has(sessionId)) {
          try {
            rmSync(join(stateDir, sidecarName(sessionId)));
          } catch {
            /* already gone */
          }
        }
        lastWritten.delete(sessionId);
        return;
      }
      mkdirSync(stateDir, { recursive: true });
      const content = JSON.stringify(file, null, 2) + "\n";
      if (content === lastWritten.get(sessionId)) return;
      const target = join(stateDir, sidecarName(file.sessionId));
      const tmp = target + ".tmp";
      writeFileSync(tmp, content);
      renameSync(tmp, target);
      lastWritten.set(sessionId, content);
    } catch (err) {
      if (!loggedError) {
        console.error(`[orbler-omp] state write failed: ${err}`);
        loggedError = true;
      }
    }
  };

  /**
   * Garbage-collect sidecars whose writer is dead. Some termination paths
   * (e.g. print mode, kill -9) never emit session_shutdown; orphaned files
   * would accumulate. Ran on every session_start; the module's liveness
   * guard would ignore them anyway — this keeps the dir honest.
   */
  const sweepDeadWriters = (): void => {
    try {
      if (!existsSync(stateDir)) return;
      for (const name of readdirSync(stateDir)) {
        if (!name.endsWith(".json")) continue;
        const path = join(stateDir, name);
        let data: Record<string, unknown>;
        try {
          data = JSON.parse(readFileSync(path, "utf8"));
        } catch {
          continue;
        }
        const pid = data && typeof data === "object" ? data.pid : undefined;
        if (typeof pid !== "number") continue;
        try {
          process.kill(pid, 0);
        } catch {
          rmSync(path);
        }
      }
    } catch {
      /* best effort — never throw */
    }
  };

  /** On session switch: demote same-pid sibling sessions (active=false). */
  const sweepSiblings = (own: OmpSidecar): void => {
    try {
      if (!existsSync(stateDir)) return;
      const ownName = sidecarName(own.sessionId);
      for (const name of readdirSync(stateDir)) {
        if (!name.endsWith(".json") || name === ownName) continue;
        const path = join(stateDir, name);
        let data: Record<string, unknown>;
        try {
          data = JSON.parse(readFileSync(path, "utf8"));
        } catch {
          continue;
        }
        if (
          typeof data !== "object" ||
          data === null ||
          data.pid !== own.pid ||
          data.active === false ||
          // subagent sidecars belong to their parent, not to the switch
          (typeof data.parentSessionId === "string" && data.parentSessionId !== "")
        ) {
          continue;
        }
        data.active = false;
        const tmp = path + ".tmp";
        writeFileSync(tmp, JSON.stringify(data, null, 2) + "\n");
        renameSync(tmp, path);
      }
    } catch {
      /* best effort — never throw */
    }
  };

  const handle = (event: string): void => {
    pi.on(event, (_ev: unknown, ctx: unknown) => {
      try {
        if (event === "session_start") sweepDeadWriters();

        const s = sessionOf(ctx);
        const isIdle = s?.isIdle ? s.isIdle() : false;
        const hasPendingMessages = s?.hasPendingMessages ? s.hasPendingMessages() : false;
        const sessionId = s?.sessionId || fallbackMeta().sessionId;
        const cwd = s?.cwd || fallbackMeta().cwd;

        const prev = reducers.get(sessionId) ?? { file: null, inTurn: false };
        const result = reduce(prev, event, {
          timestamp: Math.floor(Date.now() / 1000),
          sessionId,
          pid: process.pid,
          cwd,
          refinements: { isIdle, hasPendingMessages },
          parentSessionId: parentSessionIdFromFile(s?.sessionFile),
        });
        if (result.file === null) reducers.delete(sessionId);
        else reducers.set(sessionId, { file: result.file, inTurn: result.inTurn });
        if (result.sweep && result.file !== null) sweepSiblings(result.file);
        persist(sessionId, result.file);
      } catch (err) {
        if (!loggedError) {
          console.error(`[orbler-omp] handler error: ${err}`);
          loggedError = true;
        }
      }
    });
  };

  for (const event of EVENTS) handle(event);
}
