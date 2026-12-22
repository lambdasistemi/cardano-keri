#!/usr/bin/env bash
# The committed rule set packages (rules-packages/NAME), judged the way a signer's wallet joins them to the signer's own overlay (`cwt sign --local-overlay`).
#
# A package names no payer: its overlay holds no entity labelled signer.payer and none labelled with an address. The payer of its examples is the local overlay
# beside them (examples/payer.local-overlay.ttl, in the layout `cwt local-overlay` writes). The examples are judged by `cq-rdf rules check` on a copy of the
# package whose overlay is followed by that local overlay, which is the join `cwt sign` makes before the rules run.
#
# Every package must: hold no payer in its overlay; have a local overlay that adds only (no subject of it is a subject of the package's overlay) and declares one
# payment key; pass the examples check once the local overlay is joined; and pass every rule of the package on every example the manifest calls satisfying. Controls: a payer planted in a package's overlay is found by the first check; the same
# package without the join fails its examples check, so the pass comes from the join and not from the package alone; a package of no examples payer is refused.
#
# Usage: check-rules-packages.sh PACKAGES_DIR
set -euo pipefail

packages=${1:?usage: check-rules-packages.sh PACKAGES_DIR}
overlay=overlay/ckeri.overlay.ttl
local_overlay=examples/payer.local-overlay.ttl
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# payer_lines FILE: the lines that label an entity as the payer, or with an address (the payer's whole address is written as a label).
payer_lines() {
    grep -E 'rdfs:label "(signer\.payer|addr[A-Za-z0-9_]*)"' "$1" || true
}

# subjects FILE: the subjects of a Turtle overlay as the writers lay it out, the words that open a line at its first column, a named node or a blank node.
subjects() {
    grep -E '^[:_]' "$1" | cut -d' ' -f1 | sort -u
}

# every_rule PACKAGE: rewrite the manifest of the copy so that every rule is shown every example the manifest calls satisfying, whichever rule it was listed under: `cwt sign` runs all the rules on a
# bundle, and the manifest's own check judges an example by its rule alone. `cq-rdf rules check` resolves what an example spends and reads by reference from the producers the manifest names.
every_rule() {
    jq '([.rules[].examples.satisfying[]] | unique_by(.transaction)) as $all | .rules[].examples.satisfying = $all' "$1/rule-set.json" >"$1/rule-set.json.all"
    mv "$1/rule-set.json.all" "$1/rule-set.json"
}

# judged PACKAGE OUT: a copy of the package whose overlay is followed by its local overlay.
joined() {
    local package=$1 out=$2
    cp -r "$package" "$out"
    chmod -R u+w "$out"
    { cat "$package/$overlay"; echo; cat "$package/$local_overlay"; } >"$out/$overlay"
}

