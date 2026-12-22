#!/usr/bin/env bash
# The rules rules/nothing-but-payments.shacl.ttl and rules/no-foreign-script-carried.shacl.ttl, run by cq-rdf over the devnet transactions of
# rules/fixtures/signer: each fixture is a transaction the step built (NAME.unaltered.ttl), the same transaction after a stranger output, a foreign output
# and a foreign script were added to it (NAME.altered.ttl), the overlay of its deployment as a rule set package carries it, which names no payer
# (NAME.overlay.ttl), and the signer's own overlay in the layout `cwt local-overlay` writes, which names the payer (NAME.local-overlay.ttl). The two are joined, the
# statements of the second after those of the first, as `cwt sign --local-overlay` joins them before the rules run. The payment rule reads the repayment datum the builders write (issue 762). A fixture with a file NAME.reported is reported on purpose, for the outputs it lists after "outputs:" and for none other, and the second line says why: the conviction for its commitment deposit refund (the co-signer case, held by the operator), the sweep for the change of the end-to-end harness funding wallet, which is not the recipient who is its payer.
#
# Every package overlay must hold no payer (no entity labelled signer.payer or with an address), and every local overlay must add only: no subject of it is a subject
# of the overlay it is joined to.
#
# Every unaltered transaction must pass both rules and every altered one must be reported by each rule. Controls: a folder whose only rule never fires (rules/fixtures/never-fires.shacl.ttl)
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
    local name=$1 overlay=$2 label=${3:-ckeri.application} part kind hex n=0 out
    out="$work/$name.widened${3:+.$3}.ttl"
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
    { grep -o 'sh:value  *<urn:cardano:utxo:[0-9a-f]*:[0-9]*>' "$work/report" | sed 's/.*://; s/>$//' || true; } | sort -n -u
}

# expected_outputs FILE: the indexes the first line of a NAME.reported file lists after "outputs:", sorted.
expected_outputs() {
    sed -n '1s/^outputs: *//p' "$1" | tr ' ,' '\n\n' | grep . | sort -n -u
}

# expect_outputs LABEL exactly|more SHAPES OVERLAY GRAPH WANTED: the payment rule reports GRAPH, and the outputs its report names are exactly the WANTED indexes (a file of them), or those and
# more (the added ones). A transaction as built that is reported on purpose is judged by the outputs it is reported for, so that a rule that reports every payment cannot pass.
expect_outputs() {
    local label=$1 how=$2 status=0 got
    shift 2
    local wanted=$4
    run_case "$1" "$2" "$3" || status=$?
    got=$work/outputs.got
    output_indexes >"$got"
    if [ "$status" -ne 1 ] || [ ! -s "$got" ] || [ ! -s "$wanted" ]; then
        echo "FAIL $label: wanted a report naming outputs, cq-rdf shacl ended $status naming '$(tr '\n' ' ' <"$got")'" >&2
        failures=$((failures + 1))
        return
    fi
    case $how in
    exactly) if cmp -s "$got" "$wanted"; then echo "ok   $label: reported for the outputs $(tr '\n' ' ' <"$got")"; return; fi ;;
    more) if [ -z "$(comm -23 "$wanted" "$got")" ] && [ -n "$(comm -13 "$wanted" "$got")" ]; then echo "ok   $label: reported for $(tr '\n' ' ' <"$got"), the added outputs and the ones as built"; return; fi ;;
    esac
    echo "FAIL $label: wanted the report to name the outputs '$(tr '\n' ' ' <"$wanted")' ($how), it names '$(tr '\n' ' ' <"$got")'" >&2
    failures=$((failures + 1))
}



