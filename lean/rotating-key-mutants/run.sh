#!/usr/bin/env bash
# From lean/ after building the library, run
#   lake env bash rotating-key-mutants/run.sh
# One mutant: the opening rule with the arm it had before issue 1006, where a key that can rotate is bound like a
# key that cannot, its next keys, witnesses and anchor left free. The mutant is put into a copy of the project, and
# the run passes only if that copy still builds the system model and then fails in each theorem named below: the
# refusal at the booking and the refusal of the first history. The two stand in modules neither of which imports
# the other, so one build reaches both.
set -euo pipefail
cd "$(dirname "$0")/.."

opening=CardanoKeri/InceptionPrefixOpening.lean
targets=(CardanoKeri.InceptionPrefix CardanoKeri.CheckpointSystemHistory)
expected=(transferable_basic_booking_refused transferable_basic_never_opens)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sha256sum "$opening" rotating-key-mutants/run.sh
tar --exclude=./.lake/packages -cf - . | tar -C "$work" -xf -
mkdir -p "$work/.lake"
ln -s "$PWD/.lake/packages" "$work/.lake/packages"

# The copy before the edit builds: a failure after it is the edit's.
(cd "$work" && lake build "${targets[@]}" > unmutated.log 2>&1) || { cat "$work/unmutated.log"; exit 1; }

find=$'  | .basic true => false\n  | .basic false =>\n    e.signed.event.keys == [aid] && decide (e.signed.event.threshold = .count 1) &&\n      (e.signed.event.nextKeys.isEmpty && e.witnesses.isEmpty && e.seals.isEmpty)'
replacement=$'  | .basic transferable =>\n    e.signed.event.keys == [aid] && decide (e.signed.event.threshold = .count 1) &&\n      (transferable || (e.signed.event.nextKeys.isEmpty && e.witnesses.isEmpty && e.seals.isEmpty))'
matches=$(F="$find" perl -0777 -ne '$n = () = /\Q$ENV{F}\E/g; print $n' "$work/$opening")
[[ $matches == 1 ]] || { echo "the arm is found $matches times"; exit 1; }
F="$find" R="$replacement" perl -0777 -pi -e 's/\Q$ENV{F}\E/$ENV{R}/' "$work/$opening"

if (cd "$work" && lake build "${targets[@]}" > mutated.log 2>&1); then
  echo "SURVIVED: the mutated project builds"
  exit 1
fi

# The theorem enclosing each error line.
sed -n 's/^error: \([^:]*\.lean\):\([0-9]*\):[0-9]*: .*$/\1 \2/p' "$work/mutated.log" |
  while read -r file line; do
    awk -v line="$line" 'NR > line {exit}
      /^(private )?(theorem|def|structure|inductive|abbrev|instance) / {
        name = ($1 == "private") ? $3 : $2; sub(/[({:].*/, "", name)}
      END {print name}' "$work/$file"
  done | sort -u > "$work/failed"

for theorem in "${expected[@]}"; do
  grep -Fxq "$theorem" "$work/failed" || {
    echo "SURVIVED theorem=$theorem failed=$(paste -sd, "$work/failed")"
    cat "$work/mutated.log"
    exit 1
  }
done
echo "KILLED 1 mutant: failed=$(paste -sd, "$work/failed")"
