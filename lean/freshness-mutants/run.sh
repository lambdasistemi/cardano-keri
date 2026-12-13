#!/usr/bin/env bash
# Apply every mutant of mutants.tsv to a disposable copy of Machine.lean,
# compile it, rerun Probes.lean against it, and record which probes turn false.
# A mutant is KILLED when every probe it names turns false; the model run must
# leave every probe true. Run from lean/: bash freshness-mutants/run.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
lean_dir=$(dirname "$here")
work=${TMPDIR:-/tmp}/freshness-mutants.$$
mkdir -p "$work"
trap 'rm -rf "$work"' EXIT
machine="$lean_dir/CardanoKeri/Freshness/Machine.lean"
out="$here/results.txt"
probe() { # $1 = source root holding CardanoKeri/Freshness/Machine.lean
  local src=$1 obj=$1/obj
  mkdir -p "$obj/CardanoKeri/Freshness"
  LEAN_PATH="$obj:$LEAN_PATH" lean -R "$src" -o "$obj/CardanoKeri/Freshness/Machine.olean" \
    "$src/CardanoKeri/Freshness/Machine.lean" >/dev/null
  LEAN_PATH="$obj:$LEAN_PATH" lean "$here/Probes.lean" | tr ',' '\n' | grep -o 'PROBE [A-Za-z]* [a-z]*'
}
{
  echo "# freshness mutation run $(date -u +%FT%TZ) machine sha256 $(sha256sum "$machine" | cut -c1-16)"
  base="$work/model"; mkdir -p "$base/CardanoKeri/Freshness"; cp "$machine" "$base/CardanoKeri/Freshness/"
  model=$(probe "$base")
  falses=$(grep -c ' false' <<<"$model" || true)
  echo "MODEL probes=$(wc -l <<<"$model") false=$falses"
  [ "$falses" = 0 ] || { echo "MODEL-FAIL"; grep ' false' <<<"$model"; exit 1; }
  while IFS=$'\t' read -r id find repl expect; do
    [ "$repl" = EMPTY ] && repl=
    [[ -z "$id" || "$id" == \#* ]] && continue
    dir="$work/$id"; mkdir -p "$dir/CardanoKeri/Freshness"; cp "$machine" "$dir/CardanoKeri/Freshness/"
    if ! F="$find" R="$repl" perl -0pi -e 'BEGIN{($f,$r)=($ENV{F},$ENV{R}); s/\\n/\n/g for $f,$r} $n = () = /\Q$f\E/g; die "matches=$n\n" unless $n == 1; s/\Q$f\E/$r/' "$dir/CardanoKeri/Freshness/Machine.lean" 2>"$dir/err"; then
      echo "$id NOT-APPLIED $(cat "$dir/err")"; continue; fi
    if ! res=$(probe "$dir" 2>"$dir/build"); then echo "$id NO-BUILD $(grep -m1 -i error "$dir/build" | cut -c1-160)"; continue; fi
    flipped=$(grep ' false' <<<"$res" | awk '{print $2}' | tr '\n' ' ')
    verdict=KILLED
    for p in ${expect//,/ }; do grep -q " $p false" <<<"$res" || verdict=SURVIVED; done
    echo "$id $verdict expected=[$expect] false=[${flipped% }]"
  done < "$here/mutants.tsv"
} | tee "$out"
