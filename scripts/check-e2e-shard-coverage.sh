#!/usr/bin/env bash
# #641: every example of the end-to-end suite is selected by exactly one shard, or is named in the exclusion list with its reason.
#
#   check-e2e-shard-coverage.sh --suite <e2e-tests> --exclusions <file> \
#       --shard <name>=<app> ... --control <kind>=<name>=<app> ...
#
# The suite's own listing is `<e2e-tests> --dry-run` (no devnet, no environment). A shard's selection is read from the shard itself: <app> is the
# very program the shard's check runs, and it is run with `--dry-run`, so the `--match` list it prints is the one it would run, not a copy of it.
# The exclusion file has one line per example the hosted jobs do not run: a fragment that starts the example's path, a tab, the reason.
#
# Verdict lines (exit 1 when there is any): UNSELECTED, SELECTED TWICE, EXCLUDED AND SELECTED, STALE EXCLUSION, UNKNOWN SELECTED, EMPTY.
#
# Controls (each a shard program built from a changed copy of a real shard, the check is red for it or it fails itself):
#   dropped   a shard that lost a match: exactly the examples it lost are UNSELECTED
#   twice     a shard that gained the match of another: exactly the examples both select are SELECTED TWICE
#   excluded  a shard that selects an excluded example: exactly that example is EXCLUDED AND SELECTED
# A fourth control, always run, adds a line to the exclusion list that names no example: STALE EXCLUSION.
set -euo pipefail

suite=""
exclusions=""
declare -a shard_names=() shard_apps=() control_kinds=() control_names=() control_apps=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --suite) suite="$2"; shift 2 ;;
    --exclusions) exclusions="$2"; shift 2 ;;
    --shard)
      shard_names+=("${2%%=*}"); shard_apps+=("${2#*=}"); shift 2 ;;
    --control)
      spec="$2"
      control_kinds+=("${spec%%=*}")
      rest="${spec#*=}"
      control_names+=("${rest%%=*}")
      control_apps+=("${rest#*=}")
      shift 2 ;;
    *) echo "usage: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ -n "$suite" && -n "$exclusions" && ${#shard_names[@]} -gt 0 ]] || { echo "usage: --suite, --exclusions and at least one --shard are required" >&2; exit 2; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The examples of a listing, one path per line: the enclosing group names and the example, joined by " / ".
paths_of() {
  awk '
    /^[[:space:]]*$/ { next }
    /^(Finished in |[0-9]+ examples?, )/ { next }
    {
      match($0, /^ */); depth = RLENGTH / 2
      name = substr($0, RLENGTH + 1)
      if (name ~ / \[.\]$/) {
        sub(/ \[.\]$/, "", name)
        path = ""
        for (i = 0; i < depth; i++) path = path stack[i] " / "
        print path name
      } else stack[depth] = name
    }'
}

"$suite" --dry-run --no-color | paths_of | sort > "$work/suite"
[[ -s "$work/suite" ]] || { echo "EMPTY: the suite's own listing holds no example"; exit 1; }

# Selection of one shard program into $work/sel/<label>
select_of() {
  local label="$1" app="$2"
  mkdir -p "$work/sel"
  "$app" --dry-run --no-color | paths_of | sort > "$work/sel/$label"
}
for i in "${!shard_names[@]}"; do
  select_of "${shard_names[$i]}" "${shard_apps[$i]}"
done

