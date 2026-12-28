#!/bin/bash
# test.sh — run all checks and test suites in this repository.
#
# Usage: ./test.sh [--quick]
#   --quick skips the kanban pytest suite and pi node tests.
#
# Exit: 0 = all passed (skips are allowed), 1 = at least one suite failed.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
QUICK=0
[[ "${1:-}" == "--quick" ]] && QUICK=1

fail=0
run_suite() { # <label> <command...>
  local label=$1; shift
  echo ""
  echo "=== $label"
  if "$@"; then
    echo "ok: $label"
  else
    echo "FAIL: $label"
    fail=1
  fi
}

# Consistency checks
for check in "$SCRIPT_DIR"/checks/*.sh; do
  [[ -f "$check" ]] || continue
  run_suite "$(basename "$check")" bash "$check"
done

# Shell test suites
for test in "$SCRIPT_DIR"/tests/*.sh; do
  [[ -f "$test" ]] || continue
  run_suite "$(basename "$test")" bash "$test"
done

if [[ $QUICK -eq 0 ]]; then
  if command -v uv >/dev/null 2>&1 && [[ -f "$SCRIPT_DIR/kanban/pyproject.toml" ]]; then
    run_suite "kanban pytest" bash -c "cd '$SCRIPT_DIR/kanban' && uv run --with pytest python -m pytest tests -q"
  elif command -v python3 >/dev/null 2>&1 && [[ -f "$SCRIPT_DIR/kanban/pyproject.toml" ]]; then
    run_suite "kanban pytest" bash -c "cd '$SCRIPT_DIR/kanban' && python3 -m pytest tests -q"
  else
    echo ""
    echo "skip: kanban pytest (uv/python3 not available)"
  fi

  if command -v node >/dev/null 2>&1; then
    run_suite "pi loop-guard" bash -c "cd '$SCRIPT_DIR' && node --test pi/extensions/loop-guard/loop.spec.ts pi/extensions/loop-guard/wiring.spec.ts"
    run_suite "pi permissions" bash -c "cd '$SCRIPT_DIR' && node --test pi/extensions/permissions/match.spec.ts pi/extensions/permissions/wiring.spec.ts pi/extensions/permissions/learn.spec.ts"
  else
    echo ""
    echo "skip: pi extension tests (node not available)"
  fi
fi

echo ""
if [[ $fail -eq 0 ]]; then
  echo "all suites passed"
else
  echo "some suites failed" >&2
fi
exit $fail
