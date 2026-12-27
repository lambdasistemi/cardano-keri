#!/usr/bin/env bash
# Every shard of the end-to-end suite has a hosted job: the rows of the job `e2e` of the workflow name each shard's check once, and no other check.
#
#   check-e2e-shards-hosted.sh WORKFLOW SHARD...
#
# WORKFLOW is .github/workflows/ci.yml, and the shards are the names the flake builds a check `e2e-SHARD` for, read from the flake and not typed. A shard the flake has and no row names runs only where
# somebody builds it by hand: its tests stay green because nobody runs them.
#
# Verdict lines (exit 1 when there is any): NOT HOSTED, HOSTED TWICE, UNKNOWN ROW, SAME TITLE (the title is the name of the status check), ROW NOT READ, NOT BUILT (the job does not build the check its row names).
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

# judge FILE: the verdict lines of the workflow FILE
judge() {
    local job row
    job=$(awk '/^  [A-Za-z0-9_-]+:/ {on = ($1 == "e2e:")} on' "$1")
    [ -n "$job" ] || { echo "no job is called e2e" >&2; exit 2; }
    # the rows: the list under include, up to the next key; a comment is no row
    awk '/^        include:/ {on = 1; next} on && /^ *#/ {next} on && !/^          / {exit} on' <<<"$job" >"$work/rows"
    [ -s "$work/rows" ] || { echo "the job e2e has no row" >&2; exit 2; }
    : >"$work/checks"
    : >"$work/titles"
    while IFS= read -r row; do
        if [[ $row =~ ^\ +-\ \{\ check:\ (e2e-[a-z0-9-]+),\ title:\ \"([^\"]+)\"\ \}$ ]]; then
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
    # shellcheck disable=SC2016  # the text of the workflow
    grep -Eq '^ +run: [^#]*#checks\.x86_64-linux\.\$\{\{ matrix\.check \}\}$' <<<"$job" || echo "NOT BUILT: no step builds the check of a row"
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
control "a job that builds one check whatever the row" "NOT BUILT: no step builds the check of a row" 's/(#checks\.x86_64-linux\.)\$\{\{ matrix\.check \}\}/$1e2e-cage-smokes/'
echo "$(wc -l <"$work/shards") shards, each with one hosted job"
