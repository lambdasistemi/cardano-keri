#!/usr/bin/env bash
# The new demo entry form finds its programs every time it is entered, entered several times in a row, from folders of their own, and several at once
#   check-demo-entries.sh REPOSITORY_ROOT [ROUNDS]
#
# An intermittent failure of the form (a call that finds no ckeri) shows only over repetition, so this check repeats: ROUNDS entries one after the other (default 12), each from a
# new empty folder, and then four rounds of four entries started together. An entry passes when, inside `nix shell --ignore-env ... '<reference>#demo'`, ckeri and singular
# answer --help and the executables of the package are all found. Control: the same repetition on a copy of the flake without its ckeri link must report failures, so the check can fail.
set -Eeuo pipefail
trap 'echo "check-demo-entries: failed at line $LINENO: $BASH_COMMAND" >&2' ERR
die() {
  echo "check-demo-entries: $*" >&2
  exit 1
}
repo=$(cd "${1:?usage: check-demo-entries.sh REPOSITORY_ROOT [ROUNDS]}" && pwd)
rounds=${2:-12}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
executables=(ckeri singular devnet kli demo-settings cat ls sleep bash mktemp rm)

# one_entry REFERENCE FOLDER: enter the form from a new folder and use the programs; the status is the entry's
one_entry() {
  local reference=$1 folder=$2
  mkdir -p "$folder"
  (
    cd "$folder"
    nix shell --quiet --no-write-lock-file --ignore-env --keep-env-var HOME --keep-env-var TERM "$reference" --command bash -c '
      set -eu
      for x in "$@"; do command -v "$x" > /dev/null || { echo "missing $x on the PATH $PATH" >&2; exit 1; }; done
      ckeri --help > /dev/null
      singular --help > /dev/null
    ' bash "${executables[@]}"
  ) 2>"$folder.stderr"
}
# repetition REFERENCE LABEL: the number of entries that failed, over the sequential rounds and the concurrent ones
repetition() {
  local reference=$1 label=$2 failed=0 round i pids
  for round in $(seq 1 "$rounds"); do
    one_entry "$reference" "$work/$label-seq-$round" || { failed=$((failed + 1)); echo "$label: entry $round failed: $(grep -v '^warning:' "$work/$label-seq-$round.stderr" | head -n 3)" >&2; }
  done
  for round in 1 2 3 4; do
    pids=()
    for i in 1 2 3 4; do
      one_entry "$reference" "$work/$label-par-$round-$i" &
      pids+=($!)
    done
    for i in 0 1 2 3; do
      wait "${pids[$i]}" || { failed=$((failed + 1)); echo "$label: concurrent entry $round-$((i + 1)) failed: $(grep -v '^warning:' "$work/$label-par-$round-$((i + 1)).stderr" | head -n 3)" >&2; }
    done
  done
  echo "$failed"
}
total=$((rounds + 16))
failed=$(repetition "git+file://$repo?dir=offchain#demo" main)
[ "$failed" -eq 0 ] || die "$failed of $total entries of the new form failed"
echo "$total entries of the new form ($rounds one after the other from new folders, 16 in four rounds of four at once): none failed"
# control: a package without its ckeri link fails every entry
mkdir "$work/copy"
(cd "$repo" && git archive HEAD) | tar -x -C "$work/copy"
cp "$repo/offchain/flake.nix" "$work/copy/offchain/flake.nix"
sed -i '/ln -s \${demoCkeri} \$out\/bin\/ckeri$/d' "$work/copy/offchain/flake.nix"
if grep -q 'ln -s \${demoCkeri} \$out/bin/ckeri$' "$work/copy/offchain/flake.nix"; then die "control: the ckeri link was not removed from the copy"; fi
failed=$(repetition "path:$work/copy?dir=offchain#demo" control 2>/dev/null)
[ "$failed" -eq "$total" ] || die "control: a package without its ckeri link failed $failed of $total entries, not all, so the repetition cannot be trusted to turn red"
echo "control: a package without its ckeri link fails all $total entries"
