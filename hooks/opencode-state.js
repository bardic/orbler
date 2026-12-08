/**
 * OpenCode state plugin for orbler — installed by orbler's bin/install into
 * OpenCode's global plugins dir and removed by bin/uninstall.
 *
 * Producer only: writes one sidecar per process into
 * <ORBLER_STATE_DIR>/opencode/state/opencode-<pid>.json. orbler's
 * agents/opencode.sh reads those files; orbler never reads OpenCode's own
 * database or config at runtime.
 *
 * Defensive by contract: never throws, never affects OpenCode's operation.
 * If the state dir is unwritable it silently no-ops.
 *
 * The TUI part polls the in-memory session cache (cheap) and records the
 * pane's selected root session: idle, working, or background (the root's
 * turn ended while a child/subagent session still runs). The server part is
 * for local `run`/`mini` processes, which own their lifecycle; full TUIs
 * report through the TUI part instead, because the shared background
 * service cannot know which pane an attached TUI belongs to.
 */
import {
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

// ── Constants ───────────────────────────────────────────────────────────────

const VERSION = 1;

// State model (mirrors scripts/lib.sh's agent states; background is
// "turn over, but work it started is still running").
const THINKING = "thinking";
const WORKING = "working";
const BACKGROUND = "background";
const IDLE = "idle";
const ERROR = "error";

const SIDECAR_PREFIX = "opencode-";
const SIDECAR_EXT = ".json";

// The TUI part: poll the in-memory cache, and refresh a busy sidecar's
// timestamp at this cadence so the module's staleness cap never expires a
// live turn. Idle is legitimately quiet and written once.
const TUI_POLL_MS = 1000;
const BUSY_REFRESH_MS = 2000;

// Process argv markers used to tell a server/service apart from a local agent.
const SERVICE_COMMANDS = ["serve", "service"];
const LIFECYCLE_SERVER_COMMANDS = ["serve", "web", "attach"];
const LOG_FLAGS = ["--print-logs", "--log-level"];

// Protocol values, named so the logic reads as states rather than strings.
const STATUS_RUNNING = "running";
const STATUS_IDLE = "idle";
const STATUS_BUSY = new Set(["busy", "retry"]);
const ROUTE_SESSION = "session";

// Event → state groups (protocol names live here, not in the reducer).
const THINKING_EVENTS = new Set(["chat.message", "session.execution.started"]);
const WORKING_EVENTS = new Set([
  "tool.execute.before",
  "tool.execute.after",
  "permission.asked",
  "question.asked",
  "permission.replied",
  "question.replied",
  "question.rejected",
  "session.compacted",
]);
const IDLE_EVENTS = new Set([
  "session.idle",
  "session.execution.succeeded",
  "session.execution.interrupted",
]);
const ERROR_EVENTS = new Set(["session.error", "session.execution.failed"]);
const THINKING_PARTS = new Set(["text", "reasoning", "step-start", "step-finish"]);
const RUNNING_TOOL_STATES = new Set(["running", "pending"]);
const FINISHED_TOOL_STATES = new Set(["completed", "error"]);

/** Run fn, returning `fallback` if it throws (plugins must never throw). */
function attempt(fn, fallback) {
  try {
    return fn();
  } catch {
    return fallback;
  }
}

// ── Sidecar files ───────────────────────────────────────────────────────────

export function stateDir() {
  return join(
    process.env.ORBLER_STATE_DIR || join(homedir(), ".orbler"),
    "opencode",
    "state",
  );
}

function sidecarPath(pid, dir = stateDir()) {
  return join(dir, `${SIDECAR_PREFIX}${pid}${SIDECAR_EXT}`);
}

function safeCwd() {
  try {
    return process.cwd();
  } catch {
    return "";
  }
}

// mkdir is a syscall per write; remember the last prepared dir instead.
let preparedDir;
function ensureStateDir() {
  const dir = stateDir();
  if (preparedDir !== dir) {
    mkdirSync(dir, { recursive: true });
    preparedDir = dir;
  }
  return dir;
}

/** The sidecar body shared by the TUI and server parts. */
function makeEntry({ state, sessionID, pid, pane }) {
  return {
    state,
    timestamp: Math.floor(Date.now() / 1000),
    sessionID,
    pid,
    cwd: safeCwd(),
    pane: pane || null,
    active: true,
  };
}

/** Write (atomically) this process's sidecar. Never throws. */
export function writeState(entry) {
  try {
    const dir = ensureStateDir();
    const target = sidecarPath(entry.pid, dir);
    const content = JSON.stringify({ version: VERSION, ...entry }, null, 2) + "\n";
    const tmp = target + ".tmp";
    writeFileSync(tmp, content);
    renameSync(tmp, target);
    return true;
  } catch {
    preparedDir = undefined; // the dir may have vanished: re-check next time
    return false;
  }
}

function removeState(pid) {
  try {
    rmSync(sidecarPath(pid));
  } catch {
    /* already gone */
  }
}

/** Drop sidecars whose writer died (kill -9 leaves no dispose callback). */
function sweepDeadWriters() {
  try {
    const dir = stateDir();
    for (const name of readdirSync(dir)) {
      if (!name.endsWith(SIDECAR_EXT)) continue;
      const path = join(dir, name);
      let data;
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
        try {
          rmSync(path);
        } catch {
          /* best effort */
        }
      }
    }
  } catch {
    /* best effort */
  }
}

