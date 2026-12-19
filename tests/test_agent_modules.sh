#!/usr/bin/env bash
#
# test_agent_modules.sh — agent module tests
#
# Checks every module's interface contract, parses fixture sessions
# against expected states, and runs the omp reducer tests (bun).
# Static checks (shellcheck etc.) are in lint.sh.
#
# Usage: tests/test_agent_modules.sh
#
set -uo pipefail

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$CURRENT_DIR/.." && pwd)"
AGENTS_DIR="$PROJECT_DIR/agents"
TMP_DIR=$(mktemp -d -t orbler-tests-XXXXXX)
TMP_SESSIONS_DIR="$TMP_DIR/sessions"
TMP_OMP_DIR="$TMP_DIR/omp"
# The OpenCode module reads sidecars from $ORBLER_STATE_DIR/opencode/state
export ORBLER_STATE_DIR="$TMP_DIR/orbler"
TMP_OPENCODE_DIR="$ORBLER_STATE_DIR/opencode/state"

# Modules get the environment detect_agents.sh provides: lib.sh first
# shellcheck source=../scripts/lib.sh
source "$PROJECT_DIR/scripts/lib.sh"
TOTAL=0
PASSED=0
FAILED=0

# Live agent-shaped processes for liveness-guard tests (argv0 forced)
ALIVE_OMP_PID=""
ALIVE_OPENCODE_PID=""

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
  mkdir -p "$TMP_SESSIONS_DIR"

  fixtures_pi_complete  > "$TMP_SESSIONS_DIR/pi_complete.jsonl"
  fixtures_pi_working  > "$TMP_SESSIONS_DIR/pi_working.jsonl"
  fixtures_pi_thinking > "$TMP_SESSIONS_DIR/pi_thinking.jsonl"
  fixtures_pi_error    > "$TMP_SESSIONS_DIR/pi_error.jsonl"

  setup_omp_fixtures
  setup_opencode_fixtures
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

# ── OpenCode fixtures ───────────────────────────────────────────
# Current OpenCode keeps sessions in SQLite; orbler reads sidecars written
# by hooks/opencode-state.js. Fixtures mimic that sidecar schema.

# Spawn a process shaped like the opencode binary: argv0 forced to
# "opencode". Same double-fork trick as omp, so the ancestor walk stops at it.
spawn_opencode_shaped() {
  local marker argv0
  marker=$(mktemp "${TMPDIR:-/tmp}/opencode_shaped.XXXXXX")

  bash -c 'exec -a opencode sleep 300 & echo "$!" > "$1"' _ "$marker" &
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if [ -s "$marker" ]; then
      break
    fi
    sleep 0.05 2>/dev/null || true
  done
  ALIVE_OPENCODE_PID=$(cat "$marker" 2>/dev/null || true)
  rm -f "$marker"

  if [ -z "$ALIVE_OPENCODE_PID" ]; then
    return 1
  fi
  argv0=$(tr '\0' '\n' < "/proc/$ALIVE_OPENCODE_PID/cmdline" 2>/dev/null | head -n1 || true)
  if [ "$argv0" != "opencode" ]; then
    kill "$ALIVE_OPENCODE_PID" 2>/dev/null || true
    ALIVE_OPENCODE_PID=""
    return 1
  fi
  return 0
}

fixtures_opencode_sidecar() {
  local file="$1" state="$2" pid="$3" active="$4" ts="$5"
  cat > "$file" <<EOF
{
  "version": 1,
  "state": "$state",
  "timestamp": $ts,
  "sessionID": "s-$state",
  "pid": $pid,
  "cwd": "/tmp",
  "pane": "%1",
  "active": $active
}
EOF
}