names=
for package in "$packages"/*/; do
    names="$names $(basename "$package")"
done
if [ -z "${names// /}" ]; then
    echo "FAIL no package in $packages" >&2
    exit 2
fi

for name in $names; do
    package=$packages/$name
    if [ ! -f "$package/$local_overlay" ]; then
        echo "FAIL $name: no local overlay for its examples ($local_overlay)" >&2
        failures=$((failures + 1))
        continue
    fi
    found=$(payer_lines "$package/$overlay")
    if [ -z "$found" ]; then
        echo "ok   $name: the overlay names no payer"
    else
        echo "FAIL $name: the overlay names a payer:" >&2
        echo "$found" >&2
        failures=$((failures + 1))
    fi
    subjects "$package/$overlay" >"$work/package.subjects"
    subjects "$package/$local_overlay" >"$work/local.subjects"
    shared=$(comm -12 "$work/package.subjects" "$work/local.subjects")
    if [ -s "$work/local.subjects" ] && [ -s "$work/package.subjects" ] && [ -z "$shared" ]; then
        echo "ok   $name: the local overlay adds only"
    else
        echo "FAIL $name: the local overlay and the overlay share subjects, or one is empty: $shared" >&2
        failures=$((failures + 1))
    fi
    keys=$(grep -o 'cardano:bytesHex "[0-9a-f]*"' "$package/$local_overlay" | sort -u | wc -l)
    if [ "$keys" -eq 1 ]; then
        echo "ok   $name: the local overlay declares one payment key"
    else
        echo "FAIL $name: the local overlay declares $keys payment keys" >&2
        failures=$((failures + 1))
    fi
    joined "$package" "$work/$name"
    status=0
    cq-rdf rules check "$work/$name" >"$work/$name.report" 2>&1 || status=$?
    if [ "$status" -eq 0 ]; then
        echo "ok   $name: every example behaves as the manifest says, with the local overlay joined"
    else
        echo "FAIL $name: the examples check ended $status with the local overlay joined" >&2
        cat "$work/$name.report" >&2
        failures=$((failures + 1))
    fi
    # Guard: a satisfying example of any rule passes every rule of the package, joined as the wallet joins them.
    satisfying=$(jq -r '[.rules[].examples.satisfying[].transaction] | unique[]' "$package/rule-set.json")
    if [ -z "$satisfying" ]; then
        echo "FAIL $name: the manifest lists no satisfying example" >&2
        failures=$((failures + 1))
    fi
    joined "$package" "$work/$name.all"
    every_rule "$work/$name.all"
    status=0
    cq-rdf rules check "$work/$name.all" >"$work/$name.all.report" 2>&1 || status=$?
    # Control: the same examples judged by the package without the local overlay are refused, each by some rule, so a pass above is a verdict and not an absence of rules.
    cp -r "$package" "$work/$name.all.unjoined"
    chmod -R u+w "$work/$name.all.unjoined"
    every_rule "$work/$name.all.unjoined"
    cq-rdf rules check "$work/$name.all.unjoined" >"$work/$name.all.unjoined.report" 2>&1 || true
    for example in $satisfying; do
        rules=$(jq -r '.rules | length' "$package/rule-set.json")
        passed=$(grep -c "^ok: [^ ]* $example: silent\$" "$work/$name.all.report" || true)
        if [ "$status" -eq 0 ] && [ "$passed" -eq "$rules" ]; then
            echo "ok   $name: $example passes every rule of the package"
        else
            echo "FAIL $name: $example, which the manifest calls satisfying, is not passed by all $rules rules (the check ended $status, $passed passed it)" >&2
            grep -F "$example" "$work/$name.all.report" >&2 || cat "$work/$name.all.report" >&2
            failures=$((failures + 1))
        fi
        if grep -q "^FAIL: [^ ]* $example: expected silent, observed fires\$" "$work/$name.all.unjoined.report"; then
            echo "ok   control $name: $example without the local overlay is refused"
        else
            echo "FAIL control $name: $example without the local overlay is refused by no rule" >&2
            failures=$((failures + 1))
        fi
    done
    # Control: the package as it is, without the join, fails its examples check.
    status=0
    cq-rdf rules check "$package" >"$work/$name.unjoined" 2>&1 || status=$?
    if [ "$status" -eq 1 ]; then
        echo "ok   control $name: without the local overlay the examples check fails"
    else
        echo "FAIL control $name: without the local overlay the examples check ended $status, wanted 1" >&2
        failures=$((failures + 1))
    fi
    # Control: a payer planted in the overlay is found by the check of the overlay.
    cat "$package/$overlay" >"$work/planted.ttl"
    { echo; cat "$package/$local_overlay"; } >>"$work/planted.ttl"
    if [ -n "$(payer_lines "$work/planted.ttl")" ]; then
        echo "ok   control $name: a payer planted in the overlay is found"
    else
        echo "FAIL control $name: a payer planted in the overlay was not found" >&2
        failures=$((failures + 1))
    fi
done

if [ "$failures" -ne 0 ]; then
    echo "$failures case(s) failed" >&2
    exit 1
fi
echo "$(echo "$names" | wc -w) packages judged"