# The messages of the payment rule by kind, and the pairs (output, kind) a report holds: a control is matched to the output it reports and to the message of that output, so that the message of one result cannot stand for another's.
kind_of() {
    case $1 in
    *"$m_no_datum"*) echo nodatum ;;
    *"$m_other_datum"*) echo otherdatum ;;
    *"$m_wrong_input"*) echo wronginput ;;
    *"$m_not_repayment"*) echo notrepayment ;;
    *"$m_missing"*) echo missing ;;
    *"$m_return_refund"*) echo returnrefund ;;
    *"$m_refund_unread"*) echo refundunread ;;
    *"$m_refund_missing"*) echo refundmissing ;;
    *"$m_owed"*) echo owed ;;
    *"$m_token_or_stake"*) echo tokenstake ;;
    *) echo unknown ;;
    esac
}
report_pairs() {
    local tx
    tx=$(grep -o '^<urn:cardano:tx:[0-9a-f]*> a cardano:Transaction' "$work/graph.ttl" | head -1 | sed 's/^<urn:cardano:tx://; s/>.*//')
    # each result is read alone (a result with no output does not borrow the output of the next), and is a pair only when its focus and its output are in the transaction of the graph
    { perl -e '
        my $tx = shift @ARGV; local $/; my $report = <STDIN>;
        for my $result (split /sh:result \[/, $report) {
            next unless $result =~ /sh:resultMessage/;
            my ($message) = $result =~ /sh:resultMessage "((?:[^"\\]|\\.)*)" ;/;
            my ($focus) = $result =~ /sh:focusNode <urn:cardano:tx:([0-9a-f]+)>/;
            my ($valueTx, $valueIndex) = $result =~ /sh:value <urn:cardano:utxo:([0-9a-f]+):(\d+)>/;
            my $at = (defined $valueIndex && defined $focus && $tx ne "" && $focus eq $tx && $valueTx eq $tx) ? $valueIndex : (!defined $valueIndex && defined $focus && $tx ne "" && $focus eq $tx) ? "tx" : "unpaired(" . ($focus // "-") . "," . ($valueTx // "-") . ":" . ($valueIndex // "-") . ")";
            print "$at\t$message\n";
        }' "$tx" <"$work/report" || true; } | while IFS=$'\t' read -r index message; do
        printf '%s=%s\n' "$index" "$(kind_of "$message")"
    done | sort -u
}
# expect_pairs LABEL GRAPH OVERLAY "OUTPUT=KIND ...": the payment rule reports GRAPH for exactly those pairs
expect_pairs() {
    local label=$1 graph=$2 overlay=$3 spec=$4 status=0 got want
    run_case "$work/nothing-but-payments" "$overlay" "$graph" || status=$?
    got=$(report_pairs | tr '\n' ' ')
    want=$(printf '%s\n' $spec | sort -u | tr '\n' ' ')
    if [ "$status" -eq 1 ] && [ "$got" = "$want" ]; then
        echo "ok   $label: reported, each result with its own output and message: $got"
        return
    fi
    echo "FAIL $label: wanted the results '$want', cq-rdf shacl ended $status with '$got'" >&2
    failures=$((failures + 1))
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
    reported=$fixtures/$name.reported
    if [ -e "$reported" ]; then
        # A transaction the payment rule reports on purpose: the outputs it is reported for are those the file lists, as built, with the additions named in the overlay, and with the additions.
        expected_outputs "$reported" >"$work/$name.expected"
        label="$name (reported on purpose: $(sed -n 2p "$reported" | cut -c1-70)...)"
        expect_outputs "$label, nothing-but-payments, as built" exactly "$work/nothing-but-payments" "$overlay" "$fixtures/$name.unaltered.ttl" "$work/$name.expected"
        expect_outputs "$name, nothing-but-payments, altered" more "$work/nothing-but-payments" "$overlay" "$fixtures/$name.altered.ttl" "$work/$name.expected"
        expect "$name, no-foreign-script-carried, as built" passes "$work/no-foreign-script-carried" "$overlay" "$fixtures/$name.unaltered.ttl"
        expect "$name, no-foreign-script-carried, altered" reports "$work/no-foreign-script-carried" "$overlay" "$fixtures/$name.altered.ttl"
        expect "$name, no rule, altered (control)" passes "$work/no-rules" "$overlay" "$fixtures/$name.altered.ttl"
        widen "$name" "$overlay"
        expect_outputs "$name, nothing-but-payments, altered, the additions named in the overlay (control)" exactly "$work/nothing-but-payments" "$work/$name.widened.ttl" "$fixtures/$name.altered.ttl" "$work/$name.expected"
        expect "$name, no-foreign-script-carried, altered, the additions named in the overlay (control)" passes "$work/no-foreign-script-carried" "$work/$name.widened.ttl" "$fixtures/$name.altered.ttl"
        # the comparison itself: a report that is not the listed outputs is refused
        printf '99\n' >"$work/$name.wrong"
        if [ "$(expect_outputs "control" exactly "$work/nothing-but-payments" "$overlay" "$fixtures/$name.unaltered.ttl" "$work/$name.wrong" 2>&1 | grep -c '^FAIL')" -eq 1 ]; then
            echo "ok   $name: a report that names other outputs than the listed ones is refused (control)"
        else
            echo "FAIL $name: the comparison accepted another set of outputs" >&2
            failures=$((failures + 1))
        fi
        continue
    fi
    for rule in nothing-but-payments no-foreign-script-carried; do
        expect "$name, $rule, as built" passes "$work/$rule" "$overlay" "$fixtures/$name.unaltered.ttl"
        expect "$name, $rule, altered" reports "$work/$rule" "$overlay" "$fixtures/$name.altered.ttl"
    done
    expect "$name, no rule, altered (control)" passes "$work/no-rules" "$overlay" "$fixtures/$name.altered.ttl"
    widen "$name" "$overlay"
    for rule in nothing-but-payments no-foreign-script-carried; do
        expect "$name, $rule, altered, the additions named in the overlay (control)" passes "$work/$rule" "$work/$name.widened.ttl" "$fixtures/$name.altered.ttl"
    done
done

# The controls of a missing input, on the first fixture: a rule that lacks an input reports it.
first=$(echo "$names" | head -1)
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
# the two messages of a missing payer and a missing payer address name both ways to give it: the overlay command and the signer's own overlay
for lost in no-payer no-payer-address; do
    run_case "$work/nothing-but-payments" "$work/$lost.ttl" "$as_built" || true
    for way in 'ckeri registry overlay --payer ADDRESS' 'cwt local-overlay' 'cwt sign --local-overlay'; do
        if grep -qF -- "$way" "$work/report"; then
            echo "ok   $first, $lost: the message names '$way'"
        else
            echo "FAIL $first, $lost: the message does not name '$way'" >&2
            failures=$((failures + 1))
        fi
    done
done
# The controls of the repayment datum (issue 762), on the return of a request as the builder makes it (request-return): its one payment, the refund to the booked refund address, carries the
# repayment datum naming the request it spends. Each control changes that one output, and the report must name it by the message of its own kind and by none of the messages of the other kinds:
#   no datum              the output carries no datum, a stranger's output to the rule
#   a datum hash only     the output carries a datum with no plutus data tree: not an inline datum
#   other constructor     the datum is another constructor than the repayment datum's
#   an extra field        the datum is the repayment datum with one more field
#   wrong input           the datum names a transaction id the transaction does not spend, an index of the spent transaction it does not spend, a reference input, a collateral input
#   a token               the output carries a token
#   a stake credential    the output is at an address with a stake credential
#   a stake pointer       the output is at an address with a pointer stake reference
m_no_datum='repays no input: it carries no datum'
m_other_datum='carries a datum that is not the repayment datum'
m_wrong_input='pays a repayment datum that names an input the step does not repay'
m_owed="the payment to the convictor is not at the convictor's key"
m_not_repayment="the payment to the convictor is not the repayment its conviction owes"
m_missing="the payment to the convictor is missing"
m_return_refund="an output pays a return to an address the request does not name"
m_refund_unread="an output repays a request whose refund address cannot be read"
m_refund_missing="a return is not paid at the refund address its request names"
m_token_or_stake='a payment carries a token or a stake reference'
# the pairing of a result with its output and its transaction, tried on reports written by hand (control): a result with no output does not take the output of the next, and an output of another transaction is not a pair
printf '<urn:cardano:tx:%064d> a cardano:Transaction ;\n  cardano:hasOutput <urn:cardano:utxo:%064d:5> .\n' 1 1 >"$work/graph.ttl"
printf '[] a sh:ValidationReport ;\n    sh:result [ a sh:ValidationResult ;\n        sh:focusNode <urn:cardano:tx:%064d> ;\n        sh:resultMessage "the payment to the convictor is not at the convictor'"'"'s key (a)" ;\n    ] ;\n    sh:result [ a sh:ValidationResult ;\n        sh:focusNode <urn:cardano:tx:%064d> ;\n        sh:resultMessage "repays no input: it carries no datum" ;\n        sh:value <urn:cardano:utxo:%064d:5> ;\n    ] ;\n    sh:result [ a sh:ValidationResult ;\n        sh:focusNode <urn:cardano:tx:%064d> ;\n        sh:resultMessage "repays no input: it carries no datum" ;\n        sh:value <urn:cardano:utxo:%064d:6> ;\n    ] .\n' 1 1 1 1 2 >"$work/report"
if [ "$(report_pairs | tr '\n' ' ')" = "5=nodatum tx=owed unpaired($(printf '%064d' 1),$(printf '%064d' 2):6)=nodatum " ]; then
    echo "ok   control: a result with no output, and an output of another transaction, are no pair"
else
    echo "FAIL control: the pairing of results read '$(report_pairs | tr '\n' ' ')'" >&2
    failures=$((failures + 1))
fi
# expect_message LABEL MESSAGE GRAPH [unpaid]: the payment rule reports GRAPH, with MESSAGE among the messages of its report and none of the other kinds; with unpaid, the return is also reported as not paid at its refund address (the output that was its refund is no longer a repayment at that address).
expect_message() {
    expect_pairs "$1" "$3" "$payment_overlay" "$payment_output=$(kind_of "$2")${4:+ tx=$(kind_of "$m_refund_missing")}"
}
# derive FILE OUT SED...: the file with the sed script applied; a derivation that changes nothing ends the check.
derive() {
    local file=$1 out=$2
    shift 2
    sed "$@" "$file" >"$out"
    if cmp -s "$file" "$out"; then
        echo "FAIL the derivation of $out from $file changed nothing" >&2
        exit 2
    fi
}
payment_name=request-return
payment=$fixtures/$payment_name.unaltered.ttl
payment_overlay=$(joined "$payment_name")
# the datum node of the payment and its tree, as `cq-rdf body` names them: _:TXID_outputDatumN and _:TXID_plutusData_outputDatumN
datum_node=$(grep -E '^_:[0-9a-f]+_outputDatum[0-9]+ a cardano:Datum' "$payment" | cut -d' ' -f1)
if [ "$(echo "$datum_node" | grep -c .)" -ne 1 ]; then
    echo "FAIL the $payment_name has not exactly one output datum: '$datum_node'" >&2
    exit 2
fi
tx_prefix=${datum_node#_:}
tx_prefix=${tx_prefix%_outputDatum*}
datum=${datum_node/_outputDatum/_plutusData_outputDatum}
payment_output=$(perl -0ne 'print $1 if /<urn:cardano:utxo:[0-9a-f]+:(\d+)> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:hasDatum \Q'"$datum_node"'\E \./' "$payment")
if ! [[ $payment_output =~ ^[0-9]+$ ]]; then
    echo "FAIL the output of the $payment_name that carries its refund was not read: '$payment_output'" >&2
    exit 2
fi
expect "$payment_name, nothing-but-payments, the refund as built" passes "$work/nothing-but-payments" "$payment_overlay" "$payment"
derive "$payment" "$work/payee-no-datum.ttl" "s/cardano:hasDatum ${datum_node} \./cardano:hasDatumHidden ${datum_node} ./"
expect_message "$payment_name, the refund with no datum (control)" "$m_no_datum" "$work/payee-no-datum.ttl" unpaid
derive "$payment" "$work/payee-datum-hash.ttl" "s/cardano:hasPlutusData ${datum} \./cardano:hasPlutusDataHidden ${datum} ./"
expect_message "$payment_name, the refund with a datum hash only (control)" "$m_other_datum" "$work/payee-datum-hash.ttl" unpaid
derive "$payment" "$work/payee-other-constructor.ttl" "/^${datum} a cardano:PlutusConstr/{n;s/constrIndex 3/constrIndex 2/}"
expect_message "$payment_name, the refund with another constructor (control)" "$m_other_datum" "$work/payee-other-constructor.ttl" unpaid
derive "$payment" "$work/payee-extra-field.ttl" "s/^  cardano:hasField ${datum}_f0 \./  cardano:hasField ${datum}_f0 ;\n  cardano:hasField ${datum}_f1 ./"
printf '\n%s_f1 cardano:fieldIndex 1 ;\n  cardano:fieldValue %s_f1v .\n\n%s_f1v a cardano:PlutusInteger ;\n  cardano:integerValue 0 .\n' "$datum" "$datum" "$datum" >>"$work/payee-extra-field.ttl"
expect_message "$payment_name, the refund with an extra field (control)" "$m_other_datum" "$work/payee-extra-field.ttl" unpaid
derive "$payment" "$work/payee-wrong-id.ttl" "/^${datum}_f0v_f0v a cardano:PlutusBytes/{n;s/\"[0-9a-f]*\"/\"$(printf '0%.0s' $(seq 64))\"/}"
expect_message "$payment_name, the refund naming a transaction it does not spend (control)" "$m_wrong_input" "$work/payee-wrong-id.ttl" unpaid
derive "$payment" "$work/payee-wrong-index.ttl" "/^${datum}_f0v_f1v a cardano:PlutusInteger/{n;s/integerValue [0-9]*/integerValue 7/}"
expect_message "$payment_name, the refund naming an index it does not spend (control)" "$m_wrong_input" "$work/payee-wrong-index.ttl" unpaid
# A reference input is in the transaction and is not spent by it: a datum that names it names an input the transaction does not spend (the collateral of this return is one of the inputs it spends, so it is no control).
# Each is read from the graph (the transaction id of its reference), never typed.
for kind in refInput; do
    id=$(grep -A1 "^_:${tx_prefix}_${kind}TxOutRef1 a cardano:TxOutRef" "$payment" | grep -o 'TxId:[0-9a-f]*' | cut -d: -f2)
    if ! [[ $id =~ ^[0-9a-f]{64}$ ]] || grep -A1 "^_:${tx_prefix}_inputTxOutRef[0-9]* a cardano:TxOutRef" "$payment" | grep -q "TxId:$id"; then
        echo "FAIL the $kind of the $payment_name is read as '$id', which is not a transaction id the return does not spend" >&2
        exit 2
    fi
    derive "$payment" "$work/payee-names-$kind.ttl" "/^${datum}_f0v_f0v a cardano:PlutusBytes/{n;s/\"[0-9a-f]*\"/\"$id\"/}"
    expect_message "$payment_name, the refund naming the $kind of the transaction (control)" "$m_wrong_input" "$work/payee-names-$kind.ttl" unpaid
done
derive "$payment" "$work/payee-token.ttl" "s/^  cardano:hasDatum ${datum_node} \./  cardano:hasAssetValue _:payee_assets ;\n  cardano:hasDatum ${datum_node} ./"
printf '\n_:payee_assets rdf:first _:payee_asset ;\n  rdf:rest rdf:nil .\n\n_:payee_asset a cardano:Asset ;\n  cardano:hasIdentifier <urn:cardano:id:AssetClass:f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687ae54a3c93ab98b4fe8a557b46ba8828437ce2383e35f2f446b0855c8fa50455b0> ;\n  cardano:quantity 1 .\n' >>"$work/payee-token.ttl"
expect_message "$payment_name, the refund carrying a token (control)" "$m_token_or_stake" "$work/payee-token.ttl" unpaid
# the address node of the refund and the node of its payment credential, read from the output that carries the datum
payee_address=$(perl -0ne 'print $1 if /<urn:cardano:utxo:[^>]+> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress (\S+) ;\n(?:  [^\n]*\n)*?  cardano:hasDatum '"$datum_node"' \./' "$payment")
payee_credential=$(sed -n "s/^${payee_address} a cardano:Address ;\$/&/p;" "$payment" >/dev/null; grep -A3 "^${payee_address} a cardano:Address" "$payment" | grep -o 'cardano:hasPaymentCredential [^ ;.]*' | cut -d' ' -f2)
if [ -z "$payee_address" ] || [ -z "$payee_credential" ]; then
    echo "FAIL the address of the refund of the $payment_name was not read: '$payee_address' '$payee_credential'" >&2
    exit 2
fi
at_other_address() { # NAME NODE: the refund of the payment at the address NODE
    perl -0pe 's/(<urn:cardano:utxo:[^>]+> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress )\Q'"$payee_address"'\E( ;\n(?:  [^\n]*\n)*?  cardano:hasDatum \Q'"$datum_node"'\E \.)/$1'"$2"'$2/' "$payment" >"$work/$1.ttl"
    if cmp -s "$payment" "$work/$1.ttl"; then
        echo "FAIL the derivation of $1 from the $payment_name changed nothing" >&2
        exit 2
    fi
}
at_other_address payee-stake _:payee_with_stake
printf '\n_:payee_with_stake a cardano:Address ;\n  cardano:hasPaymentCredential %s ;\n  cardano:hasStakeCredential _:payee_stake_credential .\n\n_:payee_stake_credential a cardano:StakeCredential ;\n  cardano:hasIdentifier <urn:cardano:id:StakeKey:9493315cd92eb5d8c4304e67b7e16ae36d61d34502694657811a2c8e> .\n' "$payee_credential" >>"$work/payee-stake.ttl"
expect_message "$payment_name, the refund at an address with a stake credential (control)" "$m_token_or_stake" "$work/payee-stake.ttl" unpaid
at_other_address payee-pointer _:payee_with_pointer
printf '\n_:payee_with_pointer a cardano:Address ;\n  cardano:hasPaymentCredential %s ;\n  cardano:hasStakePointer _:payee_stake_pointer .\n\n_:payee_stake_pointer a cardano:StakePointer ;\n  cardano:pointerSlot 1 ;\n  cardano:pointerTransactionIndex 0 ;\n  cardano:pointerCertificateIndex 0 .\n' "$payee_credential" >>"$work/payee-pointer.ttl"
expect_message "$payment_name, the refund at an address with a pointer stake reference (control)" "$m_token_or_stake" "$work/payee-pointer.ttl" unpaid
# The controls of the repaid input, on the return (request-return) and on the conviction (checkpoint-convict). The input a step repays is the one whose spend redeemer is the repaying action;
# the return spends a second input (the payer's), which has no such redeemer, and a repayment that names it names an input the step does not repay.
other_id=$(grep -A1 "^_:${tx_prefix}_inputTxOutRef2 a cardano:TxOutRef" "$payment" | grep -o 'TxId:[0-9a-f]*' | cut -d: -f2)
repaid_ref=$(grep -o "redeemerFor _:[A-Za-z0-9_]*inputTxOutRef[0-9]*" "$payment" | head -1 | cut -d' ' -f2)
if ! [[ $other_id =~ ^[0-9a-f]{64}$ ]] || [ "$repaid_ref" = "_:${tx_prefix}_inputTxOutRef2" ]; then
    echo "FAIL the input the $payment_name spends and does not repay was not read: '$other_id' (repaid input '$repaid_ref')" >&2
    exit 2
fi
derive "$payment" "$work/payee-names-other-spent-input.ttl" "/^${datum}_f0v_f0v a cardano:PlutusBytes/{n;s/\"[0-9a-f]*\"/\"$other_id\"/}"
expect_message "$payment_name, the refund naming the other input it spends, which it does not repay (control)" "$m_wrong_input" "$work/payee-names-other-spent-input.ttl" unpaid
# The refund address of a return is in the datum of the request it spends: the graph of a bundle of version 2 gives that datum on the resolved input (cardano-ledger-rdf 0.7.0.0), and the rule reads the address from it.
# The return is paid to the refund address of its request as built; a return paid to a stranger's key, the datum unchanged, is reported by its own message. The controls below change the refund address of the request or its datum, and
# the output stays where it is.
at_other_address payee-moved _:payee_stranger
printf '\n_:payee_stranger a cardano:Address ;\n  cardano:hasPaymentCredential _:payee_stranger_credential .\n\n_:payee_stranger_credential a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:PaymentKey:abababababababababababababababababababababababababababab> .\n\n<urn:cardano:id:PaymentKey:abababababababababababababababababababababababababababab> a cardano:Identifier ;\n  cardano:leafType "PaymentKey" ;\n  cardano:bytesHex "abababababababababababababababababababababababababababab" .\n' >>"$work/payee-moved.ttl"
expect_message "$payment_name, the refund moved to a stranger's key, the datum unchanged (control)" "$m_return_refund" "$work/payee-moved.ttl" unpaid
# the refund address of the request, read from the graph of the resolved input: its key, and its parts as the datum holds them
resolved_datum="_plutusData_resolvedInputDatum1"
refund_key=$(perl -0ne 'print $1 if /'"$resolved_datum"'_f0v_f3v_f0v_f0v a cardano:PlutusBytes ;\n  cardano:bytesHex "([0-9a-f]{56})"/' "$payment")
if ! [[ $refund_key =~ ^[0-9a-f]{56}$ ]]; then
    echo "FAIL the refund address of the request of the $payment_name was not read from the graph: '$refund_key'" >&2
    exit 2
fi
payee_key=$(grep -A3 "^${payee_credential} a cardano:PaymentCredential" "$payment" | grep -o 'PaymentKey:[0-9a-f]*' | head -1 | cut -d: -f2)
if [ "$payee_key" != "$refund_key" ]; then
    echo "FAIL the refund of the $payment_name is at the key '$payee_key', and the request names '$refund_key'" >&2
    exit 2
fi
# the refund at a script credential of the same bytes as the key the request names
at_other_address payee-script-of-the-key _:payee_script
printf '\n_:payee_script a cardano:Address ;\n  cardano:hasPaymentCredential _:payee_script_credential .\n\n_:payee_script_credential a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:PaymentScript:%s> .\n\n<urn:cardano:id:PaymentScript:%s> a cardano:Identifier ;\n  cardano:leafType "PaymentScript" ;\n  cardano:bytesHex "%s" .\n' "$refund_key" "$refund_key" "$refund_key" >>"$work/payee-script-of-the-key.ttl"
expect_message "$payment_name, the refund at a script credential of the same bytes as the key the request names (control)" "$m_return_refund" "$work/payee-script-of-the-key.ttl" unpaid
# the payer's change carries the datum of the refund as well: it is at the payer's own exact address, is not counted toward the refund, and is not reported; the same change moved to a stranger's key is a tagged output elsewhere
change_address=$(perl -0ne 'print $1 if /<urn:cardano:utxo:[0-9a-f]+:1> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress (\S+) ;/' "$payment")
derive "$payment" "$work/payee-change-tagged.ttl" "/^<urn:cardano:utxo:[0-9a-f]*:1> a cardano:Output/,/\.\$/ s/^  cardano:lovelace \([0-9]*\) \./  cardano:lovelace \1 ;\n  cardano:hasDatum ${datum_node} ./"
expect "$payment_name, the payer's change carrying the datum of the refund" passes "$work/nothing-but-payments" "$payment_overlay" "$work/payee-change-tagged.ttl"
perl -0pe 's/(<urn:cardano:utxo:[0-9a-f]+:1> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress )\Q'"$change_address"'\E( ;\n(?:  [^\n]*\n)*?  cardano:hasDatum \Q'"$datum_node"'\E \.)/$1_:payee_stranger$2/' "$work/payee-change-tagged.ttl" >"$work/payee-change-tagged-stranger.ttl"
cmp -s "$work/payee-change-tagged.ttl" "$work/payee-change-tagged-stranger.ttl" && { echo "FAIL the derivation of the tagged change at a stranger changed nothing" >&2; exit 2; }
printf '\n_:payee_stranger a cardano:Address ;\n  cardano:hasPaymentCredential _:payee_stranger_credential .\n\n_:payee_stranger_credential a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:PaymentKey:abababababababababababababababababababababababababababab> .\n\n<urn:cardano:id:PaymentKey:abababababababababababababababababababababababababababab> a cardano:Identifier ;\n  cardano:leafType "PaymentKey" ;\n  cardano:bytesHex "abababababababababababababababababababababababababababab" .\n' >>"$work/payee-change-tagged-stranger.ttl"
expect_pairs "$payment_name, the payer's change carrying the datum, moved to a stranger's key (control)" "$work/payee-change-tagged-stranger.ttl" "$payment_overlay" "1=returnrefund"
# the request names a refund address at a script of the same bytes, and the refund is paid at the key
derive "$payment" "$work/request-refund-script.ttl" "/^_:[0-9a-f]*${resolved_datum}_f0v_f3v_f0v a cardano:PlutusConstr/{n;s/constrIndex 0/constrIndex 1/}"
expect_message "$payment_name, the request names a refund address at a script of the bytes the refund is paid to (control)" "$m_return_refund" "$work/request-refund-script.ttl" unpaid
# the request names a refund address with a stake credential: the refund address of the request is not an address the rule can match to an output with no stake part
derive "$payment" "$work/request-refund-staked.ttl" "/^_:[0-9a-f]*${resolved_datum}_f0v_f3v_f1v a cardano:PlutusConstr/{n;s/constrIndex 1/constrIndex 0/}"
expect_message "$payment_name, the request names a refund address with a stake credential (control)" "$m_return_refund" "$work/request-refund-staked.ttl"
# the request datum is not given, or is not a registration: the refund address cannot be read
derive "$payment" "$work/request-datum-absent.ttl" "/^_:[0-9a-f]*_resolvedInput1 a cardano:Output/,/\.\$/ s/^  cardano:hasDatum _:[0-9a-f]*_resolvedInputDatum1 \./  cardano:hasDatumHidden _:hidden ./"
expect_message "$payment_name, the request datum not given by the graph (control)" "$m_refund_unread" "$work/request-datum-absent.ttl"
derive "$payment" "$work/request-not-a-registration.ttl" "/^_:[0-9a-f]*${resolved_datum} a cardano:PlutusConstr/{n;s/constrIndex 1/constrIndex 0/}"
expect_message "$payment_name, the request datum of another constructor than a registration (control)" "$m_refund_unread" "$work/request-not-a-registration.ttl"

# The controls of the refund a return owes (issue 929). A return whose refund address is not the payer's must pay that address in an output that carries the repayment datum naming the request (the
# exact datum, no token, no stake part); the report has no output to name, so it is paired with the transaction (tx=refundmissing). The payer's own change may carry the datum and pays nothing toward the refund.
#   the only refund moved to the payer's own address, the datum unchanged: the output is the payer's change, the request is not paid
#   the request names the payer's own address as its refund address: nothing is owed (accepted), with the refund output tagged and with it untagged
#   two returns to one refund address, the outputs naming only the first: the second request is not paid (a rule that asks for one output at the address, or one for the transaction, passes it)
#   the same two returns, each named by an output at the refund address: accepted
#   the request names a script credential and the refund is paid at that script: accepted
# The amount the refund must carry (the request's lovelace less the registry's minimum tip) is not checked: the tip is in the registry's configuration record, which a return reads by reference and which the
# graph does not resolve.
payer_key=$(awk '/rdfs:label "signer.payer"/ { found = 1 } found && /bytesHex/ { gsub(/[";]/, "", $2); print $2; exit }' "$payment_overlay")
if ! [[ $payer_key =~ ^[0-9a-f]{56}$ ]] || [ "$change_address" != "_:60${payer_key}Addr" ]; then
    echo "FAIL the payer of the $payment_name is '$payer_key', and its change is at '$change_address'" >&2
    exit 2
fi
at_other_address payee-only-refund-at-payer "$change_address"
expect_pairs "$payment_name, the only refund moved to the payer's own address, the datum unchanged (control)" "$work/payee-only-refund-at-payer.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_missing")"
refund_is_payer="/^_:[0-9a-f]*${resolved_datum}_f0v_f3v_f0v_f0v a cardano:PlutusBytes/{n;s/\"[0-9a-f]*\"/\"$payer_key\"/}"
derive "$work/payee-only-refund-at-payer.ttl" "$work/request-refund-is-payer-tagged.ttl" "$refund_is_payer"
expect "$payment_name, the request names the payer's own address as its refund address, the payment tagged" passes "$work/nothing-but-payments" "$payment_overlay" "$work/request-refund-is-payer-tagged.ttl"
derive "$work/request-refund-is-payer-tagged.ttl" "$work/request-refund-is-payer-untagged.ttl" "s/cardano:hasDatum ${datum_node} \./cardano:hasDatumHidden ${datum_node} ./"
expect "$payment_name, the request names the payer's own address as its refund address, the payment not tagged" passes "$work/nothing-but-payments" "$payment_overlay" "$work/request-refund-is-payer-untagged.ttl"
# the same transactions with no spent output resolved (`cq-rdf body`, a bundle of version 1): the rule cannot tell which input is repaid, so it judges the outputs alone: the refund as built is reported as
# an output of no repaid input, and the refund is not required, so the only refund moved to the payer passes. That is the limit of what the rule reads without the transactions that produced the inputs
derive "$payment" "$work/body-only-honest.ttl" '/ cardano:resolvedTo /d'
expect_pairs "$payment_name, no input resolved, the refund as built (control)" "$work/body-only-honest.ttl" "$payment_overlay" "$payment_output=$(kind_of "$m_wrong_input")"
derive "$work/payee-only-refund-at-payer.ttl" "$work/body-only-refund-at-payer.ttl" '/ cardano:resolvedTo /d'
expect "$payment_name, no input resolved, the only refund moved to the payer's own address" passes "$work/nothing-but-payments" "$payment_overlay" "$work/body-only-refund-at-payer.ttl"
# the second return of two to the refund address: a copy of the request the return spends (input 3, at another output reference, with the datum of the first and so the same refund address), spent with the same action; with
# PAID, the output 2 repays it as the first output repays the first
second_id=$(printf 'a%.0s' $(seq 64))
second_return() { # OUT paid|unpaid
    local out=$1 paid=$2 t=$tx_prefix o="<urn:cardano:utxo:$tx_prefix:2>" d="_:${tx_prefix}_plutusData_outputDatum3"
    cat "$payment" >"$out"
    {
        printf '\n<urn:cardano:tx:%s> cardano:hasInput _:%s_input3 ;\n  cardano:hasRedeemer _:%s_redeemer3' "$t" "$t" "$t"
        if [ "$paid" = paid ]; then printf ' ;\n  cardano:hasOutput %s' "$o"; fi
        printf ' .\n\n_:%s_input3 a cardano:Input ;\n  cardano:fromTxOutRef _:%s_inputTxOutRef3 ;\n  cardano:txOutRef "%s#0" ;\n  cardano:resolvedTo _:%s_resolvedInput3 .\n' "$t" "$t" "$second_id" "$t"
        printf '\n_:%s_inputTxOutRef3 a cardano:TxOutRef ;\n  cardano:hasTxId <urn:cardano:id:TxId:%s> ;\n  cardano:hasIndex 0 .\n' "$t" "$second_id"
        printf '\n<urn:cardano:id:TxId:%s> a cardano:Identifier ;\n  cardano:leafType "TxId" ;\n  cardano:bytesHex "%s" .\n' "$second_id" "$second_id"
        printf '\n_:%s_resolvedInput3 a cardano:Output ;\n  cardano:atAddress _:%s_resolvedInput1Addr ;\n  cardano:hasDatum _:%s_resolvedInputDatum3 .\n' "$t" "$t" "$t"
        printf '\n_:%s_redeemer3 a cardano:Redeemer ;\n  cardano:hasPurpose "Spend" ;\n  cardano:hasIndex 1 ;\n  cardano:redeemerFor _:%s_inputTxOutRef3 ;\n  cardano:hasData _:%s_redeemerData1 .\n' "$t" "$t" "$t"
        # the datum of the request the return spends and its tree, as the first request's, under the names of the third input
        perl -e '
            my ($t) = @ARGV; my $text = do { local $/; <STDIN> };
            for my $block (split /\n\n/, $text) {
                next unless $block =~ /^_:\Q$t\E_(?:plutusData_)?resolvedInputDatum1(?:_|\s)/;
                (my $copy = $block) =~ s/resolvedInputDatum1/resolvedInputDatum3/g;
                print "\n$copy\n";
            }' "$t" <"$payment"
        if [ "$paid" = paid ]; then
            printf '\n%s a cardano:Output ;\n  cardano:hasIndex 2 ;\n  cardano:atAddress %s ;\n  cardano:lovelace 1013000000 ;\n  cardano:hasDatum _:%s_outputDatum3 .\n' "$o" "$payee_address" "$t"
            printf '\n_:%s_outputDatum3 a cardano:Datum ;\n  cardano:hasPlutusData %s .\n' "$t" "$d"
            printf '\n%s a cardano:PlutusConstr ;\n  cardano:constrIndex 3 ;\n  cardano:hasField %s_f0 .\n' "$d" "$d"
            printf '\n%s_f0 cardano:fieldIndex 0 ;\n  cardano:fieldValue %s_f0v .\n' "$d" "$d"
            printf '\n%s_f0v a cardano:PlutusConstr ;\n  cardano:constrIndex 0 ;\n  cardano:hasField %s_f0v_f0 ;\n  cardano:hasField %s_f0v_f1 .\n' "$d" "$d" "$d"
            printf '\n%s_f0v_f0 cardano:fieldIndex 0 ;\n  cardano:fieldValue %s_f0v_f0v .\n' "$d" "$d"
            printf '\n%s_f0v_f0v a cardano:PlutusBytes ;\n  cardano:bytesHex "%s" .\n' "$d" "$second_id"
            printf '\n%s_f0v_f1 cardano:fieldIndex 1 ;\n  cardano:fieldValue %s_f0v_f1v .\n' "$d" "$d"
            printf '\n%s_f0v_f1v a cardano:PlutusInteger ;\n  cardano:integerValue 0 .\n' "$d"
        fi
    } >>"$out"
}
second_return "$work/two-returns-the-second-unpaid.ttl" unpaid
second_return "$work/two-returns-both-paid.ttl" paid
expect_pairs "$payment_name, two returns to one refund address, the outputs naming only the first (control)" "$work/two-returns-the-second-unpaid.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_missing")"
expect "$payment_name, two returns to one refund address, each named by an output at that address" passes "$work/nothing-but-payments" "$payment_overlay" "$work/two-returns-both-paid.ttl"
# the second request is a return of the graph (control of the construction): its output moved to a stranger's key is reported for that output, as the first request's is
{ cat "$work/two-returns-both-paid.ttl"; echo; sed -n '/^_:payee_stranger a cardano:Address/,$p' "$work/payee-moved.ttl"; } >"$work/two-returns-the-second-at-a-stranger.ttl"
perl -0pi -e 's/(<urn:cardano:utxo:\Q'"$tx_prefix"'\E:2> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress )\Q'"$payee_address"'\E( ;)/$1_:payee_stranger$2/' "$work/two-returns-the-second-at-a-stranger.ttl"
if ! grep -q 'payee_stranger ;' "$work/two-returns-the-second-at-a-stranger.ttl" || ! grep -q '^_:payee_stranger a cardano:Address' "$work/two-returns-the-second-at-a-stranger.ttl"; then
    echo "FAIL the derivation of the second return paid at a stranger's key changed nothing" >&2
    exit 2
