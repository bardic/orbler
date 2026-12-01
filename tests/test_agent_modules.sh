#!/usr/bin/env bash
#
# test_agent_modules.sh — minimal test suite for agent modules
#
# Validates the agent module interface contract and parses sample
# session JSONL files against expected states.
#
# Usage: tests/test_agent_modules.sh [--verbose]
#
set -uo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$CURRENT_DIR/.." && pwd)"
AGENTS_DIR="$PROJECT_DIR/agents"
TMP_SESSIONS_DIR="$PROJECT_DIR/tests/tmp_sessions"
TMP_OMP_DIR="$PROJECT_DIR/tests/tmp_omp"

# Modules receive the same environment detect_agents.sh provides: lib.sh
# must be loaded first (pid_cmdline/pid_ppid/tmux_get etc. live there).
# shellcheck source=./scripts/lib.sh
# shellcheck source=../scripts/lib.sh
source "$PROJECT_DIR/scripts/lib.sh"
TOTAL=0
PASSED=0
FAILED=0

# Live omp-shaped process for liveness-guard tests (argv0 forced to "omp")
ALIVE_OMP_PID=""

# ── Helpers ──────────────────────────────────────────────────────

pass() {
  PASSED=$((PASSED + 1))
  echo "  ✔ $1"
}

fail() {
  FAILED=$((FAILED + 1))
  echo "  ✘ $1" >&2
}

# check_eq <label> <expected> <actual> — counts toward TOTAL
check_eq() {
  TOTAL=$((TOTAL + 1))
  if [ "$2" = "$3" ]; then
    pass "$1"
  else
    fail "$1 (expected '$2', got '$3')"
  fi
}

# ── Fixtures ─────────────────────────────────────────────────────

fixtures_pi_complete() {
  cat <<'JSON'
{"type":"message","timestamp":"2026-06-10T12:00:00Z","message":{"role":"user","content":"hi"}}
{"type":"message","timestamp":"2026-06-10T12:00:01Z","message":{"role":"assistant","stopReason":"stop","content":"ok"}}
JSON
}

fixtures_pi_working() {
  cat <<'JSON'
{"type":"message","timestamp":"2026-06-10T12:00:00Z","message":{"role":"user","content":"hi"}}
{"type":"message","timestamp":"2026-06-10T12:00:01Z","message":{"role":"assistant","stopReason":"toolUse","content":"running"}}
JSON
}

fixtures_pi_thinking() {
  cat <<'JSON'
{"type":"message","timestamp":"2026-06-10T12:00:00Z","message":{"role":"user","content":"hi"}}
{"type":"message","timestamp":"2026-06-10T12:00:01Z","message":{"role":"user","content":"second"}}
JSON
}

fixtures_pi_error() {
  cat <<'JSON'
{"type":"message","timestamp":"2026-06-10T12:00:00Z","message":{"role":"user","content":"hi"}}
{"type":"message","timestamp":"2026-06-10T12:00:01Z","message":{"role":"assistant","stopReason":"error","content":"boom"}}
JSON
}

setup_fixtures() {
  rm -rf "$TMP_SESSIONS_DIR"
  mkdir -p "$TMP_SESSIONS_DIR"

  fixtures_pi_complete  > "$TMP_SESSIONS_DIR/pi_complete.jsonl"
  fixtures_pi_working  > "$TMP_SESSIONS_DIR/pi_working.jsonl"
  fixtures_pi_thinking > "$TMP_SESSIONS_DIR/pi_thinking.jsonl"
  fixtures_pi_error    > "$TMP_SESSIONS_DIR/pi_error.jsonl"

  setup_omp_fixtures
}

# ── omp fixtures ─────────────────────────────────────────────────
# The real omp binary runs as `bun /path/to/omp`; fixtures mimic the
# sidecar schema written by hooks/omp-state.ts.

# Spawn a process shaped like the omp binary: argv0 forced to "omp".
# Double-fork + reparent so the fixture's ancestor chain never contains a
# real omp process (the test runner may itself run inside one — the module's
# root-pid collapse would otherwise climb out of the fixture to it).
# Returns 1 if exec -a is unavailable (live-pid tests then skip).
spawn_omp_shaped() {
  local marker argv0
  marker=$(mktemp "${TMPDIR:-/tmp}/omp_shaped.XXXXXX")

  # Grandchild: exec -a omp sleep, then the intermediate shell exits, so the
  # sleep is reparented (to init / the nearest subreaper) and the walk stops
  # at it.
  bash -c 'exec -a omp sleep 300 & echo "$!" > "$1"' _ "$marker" &
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if [ -s "$marker" ]; then
      break
    fi
    sleep 0.05 2>/dev/null || true
  done
  ALIVE_OMP_PID=$(cat "$marker" 2>/dev/null || true)
  rm -f "$marker"

  if [ -z "$ALIVE_OMP_PID" ]; then
    return 1
  fi
  argv0=$(tr '\0' '\n' < "/proc/$ALIVE_OMP_PID/cmdline" 2>/dev/null | head -n1 || true)
  if [ "$argv0" != "omp" ]; then
    kill "$ALIVE_OMP_PID" 2>/dev/null || true
    ALIVE_OMP_PID=""
    return 1
  fi
  return 0
}

