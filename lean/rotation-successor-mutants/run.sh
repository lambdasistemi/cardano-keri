#!/usr/bin/env bash
# From lean/ after building the library, run
#   lake env bash rotation-successor-mutants/run.sh
# A ledger directory can be given; the default is this one.
#
# A mutant is one literal edit of the guards on the successor of an advance: in the carrier history
# (`SuccessorAtScript`, `SuccessorHoldsItsState`, the premises of its spend edge) or in the carried
# suspension step (`SpentHoldsItsState`, its successor premise). It is killed only if both hold: every
# probe its row names turns false, and every theorem its row names no longer elaborates. A proof that
# breaks for another reason, with a probe still true, is not a kill (the rule of the other mutant
# ledgers). A row whose probe column is `-` names no probe: its premise is a field of a structure that
# no computation reads, and only its theorems judge it.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=${1:-rotation-successor-mutants}
history=CardanoKeri/ApplicationCustodyHistory.lean
composition=CardanoKeri/RefundComposition.lean
refusals=CardanoKeri/ApplicationRotationRefusals.lean
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sha256sum "$history" "$composition" "$refusals" "$dir"/{Probes.lean,mutants.tsv} \
  rotation-successor-mutants/run.sh

# The history and the composition module, whole: the guards are stated in the first, the carried suspension
# in the second, and the second reads theorems of the first.
cp "$history" "$work/History.lean"
cp "$composition" "$work/Composition.lean"

# Elaborate the history section, the composition module, the refusals and the probes as one
# disposable module under another namespace, beside the imported originals.
probe() {
  {
    echo 'import CardanoKeri.ApplicationGoals'
    echo 'import CardanoKeri.CheckpointSystemHistory'
    echo 'import CardanoKeri.CheckpointSuspensionDatum'
    echo 'import CardanoKeri.CheckpointSuspensionScenarios'
    echo 'import CardanoKeri.CheckpointLifecycleExamples'
    sed '/^import /d' "$1"
    sed '/^import /d' "$2"
    sed '/^import /d' "$refusals"
    sed '/^import /d' "$dir/Probes.lean"
  } | sed -E 's/^namespace CardanoKeri\.Application$/namespace CardanoKeri.Application.Probe/;
               s/^end CardanoKeri\.Application$/end CardanoKeri.Application.Probe/;
               s/^(namespace|end) CardanoKeri\.Application\.Custody$/\1 CardanoKeri.Application.Probe.Custody/;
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

probe "$work/History.lean" "$work/Composition.lean"
[[ $status == 0 ]] || { cat "$work/out" >&2; exit 1; }
! grep -q ' false$' "$work/rows" || { cat "$work/rows" "$work/out" >&2; exit 1; }
cp "$work/names" "$work/baseline"
cp "$work/Test.lean" "$work/Baseline.lean"
echo "MODEL checks=$(wc -l < "$work/rows") false=0 errors=0"
declare -A seen=()
while IFS=$'\t' read -r id find replacement theorems expect; do
  [[ -n $id && $id != '#'* ]] || continue
  [[ -n $expect && -z ${seen[$id]+x} ]]
  seen[$id]=1
  # A row may name only a theorem the runner loads: one the mutated module can fail. A name that is declared
  # in no loaded file could never be reported failed, and the row would be a kill on paper.
  for theorem in ${theorems//,/ }; do
    grep -Eq "^(private )?theorem ${theorem}([[:space:]]|$)" "$work/Baseline.lean" ||
      { echo "$id names $theorem, which no loaded file declares"; exit 1; }
  done
  # The edit applies to the one file that holds `find` exactly once; no other file may hold it.
  hits=0
  for part in History Composition; do
    n=$(F="$find" perl -0777 -ne '$f=$ENV{F}; $f =~ s/\\n/\n/g; $n = () = /\Q$f\E/g; print $n' "$work/$part.lean")
    if [[ $n == 1 ]]; then hits=$((hits + 1)); target=$part
    elif [[ $n != 0 ]]; then echo "$id matches=$n in $part"; exit 1; fi
  done
  [[ $hits == 1 ]] || { echo "$id matches $hits files"; exit 1; }
  F="$find" R="$replacement" perl -0777 -pe '
    ($f,$r)=@ENV{qw(F R)}; s/\\n/\n/g for $f,$r; s/\Q$f\E/$r/
  ' "$work/$target.lean" > "$work/Mutation.lean"
  if [[ $target == History ]]; then probe "$work/Mutation.lean" "$work/Composition.lean"
  else probe "$work/History.lean" "$work/Mutation.lean"; fi
  cmp "$work/baseline" "$work/names"
  if [[ $expect != - ]]; then
    for name in ${expect//,/ }; do
      grep -Fxq "$name false" "$work/rows" || { echo "$id SURVIVED probe=$name"; exit 1; }
    done
  fi
  for theorem in ${theorems//,/ }; do
    grep -Fxq "$theorem" "$work/failed" ||
      { echo "$id SURVIVED theorem=$theorem failed=$(paste -sd, "$work/failed")"; exit 1; }
  done
  echo "$id KILLED expected=$expect theorems=$theorems false=$(awk '$2=="false"{print $1}' "$work/rows" | paste -sd,) failed=$(paste -sd, "$work/failed")"
done < "$dir/mutants.tsv"
(( ${#seen[@]} > 0 ))
echo "KILLED ${#seen[@]} mutants"
