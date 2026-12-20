#!/usr/bin/env bash
# From lean/ after building the library, run
#   lake env bash rotation-successor-mutants/run.sh
# A ledger directory can be given; the default is this one.
#
# A mutant is one literal edit of the carrier history's guards on the successor of an advance
# (`SuccessorAtScript`, `SuccessorHoldsItsState`). It is killed only if both hold: every probe its
# row names turns false, and the theorem its row names no longer elaborates. A proof that breaks
# for another reason, with a probe still true, is not a kill (the rule of the other mutant ledgers).
set -euo pipefail
cd "$(dirname "$0")/.."
dir=${1:-rotation-successor-mutants}
history=CardanoKeri/ApplicationCustodyHistory.lean
refusals=CardanoKeri/ApplicationRotationRefusals.lean
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sha256sum "$history" "$refusals" "$dir"/{Probes.lean,mutants.tsv} rotation-successor-mutants/run.sh

# The history up to the end of its inductive definition: the one place the guards are stated.
cut='/-- Given an observed carrier history, when its current system is read, then'
[[ $(grep -cF "$cut" "$history") == 1 ]]
awk -v cut="$cut" 'index($0, cut) == 1 {exit} {print}' "$history" > "$work/Section.lean"
[[ -s $work/Section.lean ]]
printf 'end Custody\nend CardanoKeri.Application\n' >> "$work/Section.lean"

# Elaborate the history section, the refusals and the probes as one disposable module under another
# namespace, beside the imported originals.
probe() {
  {
    echo 'import CardanoKeri.ApplicationGoals'
    echo 'import CardanoKeri.CheckpointSystemHistory'
    echo 'import CardanoKeri.CheckpointLifecycleExamples'
    sed '/^import /d' "$1"
    sed '/^import /d' "$refusals"
    sed '/^import /d' "$dir/Probes.lean"
  } | sed -E 's/^namespace CardanoKeri\.Application$/namespace CardanoKeri.Application.Probe/;
               s/^end CardanoKeri\.Application$/end CardanoKeri.Application.Probe/;
               s/^(namespace|end) CardanoKeri\.Application\.Custody\.RotationRefusals$/\1 CardanoKeri.Application.Probe.Custody.RotationRefusals/' \
    > "$work/Test.lean"
  status=0
  lean "$work/Test.lean" > "$work/out" 2>&1 || status=$?
  awk '/^PROBE / {if (NF != 3 || $3 !~ /^(true|false)$/ || seen[$2]++) exit 1
                   print $2, $3; n++} END {if (!n) exit 1}' "$work/out" > "$work/rows" ||
    { cat "$work/out" >&2; exit 1; }
  cut -d' ' -f1 "$work/rows" > "$work/names"
  # The declaration enclosing each error line.
  sed -n 's/^.*Test\.lean:\([0-9]*\):[0-9]*: error.*$/\1/p' "$work/out" |
    while read -r line; do
      awk -v line="$line" 'NR > line {exit}
        /^(private )?(theorem|def|structure|inductive|abbrev|instance) / {
          name = ($1 == "private") ? $3 : $2; sub(/[({:].*/, "", name)}
        END {print name}' "$work/Test.lean"
    done | sort -u > "$work/failed"
}

probe "$work/Section.lean"
[[ $status == 0 ]] || { cat "$work/out" >&2; exit 1; }
! grep -q ' false$' "$work/rows" || { cat "$work/rows" "$work/out" >&2; exit 1; }
cp "$work/names" "$work/baseline"
echo "MODEL checks=$(wc -l < "$work/rows") false=0 errors=0"
declare -A seen=()
while IFS=$'\t' read -r id find replacement theorem expect; do
  [[ -n $id && $id != '#'* ]] || continue
  [[ -n $expect && -z ${seen[$id]+x} ]]
  seen[$id]=1
  F="$find" R="$replacement" perl -0777 -pe '
    ($f,$r)=@ENV{qw(F R)}; s/\\n/\n/g for $f,$r;
    $n = () = /\Q$f\E/g; die "matches=$n" unless $n == 1; s/\Q$f\E/$r/
  ' "$work/Section.lean" > "$work/Mutation.lean"
  probe "$work/Mutation.lean"
  cmp "$work/baseline" "$work/names"
  for name in ${expect//,/ }; do
    grep -Fxq "$name false" "$work/rows" || { echo "$id SURVIVED probe=$name"; exit 1; }
  done
  grep -Fxq "$theorem" "$work/failed" ||
    { echo "$id SURVIVED theorem=$theorem failed=$(paste -sd, "$work/failed")"; exit 1; }
  echo "$id KILLED expected=$expect theorem=$theorem false=$(awk '$2=="false"{print $1}' "$work/rows" | paste -sd,) failed=$(paste -sd, "$work/failed")"
done < "$dir/mutants.tsv"
(( ${#seen[@]} > 0 ))
echo "KILLED ${#seen[@]} mutants"
