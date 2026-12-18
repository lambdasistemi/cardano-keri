#!/usr/bin/env bash
# From lean/ after building the library, run
#   lake env bash checkpoint-suspension-mutants/run.sh
# A ledger directory can be given; the default is this one.
#
# A mutant is one literal edit of the suspension section of the checkpoint
# module. It is killed only if both hold: every probe its row names turns false,
# and the theorem its row names no longer elaborates. A proof that breaks for
# another reason, with a probe still true, is not a kill.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=${1:-checkpoint-suspension-mutants}
model=CardanoKeri/Checkpoint.lean
goals=CardanoKeri/CheckpointSuspensionGoals.lean
stories=CardanoKeri/CheckpointSuspensionScenarios.lean
witnesses=CardanoKeri/CheckpointSuspensionWitnesses.lean
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sha256sum "$model" "$goals" "$stories" "$witnesses" "$dir"/{Probes.lean,mutants.tsv} \
  checkpoint-suspension-mutants/run.sh

sed -n '/^namespace CardanoKeri\.Checkpoint\.Suspension$/,/^end CardanoKeri\.Checkpoint\.Suspension$/p' \
  "$model" > "$work/Section.lean"
[[ -s $work/Section.lean ]]

# Elaborate the machine section, the theorems, the stories and the probes as one
# disposable module under another namespace, beside the imported originals. The
# only omitted check is the aggregate story guard, so each false probe can be
# observed independently.
probe() {
  {
    echo 'import CardanoKeri.CheckpointGoals'
    echo 'import CardanoKeri.CheckpointEventHistory'
    echo 'import CardanoKeri.CheckpointTraceWire'
    sed '/^import /d' "$1"
    sed '/^import /d; /^#print /d' "$goals"
    sed '/^import /d; /^#guard checks.all Prod.snd$/d' "$stories"
    sed '/^import /d; /^#print /d' "$witnesses"
    sed '/^import /d' "$dir/Probes.lean"
  } | sed -E 's/(CardanoKeri\.)?Checkpoint\.Suspension/CardanoKeri.SuspensionProbe/g' > "$work/Test.lean"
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
if [[ $status != 0 ]] || grep ' false$' "$work/rows"; then cat "$work/out" >&2; exit 1; fi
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