// ── Pure event → state reducer (exported for headless tests) ────────────────
// Accepts both the V2 event shape ({ type, data }) and the V1 server hook
// shape ({ type, properties }).

function reducePart(prev, part) {
  if (part?.type === "tool") {
    const status = part.state?.status;
    if (RUNNING_TOOL_STATES.has(status)) return WORKING;
    if (FINISHED_TOOL_STATES.has(status)) return THINKING;
    return prev;
  }
  return THINKING_PARTS.has(part?.type) ? THINKING : prev;
}

function reduceStatus(prev, status) {
  const kind = status?.type ?? status;
  if (kind === STATUS_IDLE) return IDLE;
  if (STATUS_BUSY.has(kind)) return WORKING;
  return prev;
}

export function reduce(prev, event) {
  const type = event?.type ?? "";
  const data = event?.data ?? event?.properties ?? {};

  if (type === "message.part.updated") return reducePart(prev, data.part);
  if (type === "session.status") return reduceStatus(prev, data.status);
  if (THINKING_EVENTS.has(type)) return THINKING;
  if (WORKING_EVENTS.has(type)) return WORKING;
  if (IDLE_EVENTS.has(type)) return IDLE;
  if (ERROR_EVENTS.has(type)) return ERROR;
  return prev;
}

// ── Server part (local run / mini) ───────────────────────────────────────────

/** process.argv without flags that never change the subcommand. */
function agentArgs() {
  const args = process.argv.slice(2);
  const separator = args.indexOf("--");
  if (separator !== -1) args.splice(separator);
  while (LOG_FLAGS.includes(args[0]) || args[0]?.startsWith("--log-level=")) {
    args.splice(0, args[0] === "--log-level" ? 2 : 1);
  }
  return args;
}

function isServerProcess() {
  const args = process.argv.slice(2);
  return SERVICE_COMMANDS.some((command) => args.includes(command));
}

/**
 * True when this process owns the local agent lifecycle (run/mini). Full
 * TUIs attached to a shared server do not: their events arrive in the
 * service process, which cannot tell panes apart.
 */
function ownsLocalLifecycle() {
  const args = agentArgs();
  if (args.some((arg) => arg === "--attach" || arg.startsWith("--attach="))) {
    return false;
  }
  return (
    args[0] === "run" ||
    (!LIFECYCLE_SERVER_COMMANDS.includes(args[0]) && args.includes("--mini"))
  );
}

function localLifecycleOwned() {
  try {
    return ownsLocalLifecycle();
  } catch {
    return false;
  }
}

/**
 * Session/state tracker shared by the V2 `setup` entrypoint and the legacy
 * V1 server factory. Writes at most one sidecar per distinct state+session.
 */