fi
expect_pairs "$payment_name, two returns to one refund address, the second paid at a stranger's key (control)" "$work/two-returns-the-second-at-a-stranger.ttl" "$payment_overlay" "2=$(kind_of "$m_return_refund") tx=$(kind_of "$m_refund_missing")"
derive "$work/payee-script-of-the-key.ttl" "$work/request-refund-script-paid-at-script.ttl" "/^_:[0-9a-f]*${resolved_datum}_f0v_f3v_f0v a cardano:PlutusConstr/{n;s/constrIndex 0/constrIndex 1/}"
expect "$payment_name, the request names a script credential and the refund is paid at that script" passes "$work/nothing-but-payments" "$payment_overlay" "$work/request-refund-script-paid-at-script.ttl"

# The conviction as built is reported for its commitment deposit refund alone (output 0). Its payment to the convictor (output 1) is judged by its action: the repayment names the checkpoint input and is paid to the key the action names.
conviction=$fixtures/checkpoint-convict.unaltered.ttl
conviction_overlay=$(joined checkpoint-convict)
printf '0\n' >"$work/conviction.expected"
printf '0\n1\n' >"$work/conviction.moved.expected"
expect_outputs "checkpoint-convict, the payment to the convictor as built" exactly "$work/nothing-but-payments" "$conviction_overlay" "$conviction" "$work/conviction.expected"
conviction_datum=$(grep -E '^_:[0-9a-f]+_plutusData_outputDatum2 a cardano:PlutusConstr' "$conviction" | cut -d' ' -f1)
if [ -z "$conviction_datum" ]; then
    echo "FAIL the payment to the convictor of checkpoint-convict has no datum tree" >&2
    exit 2
