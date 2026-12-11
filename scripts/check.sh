#!/usr/bin/env bash
# check.sh — runs exactly what CI runs.
# Usage: scripts/check.sh [--quick]
#   --quick: skip the benchmark (M7) and the full conformance suite run.
set -euo pipefail
cd "$(dirname "$0")/.."

QUICK=0
if [[ "${1:-}" == "--quick" ]]; then QUICK=1; fi

echo "== swift build =="
swift build

echo "== swift test =="
python3 scripts/run-bounded.py "${TEST_TIMEOUT:-1800}" swift test

if [[ "$QUICK" == 1 ]]; then
    echo "== conformance suite (skipped: --quick) =="
else
    echo "== conformance suite =="
    swift run -c release XMLConformance
fi

# M7 benchmark: parse a 50 MB generated document with the pull, push, and
# tree APIs; skipped under --quick.
if [[ "$QUICK" == 1 ]]; then
    echo "== benchmark (skipped: --quick) =="
else
    echo "== benchmark =="
    swift run -c release XMLBench
fi

echo "OK"
