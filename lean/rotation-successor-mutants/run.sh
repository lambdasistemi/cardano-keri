#!/usr/bin/env bash
# From lean/ after building the library, run
#   lake env bash rotation-successor-mutants/run.sh
# A ledger directory can be given; the default is this one. A second argument splits the rows into
# that many parts run side by side, one Lean process of one thread each, eight at most. Every part
# elaborates the unmutated model first. Which part a shell is, the script alone decides; nothing in the
# environment changes which rows run. The run passes only if each row of the ledger is reported killed
# once, whatever the number of parts. A file `modules` in the ledger directory names, one per line,
# the modules loaded after the rotation refusals.
#
# A mutant is one literal edit of the guards on the successor of an advance: in the carrier history
# (`SuccessorAtScript`, `SuccessorHoldsItsState`, the premises of its spend edge) or in the carried
# suspension step (`SpentHoldsItsState`, its successor premise). It is killed only if both hold: every
# probe its row names turns false, and every theorem its row names no longer elaborates. A proof that
# breaks for another reason, with a probe still true, is not a kill (the rule of the other mutant
# ledgers). A row whose probe column is `-` names no probe: its premise is a field of a structure that
# no computation reads, and only its theorems judge it. The spend ledger (`spend-mutants/`) removes the
# premises of the checkpoint spend checks and is judged the same way.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=${1:-rotation-successor-mutants}
parts=${2:-1}
[[ $parts =~ ^[1-8]$ ]] || { echo "parts must be 1 to 8"; exit 2; }
export LEAN_NUM_THREADS=1
history=CardanoKeri/ApplicationCustodyHistory.lean
composition=CardanoKeri/RefundComposition.lean
refusals=CardanoKeri/ApplicationRotationRefusals.lean
extra=()
[[ ! -f $dir/modules ]] || mapfile -t extra < "$dir/modules"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sha256sum "$history" "$composition" "$refusals" "${extra[@]}" "$dir"/{Probes.lean,mutants.tsv} \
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
    for module in "${extra[@]}"; do sed '/^import /d' "$module"; done
    sed '/^import /d' "$dir/Probes.lean"
  } | sed -E 's/^(namespace|end) CardanoKeri\.Application((\.Custody)(\.[A-Za-z]+Refusals)?)?$/\1 CardanoKeri.Application.Probe\2/' \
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

rows=$(grep -cvE '^(#|$)' "$dir/mutants.tsv")
(( rows > 0 ))
names=$(grep -vE '^(#|$)' "$dir/mutants.tsv" | cut -f1 | LC_ALL=C sort)
[[ -z $(uniq -d <<<"$names") ]] || { echo "a row name is used twice"; exit 1; }

# One part: the unmutated model, then every row whose place in the ledger is this part's. It runs in
# its own shell and work folder; its number is its argument, so nothing outside the script picks it.
run_part() {
  local number=$1
  work=$work/$number
  mkdir "$work"
  cp "$work/../History.lean" "$work/../Composition.lean" "$work"
  probe "$work/History.lean" "$work/Composition.lean"
  [[ $status == 0 ]] || { cat "$work/out" >&2; exit 1; }
  ! grep -q ' false$' "$work/rows" || { cat "$work/rows" "$work/out" >&2; exit 1; }
  cp "$work/names" "$work/baseline"
  cp "$work/Test.lean" "$work/Baseline.lean"
  echo "MODEL checks=$(wc -l < "$work/rows") false=0 errors=0"
  index=0
  ran=0
  while IFS=$'\t' read -r id find replacement theorems expect; do
    [[ -n $id && $id != '#'* ]] || continue
    [[ -n $expect ]]
    index=$((index + 1))
    (( (index - 1) % parts == number )) || continue
    ran=$((ran + 1))
    # A row may name only a theorem the runner loads: one the mutated module can fail. A name that is declared
    # in no loaded file could never be reported failed, and the row would be a kill on paper.
    for theorem in ${theorems//,/ }; do
      grep -Eq "^(private )?theorem ${theorem}([[:space:]]|$)" "$work/Baseline.lean" ||
        { echo "$id names $theorem, which no loaded file declares"; exit 1; }
    done
    # The edit applies to the one file that holds `find` exactly once; no other file may hold it.
    hits=0
    for side in History Composition; do
      n=$(F="$find" perl -0777 -ne '$f=$ENV{F}; $f =~ s/\\n/\n/g; $n = () = /\Q$f\E/g; print $n' "$work/$side.lean")
      if [[ $n == 1 ]]; then hits=$((hits + 1)); target=$side
      elif [[ $n != 0 ]]; then echo "$id matches=$n in $side"; exit 1; fi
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
  (( index == rows ))
  echo "part $number ran $ran of $rows"
}

pids=()
for ((k = 0; k < parts; k++)); do
  run_part "$k" > "$work/part$k" 2>&1 &
  pids+=($!)
done
failed=0
for ((k = 0; k < parts; k++)); do
  wait "${pids[k]}" || { failed=1; echo "part $k exited with an error"; }
done
: > "$work/all"
for ((k = 0; k < parts; k++)); do
  if [[ -f $work/part$k ]]; then tee -a "$work/all" < "$work/part$k"
  else failed=1; echo "part $k left no result"; fi
done
# Each row of the ledger is reported killed once: the two lists are compared name by name.
killed=$(awk '$2 == "KILLED" {print $1}' "$work/all" | LC_ALL=C sort)
if [[ $failed != 0 || $killed != "$names" ]]; then
  LC_ALL=C diff <(echo "$names") <(echo "$killed") |
    sed -n 's/^< /no kill reported for /p; s/^> /kill reported that the ledger does not ask: /p' || true
  echo "FAILED"
  exit 1
fi
echo "KILLED $rows mutants"
