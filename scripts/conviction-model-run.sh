#!/usr/bin/env bash
# Runs the Lean vector exports behind specs/573-conviction/model at the checked-out lean/ tree:
#   conviction-model-run.sh <output-dir>
# compiles only the declarations the exports need (Duplicity, WitnessQuorum, CheckpointConviction, DuplicityExamples,
# CheckpointEventHistory) and writes, one JSON file each, the output of
# CheckpointRivalValidityVectors.lean, RotationAdmissionChecks.lean and ThresholdGroupChecks.lean.
# Their `#guard`s are part of the run: a failing guard aborts it. Needs `lean` on PATH
# (nix shell --no-write-lock-file path:./lean#lean).
set -euo pipefail
out=${1:?output directory}
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$out/ilean/CardanoKeri"
export LEAN_PATH="$out/ilean"
cd "$root/lean"
for m in Duplicity WitnessQuorum CheckpointConviction DuplicityExamples CheckpointEventHistory; do
  lean -o "$out/ilean/CardanoKeri/$m.olean" "CardanoKeri/$m.lean"
done
lean --run CheckpointRivalValidityVectors.lean > "$out/checkpoint-rival-validity-vectors.json"
lean --run RotationAdmissionChecks.lean > "$out/rotation-admission.json"
if [ -f ThresholdGroupChecks.lean ]; then
  lean --run ThresholdGroupChecks.lean > "$out/threshold-group-rows.json"
fi
