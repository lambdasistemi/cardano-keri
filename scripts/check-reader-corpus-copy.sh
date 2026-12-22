#!/usr/bin/env bash
# The reader corpus the offchain tests read is the Lean's, byte for byte: the recipe check-reader-corpus-copy on the checkout.
#   check-reader-corpus-copy.sh REPOSITORY_ROOT
#
# Control, on every run: the same recipe over a copy of the two files, with the first byte of the offchain one changed, must report the difference.
set -Eeuo pipefail
trap 'echo "check-reader-corpus-copy: failed at line $LINENO: $BASH_COMMAND" >&2' ERR
die() {
  echo "check-reader-corpus-copy: $*" >&2
  exit 1
}
repo=$(cd "${1:?usage: check-reader-corpus-copy.sh REPOSITORY_ROOT}" && pwd)
lean=lean/reader-status-vectors.json
copy=offchain/test/keri-fixtures/fixtures/reader-status-vectors.json

recipe() { # recipe TREE: the recipe of this repository, run over the files of TREE
  just --justfile "$repo/justfile" --working-directory "$1" check-reader-corpus-copy
}

recipe "$repo"
echo "reader corpus: $copy is $lean, byte for byte"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/${lean%/*}" "$work/${copy%/*}"
cp "$repo/$lean" "$work/$lean"
{
  printf 'X'
  tail -c +2 "$repo/$copy"
} >"$work/$copy"
if report=$(recipe "$work" 2>&1); then die "control: one changed byte was not reported, so the check cannot fail"; fi
grep -q '^diff --git .*reader-status-vectors.json' <<<"$report" || die "control: the recipe failed without reporting a difference: $report"
echo "reader corpus control: one changed byte in the copy is reported"
