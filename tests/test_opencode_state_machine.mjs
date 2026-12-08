// Headless tests for the pure reducer in hooks/opencode-state.js.
// Run: node tests/test_opencode_state_machine.mjs
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { reduce, setup } from "../hooks/opencode-state.js";

const cases = [
  // [label, previous, event, expected]
  ["user prompt starts thinking", "idle", { type: "chat.message" }, "thinking"],
  [
    "running tool is working",
    "thinking",
    { type: "message.part.updated", data: { part: { type: "tool", state: { status: "running" } } } },
    "working",
  ],
  [
    "pending tool is working",
    "thinking",
    { type: "message.part.updated", data: { part: { type: "tool", state: { status: "pending" } } } },
    "working",
  ],
  [
    "completed tool returns to thinking",
    "working",
    { type: "message.part.updated", data: { part: { type: "tool", state: { status: "completed" } } } },
    "thinking",
  ],
  [
    "streamed text is thinking",
    "working",
    { type: "message.part.updated", data: { part: { type: "text" } } },
    "thinking",
  ],
  ["busy status is working", "idle", { type: "session.status", data: { status: { type: "busy" } } }, "working"],
  ["retry status is working", "idle", { type: "session.status", data: { status: { type: "retry" } } }, "working"],
  ["idle status is idle", "working", { type: "session.status", data: { status: { type: "idle" } } }, "idle"],
  ["session.idle is idle", "working", { type: "session.idle" }, "idle"],
  ["session.error is error", "working", { type: "session.error" }, "error"],
  ["execution.started is thinking", "idle", { type: "session.execution.started" }, "thinking"],
  ["execution.succeeded is idle", "working", { type: "session.execution.succeeded" }, "idle"],
  ["execution.failed is error", "working", { type: "session.execution.failed" }, "error"],
  ["permission ask is working", "thinking", { type: "permission.asked" }, "working"],
  ["tool hook is working", "thinking", { type: "tool.execute.before" }, "working"],
  // V1 server hook shape: properties instead of data
  [
    "reads V1 properties shape",
    "idle",
    { type: "message.part.updated", properties: { part: { type: "tool", state: { status: "running" } } } },
    "working",
  ],
  ["unknown event keeps state", "working", { type: "session.created" }, "working"],
];

let failed = 0;
for (const [label, prev, event, expected] of cases) {
  const actual = reduce(prev, event);
  if (actual === expected) {
    console.log(`  ✔ ${label}`);
  } else {
    failed += 1;
    console.error(`  ✘ ${label} (expected '${expected}', got '${actual}')`);
  }
}

assert.equal(failed, 0, `${failed} reducer case(s) failed`);

// ── TUI setup ────────────────────────────────────────────────────────────────
// A fake OpenCode TUI api: the selected root is idle while a child session
// runs (→ background), then everything is idle. The plugin polls once a
// second, so this waits one tick.

const dir = mkdtempSync(join(tmpdir(), "orbler-opencode-test-"));
process.env.ORBLER_STATE_DIR = dir;
process.env.TMUX_PANE = "%test";

const sidecar = join(dir, "opencode", "state", `opencode-${process.pid}.json`);
const child = { running: true };
let dispose;
const api = {
  ui: { router: { current: () => ({ type: "session", sessionID: "ses_root" }) } },
  data: {
    session: {
      root: (id) => id,
      family: (id) => [id, "ses_child"],
      status: (id) => (id === "ses_child" && child.running ? "running" : "idle"),
    },
  },
  lifecycle: { onDispose: (fn) => (dispose = fn) },
};

const readState = () => JSON.parse(readFileSync(sidecar, "utf8")).state;
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

try {
  const cleanup = setup(api);
  assert.equal(readState(), "background", "child running while root idle → background");

  child.running = false;
  await delay(1100);
  assert.equal(readState(), "idle", "root and children idle → idle");

  cleanup();
  assert.equal(existsSync(sidecar), false, "dispose removes the sidecar");
  assert.equal(typeof dispose, "function", "registers a lifecycle dispose");
  console.log("  ✔ TUI setup writes and removes the pane sidecar");
} finally {
  rmSync(dir, { recursive: true, force: true });
}