fixtures_omp_sidecar() {
  local file="$1" state="$2" pid="$3" active="$4" ts="$5"
  cat > "$file" <<EOF
{
  "version": 1,
  "state": "$state",
  "timestamp": $ts,
  "sessionId": "s-$2",
  "pid": $pid,
  "cwd": "/tmp",
  "active": $active,
  "blocked": false,
  "blockedBy": null
}
EOF
}

setup_omp_fixtures() {
  mkdir -p "$TMP_OMP_DIR/state"
  local now
  now=$(date +%s)

  if spawn_omp_shaped; then
    fixtures_omp_sidecar "$TMP_OMP_DIR/state/omp-thinking.json" thinking "$ALIVE_OMP_PID" true $((now - 60))
    fixtures_omp_sidecar "$TMP_OMP_DIR/state/omp-working.json" working "$ALIVE_OMP_PID" true $((now - 30))
    fixtures_omp_sidecar "$TMP_OMP_DIR/state/omp-idle.json" idle "$ALIVE_OMP_PID" true $((now - 120))
    # resolution pair: newer-but-inactive must lose to older-but-active
    fixtures_omp_sidecar "$TMP_OMP_DIR/state/omp-pair_inactive.json" working "$ALIVE_OMP_PID" false $((now + 1000))
    fixtures_omp_sidecar "$TMP_OMP_DIR/state/omp-pair_active.json" working "$ALIVE_OMP_PID" true $((now - 10))
  fi
  # dead writer → crash guard; unallocatable pid
  fixtures_omp_sidecar "$TMP_OMP_DIR/state/omp-dead.json" working 999999999 true "$now"
  # alive pid that is NOT omp (this test runner) → pid-reuse guard
  fixtures_omp_sidecar "$TMP_OMP_DIR/state/omp-reuse.json" idle "$$" true "$now"
}

teardown_fixtures() {
  if [ -n "$ALIVE_OMP_PID" ]; then
    kill "$ALIVE_OMP_PID" 2>/dev/null || true
    ALIVE_OMP_PID=""
  fi
  rm -rf "$TMP_SESSIONS_DIR" "$TMP_OMP_DIR"
}

# ── Test Cases ───────────────────────────────────────────────────

test_interface_functions_exist() {
  local module="$1"
  for fn in detect get_session get_state get_name; do
    TOTAL=$((TOTAL + 1))
    if type "$fn" >/dev/null 2>&1; then
      pass "$module: function $fn exists"
    else
      fail "$module: function $fn MISSING"
    fi
  done
}

test_get_name_returns_non_empty() {
  local module="$1"
  TOTAL=$((TOTAL + 1))
  local name
  name=$(get_name 2>/dev/null)
  if [ -n "$name" ]; then
    pass "$module: get_name returns '$name'"
  else
    fail "$module: get_name returned empty"
  fi
}

test_detect_returns_valid_exit() {
  local module="$1"
  TOTAL=$((TOTAL + 1))
  # detect is called with an empty pid list — should return 1 (not found)
  if detect "" >/dev/null 2>&1; then
    # If detect returns 0 with empty pids, that's a false positive — warn
    fail "$module: detect() returned 0 on empty pid list (false positive)"
  else
    pass "$module: detect() correctly returns 1 on empty pid list"
  fi
}

test_get_state_with_missing_file() {
  local module="$1"
  TOTAL=$((TOTAL + 1))
  local state
  state=$(get_session "/nonexistent/path/to/session.jsonl" 2>/dev/null || true)
  # get_session may fail; get_state is tested separately
  if [ -z "$state" ]; then
    pass "$module: get_session handles missing file gracefully"
  fi
}

