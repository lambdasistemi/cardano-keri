#!/usr/bin/env bash
# Every file of the vendored library `retired-singular/` equals, byte for byte, the file of the
# same module in Singular at the revision they were retired from, up to one mechanical rename:
# the module prefix `Singular.` of a vendored module is `SingularRetired.`, in the file path and
# in the `import` lines between the vendored files.
#
#   check-retired-singular.sh <vendored directory> <Singular source at the retirement revision>
#
# The check proves it can refuse: in copies it changes a byte inside a proof, a `namespace` line,
# adds an import the upstream file did not have, and removes a file, and requires each to fail.
set -euo pipefail
vendored=$1
upstream=$2
expected_files=21
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# compare <vendored root> <upstream root>: 0 when every vendored file is upstream's file under the
# rename, and the vendored set is exactly the expected number of files.
compare() {
  local root=$1 source=$2 count=0 file relative expected
  while IFS= read -r file; do
    relative=${file#"$root"/SingularRetired/}
    expected="$source/lean/Singular/$relative"
    [[ -f "$expected" ]] || { echo "no upstream file for $file" >&2; return 1; }
    sed -E 's/^import SingularRetired\./import Singular./' "$file" | cmp -s - "$expected" || {
      echo "differs from upstream: $file" >&2; return 1; }
    count=$((count + 1))
  done < <(find "$root/SingularRetired" -name '*.lean' | sort)
  [[ $count -eq $expected_files ]] || { echo "expected $expected_files vendored files, found $count" >&2; return 1; }
  # Nothing but the vendored tree sits beside it.
  [[ -z "$(find "$root" -mindepth 1 -maxdepth 1 ! -name SingularRetired)" ]] || {
    echo "unexpected entries beside SingularRetired" >&2; return 1; }
}

compare "$vendored" "$upstream"
echo "retired-singular: $expected_files files equal upstream under the module-prefix rename"

# refused <label> <mutate command run on a copy of the vendored tree>: the comparison must fail on it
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
  'rm -- "$(find . -name "*.lean" | sort | sed -n 1p)"' 'expected 21 vendored files'
