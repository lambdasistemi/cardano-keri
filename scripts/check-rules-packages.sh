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
# `cq-rdf rules check` judges an example without the inputs no producer made: a satisfying example can then stay silent, and a violating one be reported for another reason. So every package
# must also have every output an example spends, reads by reference or puts up as collateral, index included, made by one of the producers its own manifest entry lists, unless the example is named in
# `left_unresolved`. Controls: a spent input whose producer is swapped for another is found, and so are a record read and a collateral whose producer is dropped.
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
# A rule that only warns is not shown the examples it warns of: see warned_too.
every_rule() {
    local warned
    warned=$(warned_too "$1" | jq -R . | jq -s .)
    jq --argjson warned "$warned" --arg warnings "$warnings_rule" \
        '([.rules[].examples.satisfying[]] | unique_by(.transaction)) as $all
         | .rules |= map(.file as $file | .examples.satisfying = [$all[] | select($file != $warnings or (.transaction as $t | $warned | index($t) | not))])' \
        "$1/rule-set.json" >"$1/rule-set.json.all"
    mv "$1/rule-set.json.all" "$1/rule-set.json"
}

# The rule whose every finding is a warning: the wallet shows it and signs. An example another rule accepts may be warned of, when the same transaction, byte for byte, is among the examples the
# manifest says this rule reports.
warnings_rule=rules/fee-and-collateral-warnings.shacl.ttl
# warned_too PACKAGE: the examples another rule calls satisfying that the warnings are known to report.
warned_too() {
    local package=$1 example reported
    jq -r --arg warnings "$warnings_rule" '[.rules[] | select(.file != $warnings) | .examples.satisfying[].transaction] | unique[]' "$package/rule-set.json" | while read -r example; do
        jq -r --arg warnings "$warnings_rule" '.rules[] | select(.file == $warnings) | .examples.violating[].transaction' "$package/rule-set.json" | while read -r reported; do
            if cmp -s "$package/$example" "$package/$reported"; then echo "$example"; fi
        done
    done
}

# The examples that leave an input unresolved on purpose, by their path in the package, separated by spaces. None does.
left_unresolved=""

# graph FILE: the path of the graph of a committed example or producer, as `cq-rdf body` writes it.
graph() {
    local out
    out=$work/graph.$(sha256sum "$1" | cut -d' ' -f1).ttl
    if [ ! -s "$out" ]; then
        tr -d '\n' <"$1" | basenc --base16 -d >"$work/graph.cbor"
        cq-rdf body "$work/graph.cbor" >"$out" 2>/dev/null
    fi
    echo "$out"
}

# needed GRAPH: the outputs a transaction spends, reads by reference or puts up as collateral, as hash#index. Fails when there is none, or when the inputs it lists and the inputs it declares differ in number.
needed() {
    local nodes node
    nodes=$(grep -oE '^_:[0-9a-f]+_(input|refInput|collateral)[0-9]+ a cardano:Input' "$1" | cut -d' ' -f1) || return 1
    [ "$(echo "$nodes" | wc -l)" -eq "$(grep -cE 'cardano:has(Reference|Collateral)?Input _:' "$1")" ] || return 1
    for node in $nodes; do
        grep -A2 "^$node a cardano:Input" "$1" | grep -oE 'cardano:txOutRef "[0-9a-f]{64}#[0-9]+"' | grep -oE '[0-9a-f]{64}#[0-9]+' || return 1
    done
}

# made GRAPH: the outputs a producer makes, as hash#index.
made() {
    grep -oE '^<urn:cardano:utxo:[0-9a-f]{64}:[0-9]+> a cardano:Output' "$1" | grep -oE '[0-9a-f]{64}:[0-9]+' | tr ':' '#'
}

