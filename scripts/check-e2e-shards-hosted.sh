#!/usr/bin/env bash
# Every shard of the end-to-end suite has a hosted job: the rows of the job `e2e` of the workflow name each shard's check once, and no other check.
#
#   check-e2e-shards-hosted.sh WORKFLOW SHARD...
#
# WORKFLOW is .github/workflows/ci.yml, and the shards are the names the flake builds a check `e2e-SHARD` for, read from the flake and not typed. A shard the flake has and no row names runs only where
# somebody builds it by hand: its tests stay green because nobody runs them.
#
# The rest of the job, without its comments, must be the text this check holds: it runs after the build gate and on no other condition, one job for each row, and its step builds the check of its row and
# nothing decides whether it does. Any other text is refused, a harmless one too: whoever changes the job changes the text here, and reads what it is for. The same is asked of what the job inherits: the build
# gate runs on no condition, and the workflow sets no defaults for its steps.
#
# This judges the wiring of the workflow. It does not see a run: that a hosted job finished is said by its own status check.
#
# Verdict lines (exit 1 when there is any): NOT HOSTED, HOSTED TWICE, UNKNOWN ROW, SAME TITLE (the title is the name of the status check), ROW NOT READ, NOT THE JOB (its text is another one), GATE (the
# build gate has a condition or needs another job), DEFAULTS.
#
# Controls, always run on changed copies of the workflow: each verdict is seen on a copy made for it.
# shellcheck disable=SC2016  # the edits of the controls are perl's
set -euo pipefail

