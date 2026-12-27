#!/usr/bin/env bash
# The live acceptance of the keripy admission corpus: every kept case is evaluated by keripy 1.3.5 and by the
# repository's own verdicts (the Lean model, the Aiken predicates and the Aiken threshold codec), on this tree,
# and the run fails on any disagreement that is not a named, ticketed exception (matrix.py). Nothing is
# read from a recorded receipt: every receipt is produced here, then read strictly.
#
#   live.sh <output directory>
#
# The flake check `keripy-admission` (offchain/flake.nix) is the one caller; it supplies, from locked inputs:
#   PYTHON         interpreter with keripy 1.3.5            SODIUM_LIB    path of libsodium.so
#   LEAN_MODEL     the lean/ source directory               ONCHAIN_STAGED the onchain project with its packages staged
#   lean, aiken, script  on PATH
# Output: the receipts, MATRIX.md, matrix.json, completeness.txt and controls.txt in <output directory>.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$(mkdir -p "${1:?output directory}" && cd "$1" && pwd)"
PY="${PYTHON:-python}"
WORK="$(mktemp -d)"
export ADMISSION_OUT="$OUT"
export HOME="${HOME:-$WORK}"

# the Aiken transcripts keep only the test section (no terminal control codes, carriage returns or trailing
# whitespace; the compiler notices of the copied project are dropped), so a rerun gives the same bytes
aiken_tests() { # <module> <transcript> [project]
  (cd "${3:-$WORK/aiken-project}" && script -qec "aiken check -m '$1.{..}'" /dev/null) 2>&1 | sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' | tr -d '\r' \
    | sed 's/[ \t]*$//' | awk '/Collecting all tests scenarios/{p=1} p{print} /┕━.* tests \| /{exit}' > "$2" || true
}

echo "== keripy 1.3.5: the event corpus"
"$PY" "$HERE/keripy_admission.py" | sed 's/[ \t]*$//' > "$OUT/keripy-summary.txt"

echo "== model: Lean $(lean --version | cut -d' ' -f1-3), rotationValid on the decoded rotations"
mkdir -p "$WORK/leanbuild/CardanoKeri"
(cd "$LEAN_MODEL" && lean -o "$WORK/leanbuild/CardanoKeri/Duplicity.olean" CardanoKeri/Duplicity.lean)
(cd "$HERE" && LEAN_PATH="$WORK/leanbuild" lean --run Admission.lean "$OUT/lean-input.json") > "$OUT/lean-output.jsonl"
"$PY" "$HERE/compare.py" | tee "$OUT/direction-summary.txt"

echo "== thresholds: keripy Tholder, the model's Threshold.satisfied, the Aiken codec"
"$PY" "$HERE/thresholds.py"
(cd "$HERE" && LEAN_PATH="$WORK/leanbuild" lean --run Admission.lean thresholds "$OUT/thresholds.json") > "$OUT/lean-thresholds.jsonl"
# the project copy takes the generated modules: a generated test prints its verdict and fails on purpose, so the
# modules never enter the repository's own test path
mkdir -p "$WORK/aiken-project"
cp -rL "$ONCHAIN_STAGED"/. "$WORK/aiken-project"/
chmod -R u+w "$WORK/aiken-project"
LIB="$WORK/aiken-project/lib/cardano_keri/checkpoint"
"$PY" "$HERE/gen_aiken_thresholds.py" "$LIB/admission_threshold_tests.ak"
aiken_tests admission_threshold_tests "$OUT/aiken-thresholds.txt"
"$PY" "$HERE/compare_thresholds.py" | tee "$OUT/threshold-summary.txt"

echo "== chain: inceptions through registration_predicate"
"$PY" "$HERE/registration.py" gen "$LIB/admission_registration_tests.ak"
aiken_tests admission_registration_tests "$OUT/aiken-registration.txt"
"$PY" "$HERE/registration.py" compare "$OUT/aiken-registration.txt" | tee "$OUT/registration-summary.txt"

echo "== chain: rotations through advance_predicate"
"$PY" "$HERE/advance.py" gen "$LIB/admission_advance_tests.ak"
aiken_tests admission_advance_tests "$OUT/aiken-advance.txt"
"$PY" "$HERE/advance.py" compare "$OUT/aiken-advance.txt" | tee "$OUT/advance-summary.txt"

# the chain with one thing wrong, compiled and evaluated like the shipped program: in a copy of the project the advance predicate tallies the
# witness receipts against the set before the rotation instead of the set after it. controls.sh requires these verdicts to fail the acceptance
echo "== chain: the same rotations through a changed copy that tallies the other witness set"
cp -r "$WORK/aiken-project" "$WORK/other-witness-set"
ADVANCE_AK="$WORK/other-witness-set/lib/cardano_keri/checkpoint/advance.ak"
tallied="$(grep -c '^ *new\.witnesses,$' "$ADVANCE_AK" || true)"
[[ $tallied == 1 ]] || { echo "the changed copy needs one line tallying new.witnesses in advance.ak, found $tallied" >&2; exit 1; }
sed -i 's/^\( *\)new\.witnesses,$/\1spent.witnesses,/' "$ADVANCE_AK"
mkdir -p "$OUT/other-witness-set"
aiken_tests admission_advance_tests "$OUT/other-witness-set/aiken-advance.txt" "$WORK/other-witness-set"

echo "== the matrix and the acceptance"
"$PY" "$HERE/matrix.py" "$OUT" "$OUT/matrix"

echo "== controls: each mutation of these receipts must turn the acceptance red"
bash "$HERE/controls.sh" "$OUT" | tee "$OUT/controls.txt"
