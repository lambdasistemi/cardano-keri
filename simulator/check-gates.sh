#!/usr/bin/env bash
# The simulator gates with their self-tests. Each gate runs in its plain mode and with --selftest;
# the first red one ends the run with its exit status. consumer-gate.mjs runs here with --selftest only: that run includes its plain mode, which
# scripts/check-consumer-design.sh runs too. The certificate adapter's mutants have no --selftest. The cold rebuilds of the first two gates fetch
# the packages of lean/lake-manifest.json.
#   LAKE_BIN=lake bash simulator/check-gates.sh        (needs node and the project's Lean toolchain)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# A gate that fails keeps its folder, a Lean build of most of a gigabyte. On a runner (RUNNER_TEMP set) nobody can look into it, and the
# project's runners do not always empty RUNNER_TEMP: the gates work in a folder made for this run, removed however the script ends. A killed job
# can still leave it. By hand the folder is kept.
if [[ -n ${RUNNER_TEMP:-} ]]; then
    TMPDIR=$(mktemp -d "$RUNNER_TEMP/simulator-gates.XXXXXX")
    trap 'rm -rf -- "$TMPDIR"' EXIT
fi
export TMPDIR=${TMPDIR:-/tmp}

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
