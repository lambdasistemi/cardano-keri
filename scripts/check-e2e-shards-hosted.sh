#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2089,SC2090  # the programs of jq, the edits of the controls and the quotes in them are not the shell's
# Every shard of the end-to-end suite has a hosted job: the rows of the job `e2e` of the workflow name each shard's check once, and no other check, and the job builds the check of its row.
#
#   check-e2e-shards-hosted.sh WORKFLOW SHARD...
#
# WORKFLOW is .github/workflows/ci.yml, and the shards are the names the flake builds a check `e2e-SHARD` for, read from the flake and not typed. A shard the flake has and no row names runs only where
# somebody builds it by hand: its tests stay green because nobody runs them.
#
# The workflow is parsed, and its content is judged, so another spelling of the same YAML gets the same verdict. The job without its rows must be the one this check holds: it runs after the build gate and
# on no other condition, one job for each row, and its step builds the check of its row and nothing decides whether it does. Any other job is refused, a harmless one too: whoever changes the job changes it
# here, and reads what it is for. What the job inherits is asked too: the build gate has no key but a name, a runner and steps, so no condition, and the workflow sets no defaults for its steps.
#
# This judges the wiring of the workflow. It does not see a run: that a hosted job finished is said by its own status check.
#
# Verdict lines (exit 1 when there is any): NOT HOSTED, HOSTED TWICE, UNKNOWN ROW, SAME TITLE (the title is the name of the status check), ROW NOT READ (a row is a check and a title), NOT THE JOB (the
# places where the job is another one), GATE (what the build gate has beside its name, runner and steps), DEFAULTS.
#
# Controls, always run on changed copies of the workflow: each verdict is seen on a copy made for it. The copies are made from the parsed workflow written out again, so they do not depend on how it is laid out.
set -euo pipefail