test_pi_state_parsing() {
  local session="$TMP_SESSIONS_DIR/pi_complete.jsonl"
  [ ! -f "$session" ] && return

  TOTAL=$((TOTAL + 1))
  local state
  state=$(get_state "$session" 2>/dev/null)
  if [ "$state" = "idle" ]; then
    pass "pi:get_state(complete) -> idle"
  else
    fail "pi:get_state(complete) expected 'idle', got '$state'"
  fi

  TOTAL=$((TOTAL + 1))
  state=$(get_state "$TMP_SESSIONS_DIR/pi_working.jsonl" 2>/dev/null)
  if [ "$state" = "working" ]; then
    pass "pi:get_state(working) -> working"
  else
    fail "pi:get_state(working) expected 'working', got '$state'"
  fi

  TOTAL=$((TOTAL + 1))
  state=$(get_state "$TMP_SESSIONS_DIR/pi_thinking.jsonl" 2>/dev/null)
  if [ "$state" = "thinking" ]; then
    pass "pi:get_state(thinking) -> thinking"
  else
    fail "pi:get_state(thinking) expected 'thinking', got '$state'"
  fi

  TOTAL=$((TOTAL + 1))
  state=$(get_state "$TMP_SESSIONS_DIR/pi_error.jsonl" 2>/dev/null)
  if [ "$state" = "error" ]; then
    pass "pi:get_state(error) -> error"
  else
    fail "pi:get_state(error) expected 'error', got '$state'"
  fi
}

# ── omp tests ────────────────────────────────────────────────────

test_omp_detect() {
  [ -z "$ALIVE_OMP_PID" ] && return 0

  TOTAL=$((TOTAL + 1))
  if detect "$ALIVE_OMP_PID" >/dev/null 2>&1; then
    pass "omp:detect finds omp-shaped pid"
  else
    fail "omp:detect missed omp-shaped pid"
  fi

  TOTAL=$((TOTAL + 1))
  if detect "$$" >/dev/null 2>&1; then
    fail "omp:detect false positive on non-omp pid"
  else
    pass "omp:detect rejects non-omp pid"
  fi
}

test_omp_state_parsing() {
  OMP_AGENT_DIR="$TMP_OMP_DIR"

  # Live-writer path (needs the omp-shaped process)
  if [ -z "$ALIVE_OMP_PID" ]; then
    echo "    note: omp-shaped process unavailable — live-pid parse tests skipped"
  else
    local state
    state=$(get_state "$TMP_OMP_DIR/state/omp-thinking.json" 2>/dev/null)
    TOTAL=$((TOTAL + 1))
    if [ "$state" = "thinking" ]; then
      pass "omp:get_state(thinking) -> thinking"
    else
      fail "omp:get_state(thinking) expected 'thinking', got '$state'"
    fi

    state=$(get_state "$TMP_OMP_DIR/state/omp-working.json" 2>/dev/null)
    TOTAL=$((TOTAL + 1))
    if [ "$state" = "working" ]; then
      pass "omp:get_state(working) -> working"
    else
      fail "omp:get_state(working) expected 'working', got '$state'"
    fi

    state=$(get_state "$TMP_OMP_DIR/state/omp-idle.json" 2>/dev/null)
    TOTAL=$((TOTAL + 1))
    if [ "$state" = "idle" ]; then
      pass "omp:get_state(idle) -> idle"
    else
      fail "omp:get_state(idle) expected 'idle', got '$state'"
    fi
  fi

  # Crash guard: dead writer pid → none (ghost-orb protection)
  state=$(get_state "$TMP_OMP_DIR/state/omp-dead.json" 2>/dev/null)
  TOTAL=$((TOTAL + 1))
  if [ "$state" = "none" ]; then
    pass "omp:get_state(dead pid) -> none"
  else
    fail "omp:get_state(dead pid) expected 'none', got '$state'"
  fi

  # Pid-reuse guard: alive pid that is not omp → none
  state=$(get_state "$TMP_OMP_DIR/state/omp-reuse.json" 2>/dev/null)
  TOTAL=$((TOTAL + 1))
  if [ "$state" = "none" ]; then
    pass "omp:get_state(reused pid) -> none"
  else
    fail "omp:get_state(reused pid) expected 'none', got '$state'"
  fi

  # Missing file → none
  state=$(get_state "$TMP_OMP_DIR/state/does_not_exist.json" 2>/dev/null)
  TOTAL=$((TOTAL + 1))
  if [ "$state" = "none" ]; then
    pass "omp:get_state(missing file) -> none"
  else
    fail "omp:get_state(missing file) expected 'none', got '$state'"
  fi
}

