#!/usr/bin/env bash
# The rules rules/nothing-but-payments.shacl.ttl and rules/no-foreign-script-carried.shacl.ttl, run by cq-rdf over the devnet transactions of
# rules/fixtures/signer: each fixture is a transaction the step built (NAME.unaltered.ttl), the same transaction after a stranger output, a foreign output
# and a foreign script were added to it (NAME.altered.ttl), the overlay of its deployment as a rule set package carries it, which names no payer
# (NAME.overlay.ttl), and the signer's own overlay in the layout `cwt local-overlay` writes, which names the payer (NAME.local-overlay.ttl). The two are joined, the
# statements of the second after those of the first, as `cwt sign --local-overlay` joins them before the rules run. A step that pays a payee needs an input the command does not have yet; its fixture carries a NAME.held file naming the reason, and
# its transaction as built is expected to be reported, which is the refusing side (the held ones are flow payments that wait on PR 758, tracked in #762), and its altered body must report the added outputs as well (the outputs a report names are compared).
#
# Every package overlay must hold no payer (no entity labelled signer.payer or with an address), and every local overlay must add only: no subject of it is a subject
# of the overlay it is joined to.
#
# Every unaltered transaction must pass both rules (a held one must be reported) and every altered one must be reported by each rule. Controls: a folder whose only rule never fires (rules/fixtures/never-fires.shacl.ttl)
# reports nothing, and a folder with no rule is refused; the altered transaction passes when what it adds is named in the overlay; an overlay without the payer, its address, or any one of the four
# scripts is reported and not passed; the change is judged as a whole address (the same key on the other network, with a stake part, with a pointer, each in both
# directions); a malformed overlay ends the check; a fixture missing one of its
# three files, or a file with no fixture, ends the check; so does a folder with no fixture.
#
# Usage: check-signer-rules.sh RULES_DIR
set -euo pipefail