fi
reveal_id=$(grep -A1 "^_:[0-9a-f]*_inputTxOutRef1 a cardano:TxOutRef" "$conviction" | grep -o 'TxId:[0-9a-f]*' | cut -d: -f2)
state_id=$(grep -A1 "^$(grep -o 'redeemerFor _:[A-Za-z0-9_]*TxOutRef3' "$conviction" | head -1 | cut -d' ' -f2) a cardano:TxOutRef" "$conviction" | grep -o 'TxId:[0-9a-f]*' | cut -d: -f2)
if ! [[ $reveal_id =~ ^[0-9a-f]{64}$ && $state_id =~ ^[0-9a-f]{64}$ && $reveal_id != "$state_id" ]]; then
    echo "FAIL the inputs of checkpoint-convict were not read: reveal '$reveal_id', checkpoint '$state_id'" >&2
    exit 2
fi
derive "$conviction" "$work/convict-names-reveal.ttl" "/^${conviction_datum}_f0v_f0v a cardano:PlutusBytes/{n;s/\"$state_id\"/\"$reveal_id\"/}"
expect_pairs "checkpoint-convict, the payment to the convictor naming the commitment's Reveal input, which is spent and not repaid (control)" "$work/convict-names-reveal.ttl" "$conviction_overlay" "0=nodatum 1=notrepayment 1=wronginput"
convictor_address=$(perl -0ne 'print $1 if /<urn:cardano:utxo:[0-9a-f]+:1> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress (\S+) ;/' "$conviction")
perl -0pe 's/(<urn:cardano:utxo:[0-9a-f]+:1> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress )\Q'"$convictor_address"'\E( ;)/$1_:convict_stranger$2/' "$conviction" >"$work/convict-moved.ttl"
cmp -s "$conviction" "$work/convict-moved.ttl" && { echo "FAIL the derivation of the moved conviction payment changed nothing" >&2; exit 2; }
printf '\n_:convict_stranger a cardano:Address ;\n  cardano:hasPaymentCredential _:convict_stranger_credential .\n\n_:convict_stranger_credential a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:PaymentKey:abababababababababababababababababababababababababababab> .\n\n<urn:cardano:id:PaymentKey:abababababababababababababababababababababababababababab> a cardano:Identifier ;\n  cardano:leafType "PaymentKey" ;\n  cardano:bytesHex "abababababababababababababababababababababababababababab" .\n' >>"$work/convict-moved.ttl"
expect_pairs "checkpoint-convict, the payment to the convictor moved to a stranger's key, the datum unchanged (control)" "$work/convict-moved.ttl" "$conviction_overlay" "0=nodatum 1=owed"
# A redeemer of constructor 1 does not name the action by itself: the sweep's has it too. The action is the one of a spent input at the script it belongs to, the application script for a return and the checkpoint script for a conviction, resolved in the graph.
# the return with the input it repays resolved at another script of the deployment (the state program), and with the input unresolved
derive "$payment" "$work/payee-other-script.ttl" '/^# The output the input 1 spends, resolved/,$ s/6a9f3a56eae303956de79a5a8f2ca1cc878d322726c5451bf1a39af4/f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a/g'
expect_message "$payment_name, the repaid input at another script than the application's, with the same action constructor (control)" "$m_wrong_input" "$work/payee-other-script.ttl"
derive "$payment" "$work/payee-unresolved.ttl" '/cardano:resolvedTo/d'
expect_message "$payment_name, the repaid input not resolved in the graph (control)" "$m_wrong_input" "$work/payee-unresolved.ttl"
derive "$payment" "$work/payee-other-constructor-action.ttl" 's/cardano:constrIndex 1 \.$/cardano:constrIndex 2 ./'
expect_message "$payment_name, the repaid input spent with an action of another constructor and no field (control)" "$m_wrong_input" "$work/payee-other-constructor-action.ttl"
derive "$conviction" "$work/convict-other-script.ttl" '/^# The output the input 3 spends, resolved/,$ s/f9020f8b41f379bd4a5956ecd7e418974522aaaf32f834dcd32bfc9f/ed4886fb366fa3171ad26aad950b72e89a24f5006546b7180b4b6e59/g'
expect_pairs "checkpoint-convict, the checkpoint input resolved at the application script, with the conviction's action (control)" "$work/convict-other-script.ttl" "$conviction_overlay" "0=nodatum 1=wronginput"
# The checkpoint refund of a conviction (output 3) is owed at `Live.refund_to`, the ledger bytes of an address, which the graph does not carry as a whole and the rule cannot build from a credential. Declared gap of that output
# (upstream request https://github.com/lambdasistemi/cardano-ledger-rdf/issues/155): the refund moved to a stranger's key, the repayment datum unchanged, passes; the check expects it and fails when the rule starts to report it, so that the declaration is revised then.
refund_address=$(perl -0ne 'print $1 if /<urn:cardano:utxo:[0-9a-f]+:3> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress (\S+) ;/' "$conviction")
perl -0pe 's/(<urn:cardano:utxo:[0-9a-f]+:3> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress )\Q'"$refund_address"'\E( ;)/$1_:convict_refund_stranger$2/' "$conviction" >"$work/convict-refund-moved.ttl"
cmp -s "$conviction" "$work/convict-refund-moved.ttl" && { echo "FAIL the derivation of the moved checkpoint refund changed nothing" >&2; exit 2; }
printf '\n_:convict_refund_stranger a cardano:Address ;\n  cardano:hasPaymentCredential _:convict_refund_stranger_credential .\n\n_:convict_refund_stranger_credential a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:PaymentKey:cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd> .\n\n<urn:cardano:id:PaymentKey:cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd> a cardano:Identifier ;\n  cardano:leafType "PaymentKey" ;\n  cardano:bytesHex "cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd" .\n' >>"$work/convict-refund-moved.ttl"
expect_pairs "checkpoint-convict, the checkpoint refund moved to a stranger's key, the datum unchanged: accepted, the declared gap (Live.refund_to, field 6 of the checkpoint datum, is the ledger bytes of an address that the graph does not carry as a whole; upstream request https://github.com/lambdasistemi/cardano-ledger-rdf/issues/155)" "$work/convict-refund-moved.ttl" "$conviction_overlay" "0=nodatum"
# The owed payment is judged before any exemption. The output the conviction's action gives the index of is owed to a verification key of the bytes the action names: the payer's own address, a script of the deployment
# and a script of the same bytes as the key do not discharge it, each is refused with the message of the owed payment (its own, not the message of a stranger's output).
convictor_key=$(perl -0ne 'print $1 if /redeemerData2_f0v a cardano:PlutusBytes ;\n  cardano:bytesHex "([0-9a-f]{56})"/' "$conviction")
convict_application=$(perl -0ne 'print $1 if /_:ckeri_application a cardano:Identifier ;\n  cardano:leafType "PaymentScript" ;\n  cardano:bytesHex "([0-9a-f]{56})"/' "$conviction_overlay")
payer_key=$(perl -0ne 'print $1 if /_:signer_payer a cardano:Identifier ;\n  cardano:leafType "PaymentKey" ;\n  cardano:bytesHex "([0-9a-f]{56})"/' "$conviction_overlay")
payer_address=$(grep -o '_:[0-9a-f]*Addr a cardano:Address' "$conviction" | grep "_:$payer_key" | cut -d' ' -f1)
if ! [[ $convictor_key =~ ^[0-9a-f]{56}$ && $convict_application =~ ^[0-9a-f]{56}$ && $payer_key =~ ^[0-9a-f]{56}$ && -n $payer_address && $convictor_key != "$payer_key" ]]; then
    echo "FAIL the keys of checkpoint-convict were not read: convictor '$convictor_key', application '$convict_application', payer '$payer_key' ($payer_address)" >&2
    exit 2