test_omp_subagents() {
  [ -z "$ALIVE_OMP_PID" ] && return 0
  local d="$TMP_OMP_DIR/sub/state" now
  mkdir -p "$d"
  now=$(date +%s)
  side() { # file state sessionId parentSessionId ts
    printf '{"version":1,"state":"%s","timestamp":%s,"sessionId":"%s","pid":%s,"cwd":"/tmp","active":true,"blocked":false,"blockedBy":null,"parentSessionId":%s}\n' \
      "$2" "$5" "$3" "$ALIVE_OMP_PID" "$4" > "$d/$1"
  }
  side omp-root.json idle root null $((now - 60))
  side omp-sub-run.json working sub-run '"root"' $((now + 5))        # counts (and is newest)
  side omp-sub-think.json thinking sub-think '"root"' "$now"         # counts
  side omp-sub-done.json idle sub-done '"root"' "$now"               # finished-ish: no
  side omp-sub-other.json working sub-other '"someone-else"' "$now"  # other parent: no
  side omp-sub-stale.json working sub-stale '"root"' $((now - 7200)) # stale: no

  check_eq "omp:subagent sidecars never resolve as the pane's session" \
    "$d/omp-root.json" "$(_omp_resolve_sidecar "$ALIVE_OMP_PID" "$d")"
  check_eq "omp:counts running subagents of this session only" \
    2 "$(_omp_running_subagents "$d/omp-root.json")"
  check_eq "omp:idle root with running subagents → background" \
    background "$(get_state "$d/omp-root.json")"
  rm -f "$d/omp-sub-run.json" "$d/omp-sub-think.json"
  check_eq "omp:idle once subagents finish" idle "$(get_state "$d/omp-root.json")"
}

test_omp_session_resolution() {
  [ -z "$ALIVE_OMP_PID" ] && return 0
  # shellcheck disable=SC2034  # read by omp_state_dir() in agents/omp.sh
  OMP_AGENT_DIR="$TMP_OMP_DIR"

  # Active (older) must beat inactive (newer) for the same root pid
  local picked
  picked=$(_omp_resolve_sidecar "$ALIVE_OMP_PID" "$TMP_OMP_DIR/state" 2>/dev/null)
  TOTAL=$((TOTAL + 1))
  if [ "$picked" = "$TMP_OMP_DIR/state/omp-pair_active.json" ]; then
    pass "omp:resolution prefers active over newer-inactive"
  else
    fail "omp:resolution expected omp-pair_active.json, got '$picked'"
  fi

  # Unrelated pid must not resolve anything
  picked=$(_omp_resolve_sidecar "123456" "$TMP_OMP_DIR/state" 2>/dev/null)
  TOTAL=$((TOTAL + 1))
  if [ -z "$picked" ]; then
    pass "omp:resolution ignores other pids"
  else
    fail "omp:resolution matched a wrong pid: '$picked'"
  fi

  # get_session resolves the pane's omp to the same sidecar
  picked=$(get_session "$ALIVE_OMP_PID" 2>/dev/null)
  TOTAL=$((TOTAL + 1))
  if [ "$picked" = "$TMP_OMP_DIR/state/omp-pair_active.json" ]; then
    pass "omp:get_session resolves pane session"
  else
    fail "omp:get_session expected omp-pair_active.json, got '$picked'"
  fi
}

test_claude_subagents() {
  # Claude Code writes <session>/subagents/agent-<id>.{jsonl,meta.json};
  # meta gains "finished":true on completion (absent while running).
  local dir="$TMP_SESSIONS_DIR/claude-sub"
  local sess="$dir/sess.jsonl" sub="$dir/sess/subagents"
  mkdir -p "$sub"
  echo '{"type":"assistant","timestamp":"2026-01-01T00:00:00Z","message":{"role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"ok"}]}}' > "$sess"

  # Run a claude.sh function in a clean shell
  claude_fn() {
    bash -c 'source "$1/scripts/lib.sh"; source "$1/agents/claude.sh"; "$2" "$3"' _ "$PROJECT_DIR" "$1" "$2"
  }

  check_eq "claude: idle with no subagents" idle "$(claude_fn get_state "$sess")"

  echo '{}' > "$sub/agent-a1.jsonl"; echo '{"requestShape":"background"}' > "$sub/agent-a1.meta.json"
  echo '{}' > "$sub/agent-a2.jsonl"; echo '{"finished":true}' > "$sub/agent-a2.meta.json"
  echo '{}' > "$sub/agent-a3.jsonl"; echo '{}' > "$sub/agent-a3.meta.json"
  touch -d '-2 hours' "$sub/agent-a3.jsonl" 2>/dev/null || touch -t "$(date -v-2H +%Y%m%d%H%M 2>/dev/null)" "$sub/agent-a3.jsonl"

  check_eq "claude: running subagent → background" background "$(claude_fn get_state "$sess")"
  check_eq "claude: counts only running, non-stale subagents" "+1 subagent" "$(claude_fn get_detail "$sess")"
}