workflow=${1:?usage: check-e2e-shards-hosted.sh WORKFLOW SHARD...}
shift
[ "$#" -gt 0 ] || { echo "no shard is given" >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
printf 'e2e-%s\n' "$@" | sort >"$work/shards"

# the job without its rows and its comments
cat >"$work/job" <<'EOF'
  e2e:
    name: E2E ${{ matrix.title }}
    needs: build-gate
    runs-on: nixos
    strategy:
      fail-fast: false
      matrix:
        include:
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

# job FILE NAME: every job of FILE called NAME, without empty lines and lines that are only a comment
job() {
    awk -v name="$2:" '/^[^ #]/ {jobs = ($1 == "jobs:"); on = 0} jobs && /^  [^ #]/ {on = ($1 == name)} on && !/^ *(#|$)/' "$1"
}

# judge FILE: the verdict lines of the workflow FILE
judge() {
    local row
    job "$1" e2e >"$work/text"
    [ -s "$work/text" ] || { echo "no job is called e2e" >&2; exit 2; }
    # the rows: the list under include, up to the next key
    awk '/^        include:$/ {on = 1; next} on && !/^          / {on = 0} on' "$work/text" >"$work/rows"
    awk '/^        include:$/ {on = 1; print; next} on && !/^          / {on = 0} !on' "$work/text" >"$work/rest"
    [ -s "$work/rows" ] || { echo "the job e2e has no row" >&2; exit 2; }
    : >"$work/checks"
    : >"$work/titles"
    while IFS= read -r row; do
        if [[ $row =~ ^\ {10}-\ \{\ check:\ (e2e-[a-z0-9-]+),\ title:\ \"([^\"]+)\"\ \}$ ]]; then
            echo "${BASH_REMATCH[1]}" >>"$work/checks"
            echo "${BASH_REMATCH[2]}" >>"$work/titles"
        else
            echo "ROW NOT READ: $row"
        fi
    done <"$work/rows"
    sort "$work/checks" | uniq -d | sed 's/^/HOSTED TWICE: /'
    sort -u "$work/checks" | comm -23 "$work/shards" - | sed 's/^/NOT HOSTED: /'
    sort -u "$work/checks" | comm -13 "$work/shards" - | sed 's/^/UNKNOWN ROW: /'
    sort "$work/titles" | uniq -d | sed 's/^/SAME TITLE: /'
    # < is a line the job must have and has not, > one it has and must not have
    diff "$work/job" "$work/rest" | sed -n 's/^\([<>]\)  */NOT THE JOB: \1 /p'
    job "$1" build-gate >"$work/gate"
    [ -s "$work/gate" ] || echo "GATE: there is no job build-gate"
    grep -E '^    ("?if"?|"?needs"?|"?strategy"?|"?continue-on-error"?) *:' "$work/gate" | sed 's/^ */GATE: /' || true
    grep -E '^"?defaults"? *:' "$1" | sed 's/^/DEFAULTS: /' || true
}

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
        echo "ok   control: $1: $2"
    else
        echo "FAIL control: $1: wanted '$2', got '$got'" >&2
        exit 1
    fi
}
first=$(head -1 "$work/checks") second=$(sed -n 2p "$work/checks") title=$(head -1 "$work/titles")
export first second title
row='^ +- \{ check: \Q$ENV{first}\E, [^\n]*\n'
control "a shard whose row is taken away" "NOT HOSTED: $first" "s/$row//m"
control "a shard whose row is a comment" "NOT HOSTED: $first" 's/^( +)(- \{ check: \Q$ENV{first}\E,)/$1# $2/m'
control "a shard with two rows" "HOSTED TWICE: $first" "s/($row)/my \$r = \$1; (my \$s = \$r) =~ s{title: \"}{title: \"again, }; \$r . \$s/me"
control "a row for a check that is no shard" "UNKNOWN ROW: e2e-no-such-shard" "s/($row)/my \$r = \$1; (my \$s = \$r) =~ s{check: [^,]*, title: \"}{check: e2e-no-such-shard, title: \"again, }; \$r . \$s/me"
control "two rows with one title" "SAME TITLE: $title" 's/(check: \Q$ENV{second}\E, title: ")[^"]*/$1$ENV{title}/'
control "a row written another way" "ROW NOT READ:           - check: $first
NOT HOSTED: $first" 's/^( +- )\{ (check: \Q$ENV{first}\E), [^\n]*/$1$2/m'
build='bash "$GITHUB_WORKSPACE/scripts/build-and-upload.sh" --quiet --no-write-lock-file -L .#checks.x86_64-linux.${{ matrix.check }}'
other=${build/'${{ matrix.check }}'/e2e-cage-smokes}
control "a job that builds one check whatever the row" "NOT THE JOB: < run: $build
NOT THE JOB: > run: $other" 's/(  e2e:\n.*?#checks\.x86_64-linux\.)\$\{\{ matrix\.check \}\}/$1e2e-cage-smokes/s'
control "a disabled job" "NOT THE JOB: > if: false" 's/^(  e2e:\n)/$1    if: false\n/m'
control "a build that is skipped for one shard" "NOT THE JOB: > if: matrix.check != '$first'" 's/^(      - name: withDevnet shard [^\n]*\n)/$1        if: matrix.check != \x27$ENV{first}\x27\n/m'
control "a build whose failure is no failure" "NOT THE JOB: < run: $build
NOT THE JOB: > run: $build || true" 's/^(  e2e:\n.*?\$\{\{ matrix\.check \}\}\n.*?\$\{\{ matrix\.check \}\})$/$1 || true/ms'
control "a job whose failure is no failure" "NOT THE JOB: > continue-on-error: true" 's/^(  e2e:\n)/$1    continue-on-error: true\n/m'
control "a shard taken out of the matrix" "NOT THE JOB: > exclude:
NOT THE JOB: > - check: $first" 's/^(  e2e:\n.*?)^(        include:\n)/$1        exclude:\n          - check: $ENV{first}\n$2/ms'
control "a build gate with a condition" "GATE: if: false" 's/^(  build-gate:\n)/$1    if: false\n/m'
control "a shell of its own for every step" "DEFAULTS: defaults:" 's/^(jobs:\n)/defaults:\n  run:\n    shell: "true {0}"\n$1/m'
echo "$(wc -l <"$work/shards") shards, each with one row of a job that builds its check after the build gate and on no other condition"