fi
convict_output_at() { # NAME ADDRESS-NODE [FILE]: the payment to the convictor (output 1) at the address node, of the file given (the conviction as built by default)
    local from=${3:-$conviction}
    perl -0pe 's/(<urn:cardano:utxo:[0-9a-f]+:1> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress )\Q'"$convictor_address"'\E( ;)/$1'"$2"'$2/' "$from" >"$work/$1.ttl"
    if cmp -s "$from" "$work/$1.ttl"; then
        echo "FAIL the derivation of $1 changed nothing" >&2
        exit 2
    fi
}
convict_output_at convict-at-payer "$payer_address"
expect_pairs "checkpoint-convict, the payment to the convictor at the payer's own address, the datum unchanged (control)" "$work/convict-at-payer.ttl" "$conviction_overlay" "0=nodatum 1=owed"
for kind_hash in "PaymentScript:$convict_application:application" "PaymentScript:$convictor_key:script-of-the-key-bytes"; do
    IFS=: read -r kind hash label <<<"$kind_hash"
    convict_output_at "convict-at-$label" _:convict_moved
    printf '\n_:convict_moved a cardano:Address ;\n  cardano:hasPaymentCredential _:convict_moved_credential .\n\n_:convict_moved_credential a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:%s:%s> .\n\n<urn:cardano:id:%s:%s> a cardano:Identifier ;\n  cardano:leafType "%s" ;\n  cardano:bytesHex "%s" .\n' "$kind" "$hash" "$kind" "$hash" "$kind" "$hash" >>"$work/convict-at-$label.ttl"
    expect_pairs "checkpoint-convict, the payment to the convictor at the $label, the datum unchanged (control)" "$work/convict-at-$label.ttl" "$conviction_overlay" "0=nodatum 1=owed"
