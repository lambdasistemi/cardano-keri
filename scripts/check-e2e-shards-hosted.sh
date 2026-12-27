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
# here, and reads what it is for. What the job inherits is asked too: the build gate has a name, a runner and steps and nothing else, so no condition, and the workflow sets no defaults for its steps.
#
# This judges the wiring of the workflow. It does not see a run: that a hosted job finished is said by its own status check.
#
# Verdict lines (exit 1 when there is any): NOT HOSTED, HOSTED TWICE, UNKNOWN ROW, SAME TITLE (the title is the name of the status check), ROW NOT READ (a row is a check and a title), NOT THE JOB (the
# places where the job is another one), GATE (what the build gate has beside its name, runner and steps), DEFAULTS.
#
# Controls, always run on changed copies of the workflow: each verdict is seen on a copy made for it.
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

# control NAME WANTED EDIT: the workflow after EDIT (perl) gets the verdict WANTED and no other line
control() {
    perl -0pe "($3) or die qq(the edit changed nothing\n)" "$workflow" >"$work/copy.yml"
    local got
    got=$(judge "$work/copy.yml")
    if [ "$got" = "$2" ]; then
        echo "ok   control: $1: ${2:-as before}"
    else
        echo "FAIL control: $1: wanted '$2', got '$got'" >&2
        exit 1
    fi
}
# the first two rows, as the workflow writes them, one on a line
yq -o=json . "$workflow" | jq -r '.jobs.e2e.strategy.matrix.include[0:2][] | .check, .title' >"$work/first"
{ read -r first; read -r title; read -r second; } <"$work/first"
export first second title
row='^ +- \{ check: \Q$ENV{first}\E, [^\n]*\n'
control "a shard whose row is taken away" "NOT HOSTED: $first" "s/$row//m"
control "a shard whose row is a comment" "NOT HOSTED: $first" 's/^( +)(- \{ check: \Q$ENV{first}\E,)/$1# $2/m'
control "a shard with two rows" "HOSTED TWICE: $first" "s/($row)/my \$r = \$1; (my \$s = \$r) =~ s{title: \"}{title: \"again, }; \$r . \$s/me"
control "a row for a check that is no shard" "UNKNOWN ROW: e2e-no-such-shard" "s/($row)/my \$r = \$1; (my \$s = \$r) =~ s{check: [^,]*, title: \"}{check: e2e-no-such-shard, title: \"again, }; \$r . \$s/me"
control "two rows with one title" "SAME TITLE: $title" 's/(check: \Q$ENV{second}\E, title: ")[^"]*/$1$ENV{title}/'
control "a row without a title" "ROW NOT READ: {\"check\":\"$first\"}
NOT HOSTED: $first" 's/(check: \Q$ENV{first}\E), title: "[^"]*"/$1/'
control "a row written another way" "" 's/^( +)- \{ check: \Q$ENV{first}\E, (title: [^\n]*?) \}\n/$1- $2\n$1  "check": $ENV{first}\n/m'
control "a job that builds one check whatever the row" "NOT THE JOB: steps.2.run" 's/(  e2e:\n.*?#checks\.x86_64-linux\.)\$\{\{ matrix\.check \}\}/$1e2e-cage-smokes/s'
control "a build whose failure is no failure" "NOT THE JOB: steps.2.run" 's/^(  e2e:\n.*?\$\{\{ matrix\.check \}\}\n.*?\$\{\{ matrix\.check \}\})$/$1 || true/ms'
control "a job whose failure is no failure" "NOT THE JOB: continue-on-error" 's/^(  e2e:\n)/$1    continue-on-error: true\n/m'
control "a shard taken out of the matrix" "NOT THE JOB: strategy.matrix.exclude" 's/^(  e2e:\n.*?)^(        include:\n)/$1        exclude:\n          - check: $ENV{first}\n$2/ms'
control "a build gate that waits for another job" "GATE: needs" 's/^(  build-gate:\n)/$1    needs: onchain-scope\n/m'
# a condition and the defaults, in each spelling YAML has for a key
for spelling in 'if' '"if"' "'if'" '? if
    '; do
    export spelling
    control "a disabled job, by the key ${spelling%%$'\n'*}" "NOT THE JOB: if" 's/^(  e2e:\n)/$1    $ENV{spelling}: false\n/m'
    control "a build skipped for one shard, by the key ${spelling%%$'\n'*}" "NOT THE JOB: steps.2.if" 's/^(      - name: withDevnet shard [^\n]*\n)/my ($l, $k) = ($1, $ENV{spelling}); $k =~ s{\n}{\n    }; qq($l        $k: matrix.check != "$ENV{first}"\n)/me'
    control "a disabled build gate, by the key ${spelling%%$'\n'*}" "GATE: if" 's/^(  build-gate:\n)/$1    $ENV{spelling}: false\n/m'
done
for spelling in defaults '"defaults"' "'defaults'"; do
    export spelling
    control "a shell of its own for every step, by the key $spelling" 'DEFAULTS: {"run":{"shell":"bash"}}' 's/^(jobs:\n)/$ENV{spelling}:\n  run:\n    shell: bash\n$1/m'
done
echo "${#shards[@]} shards, each with one row of a job that builds its check after the build gate and on no other condition"