# unresolved PACKAGE MANIFEST: one line for each entry of the manifest whose example spends, reads or puts up as collateral an output that no producer of that entry made, or whose inputs cannot be read.
unresolved() {
    local package=$1 manifest=$2 transaction producers producer missing
    jq -r '[.rules[].examples | (.satisfying[], .violating[])] | unique_by([.transaction, .producers]) | .[] | "\(.transaction) \((.producers // []) | join(" "))"' "$manifest" >"$work/entries"
    [ -s "$work/entries" ] || echo "the manifest lists no example"
    while read -r transaction producers; do
        if ! needed "$(graph "$package/$transaction")" >"$work/needed"; then
            echo "$transaction: its inputs cannot be read"
            continue
        fi
        : >"$work/made"
        for producer in $producers; do
            made "$(graph "$package/$producer")" >>"$work/made" || true
        done
        missing=$(comm -23 <(sort -u "$work/needed") <(sort -u "$work/made") | tr '\n' ' ')
        [ -z "$missing" ] || echo "$transaction: no producer of its entry made $missing"
    done <"$work/entries"
}

# control_unresolved NAME PACKAGE EXAMPLE FILTER WHAT: the entry of EXAMPLE, its producers changed by the jq FILTER, is reported as unresolved.
control_unresolved() {
    local name=$1 package=$2 example=$3 filter=$4 what=$5
    jq --arg t "$example" \
        "{rules: [{examples: {satisfying: [[.rules[].examples | (.satisfying[], .violating[])] | map(select(.transaction == \$t)) | .[0] | .producers |= $filter], violating: []}}]}" \
        "$package/rule-set.json" >"$work/control.json"
    if unresolved "$package" "$work/control.json" | grep -q "^$example: no producer"; then
        echo "ok   control $name: $what is found"
    else
        echo "FAIL control $name: $what was not found" >&2
        failures=$((failures + 1))
    fi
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
    # Guard: every input of every example is made by a producer of its entry, or the example is named as leaving one unresolved.
    unresolved "$package" "$package/rule-set.json" >"$work/$name.unresolved"
    unexpected=
    while read -r line; do
        [[ " $left_unresolved " == *" ${line%%:*} "* ]] || unexpected+="$line"$'\n'
    done <"$work/$name.unresolved"
    for example in $left_unresolved; do
        grep -q "^$example: no producer" "$work/$name.unresolved" || unexpected+="$example: named as unresolved, and resolved"$'\n'
    done
    if [ -z "$unexpected" ]; then
        echo "ok   $name: the producers of each entry made every input its example spends or reads"
    else
        echo "FAIL $name: inputs that are not resolved:" >&2
        printf '%s' "$unexpected" >&2
        failures=$((failures + 1))
    fi
    control_unresolved "$name" "$package" examples/nothing-but-payments/sweep-to-the-payer.hex '["examples/producer-application.hex"]' "a spent input whose producer was swapped"
    control_unresolved "$name" "$package" examples/nothing-but-payments/repayment-return-beside-another-registrys-configuration.hex \
        '(. - ["examples/producer-configuration-of-another-registry.hex"])' "a record read whose producer was dropped"
    control_unresolved "$name" "$package" examples/nothing-outside-the-outputs/conviction-with-its-two-empty-withdrawals.hex \
        '(. - ["examples/producer.hex"])' "a collateral whose producer was dropped"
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
    warned=$(warned_too "$package")
    # Guard: exactly one such example is expected, so that a rule that refuses never hides behind a warning.
    if [ "$warned" != examples/nothing-outside-the-outputs/collateral-with-no-return.hex ]; then
        echo "FAIL $name: the satisfying examples that are warned of are '$warned'" >&2
        failures=$((failures + 1))
    fi
    for example in $satisfying; do
        rules=$(jq -r '.rules | length' "$package/rule-set.json")
        if [ "$example" = "$warned" ]; then rules=$((rules - 1)); fi
        passed=$(grep -c "^ok: [^ ]* $example: silent\$" "$work/$name.all.report" || true)
        if [ "$status" -eq 0 ] && [ "$passed" -eq "$rules" ]; then
            echo "ok   $name: $example passes every rule of the package$([ "$example" != "$warned" ] || echo " that refuses, and is warned of")"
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
