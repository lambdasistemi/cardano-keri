#!/usr/bin/env bash
# The simulator gates with their self-tests. Each gate runs in its plain mode and with --selftest;
# the first red one ends the run with its exit status.
#   LAKE_BIN=lake bash simulator/check-gates.sh        (needs node and the project's Lean toolchain)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

run() {
    local start=$SECONDS
    echo "== node $*"
    node "$@"
    echo "== node $*: $((SECONDS - start)) s"
}

run simulator/scenario-dsl-gate.mjs --selftest
run simulator/checkpoint-simulator-scenario-gate.mjs
run simulator/checkpoint-simulator-selftest-parts.mjs
run simulator/registry-simulator-scenario-gate.mjs
run simulator/registry-simulator-scenario-gate.mjs --selftest
run simulator/checkpoint-simulator-trace-gate.mjs
run simulator/checkpoint-simulator-trace-gate.mjs --selftest
run simulator/registry-simulator-trace-gate.mjs
run simulator/registry-simulator-trace-gate.mjs --selftest
run simulator/page-text-gate.mjs --selftest
