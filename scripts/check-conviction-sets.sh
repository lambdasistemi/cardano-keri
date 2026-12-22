#!/usr/bin/env bash
# Every set of scripts/check-rival-mutants.mjs is run exactly once by the workflow, in a job the conviction aggregate needs.
#   check-conviction-sets.sh              the workflow as it is
#   check-conviction-sets.sh --self-test  the same, then copies it must refuse: a set left out, run twice, misspelt, run outside the aggregate
# The names are read from the script that holds the sets, so a new set needs no edit here.
# The calling step and its job carry no `if:`, no matrix and no `continue-on-error`: each would let a set run not at all, several times or without effect.
# Not seen: a condition written inside the step's shell text, and a run reached through a `just` recipe or another script (that runs a set a second time, it loses none).
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
harness=check-rival-mutants.mjs
aggregate=onchain-conviction
yq -o=json '.' "$root/.github/workflows/ci.yml" >"$work/workflow.json"
node "$root/scripts/$harness" --sets >"$work/sets"
[[ -s $work/sets ]] || { echo "conviction sets: $harness names no set" >&2; exit 1; }

# check WORKFLOW.json: one line per problem, and status 1 when there is one
check() {
  jq -r --arg harness "$harness" --arg aggregate "$aggregate" --rawfile sets "$work/sets" '
    ($sets | split("\n") | map(select(. != ""))) as $names
    | ([.jobs[$aggregate].needs] | flatten + [$aggregate]) as $covered
    | [ .jobs | to_entries[] | .key as $job | .value as $body | $body.steps[]? as $step | $step.run // "" | split("\n")[]
        | select((test("^\\s*#") | not) and contains($harness))
        | {job: $job, set: (split($harness)[1] | gsub("^\\s+|\\s+$"; "")),
           guards: [ (["step", $step], ["job", $body]) as [$where, $node]
             | (if ($node | has("if")) then "an if: on the \($where)" else empty end),
               (if ($node | has("continue-on-error")) then "continue-on-error on the \($where)" else empty end),
               (if ($node.strategy.matrix? != null) then "a matrix on the \($where)" else empty end) ]} ] as $calls
    | ( $names[] as $name | ([$calls[] | select(.set == $name)] | length) as $count
        | select($count != 1) | "set \($name) is run \($count) times, not once" ),
      ( $calls[] | select(.set as $set | $names | index([$set]) | not) | "job \(.job) runs a set that is not listed: \"\(.set)\"" ),
      ( $calls[] | select(.job as $job | $covered | index([$job]) | not) | "job \(.job) runs set \(.set) and \($aggregate) does not need it" ),
      ( $calls[] | . as $call | .guards[] | "job \($call.job) runs set \($call.set) under \(.)" )
  ' "$1" >"$work/problems"
  [[ ! -s $work/problems ]] || { cat "$work/problems"; return 1; }
}

check "$work/workflow.json" || exit 1
echo "conviction sets: each of $(paste -sd' ' "$work/sets") is run exactly once"
[[ ${1:-} == --self-test ]] || exit 0

# refused LABEL JQ-PROGRAM EXPECTED: the copy of the workflow so changed is refused, naming EXPECTED
refused() {
  jq --arg harness "$harness" "$2" "$work/workflow.json" >"$work/control.json"
  ! cmp -s "$work/workflow.json" "$work/control.json" || { echo "FAIL: control '$1' changed nothing" >&2; exit 1; }
  if check "$work/control.json" >"$work/control.out"; then echo "FAIL: control '$1' passed: the check cannot fail" >&2; exit 1; fi
  grep -qF -- "$3" "$work/control.out" || { echo "FAIL: control '$1' failed for another reason:" >&2; cat "$work/control.out" >&2; exit 1; }
  echo "control $1: refused ($(grep -F -m1 -- "$3" "$work/control.out"))"
}
first=$(head -n 1 "$work/sets")
# the step that runs the first set
step='(.jobs[].steps[]? | select((.run // "") | endswith($harness + " " + $set)))'
refused left-out "\"$first\" as \$set | $step.run = \"true\"" "set $first is run 0 times"
refused run-twice "\"$first\" as \$set | $step.run |= . + \"\\n\" + ." "set $first is run 2 times"
refused misspelt "\"$first\" as \$set | $step.run |= . + \"x\"" "runs a set that is not listed: \"${first}x\""
refused step-condition "\"$first\" as \$set | $step.if = \"github.event_name == 'push'\"" "set $first under an if: on the step"
refused job-matrix "\"$first\" as \$set | (.jobs[] | select(any(.steps[]?; (.run // \"\") | endswith(\$harness + \" \" + \$set)))).strategy.matrix.round = [1, 2]" "set $first under a matrix on the job"
refused continue-on-error "\"$first\" as \$set | $step.\"continue-on-error\" = true" "set $first under continue-on-error on the step"
refused outside-the-aggregate ".jobs.stray = {steps: [{run: (\"node scripts/\" + \$harness + \" $first\")}]}" "and $aggregate does not need it"
for name in "${first}x" ""; do
  rc=0
  node "$root/scripts/$harness" "$name" >"$work/control.out" 2>&1 || rc=$?
  { [[ $rc -eq 2 ]] && grep -qF "not \"$name\"" "$work/control.out"; } || { echo "FAIL: $harness accepted the set \"$name\" (exit $rc)" >&2; exit 1; }
  echo "control set-name \"$name\": $harness refuses it"
done