function createServerReporter() {
  let sessionID;
  let state = IDLE;
  let lastKey;

  const persist = () => {
    if (!sessionID) return;
    const entry = makeEntry({
      state,
      sessionID,
      pid: process.pid,
      pane: process.env.TMUX_PANE,
    });
    const key = `${entry.state}:${entry.sessionID}`;
    if (key === lastKey) return;
    if (writeState(entry)) lastKey = key;
  };

  return {
    /** A user prompt was submitted (V1 hook only). */
    prompt(id) {
      if (id) sessionID = id;
      state = THINKING;
      persist();
    },
    /** One event from the server's stream (V2) or hook payload (V1). */
    apply(event) {
      if (!event) return;
      const data = event.data ?? event.properties ?? {};
      const id = data.sessionID ?? data.info?.id;
      if (id) sessionID = id;

      if (event.type === "session.deleted") {
        if (sessionID === id) {
          removeState(process.pid);
          sessionID = undefined;
          lastKey = undefined;
        }
        return;
      }

      const next = reduce(state, event);
      if (next === state) return;
      state = next;
      persist();
    },
  };
}

/** Legacy (V1) server factory: hook object. */
export const OrblerServerPlugin = async () => {
  if (!localLifecycleOwned()) return {};
  sweepDeadWriters();
  const reporter = createServerReporter();

  return {
    "chat.message": async ({ sessionID }) => {
      try {
        reporter.prompt(sessionID);
      } catch {
        /* never throw */
      }
    },
    event: async ({ event }) => {
      try {
        reporter.apply(event);
      } catch {
        /* never throw */
      }
    },
  };
};

/**
 * OpenCode V2 server entrypoint: subscribe to the server's event stream.
 * Local run/mini own their lifecycle; the shared service does not (its events
 * cover every pane), so it stays silent there.
 */
export function serverSetup(ctx) {
  if (!localLifecycleOwned()) return;
  if (typeof ctx?.event?.subscribe !== "function") return;

  sweepDeadWriters();
  const reporter = createServerReporter();
  const controller = new AbortController();

  void (async () => {
    try {
      for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
        reporter.apply(event);
      }
    } catch {
      /* aborted or stream failed — never throw */
    }
  })();

  return () => controller.abort();
}

// ── TUI part (full TUI) ──────────────────────────────────────────────────────

export function setup(api) {
  return attempt(() => {
    const pane = process.env.TMUX_PANE;
    if (!pane || isServerProcess()) return;
    if (
      typeof api?.ui?.router?.current !== "function" ||
      typeof api?.data?.session?.status !== "function"
    ) {
      return;
    }

    sweepDeadWriters();

    const pid = process.pid;
    let selected;
    let lastState;
    let lastWrite = 0;
    let disposed = false;

    const rootOf = (id) => attempt(() => api.data.session.root?.(id) ?? id, id);
    const selectedRoot = () => attempt(() => {
      const route = api.ui.router.current();
      return route?.type === ROUTE_SESSION ? rootOf(route.sessionID) : undefined;
    }, undefined);
    const familyOf = (id) => attempt(() => {
      const family = api.data.session.family?.(id);
      return Array.isArray(family) && family.length ? family : [id];
    }, [id]);
    const statusOf = (id) => attempt(() => {
      const status = api.data.session.status(id);
      return typeof status === "string" ? status : status?.type;
    }, undefined);

    const compute = () => {
      if (!selected) return undefined;
      // One pass, no intermediate array: root busy wins; a busy child while
      // the root is idle is background work.
      let rootRunning = false;
      let childRunning = false;
      for (const id of familyOf(selected)) {
        if (statusOf(id) !== STATUS_RUNNING) continue;
        if (id === selected) rootRunning = true;
        else childRunning = true;
      }
      if (rootRunning) return WORKING;
      return childRunning ? BACKGROUND : IDLE;
    };

    const tick = () => {
      if (disposed) return;
      const next = selectedRoot();
      if (next !== selected) {
        if (selected) removeState(pid);
        selected = next;
        lastState = undefined;
      }
      const state = compute();
      if (state === undefined) return;
      const now = Date.now();
      if (state === lastState && (state === IDLE || now - lastWrite < BUSY_REFRESH_MS)) {
        return;
      }
      if (writeState(makeEntry({ state, sessionID: selected, pid, pane }))) {
        lastState = state;
        lastWrite = now;
      }
    };

    const timer = setInterval(tick, TUI_POLL_MS);
    timer.unref?.();
    tick();

    const dispose = () => {
      disposed = true;
      clearInterval(timer);
      removeState(pid);
    };
    if (typeof api.lifecycle?.onDispose === "function") {
      api.lifecycle.onDispose(dispose);
    }
    return dispose;
  }, undefined);
}
