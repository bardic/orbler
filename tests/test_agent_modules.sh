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
VERBOSE=0
TOTAL=0
PASSED=0
FAILED=0

# ── Helpers ──────────────────────────────────────────────────────

say() {
  if [ "$VERBOSE" = "1" ]; then echo "[test] $*"; fi
}

pass() {
  PASSED=$((PASSED + 1))
  echo "  ✔ $1"
}

fail() {
  FAILED=$((FAILED + 1))
  echo "  ✘ $1" >&2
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
}

teardown_fixtures() {
  rm -rf "$TMP_SESSIONS_DIR"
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
}

# ── Main ─────────────────────────────────────────────────────────

main() {
  for arg in "$@"; do
    case "$arg" in
      --verbose|-v) VERBOSE=1 ;;
    esac
  done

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
