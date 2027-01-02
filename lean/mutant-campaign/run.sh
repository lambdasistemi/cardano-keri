#!/usr/bin/env bash
# From lean/ after `lake build CardanoKeri.<Module>`, run
#   lake env bash mutant-campaign/run.sh <folder> <Module> [table]
#
# <folder> holds Probes.lean and mutants.tsv. A mutant is one literal edit of CardanoKeri/<Module>.lean, elaborated with
# Probes.lean, its imports left out, as one disposable module. It is killed only if all three hold: each declaration its
# `fails` column names has an error in its own text; each public theorem its `lost` column names depends on `sorryAx`,
# that is, its proof no longer stands, in its own text or in what it rests on; and each probe its row names turns false.
# A guard of the module is named by the expected value it compares with. A `lost` column of `-` says no public theorem
# may lose its proof. A probe of a premise reads it off the declared type at a concrete instance, so it answers although
# the proof no longer stands. The unmutated module must elaborate without an error, with every probe true and no theorem
# on `sorryAx`, private ones included. A row with an empty or missing column is refused, and so is an edit that does not
# match exactly once. Every row of the table is run, a last one without a newline too, and the count is checked.
#
# Lean itself says which theorems there are and what they rest on: a command added at the end of the joined file writes
# to a file of the run's own every theorem of the file that has a place in its source and is neither private nor in the
# probes' namespace, with its axioms, every declaration that rests on `sorryAx`, and the number of theorems. Nothing a
# module or a probe file prints is read for this. No such file, or no theorem in it, is refused, and so is a mutant under
# which a theorem of the unmutated module is no longer there.
#
# The bound of the tool: it holds against an honest mistake in a module, a table or a probe file, not against a probe
# file written to deceive it. The `fails` column is read from the joined file's text: an error inside a form that text
# does not show, such as `public theorem`, is counted to the declaration above it.
#
# Each elaboration is limited to 600 seconds and 16 GB: a systemd scope where the host gives one, an address-space limit
# elsewhere.
set -euo pipefail
cd "$(dirname "$0")/.."
export LEAN_NUM_THREADS=1
[[ $# == 2 || $# == 3 ]] || { echo "usage: run.sh <folder> <Module> [table]" >&2; exit 2; }
dir=$1 name=$2 table=${3:-$1/mutants.tsv}
module=CardanoKeri/$name.lean
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sha256sum "$module" "$dir/Probes.lean" "$table" "mutant-campaign/run.sh"
# A row with an empty or missing column would run a loop over nothing and count as killed.
wanted=$(awk -F'\t' '
  /^#/ || /^$/ {next}
  {n++; bad = NF != 6; for (i = 1; i <= 6; i++) {value = $i; if (i > 3) gsub(/[ ,]/, "", value); if (value == "") bad = 1}}
  bad {print "table row " NR ": a column is empty or missing" >"/dev/stderr"; exit 1}
  END {print n + 0}' "$table")

scope=(systemd-run --user --scope --quiet --collect -p MemoryMax=16G -p MemorySwapMax=0)
if "${scope[@]}" true 2>/dev/null; then
  limited() { "${scope[@]}" timeout 600 "$@"; }
  echo "LIMIT systemd scope, 16 GB, 600 s"
else
  limited() { (ulimit -v $((16 * 1024 * 1024)) && exec timeout 600 "$@"); }
  echo "LIMIT address space 16 GB, 600 s"
fi

sed "s/PROBES/CardanoKeri.$name.Probes/g" >"$work/census" <<'LEAN'
open Lean Elab Command in
run_cmd do
  let env ← getEnv
  let names := (env.constants.map₂.toList.map Prod.fst).mergeSort (fun a b => a.toString < b.toString)
  let mut lines : Array String := #[]
  let mut count := 0
  for name in names do
    let axioms ← collectAxioms name
    if axioms.contains ``sorryAx then lines := lines.push s!"SORRY {name}"
    let some (.thmInfo _) := env.find? name | continue
    if isPrivateName name || ((`PROBES).isPrefixOf name && name != `PROBES) then continue
    unless (← findDeclarationRanges? name).isSome do continue
    lines := lines.push s!"THEOREM {name} {axioms.toList}"
    count := count + 1
  let some answer ← IO.getEnv "RUNNER_ANSWER" | throwError "no file to answer in"
  IO.FS.writeFile answer ("\n".intercalate (lines.push s!"END {count}").toList ++ "\n")
LEAN

probe() {
  { echo 'import Lean'; cat "$1"; sed '/^import /d' "$dir/Probes.lean"; cat "$work/census"; } >"$work/Test.lean"
  status=0
  answer=$(mktemp -u "$work/answer.XXXXXX")
  limited env "RUNNER_ANSWER=$answer" lean "$work/Test.lean" >"$work/out" 2>&1 || status=$?
  # A run ended by the limits says nothing about the mutant.
  ((status < 2)) || { echo "elaboration ended with status $status" >&2; tail -n 20 "$work/out" >&2; exit 1; }
  awk '/^PROBE / {print $2, $3; n++} END {if (!n) exit 1}' "$work/out" >"$work/rows" ||
    { cat "$work/out" >&2; exit 1; }
  # The declaration enclosing each error line.
  sed -n 's/^.*Test\.lean:\([0-9]*\):[0-9]*: error.*$/\1/p' "$work/out" |
    while read -r line; do
      awk -v line="$line" 'NR > line {exit}
        /^(private )?(theorem|def|structure|inductive) / {
          name = ($1 == "private") ? $3 : $2; sub(/[({:].*/, "", name)}
        /^#guard / {name = $NF}
        END {print name}' "$work/Test.lean"
    done | sort -u >"$work/failed"
  # What Lean answered: the public theorems, and of them those whose proof no longer stands.
  [[ -f $answer ]] || { cat "$work/out" >&2; echo "Lean listed no theorem, or did not finish its list" >&2; exit 1; }
  sed -n 's/^THEOREM \([^ ]*\) .*/\1/p' "$answer" | sort >"$work/theorems"
  count=$(sed -n 's/^END //p' "$answer")
  [[ $count == "$(wc -l <"$work/theorems")" && $count != 0 ]] ||
    { cat "$work/out" >&2; echo "Lean listed no theorem, or did not finish its list" >&2; exit 1; }
  sed -n 's/^THEOREM \([^ ]*\) .*sorryAx.*/\1/p' "$answer" | sed "s/^CardanoKeri\.$name\.//" | sort >"$work/lost"
}

probe "$module"
[[ $status == 0 ]] || { cat "$work/out" >&2; exit 1; }
! grep -q ' false$' "$work/rows" || { cat "$work/rows" >&2; exit 1; }
! grep '^SORRY ' "$answer" >&2 || { echo "the unmutated module rests on sorryAx" >&2; exit 1; }
cp "$work/theorems" "$work/all"
cut -d' ' -f1 "$work/rows" >"$work/baseline"
echo "MODEL probes=$(wc -l <"$work/rows") theorems=$(wc -l <"$work/all") false=0 errors=0 lost=0"

rows=0
while IFS=$'\t' read -r -u 3 id find replacement fails lost expect || [[ -n $id ]]; do
  [[ -n $id && $id != '#'* ]] || continue
  [[ -n $expect ]]
  hits=$(F="$find" perl -0777 -ne '$f=$ENV{F}; $f =~ s/\\n/\n/g; $n = () = /\Q$f\E/g; print $n' "$module")
  [[ $hits == 1 ]] || { echo "$id matches=$hits"; exit 1; }
  F="$find" R="$replacement" perl -0777 -pe '
    ($f,$r)=@ENV{qw(F R)}; s/\\n/\n/g for $f,$r; s/\Q$f\E/$r/
  ' "$module" >"$work/Mutation.lean"
  probe "$work/Mutation.lean"
  cmp "$work/baseline" <(cut -d' ' -f1 "$work/rows") || { echo "$id: the probes differ from the baseline's"; exit 1; }
  gone=$(comm -23 "$work/all" "$work/theorems")
  [[ -z $gone ]] || { echo "$id: theorems gone: $(paste -sd, <<<"$gone")"; exit 1; }
  for theorem in ${fails//,/ }; do
    grep -Fxq "$theorem" "$work/failed" ||
      { echo "$id SURVIVED fails=$theorem failed=$(paste -sd, "$work/failed")"; exit 1; }
  done
  if [[ $lost == - ]]; then
    [[ ! -s $work/lost ]] || { echo "$id lost=$(paste -sd, "$work/lost")"; exit 1; }
  else
    for theorem in ${lost//,/ }; do
      grep -Fxq "$theorem" "$work/lost" || { echo "$id SURVIVED lost=$theorem"; exit 1; }
    done
  fi
  for probe_name in ${expect//,/ }; do
    grep -Fxq "$probe_name false" "$work/rows" || { echo "$id SURVIVED probe=$probe_name"; exit 1; }
  done
  rows=$((rows + 1))
  echo "$id KILLED failed=$(paste -sd, "$work/failed") lost=$(paste -sd, "$work/lost") false=$(awk '$2=="false"{print $1}' "$work/rows" | paste -sd,)"
done 3<"$table"
((rows > 0 && rows == wanted)) || { echo "ran $rows of $wanted rows" >&2; exit 1; }
echo "KILLED $rows mutants"