test_detect_agents_script() {
  TOTAL=$((TOTAL + 1))
  local script="$PROJECT_DIR/scripts/detect_agents.sh"
  if [ -x "$script" ] || [ -f "$script" ]; then
    # Shellcheck the script if available
    if command -v shellcheck >/dev/null 2>&1; then
      if shellcheck -x "$script" --exclude SC1091,SC2162,SC2001,SC2016,SC2034,SC2012 >/dev/null 2>&1; then
        pass "detect_agents.sh passes shellcheck"
      else
        fail "detect_agents.sh has shellcheck issues"
      fi
    else
      pass "detect_agents.sh exists (shellcheck skipped — not installed)"
    fi
  else
    fail "detect_agents.sh missing or not readable"
  fi
}

test_pi_state_script() {
  TOTAL=$((TOTAL + 1))
  local script="$PROJECT_DIR/scripts/pi_state.sh"
  if [ -x "$script" ] || [ -f "$script" ]; then
    if command -v shellcheck >/dev/null 2>&1; then
      if shellcheck "$script" >/dev/null 2>&1; then
        pass "pi_state.sh passes shellcheck"
      else
        fail "pi_state.sh has shellcheck issues"
      fi
    else
      pass "pi_state.sh exists (shellcheck skipped — not installed)"
    fi
  else
    fail "pi_state.sh missing or not readable"
  fi
}

# ── Test Runner ──────────────────────────────────────────────────

run_module_tests() {
  local module_file="$1"
  local module_name
  module_name=$(basename "$module_file" .sh)

  echo "── Testing $module_name ──"

  # Source the module (clears previous fn defs)
  # shellcheck source=/dev/null
  source "$module_file"

  test_interface_functions_exist "$module_name"
  test_get_name_returns_non_empty "$module_name"
  test_detect_returns_valid_exit "$module_name"
  test_get_state_with_missing_file "$module_name"

  # Pi-specific state parsing tests
  if [ "$module_name" = "pi" ]; then
    test_pi_state_parsing
  fi

  if [ "$module_name" = "claude" ]; then
    test_claude_subagents
  fi

  # omp-specific tests (detect, state parsing, session resolution)
  if [ "$module_name" = "omp" ]; then
    test_omp_detect
    test_omp_state_parsing
    test_omp_session_resolution
    test_omp_subagents
  fi
}

# ── Main ─────────────────────────────────────────────────────────

main() {
  echo "orbler — agent module test suite"
  echo "project: $PROJECT_DIR"
  echo ""

  command -v shellcheck >/dev/null 2>&1 || \
    echo "note: shellcheck not found — shellcheck tests skipped"
  echo ""

  setup_fixtures

  # Test agent modules
  for module in "$AGENTS_DIR"/*.sh; do
    [ ! -f "$module" ] && continue
    [[ "$(basename "$module")" == "template.sh" ]] && continue
    run_module_tests "$module"
  done

  # omp state-machine reducer — pure TS, runs with bun, no omp needed
  echo "── omp reducer (bun) ──"
  TOTAL=$((TOTAL + 1))
  # bun, or omp's embedded bun (omp is a bun-compiled binary;
  # BUN_BE_BUN=1 makes it act as plain bun)
  local bun_cmd=()
  if command -v bun >/dev/null 2>&1; then
    bun_cmd=(bun run)
  elif command -v omp >/dev/null 2>&1; then
    bun_cmd=(env BUN_BE_BUN=1 omp run)
  fi
  if [ "${#bun_cmd[@]}" -gt 0 ]; then
    if "${bun_cmd[@]}" "$PROJECT_DIR/tests/test_omp_state_machine.ts" >/dev/null 2>&1; then
      pass "omp reducer passes (${bun_cmd[*]})"
    else
      fail "omp reducer failed (${bun_cmd[*]})"
    fi
  else
    pass "omp reducer skipped (no bun or omp)"
  fi

  # Test core scripts
  echo "── Core scripts ──"
  test_detect_agents_script
  test_pi_state_script

  teardown_fixtures

  echo ""
  echo "══ Results ══"
  echo "  total:  $TOTAL"
  echo "  passed: $PASSED"
  echo "  failed: $FAILED"

  if [ "$FAILED" -gt 0 ]; then
    exit 1
  fi
  exit 0
}

main "$@"
