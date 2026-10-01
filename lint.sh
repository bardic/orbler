#!/usr/bin/env bash
# lint.sh — run linting and syntax checks over agent modules and scripts
#
# Usage: lint.sh [--fix]
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAILED=0

run_check() {
  local label="$1"; shift
  echo -n "  checking $label ... "
  if "$@" 2>/dev/null; then
    echo "OK"
    return 0
  else
    echo "FAIL"
    FAILED=$((FAILED + 1))
    return 1
  fi
}

echo "orbler lint — syntax + shellcheck"
echo ""

for sh in "$PROJECT_DIR"/scripts/*.sh "$PROJECT_DIR"/agents/*.sh; do
  [ -f "$sh" ] || continue
  [[ "$(basename "$sh")" == "template.sh" ]] && continue

  # Bash syntax check
  run_check "bash -n $(basename "$sh")" bash -n "$sh"

  # Shellcheck (optional)
  if command -v shellcheck >/dev/null 2>&1; then
    run_check "shellcheck $(basename "$sh")" shellcheck -x "$sh" --exclude SC1091,SC2162,SC2001,SC2016,SC2034,SC2012
  fi
done

# Special checks
if [ -f "$PROJECT_DIR"/tests/test_agent_modules.sh ]; then
  run_check "tests/test_agent_modules.sh" bash -n "$PROJECT_DIR"/tests/test_agent_modules.sh
fi

echo ""
if [ "$FAILED" -gt 0 ]; then
  echo "FAILED: $FAILED issue(s) found."
  exit 1
else
  echo "All checks passed."
  exit 0
fi
