#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export LAKE_BIN="${LAKE_BIN:-lake}"
node simulator/oobi-board-build.mjs --check
node simulator/oobi-board-trace-gate.mjs --selftest
node simulator/oobi-board-scenario-gate.mjs --selftest
node lean/oobi-board-mutants-ledger.mjs --check