workflow=${1:?usage: check-e2e-shards-hosted.sh WORKFLOW SHARD...}
shift
[ "$#" -gt 0 ] || { echo "no shard is given" >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# the job without its rows
cat >"$work/job.yml" <<'EOF'
name: E2E ${{ matrix.title }}
needs: build-gate
runs-on: nixos
strategy:
  fail-fast: false
  matrix: {}
steps:
  - uses: actions/checkout@v6
  - uses: cachix/cachix-action@v15
    with:
      name: paolino
      authToken: ${{ secrets.CACHIX_AUTH_TOKEN }}
  - name: withDevnet shard ${{ matrix.check }}
    working-directory: offchain
    run: bash "$GITHUB_WORKSPACE/scripts/build-and-upload.sh" --quiet --no-write-lock-file -L .#checks.x86_64-linux.${{ matrix.check }}
    env:
      CACHIX_AUTH_TOKEN: ${{ secrets.CACHIX_AUTH_TOKEN }}
EOF
yq -o=json . "$work/job.yml" >"$work/job.json"

# judge FILE: the verdict lines of the workflow FILE
judge() {
    yq -o=json 'explode(.)' "$1" >"$work/workflow.json"
    jq -r --slurpfile held "$work/job.json" '
        def places($a; $b): if $a == $b then empty
            elif ($a | type) == "object" and ($b | type) == "object" then (($a + $b) | keys[]) as $k | "\($k)" as $at | places($a[$k]; $b[$k]) | [$at] + .
            elif ($a | type) == "array" and ($b | type) == "array" and ($a | length) == ($b | length) then range($a | length) as $k | places($a[$k]; $b[$k]) | ["\($k)"] + .
            else [] end;
        def repeated: group_by(.)[] | select(length > 1) | .[0];
        ($ARGS.positional | map("e2e-" + .)) as $shards
        | .jobs.e2e as $job
        | if ($job | type) != "object" then error("no job is called e2e") else . end
        | $job.strategy.matrix.include as $rows
        | if ($rows | type) != "array" or $rows == [] then error("the job e2e has no row") else . end
        | ($rows | map(select(type == "object" and keys == ["check", "title"] and ([.check, .title] | all(type == "string" and . != ""))))) as $read
        | ($read | map(.check)) as $checks
        | ($rows - $read | .[] | "ROW NOT READ: \(tojson)"),
          ($checks | repeated | "HOSTED TWICE: \(.)"),
          ($shards - $checks | .[] | "NOT HOSTED: \(.)"),
          ($checks - $shards | unique[] | "UNKNOWN ROW: \(.)"),
          ($read | map(.title) | repeated | "SAME TITLE: \(.)"),
          (places($held[0]; $job | del(.strategy.matrix.include)) | "NOT THE JOB: \(join("."))"),
          (if (.jobs["build-gate"] | type) == "object" then .jobs["build-gate"] | keys - ["name", "runs-on", "steps"] | .[] | "GATE: \(.)" else "GATE: there is no job build-gate" end),
          (if has("defaults") then "DEFAULTS: \(.defaults | tojson)" else empty end)
    ' --args "${shards[@]}" <"$work/workflow.json"
}
shards=("$@")

judge "$workflow" >"$work/verdict"
if [ -s "$work/verdict" ]; then
    cat "$work/verdict" >&2
    exit 1
fi

# the workflow written out again from its content, always in one layout: the job was found equal to the held one, so it is written as that one, and each row as a check and a title
yq -o=json 'explode(.)' "$workflow" | jq --slurpfile held "$work/job.json" '
    .jobs.e2e = ((.jobs.e2e.strategy.matrix.include | map({check, title})) as $rows | $held[0] | .strategy.matrix.include = $rows)' >"$work/content.json"
yq -p=json -o=yaml -P . "$work/content.json" >"$work/laid-out.yml"

# expect NAME WANTED: the copy gets the verdict WANTED and no other line
expect() {
    local got
    got=$(judge "$work/copy.yml")
    if [ "$got" = "$2" ]; then
        echo "ok   control: $1: ${2:-as before}"
    else
        echo "FAIL control: $1: wanted '$2', got '$got'" >&2
        exit 1
    fi
}
# content NAME WANTED EDIT: the workflow's content after EDIT (jq)
content() {
    jq "$3" "$work/content.json" >"$work/copy.yml"
    ! cmp -s <(jq -S . "$work/content.json") <(jq -S . "$work/copy.yml") || { echo "the edit changed nothing: $1" >&2; exit 2; }
    expect "$1" "$2"
}
# written NAME WANTED EDIT: the workflow as it is laid out here after EDIT (perl)
written() {
    perl -0pe "($3) or die qq(the edit changed nothing\n)" "$work/laid-out.yml" >"$work/copy.yml"
    expect "$1" "$2"
}
{ read -r first; read -r title; } < <(jq -r '.jobs.e2e.strategy.matrix.include[0] | .check, .title' "$work/content.json")
export first title
cp "$work/laid-out.yml" "$work/copy.yml"
expect "the workflow laid out another way" ""
content "a shard whose row is taken away" "NOT HOSTED: $first" 'del(.jobs.e2e.strategy.matrix.include[0])'
written "a shard whose row is a comment" "NOT HOSTED: $first" 's/^( +)(- check: \Q$ENV{first}\E\n)( +title: [^\n]*\n)/$1# $2$1# $3/m'
content "a shard with two rows" "HOSTED TWICE: $first" '.jobs.e2e.strategy.matrix.include |= . + [.[0] | .title += " again"]'
content "a row for a check that is no shard" "UNKNOWN ROW: e2e-no-such-shard" '.jobs.e2e.strategy.matrix.include += [{check: "e2e-no-such-shard", title: "no such shard"}]'
content "two rows with one title" "SAME TITLE: $title" '.jobs.e2e.strategy.matrix.include |= (.[1].title = .[0].title)'
content "a row without a title" "ROW NOT READ: {\"check\":\"$first\"}
NOT HOSTED: $first" 'del(.jobs.e2e.strategy.matrix.include[0].title)'
content "a job that builds one check whatever the row" "NOT THE JOB: steps.2.run" '.jobs.e2e.steps[2].run |= sub("\\$\\{\\{ matrix.check \\}\\}"; "e2e-cage-smokes")'
content "a build whose failure is no failure" "NOT THE JOB: steps.2.run" '.jobs.e2e.steps[2].run += " || true"'
content "a job whose failure is no failure" "NOT THE JOB: continue-on-error" '.jobs.e2e["continue-on-error"] = true'
content "a shard taken out of the matrix" "NOT THE JOB: strategy.matrix.exclude" '.jobs.e2e.strategy.matrix |= (.exclude = [.include[0] | {check}])'
content "a build gate that waits for another job" "GATE: needs" '.jobs["build-gate"].needs = "onchain-scope"'
# a condition and the defaults, in each spelling YAML has for a key
for spelling in 'if' '"if"' "'if'" '? if
    '; do
    export spelling
    written "a disabled job, by the key ${spelling%%$'\n'*}" "NOT THE JOB: if" 's/^(  e2e:\n)/$1    $ENV{spelling}: false\n/m'
    written "a build skipped for one shard, by the key ${spelling%%$'\n'*}" "NOT THE JOB: steps.2.if" 's/^( +)(- name: withDevnet shard [^\n]*\n)/my ($i, $l, $k) = ($1, $2, $ENV{spelling}); $k =~ s{\n *}{\n$i  }; qq($i$l$i  $k: matrix.check != "$ENV{first}"\n)/me'
    written "a disabled build gate, by the key ${spelling%%$'\n'*}" "GATE: if" 's/^(  build-gate:\n)/$1    $ENV{spelling}: false\n/m'
done
for spelling in defaults '"defaults"' "'defaults'"; do
    export spelling
    written "a shell of its own for every step, by the key $spelling" 'DEFAULTS: {"run":{"shell":"bash"}}' 's/^(jobs:\n)/$ENV{spelling}:\n  run:\n    shell: bash\n$1/m'
done
echo "${#shards[@]} shards, each with one row of a job that builds its check after the build gate and on no other condition"