done
# the payer is the convictor: the payment at the payer's own key is the owed one and passes with its datum; without it, it is refused by its own message
derive "$conviction" "$work/convict-by-payer-action.ttl" "/^_:[0-9a-f]*_plutusData_redeemerData2_f0v a cardano:PlutusBytes/{n;s/\"$convictor_key\"/\"$payer_key\"/}"
convict_output_at convict-to-payer-key "$payer_address" "$work/convict-by-payer-action.ttl"
expect_pairs "checkpoint-convict, the payer is the convictor and is paid at the payer's own address, with the datum" "$work/convict-to-payer-key.ttl" "$conviction_overlay" "0=nodatum"
derive "$work/convict-to-payer-key.ttl" "$work/convict-to-payer-key-no-datum.ttl" "/^<urn:cardano:utxo:[0-9a-f]*:1> a cardano:Output/,/\.\$/ s/^  cardano:hasDatum _:[0-9a-f]*_outputDatum2 \./  cardano:hasDatumHidden _:hidden ./"
expect_pairs "checkpoint-convict, the payer is the convictor and is paid at the payer's own address with no datum (control)" "$work/convict-to-payer-key-no-datum.ttl" "$conviction_overlay" "0=nodatum 1=notrepayment"
# The action is typed: Convict is constructor 1 with exactly two fields, the key (bytes) and the payout index (an integer). Another shape does not qualify the checkpoint input as repaid. The rule has no string length, so a key of another length than 28 bytes still has the shape; it names the credential of no output, and the payment owed to it is reported.
action_f1v="_:[0-9a-f]*_plutusData_redeemerData2_f1v"
derive "$conviction" "$work/convict-action-index-bytes.ttl" "/^${action_f1v} a cardano:PlutusInteger/{N;s/a cardano:PlutusInteger ;\n  cardano:integerValue [0-9]*/a cardano:PlutusBytes ;\n  cardano:bytesHex \"01\"/}"
expect_pairs "checkpoint-convict, the action Constr 1 [bytes, bytes] (control)" "$work/convict-action-index-bytes.ttl" "$conviction_overlay" "0=nodatum 1=wronginput"
derive "$conviction" "$work/convict-action-short-key.ttl" "/^_:[0-9a-f]*_plutusData_redeemerData2_f0v a cardano:PlutusBytes/{n;s/\"${convictor_key}\"/\"${convictor_key%??}\"/}"
expect_pairs "checkpoint-convict, the action with a key of 27 bytes (control)" "$work/convict-action-short-key.ttl" "$conviction_overlay" "0=nodatum 1=owed"
derive "$conviction" "$work/convict-action-integer-key.ttl" "/^_:[0-9a-f]*_plutusData_redeemerData2_f0v a cardano:PlutusBytes/{N;s/a cardano:PlutusBytes ;\n  cardano:bytesHex \"[0-9a-f]*\"/a cardano:PlutusInteger ;\n  cardano:integerValue 7/}"
expect_pairs "checkpoint-convict, the action with an integer for the key (control)" "$work/convict-action-integer-key.ttl" "$conviction_overlay" "0=nodatum 1=wronginput"
derive "$conviction" "$work/convict-action-third-field.ttl" "s/^  cardano:hasField \(_:[0-9a-f]*_plutusData_redeemerData2_f1\) \.\$/  cardano:hasField \1 ;\n  cardano:hasField _:convict_action_f2 ./"
printf '\n_:convict_action_f2 cardano:fieldIndex 2 ;\n  cardano:fieldValue _:convict_action_f2v .\n\n_:convict_action_f2v a cardano:PlutusInteger ;\n  cardano:integerValue 0 .\n' >>"$work/convict-action-third-field.ttl"
expect_pairs "checkpoint-convict, the action with a third field (control)" "$work/convict-action-third-field.ttl" "$conviction_overlay" "0=nodatum 1=wronginput"


