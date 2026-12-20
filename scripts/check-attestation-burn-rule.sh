#!/usr/bin/env bash
# The rule rules/attestation-burn-only-chosen.shacl.ttl, run by cq-rdf over the fixtures: it must pass the burn of the chosen attestation and an
# overlay that chooses none, and report a violation for a burn of another attestation, of two, of the chosen one in another quantity and for a mint.
# A control runs the same cases under a rule that never fires (rules/fixtures/never-fires.shacl.ttl) and requires the cases that report a violation to stop
# reporting one; another requires a folder with no rule to be refused, and another an overlay that is not Turtle to end the check.
#
# Usage: check-attestation-burn-rule.sh RULES_DIR
set -euo pipefail

rules=${1:?usage: check-attestation-burn-rule.sh RULES_DIR}
fixtures=$rules/fixtures
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Only this rule is judged: the folder also holds the signer rules, which need an overlay this check does not write.
mkdir "$work/burn-rule"
cp "$rules/attestation-burn-only-chosen.shacl.ttl" "$work/burn-rule/"
failures=0

# A graph derived from the burn by one substitution that must change it.
derive() {
    local name=$1 from=$2 to=$3
    sed "s/$from/$to/" "$fixtures/burn.ttl" >"$work/$name.ttl"
    if cmp -s "$fixtures/burn.ttl" "$work/$name.ttl"; then
        echo "FAIL the derivation of $name changed nothing" >&2
        exit 2
    fi
}

# run_case SHAPES_DIR OVERLAY GRAPH...: the exit of cq-rdf shacl, its report in $work/report. An overlay cq-rdf does not convert, or converts to
# nothing, and a graph that cannot be read end the whole check with status 2: every step is judged here, because errexit is off in a function called
# under a condition.
run_case() {
    local shapes=$1 overlay=$2
    shift 2
    if ! cq-rdf overlay --in "$overlay" >"$work/overlay.ttl" || [ ! -s "$work/overlay.ttl" ]; then
        echo "FAIL the overlay $overlay was not converted" >&2
        exit 2
    fi
    if ! cat "$@" "$work/overlay.ttl" >"$work/graph.ttl"; then
        echo "FAIL the graph of $* was not read" >&2
        exit 2
    fi
    local status=0
    cq-rdf shacl --shapes "$shapes" <"$work/graph.ttl" >"$work/report" 2>&1 || status=$?
    return "$status"
}

# expect NAME passes|reports OVERLAY GRAPH...
expect() {
    local name=$1 want=$2 status=0
    shift 2
    run_case "$work/burn-rule" "$@" || status=$?
    case $want in
    passes)
        if [ "$status" -eq 0 ]; then echo "ok   $name: passes"; return; fi
        ;;
    reports)
        if [ "$status" -eq 1 ] && grep -Eq 'sh:conforms +false' "$work/report"; then echo "ok   $name: violation reported"; return; fi
        ;;
    esac
    echo "FAIL $name: wanted it to be '$want', cq-rdf shacl ended $status" >&2
    cat "$work/report" >&2
    failures=$((failures + 1))
}

chosen=$fixtures/chosen-is-the-burnt-one.overlay.ttl
another=$fixtures/chosen-is-another.overlay.ttl
none=$fixtures/no-burn-chosen.overlay.ttl
derive two-of-the-chosen 'cardano:quantity -1 \.' 'cardano:quantity -2 .'
derive a-mint 'cardano:quantity -1 \.' 'cardano:quantity 1 .'

expect "the burn of the chosen attestation" passes "$chosen" "$fixtures/burn.ttl"
expect "the same burn with no burn chosen" passes "$none" "$fixtures/burn.ttl"
expect "a burn of another attestation" reports "$another" "$fixtures/burn.ttl"
expect "a burn of two attestations" reports "$chosen" "$fixtures/burn.ttl" "$fixtures/second-burn.ttl"
expect "the chosen attestation burnt in a quantity of two" reports "$chosen" "$work/two-of-the-chosen.ttl"
expect "a mint of the chosen attestation, which burns nothing" reports "$chosen" "$work/a-mint.ttl"

# The control: with no rule, the cases that report a violation must pass, so the reports above come from the rule.
mkdir "$work/no-rules"
cp "$rules/fixtures/never-fires.shacl.ttl" "$work/no-rules/"
for case in "$another $fixtures/burn.ttl" "$chosen $fixtures/burn.ttl $fixtures/second-burn.ttl"; do
    read -r -a arguments <<<"$case"
    if run_case "$work/no-rules" "${arguments[@]}"; then
        echo "ok   control: no rule, no violation"
    else
        echo "FAIL control: a violation was reported with no rule in the folder" >&2
        failures=$((failures + 1))
    fi
done

# The control of the checker: it refuses a folder that holds no rule, so that a wrong folder is never read as a pass.
mkdir "$work/empty-folder"
status=0
run_case "$work/empty-folder" "$chosen" "$fixtures/burn.ttl" || status=$?
if [ "$status" -eq 2 ] && grep -qF 'no *.shacl.ttl file' "$work/report"; then
    echo "ok   control: a folder with no rule is refused"
else
    echo "FAIL control: a folder with no rule ended with $status" >&2
    cat "$work/report" >&2
    failures=$((failures + 1))
fi

# The control of the conversion: an overlay that is not Turtle ends the check for that reason, and is not counted as a passing case.
printf 'this is not turtle {\n' >"$work/malformed.overlay.ttl"
status=0
(run_case "$work/burn-rule" "$work/malformed.overlay.ttl" "$fixtures/burn.ttl") >"$work/refused" 2>&1 || status=$?
if [ "$status" -eq 2 ] && grep -q 'was not converted' "$work/refused"; then
    echo "ok   control: a malformed overlay ends the check"
else
    echo "FAIL control: a malformed overlay ended with $status" >&2
    cat "$work/refused" >&2
    failures=$((failures + 1))
fi

if [ "$failures" -ne 0 ]; then
    echo "$failures case(s) failed" >&2
    exit 1
fi