# verdict <exclusions-file> <selection dir>: prints verdict lines, exits 1 when there is one
verdict() {
  local excl="$1" dir="$2" bad=0 line fragment
  declare -A count=() who=() excluded=()
  local f name
  for f in "$dir"/*; do
    name="$(basename "$f")"
    if [[ ! -s "$f" ]]; then echo "EMPTY: shard $name selects no example"; bad=1; fi
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      count["$line"]=$(( ${count["$line"]:-0} + 1 ))
      who["$line"]="${who["$line"]:-} $name"
    done < "$f"
  done
  while IFS=$'\t' read -r fragment _reason; do
    [[ -n "$fragment" ]] || continue
    local hits=0
    while IFS= read -r line; do
      if [[ "$line" == "$fragment"* ]]; then excluded["$line"]=1; hits=$((hits + 1)); fi
    done < "$work/suite"
    if [[ $hits -ne 1 ]]; then echo "STALE EXCLUSION: '$fragment' starts $hits examples, not one"; bad=1; fi
  done < "$excl"
  while IFS= read -r line; do
    local n="${count["$line"]:-0}"
    if [[ -n "${excluded["$line"]:-}" ]]; then
      [[ $n -eq 0 ]] || { echo "EXCLUDED AND SELECTED: $line (shards:${who["$line"]})"; bad=1; }
    elif [[ $n -eq 0 ]]; then echo "UNSELECTED: $line"; bad=1
    elif [[ $n -gt 1 ]]; then echo "SELECTED TWICE: $line (shards:${who["$line"]})"; bad=1
    fi
  done < "$work/suite"
  for line in "${!count[@]}"; do
    grep -qxF -- "$line" "$work/suite" || { echo "UNKNOWN SELECTED: $line"; bad=1; }
  done
  return $bad
}

total="$(wc -l < "$work/suite")"
excluded_n="$(grep -c . "$exclusions" || true)"
if ! out="$(verdict "$exclusions" "$work/sel")"; then
  echo "$out"
  echo "COVERAGE RED: the shards do not cover the suite exactly once"
  exit 1
fi
selected_n="$(cat "$work/sel"/* | wc -l)"
echo "COVERAGE total=$total shards=${#shard_names[@]} selected=$selected_n excluded=$excluded_n (every example in exactly one shard or named in the exclusion list)"
[[ $((selected_n + excluded_n)) -eq $total ]] || { echo "COVERAGE RED: the counts do not add up"; exit 1; }

# Controls: the verdict must be red, and red for exactly the examples the change made it red for.
red_for() { # <label> <expected paths file> <verdict prefix> <output>
  local label="$1" expected="$2" prefix="$3" output="$4"
  [[ -s "$expected" ]] || { echo "CONTROL $label: the change selects nothing different, so it controls nothing"; exit 1; }
  grep -F -- "$prefix: " <<<"$output" | sed -e "s/^$prefix: //" -e 's/ (shards:.*$//' | sort > "$work/reported"
  if ! diff -q "$expected" "$work/reported" >/dev/null || [[ "$(grep -vF -- "$prefix: " <<<"$output" | grep -c . || true)" -ne 0 ]]; then
    echo "CONTROL $label: not red for exactly the changed examples"; echo "$output"; exit 1
  fi
  echo "CONTROL $label: red as required, for $(wc -l < "$expected") example(s): $(head -n 1 "$expected" | cut -c1-90)"
}
for i in "${!control_kinds[@]}"; do
  kind="${control_kinds[$i]}"; name="${control_names[$i]}"; app="${control_apps[$i]}"
  rm -rf "$work/ctl"; mkdir -p "$work/ctl"; cp "$work/sel"/* "$work/ctl/"
  select_of "control-$i" "$app"; mv "$work/sel/control-$i" "$work/ctl/$name"
  set +e; output="$(verdict "$exclusions" "$work/ctl")"; rc=$?; set -e
  [[ $rc -ne 0 ]] || { echo "CONTROL $kind: the verdict stayed green"; exit 1; }
  case "$kind" in
    dropped)
      comm -23 "$work/sel/$name" "$work/ctl/$name" > "$work/expected"
      red_for "$kind ($name)" "$work/expected" UNSELECTED "$output" ;;
    twice)
      comm -13 "$work/sel/$name" "$work/ctl/$name" > "$work/gained"
      mkdir -p "$work/others"; rm -f "$work/others"/*
      for other in "$work/sel"/*; do [[ "$(basename "$other")" == "$name" ]] || cat "$other" >> "$work/others/all"; done
      sort "$work/others/all" > "$work/others/sorted"
      comm -12 "$work/gained" "$work/others/sorted" > "$work/expected"
      red_for "$kind ($name)" "$work/expected" "SELECTED TWICE" "$output" ;;
    excluded)
      cut -f1 "$exclusions" | while IFS= read -r fragment; do grep -F -- "$fragment" "$work/ctl/$name" || true; done | sort -u > "$work/expected"
      red_for "$kind ($name)" "$work/expected" "EXCLUDED AND SELECTED" "$output" ;;
    *) echo "usage: unknown control kind $kind" >&2; exit 2 ;;
  esac
done
cat "$exclusions" > "$work/stale"; printf 'an example that is not in the suite\tcontrol\n' >> "$work/stale"
set +e; output="$(verdict "$work/stale" "$work/sel")"; rc=$?; set -e
[[ $rc -ne 0 && "$output" == "STALE EXCLUSION: 'an example that is not in the suite' starts 0 examples, not one" ]] || { echo "CONTROL stale exclusion: not red as required"; echo "$output"; exit 1; }
echo "CONTROL stale exclusion: red as required"