setup_opencode_fixtures() {
  mkdir -p "$TMP_OPENCODE_DIR"
  local now s
  now=$(date +%s)

  if spawn_opencode_shaped; then
    local i=0
    for s in thinking working idle error; do
      fixtures_opencode_sidecar "$TMP_OPENCODE_DIR/opencode-$s.json" "$s" "$ALIVE_OPENCODE_PID" true $((now - 100 - i))
      i=$((i + 1))
    done
    # resolution pair: newer-but-inactive must lose to older-but-active
    fixtures_opencode_sidecar "$TMP_OPENCODE_DIR/opencode-pair_inactive.json" working "$ALIVE_OPENCODE_PID" false $((now + 1000))
    fixtures_opencode_sidecar "$TMP_OPENCODE_DIR/opencode-pair_active.json" working "$ALIVE_OPENCODE_PID" true $((now - 10))
  fi
  # dead writer → crash guard; unallocatable pid
  fixtures_opencode_sidecar "$TMP_OPENCODE_DIR/opencode-dead.json" working 999999999 true "$now"
  # alive pid that is NOT opencode (this test runner) → pid-reuse guard
  fixtures_opencode_sidecar "$TMP_OPENCODE_DIR/opencode-reuse.json" idle "$$" true "$now"
}

teardown_fixtures() {
  if [ -n "$ALIVE_OMP_PID" ]; then
    kill "$ALIVE_OMP_PID" 2>/dev/null || true
    ALIVE_OMP_PID=""
  fi
  if [ -n "$ALIVE_OPENCODE_PID" ]; then
    kill "$ALIVE_OPENCODE_PID" 2>/dev/null || true
    ALIVE_OPENCODE_PID=""
  fi
  rm -rf "$TMP_DIR"
}

# ── Test Cases ───────────────────────────────────────────────────

test_interface_functions_exist() {
  local module="$1" fn
  for fn in detect get_session get_state get_name; do
    check_eq "$module: defines $fn" yes "$(type "$fn" >/dev/null 2>&1 && echo yes || echo no)"
  done
}

test_get_name_returns_non_empty() {
  local module="$1"
  check_eq "$module: get_name is non-empty" yes "$([ -n "$(get_name 2>/dev/null)" ] && echo yes || echo no)"
}

test_detect_empty_pid_list() {
  local module="$1"
  check_eq "$module: detect finds nothing in an empty pid list" no \
    "$(detect "" >/dev/null 2>&1 && echo yes || echo no)"
}

test_get_state_with_missing_file() {
  local module="$1"
  check_eq "$module: get_state(missing file) -> none" none \
    "$(get_state "/nonexistent/session.jsonl" 2>/dev/null)"
}

test_pi_state_parsing() {
  local s
  for s in complete:idle working:working thinking:thinking error:error; do
    check_eq "pi:get_state(${s%%:*}) -> ${s#*:}" "${s#*:}" \
      "$(get_state "$TMP_SESSIONS_DIR/pi_${s%%:*}.jsonl" 2>/dev/null)"
    check_eq "pi:grep fallback(${s%%:*}) -> ${s#*:}" "${s#*:}" \
      "$(_pi_state_grep "$TMP_SESSIONS_DIR/pi_${s%%:*}.jsonl" 2>/dev/null)"
  done
}

# ── omp tests ────────────────────────────────────────────────────

test_omp_detect() {
  [ -z "$ALIVE_OMP_PID" ] && return 0
  check_eq "omp:detect finds omp-shaped pid" yes \
    "$(detect "$ALIVE_OMP_PID" >/dev/null 2>&1 && echo yes || echo no)"
  check_eq "omp:detect rejects non-omp pid" no \
    "$(detect "$$" >/dev/null 2>&1 && echo yes || echo no)"
}