rules=${1:?usage: check-signer-rules.sh RULES_DIR}
fixtures=$rules/fixtures/signer
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# stems DIR SUFFIX: the names of the files DIR holds that end with .SUFFIX.ttl, sorted.
stems() {
    local dir=$1 suffix=$2 file
    for file in "$dir"/*."$suffix".ttl; do
        [ -e "$file" ] || continue
        basename "$file" ".$suffix.ttl"
    done | sort
}

# matched DIR: the fixture names of DIR, when its overlays, local overlays, unaltered and altered transactions name the same fixtures; otherwise the check ends with status 2.
matched() {
    local dir=$1 overlays locals unaltered altered
    overlays=$(stems "$dir" overlay)
    locals=$(stems "$dir" local-overlay)
    unaltered=$(stems "$dir" unaltered)
    altered=$(stems "$dir" altered)
    if [ -z "$overlays$locals$unaltered$altered" ]; then
        echo "FAIL no fixture under $dir" >&2
        exit 2
    fi
    if [ "$overlays" != "$locals" ] || [ "$overlays" != "$unaltered" ] || [ "$overlays" != "$altered" ]; then
        echo "FAIL the overlays, the local overlays, the unaltered and the altered transactions of $dir are not the same fixtures:" >&2
        diff <(echo "$overlays") <(echo "$locals") >&2 || true
        diff <(echo "$overlays") <(echo "$unaltered") >&2 || true
        diff <(echo "$overlays") <(echo "$altered") >&2 || true
        exit 2
    fi
    echo "$overlays"
}

# payer_lines FILE: the lines that label an entity as the payer, or with an address (the payer's whole address is written as a label).
payer_lines() {
    grep -E 'rdfs:label "(signer\.payer|addr[A-Za-z0-9_]*)"' "$1" || true
}

# subjects FILE: the subjects of a Turtle overlay as the writers lay it out, the words that open a line at its first column, a named node or a blank node.
subjects() {
    grep -E '^[:_]' "$1" | cut -d' ' -f1 | sort -u
}

# joined NAME: the overlay of the fixture the rules are given, the package overlay followed by the signer's local overlay, as `cwt sign --local-overlay` joins them.
# The package overlay must hold no payer and the local overlay must add only; a fixture that breaks either ends the check.
joined() {
    local name=$1 dir=${2:-$fixtures} out package local_overlay
    out=$(mktemp --suffix=.ttl "$work/joined.XXXXXX")
    package=$dir/$name.overlay.ttl
    local_overlay=$dir/$name.local-overlay.ttl
    if [ -n "$(payer_lines "$package")" ]; then
        echo "FAIL the overlay of the fixture $name names a payer" >&2
        exit 2
    fi
    if [ -n "$(comm -12 <(subjects "$package") <(subjects "$local_overlay"))" ]; then
        echo "FAIL the local overlay of the fixture $name has a subject the overlay has" >&2
        exit 2
    fi
    { cat "$package"; echo; cat "$local_overlay"; } >"$out"
    echo "$out"
}

# run_case SHAPES_DIR OVERLAY GRAPH [APPENDED]: the exit of cq-rdf shacl, its report in $work/report. An overlay cq-rdf does not convert, or converts to
# nothing, and a graph that cannot be read end the whole check with status 2. APPENDED, when given, is Turtle added to the graph.
run_case() {
    local shapes=$1 overlay=$2 graph=$3 appended=${4:-/dev/null}
    if ! cq-rdf overlay --in "$overlay" >"$work/overlay.ttl" || [ ! -s "$work/overlay.ttl" ]; then
        echo "FAIL the overlay $overlay was not converted" >&2
        exit 2
    fi
    if ! cat "$graph" "$appended" "$work/overlay.ttl" >"$work/graph.ttl"; then
        echo "FAIL the graph $graph was not read" >&2
        exit 2
    fi
    local status=0
    cq-rdf shacl --shapes "$shapes" <"$work/graph.ttl" >"$work/report" 2>&1 || status=$?
    return "$status"
}

# expect LABEL passes|reports SHAPES_DIR OVERLAY GRAPH [APPENDED]
expect() {
    local label=$1 want=$2 status=0
    shift 2
    run_case "$@" || status=$?
    case $want in
    passes)
        if [ "$status" -eq 0 ]; then echo "ok   $label: passes"; return; fi
        ;;
    reports)
        if [ "$status" -eq 1 ] && grep -Eq 'sh:conforms +false' "$work/report"; then echo "ok   $label: violation reported"; return; fi
        ;;
    esac
    echo "FAIL $label: wanted it to be '$want', cq-rdf shacl ended $status" >&2
    cat "$work/report" >&2
    failures=$((failures + 1))
}

# widen NAME OVERLAY: the overlay with every payment credential the altered transaction adds named as a script of the
# deployment. The altered transaction must then pass: the reports come from what was added, and from nothing else in the transaction.
widen() {
    local name=$1 overlay=$2 label=${3:-ckeri.application} part kind hex n=0 out="$work/$name.widened${3:+.$3}.ttl"
    cat "$overlay" >"$out"
    for part in unaltered altered; do
        grep -o "urn:cardano:id:Payment[A-Za-z]*:[0-9a-f]*" "$fixtures/$name.$part.ttl" | sort -u >"$work/$part.credentials"
    done
    comm -13 "$work/unaltered.credentials" "$work/altered.credentials" >"$work/added.credentials"
    if [ ! -s "$work/added.credentials" ]; then
        echo "FAIL the altered $name adds no payment credential" >&2
        exit 2
    fi
    while IFS=: read -r _ _ _ kind hex; do
        n=$((n + 1))
        # every credential the transaction adds is named as a script of the deployment, whatever its kind
        printf '\n:added_%s a cardano:Entity ;\n  rdfs:label "%s" ;\n  cardano:hasIdentifier _:added_%s .\n\n_:added_%s a cardano:Identifier ;\n  cardano:leafType "%s" ;\n  cardano:bytesHex "%s" .\n' "$n" "$label" "$n" "$n" "$kind" "$hex" >>"$out"
    done <"$work/added.credentials"
}

# without OVERLAY OUT LABEL...: the overlay without the entities of those labels and their identifiers (named as the command names them), for the control of a missing input.
without() {
    local overlay=$1 out=$2
    shift 2
    awk -v RS= -v ORS="\n\n" -v drop="$*" '
        BEGIN { n = split(drop, labels, " "); for (i = 1; i <= n; i++) { node = labels[i]; gsub(/[.-]/, "_", node); gone[":" node] = 1; gone["_:" node] = 1 } }
        { split($0, words, " "); if (!(words[1] in gone)) print }
    ' "$overlay" >"$out"
}

# output_indexes: the indexes of the outputs the last report in $work/report names as offending (sh:value of a result), sorted.
output_indexes() {
    grep -o 'sh:value  *<urn:cardano:utxo:[0-9a-f]*:[0-9]*>' "$work/report" | sed 's/.*://; s/>$//' | sort -n -u
}

# held_reports SHAPES OVERLAY GRAPH OUT: the payment rule over a graph, ending in OUT the indexes of the outputs it reports; it must report at least one.
held_reports() {
    local status=0
    run_case "$1" "$2" "$3" || status=$?
    if [ "$status" -ne 1 ]; then
        echo "FAIL a held transaction ($3) was not reported: cq-rdf shacl ended $status" >&2
        failures=$((failures + 1))
    fi
    output_indexes >"$4"
    if [ ! -s "$4" ]; then
        echo "FAIL the report on $3 names no offending output" >&2
        failures=$((failures + 1))
    fi
}

# held_discriminates LABEL AS_BUILT ALTERED: a held transaction is reported as built (it pays a payee the signer cannot name), so the report on the altered
# body must name outputs the report as built does not, and keep the ones it does.
held_discriminates() {
    local label=$1 built=$2 altered=$3
    if [ -s "$built" ] && [ -s "$altered" ] && [ -z "$(comm -23 "$built" "$altered")" ] && [ -n "$(comm -13 "$built" "$altered")" ]; then
        echo "ok   $label: the altered body reports outputs the transaction as built does not: $(comm -13 "$built" "$altered" | tr '\n' ' ')"
    else
        echo "FAIL $label: the report on the altered body does not add to the report as built (as built: $(tr '\n' ' ' <"$built"); altered: $(tr '\n' ' ' <"$altered"))" >&2
        failures=$((failures + 1))
    fi
}

names=$(matched "$fixtures")

# One folder per rule, so that each rule is judged alone.
for rule in nothing-but-payments no-foreign-script-carried; do
    mkdir "$work/$rule"
    cp "$rules/$rule.shacl.ttl" "$work/$rule/"
done
mkdir "$work/no-rules"
cp "$rules/fixtures/never-fires.shacl.ttl" "$work/no-rules/"
mkdir "$work/empty-folder"

for name in $names; do
    overlay=$(joined "$name")
    for rule in nothing-but-payments no-foreign-script-carried; do
        if [ -e "$fixtures/$name.held" ] && [ "$rule" = nothing-but-payments ]; then
            continue
        fi
        expect "$name, $rule, as built" passes "$work/$rule" "$overlay" "$fixtures/$name.unaltered.ttl"
        expect "$name, $rule, altered" reports "$work/$rule" "$overlay" "$fixtures/$name.altered.ttl"
    done
    expect "$name, no rule, altered (control)" passes "$work/no-rules" "$overlay" "$fixtures/$name.altered.ttl"
    if [ ! -e "$fixtures/$name.held" ]; then
        widen "$name" "$overlay"
        for rule in nothing-but-payments no-foreign-script-carried; do
            expect "$name, $rule, altered, the additions named in the overlay (control)" passes "$work/$rule" "$work/$name.widened.ttl" "$fixtures/$name.altered.ttl"
        done
    else
        # A held transaction pays a payee the signer cannot name, so the payment rule reports it as built. What the alteration adds is judged by the outputs the
        # report names: the altered body reports the same output and the added ones, and with the added ones named in the overlay it reports the same output as built again.
        label="$name (held: $(head -1 "$fixtures/$name.held")), nothing-but-payments"
        held_reports "$work/nothing-but-payments" "$overlay" "$fixtures/$name.unaltered.ttl" "$work/$name.built.outputs"
        held_reports "$work/nothing-but-payments" "$overlay" "$fixtures/$name.altered.ttl" "$work/$name.altered.outputs"
        held_discriminates "$label, altered against as built" "$work/$name.built.outputs" "$work/$name.altered.outputs"
        widen "$name" "$overlay"
        held_reports "$work/nothing-but-payments" "$work/$name.widened.ttl" "$fixtures/$name.altered.ttl" "$work/$name.widened.outputs"
        if cmp -s "$work/$name.built.outputs" "$work/$name.widened.outputs"; then
            echo "ok   $label, the additions named in the overlay (control): the report is the one as built"
        else
            echo "FAIL $label, the additions named in the overlay: the report is not the one as built ($(tr '\n' ' ' <"$work/$name.widened.outputs"))" >&2
            failures=$((failures + 1))
        fi
        # the discriminator itself: a report that adds nothing to itself is refused
        if [ "$(held_discriminates "control" "$work/$name.built.outputs" "$work/$name.built.outputs" 2>&1 | grep -c '^FAIL')" -eq 1 ]; then
            echo "ok   $label: a report that adds nothing to the one as built is refused (control)"
        else
            echo "FAIL $label: the comparison accepted a report that adds nothing" >&2
            failures=$((failures + 1))
        fi
    fi
done

# The controls of a missing input, on the first fixture that is not held: a rule that lacks an input reports it.
first=
for name in $names; do
    if [ ! -e "$fixtures/$name.held" ]; then first=$name; break; fi
done
if [ -z "$first" ]; then
    echo "FAIL every fixture is held" >&2
    exit 2
fi
overlay=$(joined "$first")
as_built=$fixtures/$first.unaltered.ttl
# The overlay without one of its inputs, each input in turn: every rule that reads it reports the transaction as built, so that no label is optional.
without "$overlay" "$work/no-payer.ttl" signer.payer signer.payer-address
without "$overlay" "$work/no-payer-address.ttl" signer.payer-address
for label in ckeri.application ckeri.state-program ckeri.checkpoint ckeri.freshness-attestation-policy; do
    without "$overlay" "$work/no-$label.ttl" "$label"
done
for lost in no-payer no-payer-address no-ckeri.application no-ckeri.state-program no-ckeri.checkpoint no-ckeri.freshness-attestation-policy; do
    if cmp -s "$overlay" "$work/$lost.ttl"; then
        echo "FAIL the overlay of $first lost no entity in the control $lost" >&2
        exit 2
    fi
done
expect "$first, nothing-but-payments, no payer in the overlay, as built (control)" reports "$work/nothing-but-payments" "$work/no-payer.ttl" "$as_built"
for label in ckeri.application ckeri.state-program ckeri.checkpoint ckeri.freshness-attestation-policy; do
    for rule in nothing-but-payments no-foreign-script-carried; do
        expect "$first, $rule, no $label in the overlay, as built (control)" reports "$work/$rule" "$work/no-$label.ttl" "$as_built"
    done
done
# The controls of each guard of the rule on carried scripts: the altered transaction with the witness only, with the reference script only, and with neither (the
# predicate is renamed, so that the rule cannot read it).
rename() {
    local from=$1 to=$2 file=$3 out=$4
    sed "s/cardano:$from /cardano:$to /" "$file" >"$out"
    if cmp -s "$file" "$out"; then
        echo "FAIL the derivation of $out from $file changed nothing" >&2
        exit 2
    fi
}
altered=$fixtures/$first.altered.ttl
# Every script the deployment publishes beyond the four of the release is a policy that may run, not a credential that may receive an output: the rule on carried
# scripts passes the altered transaction when what it adds is named under that label, and the payment rule still reports it (as when it is named under none).
for label in ckeri.booking-attestation-policy ckeri.hash-proof-policy ckeri.chunk-certificate-policy ckeri.fact-policy ckeri.change-policy ckeri.claim-policy; do
    widen "$first" "$overlay" "$label"
    expect "$first, no-foreign-script-carried, altered, the additions named as $label (control)" passes "$work/no-foreign-script-carried" "$work/$first.widened.$label.ttl" "$altered"
    expect "$first, nothing-but-payments, altered, the additions named as $label, a policy and not a destination (control)" reports "$work/nothing-but-payments" "$work/$first.widened.$label.ttl" "$altered"
done
rename hasReferenceScript hasReferenceScriptHidden "$altered" "$work/witness-only.ttl"
rename hasScriptWitness hasScriptWitnessHidden "$altered" "$work/reference-only.ttl"
rename hasScriptWitness hasScriptWitnessHidden "$work/witness-only.ttl" "$work/neither.ttl"
expect "$first, no-foreign-script-carried, a foreign script in the witness set only (control)" reports "$work/no-foreign-script-carried" "$overlay" "$work/witness-only.ttl"
expect "$first, no-foreign-script-carried, a foreign reference script only (control)" reports "$work/no-foreign-script-carried" "$overlay" "$work/reference-only.ttl"
expect "$first, no-foreign-script-carried, neither carried (control)" passes "$work/no-foreign-script-carried" "$overlay" "$work/neither.ttl"

# The control of a transaction with no output: the rules have nothing to judge in it but the overlay, and report an overlay that lacks its input.
printf '<urn:cardano:tx:00> a cardano:Transaction .\n' >"$work/empty-transaction.ttl"
printf '@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .\n' >"$work/prefix.ttl"
cat "$work/prefix.ttl" "$work/empty-transaction.ttl" >"$work/empty.ttl"
expect "no output, nothing-but-payments, the overlay in full" passes "$work/nothing-but-payments" "$overlay" "$work/empty.ttl"
expect "no output, nothing-but-payments, no payer in the overlay (control)" reports "$work/nothing-but-payments" "$work/no-payer.ttl" "$work/empty.ttl"
expect "no output, no-foreign-script-carried, the overlay in full" passes "$work/no-foreign-script-carried" "$overlay" "$work/empty.ttl"

# The control of the checker: it refuses a folder that holds no rule, so that a wrong folder is never read as a pass.
status=0
run_case "$work/empty-folder" "$overlay" "$work/empty.ttl" || status=$?
if [ "$status" -eq 2 ] && grep -qF 'no *.shacl.ttl file' "$work/report"; then
    echo "ok   control: a folder with no rule is refused"
else
    echo "FAIL control: a folder with no rule ended with $status" >&2
    cat "$work/report" >&2
    failures=$((failures + 1))
fi


# The controls of the change address. The change returns to the payer's own address, judged as the whole address text: the transaction as built has its change at
# the payer's address; the controls are that transaction with the text of the change address replaced by the same payment key at another address, and the overlay
# naming that other address in turn.
#   other network    the same key as an enterprise address of the main network
#   a stake part     the same key with a stake credential (a base address of the test network); the graph gets the stake credential too
#   a pointer        the same key with a pointer stake reference (a pointer address of the test network); the graph has the same shape as for no stake reference
# The three texts are for the payment key f92331d8...fc0d6 of the first fixture and were written by encoding the ledger's address bytes (the header byte, the key,
# the stake key 9493315c...2c8e or the pointer 1, 0, 0) as bech32, with an encoder that reproduces the text of the change address of that fixture and the two
# other addresses of a key and of a key with a stake key that the command-line tests name. The check ends when the first fixture is not that key.
payer=$(awk '/rdfs:label "signer.payer"/ { found = 1 } found && /bytesHex/ { gsub(/[";]/, "", $2); print $2; exit }' "$overlay")
if [ "$payer" != f92331d882d35e05978c558352a66c61f476838e1e2fd1c4ae7fc0d6 ]; then
    echo "FAIL the payer of $first is not the key the address controls are written for: $payer" >&2
    exit 2
fi
own=addr_test1vrujxvwcstf4upvh332cx54xd3slga5r3c0zl5wy4elup4s36t0ct
other_network=addr1v8ujxvwcstf4upvh332cx54xd3slga5r3c0zl5wy4elup4s2jlnhw
with_stake=addr_test1qrujxvwcstf4upvh332cx54xd3slga5r3c0zl5wy4elup455jvc4ekfwkhvvgvzwv7m7z6hrd4sax3gzd9r90qg69j8qdmjky9
pointer=addr_test1grujxvwcstf4upvh332cx54xd3slga5r3c0zl5wy4elup4spqqqqu05t9m
stake=9493315cd92eb5d8c4304e67b7e16ae36d61d34502694657811a2c8e
if ! grep -q "^_:${payer}Addr a cardano:Address" "$as_built" || ! grep -q "cardano:bech32 \"$own\"" "$as_built"; then
    echo "FAIL the change address of $first is not the node _:${payer}Addr with the text $own the controls derive from" >&2
    exit 2
fi
# change_at TEXT OUT: the transaction as built with the text of the change address replaced.
change_at() {
    sed "s|cardano:bech32 \"$own\"|cardano:bech32 \"$1\"|" "$as_built" >"$2"
    if cmp -s "$as_built" "$2"; then
        echo "FAIL the derivation of $2 from $first changed nothing" >&2
        exit 2
    fi
}
# names_payer_address TEXT OUT: the overlay with the address the payer is named by replaced.
names_payer_address() {
    sed "s|rdfs:label \"$own\"|rdfs:label \"$1\"|" "$overlay" >"$2"
    if cmp -s "$overlay" "$2"; then
        echo "FAIL the derivation of $2 from the overlay of $first changed nothing" >&2
        exit 2
    fi
}
change_at "$other_network" "$work/change-other-network.ttl"
change_at "$with_stake" "$work/change-with-stake.ttl"
printf '\n_:%sAddr cardano:hasStakeCredential _:derived_stake .\n_:derived_stake a cardano:StakeCredential ;\n  cardano:hasIdentifier <urn:cardano:id:StakeKey:%s> .\n' "$payer" "$stake" >"$work/stake-edge.ttl"
cat "$work/change-with-stake.ttl" "$work/stake-edge.ttl" >"$work/change-with-stake-edge.ttl"
change_at "$pointer" "$work/change-pointer.ttl"
names_payer_address "$with_stake" "$work/names-with-stake.ttl"
names_payer_address "$pointer" "$work/names-pointer.ttl"
expect "$first, nothing-but-payments, the change at the payer's key on the main network (control)" reports "$work/nothing-but-payments" "$overlay" "$work/change-other-network.ttl"
expect "$first, nothing-but-payments, the change with a stake credential the payer does not have (control)" reports "$work/nothing-but-payments" "$overlay" "$work/change-with-stake-edge.ttl"
expect "$first, nothing-but-payments, the change with a pointer stake reference the payer does not have (control)" reports "$work/nothing-but-payments" "$overlay" "$work/change-pointer.ttl"
expect "$first, nothing-but-payments, the change at the payer's own base address" passes "$work/nothing-but-payments" "$work/names-with-stake.ttl" "$work/change-with-stake-edge.ttl"
expect "$first, nothing-but-payments, the change at the payer's own pointer address" passes "$work/nothing-but-payments" "$work/names-pointer.ttl" "$work/change-pointer.ttl"
expect "$first, nothing-but-payments, the change without the stake credential the payer has (control)" reports "$work/nothing-but-payments" "$work/names-with-stake.ttl" "$as_built"
expect "$first, nothing-but-payments, the change without the pointer the payer has (control)" reports "$work/nothing-but-payments" "$work/names-pointer.ttl" "$as_built"
expect "$first, nothing-but-payments, the overlay names the key but not its address (control)" reports "$work/nothing-but-payments" "$work/no-payer-address.ttl" "$work/empty.ttl"
# The control of the conversion: an overlay that is not Turtle ends the check for that reason, and is not counted as a passing case.
printf 'this is not turtle {\n' >"$work/malformed.overlay.ttl"
status=0
(run_case "$work/nothing-but-payments" "$work/malformed.overlay.ttl" "$fixtures/$first.altered.ttl") >"$work/refused" 2>&1 || status=$?
if [ "$status" -eq 2 ] && grep -q 'was not converted' "$work/refused"; then
    echo "ok   control: a malformed overlay ends the check"
else
    echo "FAIL control: a malformed overlay ended with $status" >&2
    cat "$work/refused" >&2
    failures=$((failures + 1))
fi

# The controls of the join: a package overlay that names a payer, and a local overlay that restates a subject of the package overlay, each end the check.
for plant in payer restated; do
    mkdir "$work/plant-$plant"
    cp "$fixtures/$first.overlay.ttl" "$fixtures/$first.local-overlay.ttl" "$work/plant-$plant/"
    chmod u+w "$work/plant-$plant"/*
    case $plant in
    payer) { echo; cat "$fixtures/$first.local-overlay.ttl"; } >>"$work/plant-$plant/$first.overlay.ttl" ;;
    restated) printf '\n:ckeri_application a cardano:Entity .\n' >>"$work/plant-$plant/$first.local-overlay.ttl" ;;
    esac
    status=0
    (joined "$first" "$work/plant-$plant") >/dev/null 2>"$work/refused" || status=$?
    if [ "$status" -eq 2 ] && grep -q 'names a payer\|has a subject the overlay has' "$work/refused"; then
        echo "ok   control: $plant, the join ends the check"
    else
        echo "FAIL control: $plant, the join ended with $status" >&2
        failures=$((failures + 1))
    fi
done

# The control of the fixture set: a fixture that lost its overlay, one that lost its altered transaction and one that is not complete end the check.
for lost in overlay local-overlay altered unaltered; do
    mkdir "$work/lost-$lost"
    cp "$fixtures"/*.ttl "$work/lost-$lost/"
    rm "$work/lost-$lost/$first.$lost.ttl"
    status=0
    (matched "$work/lost-$lost") >/dev/null 2>"$work/refused" || status=$?
    if [ "$status" -eq 2 ] && grep -q 'are not the same fixtures' "$work/refused"; then
        echo "ok   control: a fixture without its $lost ends the check"
    else
        echo "FAIL control: a fixture without its $lost ended with $status" >&2
        failures=$((failures + 1))
    fi
done
mkdir "$work/empty"
status=0
(matched "$work/empty") >/dev/null 2>&1 || status=$?
if [ "$status" -eq 2 ]; then
    echo "ok   control: a folder with no fixture ends the check"
else
    echo "FAIL control: a folder with no fixture ended with $status" >&2
    failures=$((failures + 1))
fi

if [ "$failures" -ne 0 ]; then
    echo "$failures case(s) failed" >&2
    exit 1
fi
echo "$(echo "$names" | wc -l) fixtures judged"