# The output the conviction's action gives the index of is the repayment its conviction owes, whoever is paid there. Controls with the convictor as the payer (the payment is at the payer's own address,
# where the payer's exemption would pass it): the repayment datum with one more field, a native asset on the output, the payer's own address with a stake credential. Each is reported, and by the message of its own kind.
derive "$work/convict-to-payer-key.ttl" "$work/convict-payer-extra-field.ttl" "s/^  cardano:hasField ${conviction_datum}_f0 \./  cardano:hasField ${conviction_datum}_f0 ;\n  cardano:hasField ${conviction_datum}_f1 ./"
printf '\n%s_f1 cardano:fieldIndex 1 ;\n  cardano:fieldValue %s_f1v .\n\n%s_f1v a cardano:PlutusInteger ;\n  cardano:integerValue 0 .\n' "$conviction_datum" "$conviction_datum" "$conviction_datum" >>"$work/convict-payer-extra-field.ttl"
expect_pairs "checkpoint-convict, the payer is the convictor and is paid at the payer's own address, the repayment datum with an extra field (control)" "$work/convict-payer-extra-field.ttl" "$conviction_overlay" "0=nodatum 1=notrepayment"
derive "$work/convict-to-payer-key.ttl" "$work/convict-payer-token.ttl" "s/^  cardano:hasDatum \(_:[0-9a-f]*_outputDatum2\) \./  cardano:hasAssetValue _:convict_assets ;\n  cardano:hasDatum \1 ./"
printf '\n_:convict_assets rdf:first _:convict_asset ;\n  rdf:rest rdf:nil .\n\n_:convict_asset a cardano:Asset ;\n  cardano:hasIdentifier <urn:cardano:id:AssetClass:f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687ae54a3c93ab98b4fe8a557b46ba8828437ce2383e35f2f446b0855c8fa50455b0> ;\n  cardano:quantity 1 .\n' >>"$work/convict-payer-token.ttl"
expect_pairs "checkpoint-convict, the payer is the convictor and is paid at the payer's own address, with a native asset (control)" "$work/convict-payer-token.ttl" "$conviction_overlay" "0=nodatum 1=tokenstake"
derive "$work/convict-to-payer-key.ttl" "$work/convict-payer-staked.ttl" "s|cardano:bech32 \"$own\"|cardano:bech32 \"$with_stake\"|"
cat "$work/stake-edge.ttl" >>"$work/convict-payer-staked.ttl"
sed "s|rdfs:label \"$own\"|rdfs:label \"$with_stake\"|" "$conviction_overlay" >"$work/convict-payer-staked.overlay.ttl"
if cmp -s "$conviction_overlay" "$work/convict-payer-staked.overlay.ttl"; then
    echo "FAIL the derivation of the overlay naming the payer's staked address changed nothing" >&2
    exit 2
