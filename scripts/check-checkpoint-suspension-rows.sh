#!/usr/bin/env bash
# The committed transition rows of the suspended checkpoint machine equal a
# fresh run of the Lean driver. A stale or hand-edited export cannot agree with
# the model.
set -euo pipefail
cd "$(dirname "$0")/../lean"
lake build CardanoKeri.CheckpointSuspensionScenarios
generated=$(mktemp)
trap 'rm -f -- "$generated"' EXIT
lake env lean --run CheckpointSuspensionDriver.lean >"$generated"
test -s "$generated"
diff -u checkpoint-suspension-rows.jsonl "$generated" || {
  echo "checkpoint-suspension-rows.jsonl differs from the Lean output" >&2
  exit 1
}
