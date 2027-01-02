#!/usr/bin/env bash
# From lean/ after building the library, run
#   lake env bash payment-authorization-mutants/run.sh
# Each mutant is one edit of the payment rule, of the form it reads from the freshness model, or of the example
# text, made in a copy of the project. A mutant is killed only if the copy then fails in each theorem named for
# it; a build that fails elsewhere, or an edit that does not find its text exactly once, fails the run. Named are
# theorems that evaluate or unfold the rule themselves: one that reads it through a lemma the edit breaks does not
# report an error of its own.
set -euo pipefail
cd "$(dirname "$0")/.."

module=CardanoKeri/PaymentAuthorization.lean
target=CardanoKeri.PaymentAuthorization

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sha256sum "$module" payment-authorization-mutants/run.sh
tar --exclude=./.lake/packages -cf - . | tar -C "$work" -xf -
mkdir -p "$work/.lake"
ln -s "$PWD/.lake/packages" "$work/.lake/packages"

# The copy before any edit builds: a failure after an edit is the edit's.
(cd "$work" && lake build "$target" > unmutated.log 2>&1) || { cat "$work/unmutated.log"; exit 1; }

killed=0
# mutant NAME FIND REPLACEMENT THEOREM...
mutant() {
  local name=$1 find=$2 replacement=$3 matches theorem
  shift 3
  (( $# > 0 )) || { echo "$name names no theorem"; exit 1; }
  cp "$module" "$work/$module"
  matches=$(F="$find" perl -0777 -ne '$n = () = /\Q$ENV{F}\E/g; print $n' "$work/$module")
  [[ $matches == 1 ]] || { echo "$name: the text is found $matches times"; exit 1; }
  F="$find" R="$replacement" perl -0777 -pi -e 's/\Q$ENV{F}\E/$ENV{R}/' "$work/$module"
  if (cd "$work" && lake build "$target" > mutated.log 2>&1); then
    echo "SURVIVED $name: the mutated project builds"
    exit 1
  fi
  # The theorem enclosing each error line.
  sed -n "s|^error: $module:\([0-9]*\):[0-9]*: .*\$|\1|p" "$work/mutated.log" |
    while read -r line; do
      awk -v line="$line" 'NR > line {exit}
        /^(private )?(theorem|def) / { name = ($1 == "private") ? $3 : $2 }
        END {print name}' "$work/$module"
    done | sort -u > "$work/failed"
  for theorem in "$@"; do
    grep -Fxq "$theorem" "$work/failed" || {
      echo "SURVIVED $name theorem=$theorem failed=$(paste -sd, "$work/failed")"
      cat "$work/mutated.log"
      exit 1
    }
  done
  echo "KILLED $name: failed=$(paste -sd, "$work/failed")"
  killed=$((killed + 1))
}

judged='t.satisfied (List.range k.curKeys.length) (verifiedPositions verify k.curKeys message signatures)'
positions='(verifiedPositions verify k.curKeys message signatures)'
usable=$'  consumableForReleaseB (reader economics) c e now o &&\n'

mutant the-signatures-are-not-read "$judged" 'true' \
  no_signature_releases_nothing released_iff

mutant the-promised-rule-is-read '(countingRule k.curThreshold).any' '(countingRule k.nextThreshold).any' \
  the_promised_rule_releases_nothing_now released_iff

mutant entries-are-counted "$judged" \
  'match t with
    | .count n => decide (n ≤ (verifiedPositions verify k.curKeys message signatures).length)
    | _ => t.satisfied (List.range k.curKeys.length) (verifiedPositions verify k.curKeys message signatures)' \
  one_position_twice_releases_nothing counted_by_position

mutant usability-is-not-asked "$usable" '' \
  a_frozen_checkpoint_releases_nothing unusable_checkpoint_releases_nothing

mutant keys-of-an-earlier-output-are-read "$positions" '(verifiedPositions verify [[1], [2], [3]] message signatures)' \
  prepared_signature_releases_nothing_when_one_key_stays

mutant every-rotated-checkpoint-is-refused "$usable" \
  '  (decoded (reader economics).toIdentityInterpretation c o).any (fun d => match d.state with
    | .checkpointLive l => l.epoch == 0
    | _ => false) &&
  consumableForReleaseB (reader economics) c e now o &&
' \
  prepared_signature_still_releases

mutant one-text-for-every-payment 'def text (payment : Nat) : List Nat := [payment]' \
  'def text (payment : Nat) : List Nat := [7]' \
  a_signature_over_seven_releases_no_eight text_names_the_payment

mutant a-claimed-checkpoint-reads-as-live $'  else if s.claim.isSome then .checkpointClaimed l claim\n' '' \
  one_key_is_the_freshness_spend

mutant offered-positions-are-not-verified "$positions" '(signatures.map Prod.fst)' \
  one_key_is_the_freshness_spend

[[ $killed == 9 ]] || { echo "expected 9 mutants, killed $killed"; exit 1; }
echo "KILLED $killed mutants"