test_omp_state_parsing() {
  # shellcheck disable=SC2034  # read by omp_state_dir() in agents/omp.sh
  OMP_AGENT_DIR="$TMP_OMP_DIR"
  local d="$TMP_OMP_DIR/state" s

  # Live-writer path (needs the omp-shaped process)
  if [ -z "$ALIVE_OMP_PID" ]; then
    echo "    note: omp-shaped process unavailable — live-pid parse tests skipped"
  else
    for s in thinking working idle; do
      check_eq "omp:get_state($s) -> $s" "$s" "$(get_state "$d/omp-$s.json" 2>/dev/null)"
    done
  fi

  # Crash guard (dead writer), pid-reuse guard (alive but not omp), missing file
  check_eq "omp:get_state(dead pid) -> none" none "$(get_state "$d/omp-dead.json" 2>/dev/null)"
  check_eq "omp:get_state(reused pid) -> none" none "$(get_state "$d/omp-reuse.json" 2>/dev/null)"
  check_eq "omp:get_state(missing file) -> none" none "$(get_state "$d/does_not_exist.json" 2>/dev/null)"
}

test_omp_session_resolution() {
  [ -z "$ALIVE_OMP_PID" ] && return 0
  # shellcheck disable=SC2034  # read by omp_state_dir() in agents/omp.sh
  OMP_AGENT_DIR="$TMP_OMP_DIR"
  local d="$TMP_OMP_DIR/state"

  check_eq "omp:resolution prefers active over newer-inactive" \
    "$d/omp-pair_active.json" "$(_omp_resolve_sidecar "$ALIVE_OMP_PID" "$d" 2>/dev/null)"
  check_eq "omp:resolution ignores other pids" \
    "" "$(_omp_resolve_sidecar 123456 "$d" 2>/dev/null)"
  check_eq "omp:get_session resolves pane session" \
    "$d/omp-pair_active.json" "$(get_session "$ALIVE_OMP_PID" 2>/dev/null)"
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
  check_eq "omp:labels the running subagents" \
    "$(printf 'thinking sub-thin\nworking sub-run')" "$(get_subagents "$d/omp-root.json" | sort)"
  check_eq "omp:idle root with running subagents → background" \
    background "$(get_state "$d/omp-root.json")"
  rm -f "$d/omp-sub-run.json" "$d/omp-sub-think.json"
  check_eq "omp:idle once subagents finish" idle "$(get_state "$d/omp-root.json")"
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

  echo '{}' > "$sub/agent-a1.jsonl"; echo '{"description":"find the parser"}' > "$sub/agent-a1.meta.json"
  echo '{}' > "$sub/agent-a2.jsonl"; echo '{"finished":true}' > "$sub/agent-a2.meta.json"
  echo '{}' > "$sub/agent-a3.jsonl"; echo '{}' > "$sub/agent-a3.meta.json"
  touch -d '-2 hours' "$sub/agent-a3.jsonl" 2>/dev/null || touch -t "$(date -v-2H +%Y%m%d%H%M 2>/dev/null)" "$sub/agent-a3.jsonl"

  check_eq "claude: running subagent → background" background "$(claude_fn get_state "$sess")"
  check_eq "claude: counts only running, non-stale subagents" "+1 subagent" "$(claude_fn get_detail "$sess")"
  check_eq "claude: labels the running subagent" "find the parser" "$(claude_fn get_subagents "$sess")"
}

# ── OpenCode tests ──────────────────────────────────────────────

test_opencode_detect() {
  [ -z "$ALIVE_OPENCODE_PID" ] && return 0
  check_eq "opencode:detect finds opencode-shaped pid" yes \
    "$(detect "$ALIVE_OPENCODE_PID" >/dev/null 2>&1 && echo yes || echo no)"
  check_eq "opencode:detect rejects non-opencode pid" no \
    "$(detect "$$" >/dev/null 2>&1 && echo yes || echo no)"
}

test_opencode_state_parsing() {
  local d="$TMP_OPENCODE_DIR" s

  if [ -z "$ALIVE_OPENCODE_PID" ]; then
    echo "    note: opencode-shaped process unavailable — live-pid parse tests skipped"
  else
    for s in thinking working idle error; do
      check_eq "opencode:get_state($s) -> $s" "$s" "$(get_state "$d/opencode-$s.json" 2>/dev/null)"
    done
  fi

  # Crash guard (dead writer), pid-reuse guard (alive but not opencode)
  check_eq "opencode:get_state(dead pid) -> none" none "$(get_state "$d/opencode-dead.json" 2>/dev/null)"
  check_eq "opencode:get_state(reused pid) -> none" none "$(get_state "$d/opencode-reuse.json" 2>/dev/null)"
}

