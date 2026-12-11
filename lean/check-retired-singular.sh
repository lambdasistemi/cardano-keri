#!/usr/bin/env bash
# The vendored library `retired-singular/` holds exactly the 21 files below, and each equals,
# byte for byte, the file of the same path in Singular at the revision they were retired from, up
# to one mechanical rename: on a line that starts with `import SingularRetired.` the prefix is
# `Singular.` upstream. The vendored tree has `SingularRetired/` for `Singular/`.
#
#   check-retired-singular.sh <vendored directory> <Singular source at the retirement revision>
#
# The set is a fixed list, not whatever the directory holds: another file of any kind, a missing
# file or a substituted one is refused. The check proves it can refuse: in copies it changes a
# byte inside a proof, changes a `namespace` line, adds an import the upstream file did not have,
# removes a file, substitutes another upstream file for one of the list and adds a stray file,
# and requires each to fail.
set -euo pipefail
vendored=$1
upstream=$2
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# The paths below `lean/Singular/` in Singular, and below `SingularRetired/` here.
paths=(
  Lemmas/EconomicFold.lean
  Lemmas/EconomicRejection.lean
  Lemmas/FoldCarrierValue.lean
  Lemmas/FoldConservation.lean
  Lemmas/FoldFacts.lean
  Lemmas/FoldInputValue.lean
  Lemmas/FoldPending.lean
  Lemmas/FoldRoutingFacts.lean
  Lemmas/FoldSums.lean
  Lemmas/FoldSupply.lean
  Lemmas/FoldWitnessAdmission.lean
  Lemmas/FoldWitness.lean
  Lemmas/FoldWitnessObservation.lean
  Lemmas/FoldWitnessRegistry.lean
  Lemmas/FoldWitnessRouting.lean
  Lemmas/FoldWitnessTransaction.lean
  Lemmas/Refunds.lean
  Statements/Booking.lean
  Statements/FoldAccounting.lean
  Statements/FoldTermination.lean
  Statements/Termination.lean
)

# compare <vendored root> <upstream root>: 0 when the vendored tree holds exactly the listed files
# and each is upstream's under the rename.
compare() {
  local root=$1 source=$2 relative
  local listed found
  listed=$(printf 'SingularRetired/%s\n' "${paths[@]}" | sort)
  found=$(cd "$root" && find . -mindepth 1 ! -type d | sed 's#^\./##' | sort)
  [[ "$listed" == "$found" ]] || {
    echo "vendored file set differs from the fixed list of ${#paths[@]}:" >&2
    diff <(echo "$listed") <(echo "$found") >&2 || true
    return 1; }
  for relative in "${paths[@]}"; do
    [[ -f "$source/lean/Singular/$relative" ]] || { echo "no upstream file for $relative" >&2; return 1; }
    sed -E 's/^import SingularRetired\./import Singular./' "$root/SingularRetired/$relative" \
      | cmp -s - "$source/lean/Singular/$relative" || {
      echo "differs from upstream: $relative" >&2; return 1; }
  done
}

compare "$vendored" "$upstream"
echo "retired-singular: ${#paths[@]} files, the fixed list, equal upstream under the module-prefix rename"

# refused <label> <mutation run inside the vendored SingularRetired directory of a copy> <expected message>
refused() {
  local label=$1 mutate=$2 copy
  copy="$work/$label"
  cp -r "$vendored" "$copy"
  chmod -R u+w "$copy"
  ( cd "$copy/SingularRetired" && eval "$mutate" )
  if compare "$copy" "$upstream" 2>"$work/$label.log"; then
    echo "control failed: $label was accepted" >&2; exit 1
  fi
  grep -q "$3" "$work/$label.log" || { echo "control failed for the wrong reason: $label" >&2; cat "$work/$label.log" >&2; exit 1; }
  echo "control: $label is refused"
}

# One byte inside a proof: the first `:= by` of the first file that has one becomes `:= bz`.
refused one-byte-in-a-proof \
  'f=$(grep -rl ":= by" --include=*.lean . | sort | sed -n 1p); sed -i "0,/:= by/s//:= bz/" "$f"' 'differs from upstream'
# A changed `namespace` line.
refused changed-namespace-line \
  'f=$(grep -rl "^namespace Singular" --include=*.lean . | sort | sed -n 1p); sed -i "0,/^namespace Singular/s//namespace Singulax/" "$f"' 'differs from upstream'
# An import of a vendored module the upstream original did not import: EconomicFold, which does
# not import Refunds upstream, gains that import line.
refused extra-import \
  'sed -i "1i import SingularRetired.Lemmas.Refunds" Lemmas/EconomicFold.lean' 'differs from upstream'
# A missing file.
refused missing-file \
  'rm -- Lemmas/EconomicFold.lean' 'differs from the fixed list'
# Another unchanged upstream file in place of one of the list: the file count is the same and every
# file present equals its upstream original.
refused substituted-file \
  'rm -- Lemmas/EconomicFold.lean; cp "'"$upstream"'/lean/Singular/Lemmas/State.lean" Lemmas/State.lean' 'differs from the fixed list'
# A stray file of another kind beside the list.
refused stray-file \
  'echo notes > Lemmas/README.txt' 'differs from the fixed list'
