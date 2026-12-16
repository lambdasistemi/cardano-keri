#!/usr/bin/env bash
# From lean/ after building the library, run lake env bash checkpoint-suspension-mutants/run.sh
set -euo pipefail
cd "$(dirname "$0")/.."
dir=checkpoint-suspension-mutants
model=CardanoKeri/Checkpoint.lean
stories=CardanoKeri/CheckpointSuspensionScenarios.lean
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sha256sum "$model" "$stories" "$dir"/{Probes.lean,mutants.tsv,run.sh}

# The mutated subject is the suspension section of the checkpoint module. It
# is elaborated under another namespace, beside the imported original.
sed -n '/^namespace CardanoKeri\.Checkpoint\.Suspension$/,/^end CardanoKeri\.Checkpoint\.Suspension$/p' \
  "$model" > "$work/Section.lean"
[[ -s $work/Section.lean ]]

# Elaborate one disposable module. The only omitted check is the aggregate
# guard, so each false result can be observed independently.
probe() {
  {
    echo 'import CardanoKeri.CheckpointTraceWire'
    sed '/^import /d' "$1"
    sed '/^import /d; /^#guard checks.all Prod.snd$/d' "$stories"
    sed '/^import /d' "$dir/Probes.lean"
  } | sed 's/CardanoKeri\.Checkpoint\.Suspension/CardanoKeri.SuspensionProbe/g' > "$work/Test.lean"
  lean --run "$work/Test.lean" > "$work/out" || { cat "$work/out" >&2; exit 1; }
  awk '/^PROBE / {if (NF != 3 || $3 !~ /^(true|false)$/ || seen[$2]++) exit 1
                   print $2, $3; n++} END {if (!n) exit 1}' "$work/out" > "$work/rows"
  cut -d' ' -f1 "$work/rows" > "$work/names"
}
probe "$work/Section.lean"
if grep ' false$' "$work/rows"; then exit 1; fi
cp "$work/names" "$work/baseline"
echo "MODEL checks=$(wc -l < "$work/rows") false=0"
declare -A seen=()
while IFS=$'\t' read -r id find replacement expect; do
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
    grep -Fxq "$name false" "$work/rows" || { echo "$id SURVIVED $name"; exit 1; }
  done
  echo "$id KILLED expected=$expect false=$(awk '$2=="false"{print $1}' "$work/rows" | paste -sd,)"
done < "$dir/mutants.tsv"
(( ${#seen[@]} > 0 ))
echo "KILLED ${#seen[@]} mutants"
