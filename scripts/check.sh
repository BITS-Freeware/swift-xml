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
swift test

if [[ "$QUICK" == 1 ]]; then
    echo "== conformance suite (skipped: --quick) =="
else
    echo "== conformance suite =="
    swift run -c release XMLConformance
fi

# M7 will add a benchmark here, skipped under --quick.

echo "OK"
