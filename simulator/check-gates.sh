#!/usr/bin/env bash
# The simulator gates with their self-tests. Each gate runs in its plain mode and with --selftest;
# the first red one ends the run with its exit status. consumer-gate.mjs runs here with --selftest only: that run includes its plain mode, which
# scripts/check-consumer-design.sh runs too. The certificate adapter's mutants have no --selftest. The cold rebuilds of the first two gates fetch
# the packages of lean/lake-manifest.json.
#   LAKE_BIN=lake bash simulator/check-gates.sh        (needs node and the project's Lean toolchain)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# a gate that fails keeps its folder, a Lean build of most of a gigabyte: on a runner, which is not wiped, it goes where the runner empties after
# the job (RUNNER_TEMP)
export TMPDIR=${RUNNER_TEMP:-${TMPDIR:-/tmp}}

run() {
    local start=$SECONDS
    echo "== node $*"
    node "$@"
    echo "== node $*: $((SECONDS - start)) s"
}

run simulator/checkpoint-system-trace-gate.mjs
run simulator/checkpoint-system-trace-gate.mjs --selftest
run simulator/consumer-gate.mjs --selftest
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
# the mutants want a directory that does not exist yet, and keep their evidence there
campaign=$(mktemp -d)
run lean/retained-parking/run-system-implementation-mutants.mjs "$campaign/run"
rm -rf -- "$campaign"