fi
expect_pairs "checkpoint-convict, the payer is the convictor and is paid at the payer's own address with a stake credential (control)" "$work/convict-payer-staked.ttl" "$work/convict-payer-staked.overlay.ttl" "0=nodatum 1=tokenstake"
derive "$work/convict-to-payer-key.ttl" "$work/convict-payer-pointer.ttl" "s|cardano:bech32 \"$own\"|cardano:bech32 \"$pointer\"|"
printf '\n_:%sAddr cardano:hasStakePointer _:convict_payer_pointer .\n\n_:convict_payer_pointer a cardano:StakePointer ;\n  cardano:pointerSlot 1 ;\n  cardano:pointerTransactionIndex 0 ;\n  cardano:pointerCertificateIndex 0 .\n' "$payer" >>"$work/convict-payer-pointer.ttl"
sed "s|rdfs:label \"$own\"|rdfs:label \"$pointer\"|" "$conviction_overlay" >"$work/convict-payer-pointer.overlay.ttl"
expect_pairs "checkpoint-convict, the payer is the convictor and is paid at the payer's own address with a pointer stake reference (control)" "$work/convict-payer-pointer.ttl" "$work/convict-payer-pointer.overlay.ttl" "0=nodatum 1=tokenstake"
# The datum names the input the conviction spends, and no other input a step repays: a return of the commitment's Reveal input in the same transaction (its input spent with the return action, resolved at the application script, with the request datum of the return fixture whose refund address is the convictor's key)
# does not make the payment to the convictor the repayment of the conviction when its datum names that input.
convict_prefix=$(grep -o '^_:[0-9a-f]*_redeemer1 a cardano:Redeemer' "$conviction" | sed 's/^_://; s/_redeemer1.*//')
convict_tx=$(grep -o '^<urn:cardano:tx:[0-9a-f]*> a cardano:Transaction' "$conviction" | head -1 | sed 's/^<urn:cardano:tx://; s/>.*//')
if [ -z "$convict_prefix" ] || [ -z "$convict_tx" ]; then
    echo "FAIL the prefix of the nodes of checkpoint-convict or its transaction was not read: '$convict_prefix' '$convict_tx'" >&2
    exit 2
fi
cp "$work/convict-names-reveal.ttl" "$work/convict-names-repaid-input.ttl"
printf '\n<urn:cardano:tx:%s> cardano:hasRedeemer _:%s_returnRedeemer .\n\n_:%s_returnRedeemer a cardano:Redeemer ;\n  cardano:hasPurpose "Spend" ;\n  cardano:hasIndex 0 ;\n  cardano:redeemerFor _:%s_inputTxOutRef1 ;\n  cardano:hasData _:%s_returnData .\n\n_:%s_returnData a cardano:Datum ;\n  cardano:hasPlutusData _:%s_returnAction .\n\n_:%s_returnAction a cardano:PlutusConstr ;\n  cardano:constrIndex 1 .\n' "$convict_tx" "$convict_prefix" "$convict_prefix" "$convict_prefix" "$convict_prefix" "$convict_prefix" "$convict_prefix" "$convict_prefix" >>"$work/convict-names-repaid-input.ttl"
payment_app=$(grep -o 'PaymentScript:[0-9a-f]\{56\}' "$payment" | head -1 | cut -d: -f2)
{ echo; perl -0ne 'print $1 if /(# The output the input 1 spends.*)\z/s' "$payment" | sed "s/${tx_prefix}/${convict_prefix}/g; s/${payment_app}/${convict_application}/g; s/${refund_key}/${convictor_key}/g"; } >>"$work/convict-names-repaid-input.ttl"
expect_pairs "checkpoint-convict, the payment to the convictor naming the Reveal input, which a return repays in the same transaction (control)" "$work/convict-names-repaid-input.ttl" "$conviction_overlay" "0=nodatum 1=notrepayment"
# The payout index of the action names an output of the transaction: an index past the last output, and a key of 27 bytes (no output can be at it), are each reported.
derive "$conviction" "$work/convict-action-index-past.ttl" "/^${action_f1v} a cardano:PlutusInteger/{n;s/integerValue [0-9]*/integerValue 9/}"
expect_pairs "checkpoint-convict, the payout index of the action names no output (control)" "$work/convict-action-index-past.ttl" "$conviction_overlay" "0=nodatum tx=missing"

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