test_opencode_session_resolution() {
  [ -z "$ALIVE_OPENCODE_PID" ] && return 0
  local d="$TMP_OPENCODE_DIR"
  check_eq "opencode:resolution prefers active over newer-inactive" \
    "$d/opencode-pair_active.json" "$(get_session "$ALIVE_OPENCODE_PID" 2>/dev/null)"
  check_eq "opencode:resolution ignores other pids" \
    "" "$(get_session 123456 2>/dev/null)"
}

# ── Test Runner ──────────────────────────────────────────────────

run_module_tests() {
  local module_file="$1"
  local module_name
  module_name=$(basename "$module_file" .sh)

  echo "── Testing $module_name ──"

  # Drop the previous module's functions, as detect_agents.sh does
  unset -f detect get_session get_state get_name get_detail
  # shellcheck source=/dev/null
  source "$module_file"

  test_interface_functions_exist "$module_name"
  test_get_name_returns_non_empty "$module_name"
  test_detect_empty_pid_list "$module_name"
  test_get_state_with_missing_file "$module_name"

  case "$module_name" in
    pi)     test_pi_state_parsing ;;
    claude) test_claude_subagents ;;
    opencode)
      test_opencode_detect
      test_opencode_state_parsing
      test_opencode_session_resolution
      ;;
    omp)
      test_omp_detect
      test_omp_state_parsing
      test_omp_session_resolution
      test_omp_subagents
      ;;
  esac
}

# ── Main ─────────────────────────────────────────────────────────

main() {
  echo "orbler — agent module test suite"
  echo "project: $PROJECT_DIR"
  echo ""

  setup_fixtures
  trap teardown_fixtures EXIT

  # Test agent modules
  for module in "$AGENTS_DIR"/*.sh; do
    [ ! -f "$module" ] && continue
    [[ "$(basename "$module")" == "template.sh" ]] && continue
    run_module_tests "$module"
  done

  # omp state-machine reducer — pure TS, no omp needed. bun, or omp's
  # embedded bun (BUN_BE_BUN=1 makes the omp binary act as plain bun)
  echo "── omp reducer (bun) ──"
  local bun_cmd=()
  if has_cmd bun; then
    bun_cmd=(bun run)
  elif has_cmd omp; then
    bun_cmd=(env BUN_BE_BUN=1 omp run)
  fi
  if [ "${#bun_cmd[@]}" -gt 0 ]; then
    check_eq "omp reducer passes (${bun_cmd[*]})" yes \
      "$("${bun_cmd[@]}" "$PROJECT_DIR/tests/test_omp_state_machine.ts" >/dev/null 2>&1 && echo yes || echo no)"
  else
    echo "  - omp reducer (skipped: no bun or omp)"
  fi

  # OpenCode state reducer — plain ESM, runs on node
  echo "── opencode reducer (node) ──"
  if has_cmd node; then
    check_eq "opencode reducer passes (node)" yes \
      "$(node "$PROJECT_DIR/tests/test_opencode_state_machine.mjs" >/dev/null 2>&1 && echo yes || echo no)"
  else
    echo "  - opencode reducer (skipped: no node)"
  fi

  # Grid bottom-chrome trimming (pi_grid.content_end)
  echo "── grid trimming (python) ──"
  if has_cmd python3; then
    check_eq "grid trimming passes (python3)" yes \
      "$(python3 "$PROJECT_DIR/tests/test_grid.py" >/dev/null 2>&1 && echo yes || echo no)"
  else
    echo "  - grid trimming (skipped: no python3)"
  fi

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
