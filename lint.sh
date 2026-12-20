#!/usr/bin/env bash
#
# lint.sh — static checks for everything in the repo.
#
#   shell       bash -n + shellcheck (config: .shellcheckrc)
#   typescript  tsc --noEmit --strict on the omp hook + its tests, or a
#               bun build syntax check when tsc isn't installed
#   python      syntax check of the grid renderer
#
# Usage: lint.sh
# Tools that aren't installed are reported as skipped, not as failures.
# Tests are separate: tests/test_agent_modules.sh
#

set -uo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR" || exit 1

FAILED=0

check() {
  local label="$1"; shift
  local out
  if out=$("$@" 2>&1); then
    echo "  ✔ $label"
  else
    echo "  ✘ $label"
    printf '%s\n' "$out" | sed 's/^/      /'
    FAILED=$((FAILED + 1))
  fi
}

skip() {
  echo "  - $1 (skipped: $2)"
}

# ── Shell ────────────────────────────────────────────────────────────────────
SHELL_FILES=(orbler.tmux lint.sh bin/install bin/uninstall scripts/*.sh agents/*.sh tests/*.sh)

echo "shell"
for f in "${SHELL_FILES[@]}"; do
  check "bash -n $f" bash -n "$f"
done
if command -v shellcheck >/dev/null 2>&1; then
  check "shellcheck (${#SHELL_FILES[@]} files)" shellcheck -x "${SHELL_FILES[@]}"
else
  skip "shellcheck" "not installed"
fi

# ── Go (sidebar) ────────────────────────────────────────────────────────────
echo "go"
if command -v go >/dev/null 2>&1; then
  # The inner shell expands $1: it is the sidebar dir passed as an argument.
  # shellcheck disable=SC2016
  check "gofmt sidebar" bash -c 'test -z "$(cd "$1" && gofmt -l .)"' _ "$PROJECT_DIR/sidebar"
  # shellcheck disable=SC2016
  check "go vet sidebar" bash -c 'cd "$1" && go vet ./...' _ "$PROJECT_DIR/sidebar"
else
  skip "go" "not installed"
fi

# ── TypeScript ───────────────────────────────────────────────────────────────
TS_FILES=(tests/types/node-shim.d.ts hooks/omp-state.ts tests/test_omp_state_machine.ts)

echo "typescript"
if command -v tsc >/dev/null 2>&1; then
  check "tsc --strict" tsc --noEmit --strict --target es2022 --module esnext \
    --moduleResolution bundler "${TS_FILES[@]}"
else
  # omp ships a bun runtime; BUN_BE_BUN=1 makes it behave as plain bun
  bun_cmd=()
  if command -v bun >/dev/null 2>&1; then
    bun_cmd=(bun)
  elif command -v omp >/dev/null 2>&1; then
    bun_cmd=(env BUN_BE_BUN=1 omp)
  fi
  if [ "${#bun_cmd[@]}" -gt 0 ]; then
    out_dir=$(mktemp -d)
    check "bun build hooks/omp-state.ts (syntax only)" \
      "${bun_cmd[@]}" build hooks/omp-state.ts --target bun --outdir "$out_dir"
    rm -rf "$out_dir"
  else
    skip "typescript" "no tsc, bun or omp"
  fi
fi

# ── JavaScript (OpenCode plugin) ─────────────────────────────────────────────
echo "javascript"
if command -v node >/dev/null 2>&1; then
  for f in hooks/opencode-*.js; do
    check "node --check $f" node --check "$f"
  done
else
  skip "javascript" "node not installed"
fi

# ── Python ───────────────────────────────────────────────────────────────────
echo "python"
if command -v python3 >/dev/null 2>&1; then
  check "syntax scripts/pi_grid.py" python3 -c \
    'import ast, sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' scripts/pi_grid.py
else
  skip "python" "python3 not installed"
fi

echo ""
if [ "$FAILED" -gt 0 ]; then
  echo "FAILED: $FAILED check(s)."
  exit 1
fi
echo "All checks passed."
