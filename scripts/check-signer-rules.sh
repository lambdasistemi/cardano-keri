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
    *"$m_refund_amount"*) echo refundamount ;;
    *"$m_overlay_token"*) echo overlaytoken ;;
    *"$m_other_registry"*) echo otherregistry ;;
    *"$m_config_unread"*) echo configunread ;;
    *"$m_checkpoint_refund"*) echo checkpointrefund ;;
    *"$m_checkpoint_unread"*) echo checkpointunread ;;
    *"$m_checkpoint_missing"*) echo checkpointmissing ;;
    *"$m_claimant_stake"*) echo claimantstake ;;
    *"$m_token_or_stake"*) echo tokenstake ;;
    *"$m_donation"*) echo donation ;;
    *"$m_dues_unread"*) echo duesunread ;;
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
m_refund_amount='a return does not pay its refund address exactly what it owes'
m_config_unread="the amount of a return's refund cannot be checked"
m_overlay_token="the amount of a return's refund cannot be checked: the overlay does not name the registry's configuration token"
m_other_registry="the amount of a return's refund cannot be checked: the request names another registry than the overlay's"
m_checkpoint_refund='the checkpoint refund of a conviction is not at the refund address the checkpoint committed'
m_checkpoint_unread='an output repays a checkpoint whose refund address cannot be read'
m_checkpoint_missing='the checkpoint refund of a conviction is missing'
m_claimant_stake="the outputs naming the checkpoint at the claimant's address do not pay the claim's stake"
m_donation='the treasury donation is not what the step owes'
m_dues_unread='what the step owes the treasury cannot be checked'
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
    local file=$1 out=$2 edit
    shift 2
    cat "$file" >"$out"
    for edit in "$@"; do
        sed "$edit" "$out" >"$out.edited"
        if cmp -s "$out" "$out.edited"; then
            echo "FAIL the derivation of $out from $file: the edit '$edit' changed nothing" >&2
            exit 2
        fi
        cat "$out.edited" >"$out"
        rm "$out.edited"
    done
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
payee_credential=$(sed -n "/^${payee_address} a cardano:Address ;\$/,/^$/p" "$payment" | grep -o 'cardano:hasPaymentCredential [^ ;.]*' | cut -d' ' -f2 | head -1)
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
expect_pairs "$payment_name, the refund at an address with a stake credential (control)" "$work/payee-stake.ttl" "$payment_overlay" "$payment_output=returnrefund $payment_output=tokenstake tx=refundmissing"
at_other_address payee-pointer _:payee_with_pointer
printf '\n_:payee_with_pointer a cardano:Address ;\n  cardano:hasPaymentCredential %s ;\n  cardano:hasStakePointer _:payee_stake_pointer .\n\n_:payee_stake_pointer a cardano:StakePointer ;\n  cardano:pointerSlot 1 ;\n  cardano:pointerTransactionIndex 0 ;\n  cardano:pointerCertificateIndex 0 .\n' "$payee_credential" >>"$work/payee-pointer.ttl"
expect_pairs "$payment_name, the refund at an address with a pointer stake reference (control)" "$work/payee-pointer.ttl" "$payment_overlay" "$payment_output=returnrefund $payment_output=tokenstake tx=refundmissing"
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
# the request names a refund address whose stake part says there is one and gives none: it cannot be read. With the stake part given it is another address than the one the refund is paid at (how the
# rule reads a stake part is the subject of check-refund-address-rule.sh).
derive "$payment" "$work/request-refund-staked.ttl" "/^_:[0-9a-f]*${resolved_datum}_f0v_f3v_f1v a cardano:PlutusConstr/{n;s/constrIndex 1/constrIndex 0/}"
expect_pairs "$payment_name, the request names a refund address with a stake part that is not given (control)" "$work/request-refund-staked.ttl" "$payment_overlay" "$payment_output=refundunread $payment_output=returnrefund tx=refundmissing"
stake_part=$(sed -n "s/^\(_:[0-9a-f]*${resolved_datum}_f0v_f3v_f1v\) a cardano:PlutusConstr.*/\1/p" "$payment")
cat "$work/request-refund-staked.ttl" >"$work/request-refund-staked-key.ttl"
printf '\n%s cardano:hasField _:stake_some .\n_:stake_some cardano:fieldIndex 0 ;\n  cardano:fieldValue _:stake_inline .\n_:stake_inline a cardano:PlutusConstr ;\n  cardano:constrIndex 0 ;\n  cardano:hasField _:stake_inline_f0 .\n_:stake_inline_f0 cardano:fieldIndex 0 ;\n  cardano:fieldValue _:stake_key .\n_:stake_key a cardano:PlutusConstr ;\n  cardano:constrIndex 0 ;\n  cardano:hasField _:stake_key_f0 .\n_:stake_key_f0 cardano:fieldIndex 0 ;\n  cardano:fieldValue _:stake_key_hash .\n_:stake_key_hash a cardano:PlutusBytes ;\n  cardano:bytesHex "%s" .\n' "$stake_part" "$stake" >>"$work/request-refund-staked-key.ttl"
expect_pairs "$payment_name, the request names a refund address with a stake credential (control)" "$work/request-refund-staked-key.ttl" "$payment_overlay" "$payment_output=returnrefund tx=refundmissing"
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
# and with the configuration unresolved: without a configuration the model has no entry for the return, and an entry at the payer's address is outside the equality, so nothing is asked
derive "$work/request-refund-is-payer-tagged.ttl" "$work/request-refund-is-payer-unconfigured.ttl" "/cardano:resolvedTo _:${tx_prefix}_resolvedReferenceInput2 \\./d"
expect "$payment_name, the request names the payer's own address as its refund address, the configuration not resolved" passes "$work/nothing-but-payments" "$payment_overlay" "$work/request-refund-is-payer-unconfigured.ttl"
derive "$work/request-refund-is-payer-tagged.ttl" "$work/request-refund-is-payer-untagged.ttl" "s/cardano:hasDatum ${datum_node} \./cardano:hasDatumHidden ${datum_node} ./"
expect "$payment_name, the request names the payer's own address as its refund address, the payment not tagged" passes "$work/nothing-but-payments" "$payment_overlay" "$work/request-refund-is-payer-untagged.ttl"
# the same transactions with no spent output resolved (`cq-rdf body`, a bundle of version 1): the rule cannot tell which input is repaid, so it judges the outputs alone: the refund as built is reported as
# an output of no repaid input, and the refund is not required, so the only refund moved to the payer passes. That is the limit of what the rule reads without the transactions that produced the inputs
derive "$payment" "$work/body-only-honest.ttl" '/ cardano:resolvedTo /d'
expect_pairs "$payment_name, no input resolved, the refund as built (control)" "$work/body-only-honest.ttl" "$payment_overlay" "$payment_output=$(kind_of "$m_wrong_input")"
derive "$work/payee-only-refund-at-payer.ttl" "$work/body-only-refund-at-payer.ttl" '/ cardano:resolvedTo /d'
expect "$payment_name, no input resolved, the only refund moved to the payer's own address" passes "$work/nothing-but-payments" "$payment_overlay" "$work/body-only-refund-at-payer.ttl"
# the second return of two to the refund address: a copy of the request the return spends (input 3, at another output reference, with the datum of the first and so the same refund address), spent with the same action; with
# PAID, the output 2 repays it as the first output repays the first. The second request holds what the first holds, at the same address, read from the graph
request_block=$(sed -n "/^_:${tx_prefix}_resolvedInput1 a cardano:Output/,/^$/p" "$payment")
request_address=$(echo "$request_block" | grep -o 'cardano:atAddress [^ ;.]*' | cut -d' ' -f2)
request_lovelace=$(echo "$request_block" | grep -o 'cardano:lovelace [0-9]*' | cut -d' ' -f2)
refund_lovelace=$(sed -n "/^<urn:cardano:utxo:[0-9a-f]*:0> a cardano:Output/,/^$/p" "$payment" | grep -o 'cardano:lovelace [0-9]*' | cut -d' ' -f2)
if [ -z "$request_address" ] || ! [[ $request_lovelace =~ ^[0-9]+$ && $refund_lovelace =~ ^[0-9]+$ ]] || [ "$request_lovelace" -le "$refund_lovelace" ]; then
    echo "FAIL the request and the refund of the $payment_name were not read: address '$request_address', request '$request_lovelace', refund '$refund_lovelace'" >&2
    exit 2
fi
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
        printf '\n_:%s_resolvedInput3 a cardano:Output ;\n  cardano:atAddress %s ;\n  cardano:lovelace %s ;\n  cardano:hasDatum _:%s_resolvedInputDatum3 .\n' "$t" "$request_address" "$request_lovelace" "$t"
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
            printf '\n%s a cardano:Output ;\n  cardano:hasIndex 2 ;\n  cardano:atAddress %s ;\n  cardano:lovelace %s ;\n  cardano:hasDatum _:%s_outputDatum3 .\n' "$o" "$payee_address" "$refund_lovelace" "$t"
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

# The controls of the amount a return owes (issue 935): the outputs at the refund address that name the request pay, in sum, exactly the request's lovelace less the minimum tip of the registry's
# configuration record, which the return reads by reference (`CardanoKeri.requiredReturns`, `paidNaming` and `owedNaming`; `minimum_tip` is field 1 of the `ApplicationParameters` in the record). The request
# holds 1013500000, the tip is 500000 and the refund as built pays 1013000000. Each amount is read from the graph before it is changed.
refund_lovelace_line="/^<urn:cardano:utxo:${tx_prefix}:0> a cardano:Output/,/^\$/ s/cardano:lovelace ${refund_lovelace} /cardano:lovelace"
derive "$payment" "$work/refund-short.ttl" "$refund_lovelace_line $((refund_lovelace - 1)) /"
expect_pairs "$payment_name, the refund short by one lovelace (control)" "$work/refund-short.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
derive "$payment" "$work/refund-over.ttl" "$refund_lovelace_line $((refund_lovelace + 1)) /"
expect_pairs "$payment_name, the refund over by one lovelace (control)" "$work/refund-over.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
derive "$payment" "$work/refund-the-whole-request.ttl" "$refund_lovelace_line $request_lovelace /"
expect_pairs "$payment_name, the refund of everything the request holds, the tip not kept back (control)" "$work/refund-the-whole-request.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
# the request's own lovelace and the tip of the record are read, each changed by one with the refund as built
derive "$payment" "$work/request-one-more.ttl" "/^_:${tx_prefix}_resolvedInput1 a cardano:Output/,/^\$/ s/cardano:lovelace ${request_lovelace} /cardano:lovelace $((request_lovelace + 1)) /"
expect_pairs "$payment_name, the request holding one lovelace more than the refund and the tip (control)" "$work/request-one-more.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
config_datum="_:${tx_prefix}_plutusData_resolvedReferenceInputDatum2"
minimum_tip=$(sed -n "/^${config_datum}_f0v_f1v a cardano:PlutusInteger/,/^\$/p" "$payment" | grep -o 'cardano:integerValue [0-9]*' | cut -d' ' -f2)
if [ "$minimum_tip" != "$((request_lovelace - refund_lovelace))" ]; then
    echo "FAIL the minimum tip of the configuration record of the $payment_name was read as '$minimum_tip', and the refund leaves $((request_lovelace - refund_lovelace))" >&2
    exit 2
fi
derive "$payment" "$work/tip-one-more.ttl" "/^${config_datum}_f0v_f1v a cardano:PlutusInteger/,/^\$/ s/cardano:integerValue $minimum_tip /cardano:integerValue $((minimum_tip + 1)) /"
expect_pairs "$payment_name, the tip of the configuration record one lovelace more (control)" "$work/tip-one-more.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
# the sum: a refund paid in two outputs that add up is accepted, one lovelace short of it is not
split_refund() { # OUT SECOND-LOVELACE: the refund as built, one lovelace less, and a second output at the refund address naming the request that holds SECOND-LOVELACE
    derive "$payment" "$1" "$refund_lovelace_line $((refund_lovelace - 1000000)) /"
    {
        printf '\n<urn:cardano:tx:%s> cardano:hasOutput <urn:cardano:utxo:%s:9> .\n\n' "$tx_prefix" "$tx_prefix"
        printf '<urn:cardano:utxo:%s:9> a cardano:Output ;\n  cardano:hasIndex 9 ;\n  cardano:atAddress %s ;\n  cardano:lovelace %s ;\n  cardano:hasDatum %s .\n' "$tx_prefix" "$payee_address" "$2" "$datum_node"
    } >>"$1"
}
split_refund "$work/refund-split.ttl" 1000000
expect "$payment_name, the refund in two outputs that add up to what is owed" passes "$work/nothing-but-payments" "$payment_overlay" "$work/refund-split.ttl"
split_refund "$work/refund-split-short.ttl" 999999
expect_pairs "$payment_name, the refund in two outputs one lovelace short of what is owed (control)" "$work/refund-split-short.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
# the two returns of one refund address, each owed its own amount: both paid exactly is accepted above, one short is reported
derive "$work/two-returns-both-paid.ttl" "$work/two-returns-the-second-short.ttl" "/^<urn:cardano:utxo:${tx_prefix}:2> a cardano:Output/,/^\$/ s/cardano:lovelace ${refund_lovelace} /cardano:lovelace $((refund_lovelace - 1)) /"
expect_pairs "$payment_name, two returns to one refund address, the second paid one lovelace short (control)" "$work/two-returns-the-second-short.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
# the payer's own refund address: nothing is owed, whatever the amount
derive "$work/request-refund-is-payer-tagged.ttl" "$work/request-refund-is-payer-short.ttl" "$refund_lovelace_line $((refund_lovelace - 1)) /"
expect "$payment_name, the request names the payer's own address as its refund address, any amount" passes "$work/nothing-but-payments" "$payment_overlay" "$work/request-refund-is-payer-short.ttl"
# The configuration record of the overlay's registry: without it the amount cannot be judged, and the return is reported, not accepted on a guess. The record is at the application script of the deployment with no stake part, holds the
# one token the overlay names as ckeri.registry-configuration (the application's policy and the name derived from the registry) and nothing else besides lovelace, and carries the configuration datum (constructor 0 of the parameters and
# the checkpoint credential, or constructor 2 of a joint registry's). The request names its registry in its datum, and it is the registry the overlay names.
config_block="/^_:${tx_prefix}_resolvedReferenceInput2 a cardano:Output/,/^\$/"
derive "$payment" "$work/config-unresolved.ttl" "/cardano:resolvedTo _:${tx_prefix}_resolvedReferenceInput2 \\./d"
expect_pairs "$payment_name, the configuration reference input not resolved (control)" "$work/config-unresolved.ttl" "$payment_overlay" "tx=$(kind_of "$m_config_unread")"
derive "$payment" "$work/config-no-datum.ttl" "$config_block s/cardano:hasDatum /cardano:hasDatumHidden /"
expect_pairs "$payment_name, the configuration record with no datum (control)" "$work/config-no-datum.ttl" "$payment_overlay" "tx=$(kind_of "$m_config_unread")"
derive "$payment" "$work/config-another-constructor.ttl" "/^${config_datum} a cardano:PlutusConstr/{n;s/constrIndex 0/constrIndex 1/}"
expect_pairs "$payment_name, the configuration record of another constructor (control)" "$work/config-another-constructor.ttl" "$payment_overlay" "tx=$(kind_of "$m_config_unread")"
derive "$payment" "$work/config-no-token.ttl" "$config_block s/cardano:hasAsset /cardano:hasAssetHidden /"
expect_pairs "$payment_name, the configuration record holding no token (control)" "$work/config-no-token.ttl" "$payment_overlay" "tx=$(kind_of "$m_config_unread")"
derive "$payment" "$work/config-elsewhere.ttl" "$config_block s/cardano:atAddress [^ ;.]*/cardano:atAddress $payee_address/"
expect_pairs "$payment_name, the configuration record at another address than the application's (control)" "$work/config-elsewhere.ttl" "$payment_overlay" "tx=$(kind_of "$m_config_unread")"
# a joint registry's record (constructor 2, three fields) is read the same way
joint="$work/config-joint.ttl"
derive "$payment" "$joint" "/^${config_datum} a cardano:PlutusConstr/{n;s/constrIndex 0 ;/constrIndex 2 ;\\n  cardano:hasField ${config_datum}_f2 ;/}"
printf '\n%s_f2 cardano:fieldIndex 2 ;\n  cardano:fieldValue %s_f2v .\n\n%s_f2v a cardano:PlutusInteger ;\n  cardano:integerValue 0 .\n' "$config_datum" "$config_datum" "$config_datum" >>"$joint"
expect "$payment_name, a joint registry's configuration record" passes "$work/nothing-but-payments" "$payment_overlay" "$joint"
derive "$joint" "$work/config-joint-short.ttl" "$refund_lovelace_line $((refund_lovelace - 1)) /"
expect_pairs "$payment_name, a joint registry's configuration record and a refund short by one (control)" "$work/config-joint-short.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
# Another registry of the same deployment has its own record, at the same script, with its own token: registry B. Its record does not stand for this registry's, and beside this registry's it changes nothing.
application_hash=$(awk '/^_:ckeri_application a cardano:Identifier/ { f = 1 } f && /bytesHex/ { gsub(/[";]/, "", $2); print $2; exit }' "$payment_overlay")
configuration_token=$(awk '/rdfs:label "ckeri.registry-configuration"/ { f = 1 } f && /bytesHex/ { gsub(/[";]/, "", $2); print $2; exit }' "$payment_overlay")
if ! grep -q "cardano:bytesHex \"$configuration_token\"" "$payment"; then
    echo "FAIL the token the overlay names for the configuration record is not in $payment_name: '$configuration_token'" >&2
    exit 2
fi
other_name=$(printf 'b%.0s' $(seq 64))
registry_b_token=${application_hash}${other_name}
record_address=$(sed -n "${config_block}p" "$payment" | grep -o 'cardano:atAddress [^ ;.]*' | cut -d' ' -f2)
# registry_b_record FILE OUT TIP: the file with a second reference input resolved to registry B's record, whole: its own lovelace, token and datum, with the tip TIP
registry_b_record() {
    cat "$1" >"$2"
    {
        printf '\n<urn:cardano:tx:%s> cardano:hasReferenceInput _:b_input .\n\n_:b_input a cardano:Input ;\n  cardano:resolvedTo _:b_record .\n' "$tx_prefix"
        printf '\n_:b_record a cardano:Output ;\n  cardano:atAddress %s ;\n  cardano:lovelace 3000000 ;\n  cardano:hasAssetValue _:b_assets ;\n  cardano:hasAsset _:b_asset ;\n  cardano:hasDatum _:b_datum .\n' "$record_address"
        printf '\n_:b_assets rdf:first _:b_asset ;\n  rdf:rest rdf:nil .\n\n_:b_asset a cardano:Asset ;\n  cardano:hasIdentifier <urn:cardano:id:AssetClass:%s> ;\n  cardano:quantity 1 .\n' "$registry_b_token"
        printf '\n<urn:cardano:id:AssetClass:%s> a cardano:Identifier ;\n  cardano:leafType "AssetClass" ;\n  cardano:bytesHex "%s" ;\n  cardano:hasPolicy <urn:cardano:id:Policy:%s> .\n' "$registry_b_token" "$registry_b_token" "$application_hash"
        printf '\n_:b_datum a cardano:Datum ;\n  cardano:hasPlutusData _:b_data .\n\n_:b_data a cardano:PlutusConstr ;\n  cardano:constrIndex 0 ;\n  cardano:hasField _:b_parameters ;\n  cardano:hasField _:b_credential .\n'
        printf '\n_:b_parameters cardano:fieldIndex 0 ;\n  cardano:fieldValue _:b_parameters_value .\n\n_:b_parameters_value a cardano:PlutusConstr ;\n  cardano:constrIndex 0 ;\n  cardano:hasField _:b_tip .\n'
        printf '\n_:b_tip cardano:fieldIndex 1 ;\n  cardano:fieldValue _:b_tip_value .\n\n_:b_tip_value a cardano:PlutusInteger ;\n  cardano:integerValue %s .\n' "$3"
        printf '\n_:b_credential cardano:fieldIndex 1 ;\n  cardano:fieldValue _:b_credential_value .\n\n_:b_credential_value a cardano:PlutusConstr ;\n  cardano:constrIndex 1 .\n'
    } >>"$2"
}
# B's record alone, the refund exact for B's tip, which is one lovelace smaller
registry_b_record "$payment" "$work/b-record.ttl" "$((minimum_tip - 1))"
derive "$work/b-record.ttl" "$work/b-record-alone.ttl" "s/cardano:resolvedTo _:${tx_prefix}_resolvedReferenceInput2 \\./cardano:resolvedTo _:b_record ./" "$refund_lovelace_line $((refund_lovelace + 1)) /"
expect_pairs "$payment_name, another registry's configuration record alone, the refund exact for its tip (control)" "$work/b-record-alone.ttl" "$payment_overlay" "tx=$(kind_of "$m_config_unread")"
expect "$payment_name, another registry's configuration record beside this registry's, the refund exact for this registry's tip" passes "$work/nothing-but-payments" "$payment_overlay" "$work/b-record.ttl"
derive "$work/b-record.ttl" "$work/b-record-beside-refund-for-b.ttl" "$refund_lovelace_line $((refund_lovelace + 1)) /"
expect_pairs "$payment_name, another registry's configuration record beside this registry's, the refund exact for the other tip (control)" "$work/b-record-beside-refund-for-b.ttl" "$payment_overlay" "tx=$(kind_of "$m_refund_amount")"
# the request names another registry than the overlay's: its state token's name, or its state policy
derive "$payment" "$work/request-other-registry-name.ttl" "/^_:[0-9a-f]*${resolved_datum}_f0v_f0v_f1v a cardano:PlutusBytes/{n;s/\"[0-9a-f]*\"/\"$other_name\"/}"
expect_pairs "$payment_name, the request names a registry of another name than the overlay's (control)" "$work/request-other-registry-name.ttl" "$payment_overlay" "tx=$(kind_of "$m_other_registry")"
derive "$payment" "$work/request-other-registry-policy.ttl" "/^_:[0-9a-f]*${resolved_datum}_f0v_f0v_f0v a cardano:PlutusBytes/{n;s/\"[0-9a-f]*\"/\"$application_hash\"/}"
expect_pairs "$payment_name, the request names a registry of another state policy than the overlay's (control)" "$work/request-other-registry-policy.ttl" "$payment_overlay" "tx=$(kind_of "$m_other_registry")"
# an overlay that does not name the configuration token, as an older `ckeri` wrote it
derive "$payment_overlay" "$work/overlay-without-token.ttl" "/^:ckeri_registry_configuration /,/\\.\$/d" "/^_:ckeri_registry_configuration /,/\\.\$/d"
expect_pairs "$payment_name, an overlay that does not name the configuration token (control)" "$payment" "$work/overlay-without-token.ttl" "tx=$(kind_of "$m_overlay_token")"
derive "$payment_overlay" "$work/overlay-older.ttl" "/^_\\?:ckeri_registry[a-z_]* /,/\\.\$/d"
expect_pairs "$payment_name, an overlay with none of the registry's tokens, as an older ckeri wrote it (control)" "$payment" "$work/overlay-older.ttl" "tx=$(kind_of "$m_overlay_token")"
# The conviction as built is reported for its commitment deposit refund alone (output 0). Its payment to the convictor (output 1) is judged by its action: the repayment names the checkpoint input and is paid to the key the action names.
conviction=$fixtures/checkpoint-convict.unaltered.ttl
conviction_overlay=$(joined checkpoint-convict)
printf '0\n' >"$work/conviction.expected"
printf '0\n1\n' >"$work/conviction.moved.expected"
expect_outputs "checkpoint-convict, the payment to the convictor as built" exactly "$work/nothing-but-payments" "$conviction_overlay" "$conviction" "$work/conviction.expected"
# The opening of a commitment that names another key than the one that pays (a transaction a local network accepted): reported for the commitment (output 0) and nothing else. The rule lets no output
# reach the commitment script, so it reports every opening; the day it lets one through it must read the key the commitment names, and this case must still be reported.
opening=$rules/fixtures/commitment-for-another/opening.ttl
printf '0\n' >"$work/opening.expected"
# the conviction's overlay, and the commitment script of this opening named as an overlay written today names it
commitment_script=$(perl -0ne '/<urn:cardano:utxo:[0-9a-f]+:0> a cardano:Output .*?cardano:atAddress _:70([0-9a-f]{56})Addr/s && print $1' "$opening")
[ "${#commitment_script}" -eq 56 ] || { echo "FAIL the commitment of $opening is at no script" >&2; exit 2; }
{
    cat "$conviction_overlay"
    printf '\n:ckeri_bounty_commitment a cardano:Entity ;\n  rdfs:label "ckeri.bounty-commitment" ;\n  cardano:hasIdentifier _:ckeri_bounty_commitment .\n\n'
    printf '_:ckeri_bounty_commitment a cardano:Identifier ;\n  cardano:leafType "PaymentScript" ;\n  cardano:bytesHex "%s" .\n' "$commitment_script"
} >"$work/opening.overlay.ttl"
expect_outputs "the opening of a commitment that names another key" exactly "$work/nothing-but-payments" "$work/opening.overlay.ttl" "$opening" "$work/opening.expected"
expect "the opening of a commitment that names another key, under a rule that never fires (control)" passes "$work/no-rules" "$work/opening.overlay.ttl" "$opening"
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
derive "$payment" "$work/payee-other-script.ttl" "/^_:${tx_prefix}_resolvedInput1 a cardano:Output/,/^\$/ s|cardano:atAddress $request_address |cardano:atAddress _:other_script_input |"
printf '\n_:other_script_input a cardano:Address ;\n  cardano:hasPaymentCredential _:other_script_input_credential .\n\n_:other_script_input_credential a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:PaymentScript:f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a> .\n\n<urn:cardano:id:PaymentScript:f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a> a cardano:Identifier ;\n  cardano:leafType "PaymentScript" ;\n  cardano:bytesHex "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a" .\n' >>"$work/payee-other-script.ttl"
expect_message "$payment_name, the repaid input at another script than the application's, with the same action constructor (control)" "$m_wrong_input" "$work/payee-other-script.ttl"
derive "$payment" "$work/payee-unresolved.ttl" '/cardano:resolvedTo/d'
expect_message "$payment_name, the repaid input not resolved in the graph (control)" "$m_wrong_input" "$work/payee-unresolved.ttl"
derive "$payment" "$work/payee-other-constructor-action.ttl" 's/cardano:constrIndex 1 \.$/cardano:constrIndex 2 ./'
expect_message "$payment_name, the repaid input spent with an action of another constructor and no field (control)" "$m_wrong_input" "$work/payee-other-constructor-action.ttl"
derive "$conviction" "$work/convict-other-script.ttl" '/^# The output the input 3 spends, resolved/,$ s/f9020f8b41f379bd4a5956ecd7e418974522aaaf32f834dcd32bfc9f/ed4886fb366fa3171ad26aad950b72e89a24f5006546b7180b4b6e59/g'
expect_pairs "checkpoint-convict, the checkpoint input resolved at the application script, with the conviction's action (control)" "$work/convict-other-script.ttl" "$conviction_overlay" "0=nodatum 1=wronginput"
# The checkpoint refund of a conviction (issue 935). A conviction owes the checkpoint's refund to the address the checkpoint committed (`Live.refund_to`, field 6 of the live datum of
# onchain/lib/cardano_keri/checkpoint/datum.ak: the ledger bytes of an address), the output that names the checkpoint input the conviction spends and is not the convictor's. The graph gives an address's ledger bytes
# (`cardano:addressBytesHex`) and the datum of the spent checkpoint, so the two are compared by plain equality. The fixture's checkpoint committed the payer's own address, where the payout of output 3 is; the
# controls below commit another address, move the payout, and change the datum. A claimed checkpoint (constructor 2) also owes its claim's stake to the claimant, an output that names it too.
convict_payer=$(awk '/rdfs:label "signer.payer"/ { found = 1 } found && /bytesHex/ { gsub(/[";]/, "", $2); print $2; exit }' "$conviction_overlay")
committed_refund=60${convict_payer}
checkpoint_datum_node=$(grep -E '^_:[0-9a-f]+_plutusData_resolvedInputDatum[0-9]+ a cardano:PlutusConstr' "$conviction" | cut -d' ' -f1)
if [ -z "$checkpoint_datum_node" ] || ! grep -q "^_:[0-9a-f]*_resolvedInput[0-9]* a cardano:Output ;\$" "$conviction"; then
    echo "FAIL the datum of the checkpoint checkpoint-convict spends was not read" >&2
    exit 2
fi
checkpoint_refund_node=${checkpoint_datum_node}_f0v_f6v
if ! sed -n "/^$checkpoint_refund_node a cardano:PlutusBytes/,/^\$/p" "$conviction" | grep -q "cardano:bytesHex \"$committed_refund\""; then
    echo "FAIL the refund address of the checkpoint checkpoint-convict spends is not the payer's address bytes $committed_refund" >&2
    exit 2
fi
refund_address=$(perl -0ne 'print $1 if /<urn:cardano:utxo:[0-9a-f]+:3> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress (\S+) ;/' "$conviction")
# address_node NAME KIND HASH BYTES: an address node whose ledger bytes are BYTES, at a credential of KIND (PaymentKey or PaymentScript) and HASH
address_node() {
    printf '\n_:%s a cardano:Address ;\n  cardano:addressBytesHex "%s" ;\n  cardano:hasPaymentCredential _:%s_credential .\n\n_:%s_credential a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:%s:%s> .\n\n<urn:cardano:id:%s:%s> a cardano:Identifier ;\n  cardano:leafType "%s" ;\n  cardano:bytesHex "%s" .\n' "$1" "$4" "$1" "$1" "$2" "$3" "$2" "$3" "$2" "$3"
}
output_at() { # FILE OUT INDEX NODE: the output INDEX of the file at the address node
    perl -0pe 's/(<urn:cardano:utxo:[0-9a-f]+:'"$3"'> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:atAddress )\S+( ;)/$1'"$4"'$2/' "$1" >"$2"
    if cmp -s "$1" "$2"; then
        echo "FAIL the derivation of $2 from $1 changed nothing" >&2
        exit 2
    fi
}
# commit_refund FILE OUT BYTES: the checkpoint datum committing BYTES
commit_refund() {
    derive "$1" "$2" "/^$checkpoint_refund_node a cardano:PlutusBytes/,/^\$/ s/cardano:bytesHex \"$committed_refund\"/cardano:bytesHex \"$3\"/"
}
stranger_key=abababababababababababababababababababababababababababab
committed_key=cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd
output_at "$conviction" "$work/convict-refund-moved.ttl" 3 _:moved
address_node moved PaymentKey $stranger_key 60$stranger_key >>"$work/convict-refund-moved.ttl"
expect_pairs "checkpoint-convict, the checkpoint refund moved to a stranger's key, the datum unchanged (control)" "$work/convict-refund-moved.ttl" "$conviction_overlay" "0=nodatum 3=checkpointrefund tx=checkpointmissing"
commit_refund "$conviction" "$work/convict-committed-elsewhere.ttl" "60$committed_key"
expect_pairs "checkpoint-convict, the checkpoint committed another address than the payout is at, which is the payer's (control)" "$work/convict-committed-elsewhere.ttl" "$conviction_overlay" "0=nodatum tx=checkpointmissing"
output_at "$work/convict-committed-elsewhere.ttl" "$work/convict-paid-at-committed.ttl" 3 _:committed
address_node committed PaymentKey $committed_key 60$committed_key >>"$work/convict-paid-at-committed.ttl"
expect_pairs "checkpoint-convict, the checkpoint refund at the address the checkpoint committed" "$work/convict-paid-at-committed.ttl" "$conviction_overlay" "0=nodatum"
# the same bytes are compared, not the credential: the key at another network, and a script of the same bytes, are other addresses
derive "$work/convict-paid-at-committed.ttl" "$work/convict-committed-other-network.ttl" "/^$checkpoint_refund_node a cardano:PlutusBytes/,/^\$/ s/cardano:bytesHex \"60$committed_key\"/cardano:bytesHex \"61$committed_key\"/"
expect_pairs "checkpoint-convict, the checkpoint committed the same key on the main network (control)" "$work/convict-committed-other-network.ttl" "$conviction_overlay" "0=nodatum 3=checkpointrefund tx=checkpointmissing"
output_at "$work/convict-committed-elsewhere.ttl" "$work/convict-paid-at-script.ttl" 3 _:script
address_node script PaymentScript $committed_key 70$committed_key >>"$work/convict-paid-at-script.ttl"
expect_pairs "checkpoint-convict, the checkpoint refund at a script of the bytes of the committed key (control)" "$work/convict-paid-at-script.ttl" "$conviction_overlay" "0=nodatum 3=checkpointrefund tx=checkpointmissing"
# the payer's change carrying the repayment datum of the checkpoint, beside a refund paid at the committed address, is not reported (as the change of a return is not)
change_datum=$(perl -0ne 'print $1 if /<urn:cardano:utxo:[0-9a-f]+:3> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:hasDatum (\S+) \./' "$conviction")
derive "$work/convict-paid-at-committed.ttl" "$work/convict-change-tagged.ttl" "/^<urn:cardano:utxo:[0-9a-f]*:4> a cardano:Output/,/\\.\$/ s/cardano:atAddress \\($refund_address\\) ;/cardano:atAddress \\1 ;\\n  cardano:hasDatum $change_datum ;/"
expect_pairs "checkpoint-convict, the payer's change carrying the datum beside the refund at the committed address" "$work/convict-change-tagged.ttl" "$conviction_overlay" "0=nodatum"
derive "$conviction" "$work/convict-datum-absent.ttl" "/cardano:hasDatum _:[0-9a-f]*_resolvedInputDatum/ s/cardano:hasDatum /cardano:hasDatumHidden /"
expect_pairs "checkpoint-convict, the datum of the checkpoint not given by the graph (control)" "$work/convict-datum-absent.ttl" "$conviction_overlay" "0=nodatum 3=checkpointunread"
derive "$conviction" "$work/convict-datum-other.ttl" "/^$checkpoint_datum_node a cardano:PlutusConstr/{n;s/constrIndex 1/constrIndex 3/}"
expect_pairs "checkpoint-convict, the datum of the checkpoint of another constructor (control)" "$work/convict-datum-other.ttl" "$conviction_overlay" "0=nodatum 3=checkpointunread"
# The refund is required when the graph shows that something is owed: what the checkpoint input holds, less what the convicted output keeps, less the convictor's payment, less a claim's stake. The captured input holds 6 ada more than the first two.
input_block='/^_:[0-9a-f]*_resolvedInput[0-9] a cardano:Output/,/^$/'
holding() { # FILE OUT LOVELACE: the checkpoint input holding LOVELACE
    derive "$1" "$2" "$input_block s/cardano:lovelace 58000000 /cardano:lovelace $3 /"
}
unnamed() { # FILE OUT: the refund output with no datum, so that no output at the committed address names the checkpoint
    derive "$1" "$2" "/^<urn:cardano:utxo:[0-9a-f]*:3> a cardano:Output/,/\\.\$/ s/cardano:hasDatum /cardano:hasDatumHidden /"
}
unnamed "$conviction" "$work/convict-refund-unpaid.ttl"
expect_pairs "checkpoint-convict, no output at the committed address names the checkpoint, and a refund is owed (control)" "$work/convict-refund-unpaid.ttl" "$conviction_overlay" "0=nodatum tx=checkpointmissing"
holding "$work/convict-refund-unpaid.ttl" "$work/convict-nothing-owed.ttl" 52000000
expect_pairs "checkpoint-convict, no refund output when nothing is owed" "$work/convict-nothing-owed.ttl" "$conviction_overlay" "0=nodatum"
# A claimed checkpoint: the datum is constructor 2 of the claimed form, the live record and the claim (the claimant's address bytes first, its stake fourth). The stake is paid to the claimant in outputs that name the spent checkpoint, and
# to the claimant's address only that amount passes; it never stands in for the refund.
claimant_key=efefefefefefefefefefefefefefefefefefefefefefefefefefefef
claim_stake=3000000
claimed() { # FILE OUT FORM CLAIMANT STAKE: the datum of the file as a claimed (FORM 0) or suspended (FORM 1) one, its second record holding CLAIMANT and STAKE
    derive "$1" "$2" "/^$checkpoint_datum_node a cardano:PlutusConstr/{n;s/constrIndex 1/constrIndex 2/}" "/^${checkpoint_datum_node}_f0 cardano:fieldIndex 0 /,/^\$/ s/cardano:fieldValue ${checkpoint_datum_node}_f0v \\./cardano:fieldValue ${checkpoint_datum_node}_form ./"
    {
        printf '\n%s_form a cardano:PlutusConstr ;\n  cardano:constrIndex %s ;\n  cardano:hasField %s_form0 ;\n  cardano:hasField %s_form1 .\n' "$checkpoint_datum_node" "$3" "$checkpoint_datum_node" "$checkpoint_datum_node"
        printf '\n%s_form0 cardano:fieldIndex 0 ;\n  cardano:fieldValue %s_f0v .\n\n%s_form1 cardano:fieldIndex 1 ;\n  cardano:fieldValue %s_record .\n' "$checkpoint_datum_node" "$checkpoint_datum_node" "$checkpoint_datum_node" "$checkpoint_datum_node"
        printf '\n%s_record a cardano:PlutusConstr ;\n  cardano:constrIndex 0 ;\n  cardano:hasField %s_record0 ;\n  cardano:hasField %s_record4 .\n\n%s_record0 cardano:fieldIndex 0 ;\n  cardano:fieldValue %s_claimant .\n' "$checkpoint_datum_node" "$checkpoint_datum_node" "$checkpoint_datum_node" "$checkpoint_datum_node" "$checkpoint_datum_node"
        printf '\n%s_record4 cardano:fieldIndex 4 ;\n  cardano:fieldValue %s_stake .\n\n%s_stake a cardano:PlutusInteger ;\n  cardano:integerValue %s .\n' "$checkpoint_datum_node" "$checkpoint_datum_node" "$checkpoint_datum_node" "$5"
        printf '\n%s_claimant a cardano:PlutusBytes ;\n  cardano:bytesHex "%s" .\n' "$checkpoint_datum_node" "$4"
    } >>"$2"
}
conviction_tx_id=$(grep -o '^<urn:cardano:tx:[0-9a-f]*> a cardano:Transaction' "$conviction" | head -1 | sed 's/^<urn:cardano:tx://; s/>.*//')
stake_output() { # FILE INDEX LOVELACE ADDRESS [DATUM]: one more output of the file, at ADDRESS, holding LOVELACE and naming the checkpoint
    printf '\n<urn:cardano:tx:%s> cardano:hasOutput <urn:cardano:utxo:%s:%s> .\n\n<urn:cardano:utxo:%s:%s> a cardano:Output ;\n  cardano:hasIndex %s ;\n  cardano:atAddress %s ;\n  cardano:lovelace %s ;\n  cardano:hasDatum %s .\n' "$conviction_tx_id" "$conviction_tx_id" "$2" "$conviction_tx_id" "$2" "$2" "$4" "$3" "${5:-$change_datum}" >>"$1"
}
claimant_at() { # FILE: the claimant's address node
    address_node claimant_address PaymentKey $claimant_key 60$claimant_key >>"$1"
}
holding "$work/convict-paid-at-committed.ttl" "$work/convict-held-with-stake.ttl" $((58000000 + claim_stake))
claimed "$work/convict-held-with-stake.ttl" "$work/convict-claimed.ttl" 0 "60$claimant_key" $claim_stake
claimant_paid() { # OUT LOVELACE...: the claimed conviction with one output of each LOVELACE at the claimant's address
    local out=$1 index=9 amount
    shift
    cat "$work/convict-claimed.ttl" >"$out"
    claimant_at "$out"
    for amount in "$@"; do
        stake_output "$out" $index "$amount" _:claimant_address
        index=$((index + 1))
    done
}
claimant_paid "$work/convict-claimed-stake.ttl" $claim_stake
expect_pairs "checkpoint-convict, a claimed checkpoint, the refund and the claim's stake each at its own address" "$work/convict-claimed-stake.ttl" "$conviction_overlay" "0=nodatum"
claimant_paid "$work/convict-claimed-stake-split.ttl" $((claim_stake - 1000000)) 1000000
expect_pairs "checkpoint-convict, a claimed checkpoint, the stake in two outputs that add up to it" "$work/convict-claimed-stake-split.ttl" "$conviction_overlay" "0=nodatum"
claimant_paid "$work/convict-claimed-stake-short.ttl" $((claim_stake - 1))
expect_pairs "checkpoint-convict, a claimed checkpoint, the stake short by one lovelace (control)" "$work/convict-claimed-stake-short.ttl" "$conviction_overlay" "0=nodatum tx=claimantstake"
claimant_paid "$work/convict-claimed-stake-over.ttl" $((claim_stake + 1))
expect_pairs "checkpoint-convict, a claimed checkpoint, the stake over by one lovelace (control)" "$work/convict-claimed-stake-over.ttl" "$conviction_overlay" "0=nodatum tx=claimantstake"
output_at "$work/convict-claimed-stake.ttl" "$work/convict-claimed-refund-to-claimant.ttl" 3 _:claimant_address
expect_pairs "checkpoint-convict, a claimed checkpoint, the refund moved to the claimant (control)" "$work/convict-claimed-refund-to-claimant.ttl" "$conviction_overlay" "0=nodatum tx=claimantstake tx=checkpointmissing"
# a stake as large as the refund: the refund moved to the claimant passes for the stake and is still missing
holding "$work/convict-paid-at-committed.ttl" "$work/convict-held-with-equal-stake.ttl" 64000000
claimed "$work/convict-held-with-equal-stake.ttl" "$work/convict-claimed-equal.ttl" 0 "60$claimant_key" 6000000
claimant_at "$work/convict-claimed-equal.ttl"
output_at "$work/convict-claimed-equal.ttl" "$work/convict-claimed-equal-moved.ttl" 3 _:claimant_address
expect_pairs "checkpoint-convict, a claimed checkpoint whose stake equals the refund, the refund moved to the claimant (control)" "$work/convict-claimed-equal-moved.ttl" "$conviction_overlay" "0=nodatum tx=checkpointmissing"
# a claimant who is the refund address is paid both there
claimed "$work/convict-held-with-stake.ttl" "$work/convict-claimant-is-refund.ttl" 0 "60$committed_key" $claim_stake
stake_output "$work/convict-claimant-is-refund.ttl" 9 $claim_stake _:committed
expect_pairs "checkpoint-convict, a claimed checkpoint whose claimant is the committed address, paid the refund and the stake there" "$work/convict-claimant-is-refund.ttl" "$conviction_overlay" "0=nodatum"
# on the capture as built, whose refund output is at the payer's address, so that the output left unnamed is not reported for itself
holding "$conviction" "$work/convict-payer-held-with-stake.ttl" $((58000000 + claim_stake))
claimed "$work/convict-payer-held-with-stake.ttl" "$work/convict-payer-claimed.ttl" 0 "60$claimant_key" $claim_stake
claimant_at "$work/convict-payer-claimed.ttl"
stake_output "$work/convict-payer-claimed.ttl" 9 $claim_stake _:claimant_address
unnamed "$work/convict-payer-claimed.ttl" "$work/convict-claimed-refund-unpaid.ttl"
expect_pairs "checkpoint-convict, a claimed checkpoint, the stake paid and the refund owed not paid (control)" "$work/convict-claimed-refund-unpaid.ttl" "$conviction_overlay" "0=nodatum tx=checkpointmissing"
derive "$work/convict-claimed-refund-unpaid.ttl" "$work/convict-claimed-nothing-owed.ttl" "$input_block s/cardano:lovelace $((58000000 + claim_stake)) /cardano:lovelace $((52000000 + claim_stake)) /"
expect_pairs "checkpoint-convict, a claimed checkpoint with no refund owed, the stake alone" "$work/convict-claimed-nothing-owed.ttl" "$conviction_overlay" "0=nodatum"
cat "$work/convict-claimed.ttl" >"$work/convict-claimed-stake-stranger.ttl"
address_node moved PaymentKey $stranger_key 60$stranger_key >>"$work/convict-claimed-stake-stranger.ttl"
stake_output "$work/convict-claimed-stake-stranger.ttl" 9 $claim_stake _:moved
expect_pairs "checkpoint-convict, a claimed checkpoint, an output naming it at an address that is neither the committed one nor the claimant's (control)" "$work/convict-claimed-stake-stranger.ttl" "$conviction_overlay" "0=nodatum 9=checkpointrefund"
# a suspended checkpoint owes no stake
claimed "$work/convict-paid-at-committed.ttl" "$work/convict-suspended.ttl" 1 "60$claimant_key" $claim_stake
expect_pairs "checkpoint-convict, a suspended checkpoint, the refund at the committed address" "$work/convict-suspended.ttl" "$conviction_overlay" "0=nodatum"
cat "$work/convict-suspended.ttl" >"$work/convict-suspended-claimant.ttl"
claimant_at "$work/convict-suspended-claimant.ttl"
stake_output "$work/convict-suspended-claimant.ttl" 9 $claim_stake _:claimant_address
expect_pairs "checkpoint-convict, a suspended checkpoint, the same payment at the claimant's address (control)" "$work/convict-suspended-claimant.ttl" "$conviction_overlay" "0=nodatum 9=checkpointrefund"
# The payer's own change is never a finding by itself (`returnsTo` drops every output to the payer, whatever its datum): committed elsewhere, output 3 is the payer's change carrying the datum.
holding "$work/convict-committed-elsewhere.ttl" "$work/convict-payer-change-nothing-owed.ttl" 52000000
expect_pairs "checkpoint-convict, no refund owed, the payer's change carrying the datum, another address committed" "$work/convict-payer-change-nothing-owed.ttl" "$conviction_overlay" "0=nodatum"
claimed "$work/convict-payer-change-nothing-owed.ttl" "$work/convict-payer-change-suspended.ttl" 1 "60$claimant_key" $claim_stake
expect_pairs "checkpoint-convict, a suspended checkpoint, no refund owed, the payer's change carrying the datum, another address committed" "$work/convict-payer-change-suspended.ttl" "$conviction_overlay" "0=nodatum"
claimed "$work/convict-committed-elsewhere.ttl" "$work/convict-suspended-refund-at-payer.ttl" 1 "60$claimant_key" $claim_stake
expect_pairs "checkpoint-convict, a suspended checkpoint, a refund owed and the only one at the payer's address, another address committed (control)" "$work/convict-suspended-refund-at-payer.ttl" "$conviction_overlay" "0=nodatum tx=checkpointmissing"
# a claimant who is the payer: the payer's change is not part of the claimant's sum
holding "$work/convict-change-tagged.ttl" "$work/convict-payer-is-claimant-held.ttl" $((58000000 + claim_stake))
claimed "$work/convict-payer-is-claimant-held.ttl" "$work/convict-payer-is-claimant.ttl" 0 "$committed_refund" $claim_stake
stake_output "$work/convict-payer-is-claimant.ttl" 9 $claim_stake "$refund_address"
expect_pairs "checkpoint-convict, a claimed checkpoint whose claimant is the payer, the payer's change carrying the datum" "$work/convict-payer-is-claimant.ttl" "$conviction_overlay" "0=nodatum"

# Only an output of exactly the repayment's shape counts as a payment: no field more at either level of the datum, no token, no stake part, no pointer.
repayment_data=$(sed -n "/^$change_datum a cardano:Datum/,/^\$/p" "$conviction" | grep -o 'hasPlutusData [^ ]*' | cut -d' ' -f2)
loose_datum() { # FILE NAME LEVEL: one more datum in the file, the repayment's with a field more (LEVEL outer: beside the named input; inner: inside it)
    local extra=_:$2_extra
    printf '\n_:%s a cardano:Datum ;\n  cardano:hasPlutusData _:%s_data .\n\n%s cardano:fieldValue %s_value .\n\n%s_value a cardano:PlutusInteger ;\n  cardano:integerValue 7 .\n' "$2" "$2" "$extra" "$extra" "$extra" >>"$1"
    if [ "$3" = outer ]; then
        printf '\n%s cardano:fieldIndex 1 .\n\n_:%s_data a cardano:PlutusConstr ;\n  cardano:constrIndex 3 ;\n  cardano:hasField %s_f0 ;\n  cardano:hasField %s .\n' "$extra" "$2" "$repayment_data" "$extra" >>"$1"
    else
        printf '\n%s cardano:fieldIndex 2 .\n\n_:%s_data a cardano:PlutusConstr ;\n  cardano:constrIndex 3 ;\n  cardano:hasField _:%s_f0 .\n\n_:%s_f0 cardano:fieldIndex 0 ;\n  cardano:fieldValue _:%s_named .\n\n_:%s_named a cardano:PlutusConstr ;\n  cardano:constrIndex 0 ;\n  cardano:hasField %s_f0v_f0 ;\n  cardano:hasField %s_f0v_f1 ;\n  cardano:hasField %s .\n' "$extra" "$2" "$2" "$2" "$2" "$2" "$repayment_data" "$repayment_data" "$extra" >>"$1"
    fi
}
for level in outer inner; do
    derive "$conviction" "$work/convict-refund-loose-$level.ttl" "/^<urn:cardano:utxo:[0-9a-f]*:3> a cardano:Output/,/\\.\$/ s/cardano:hasDatum $change_datum /cardano:hasDatum _:loose /"
    loose_datum "$work/convict-refund-loose-$level.ttl" loose $level
    expect_pairs "checkpoint-convict, the only refund, at the payer's committed address, with a field more in the $level part of its datum (control)" "$work/convict-refund-loose-$level.ttl" "$conviction_overlay" "0=nodatum tx=checkpointmissing"
    claimant_paid "$work/convict-claimant-loose-$level.ttl" $((claim_stake - 1000000))
    stake_output "$work/convict-claimant-loose-$level.ttl" 10 1000000 _:claimant_address _:loose
    loose_datum "$work/convict-claimant-loose-$level.ttl" loose $level
    expect_pairs "checkpoint-convict, a claimed checkpoint, the stake completed by an output with a field more in the $level part of its datum (control)" "$work/convict-claimant-loose-$level.ttl" "$conviction_overlay" "0=nodatum 10=otherdatum tx=claimantstake"
done
with_token() { # FILE INDEX: the output INDEX of the file also holds a token
    printf '\n<urn:cardano:utxo:%s:%s> cardano:hasAssetValue _:extra_token .\n' "$conviction_tx_id" "$2" >>"$1"
}
cat "$work/convict-paid-at-committed.ttl" >"$work/convict-second-with-token.ttl"
stake_output "$work/convict-second-with-token.ttl" 9 1000000 _:committed
with_token "$work/convict-second-with-token.ttl" 9
expect_pairs "checkpoint-convict, a second output naming the checkpoint at the committed address, carrying a token (control)" "$work/convict-second-with-token.ttl" "$conviction_overlay" "0=nodatum 9=tokenstake"
cat "$work/convict-paid-at-committed.ttl" >"$work/convict-refund-with-token.ttl"
with_token "$work/convict-refund-with-token.ttl" 3
expect_pairs "checkpoint-convict, the only refund carrying a token (control)" "$work/convict-refund-with-token.ttl" "$conviction_overlay" "0=nodatum 3=tokenstake tx=checkpointmissing"
# the committed key with a stake part the checkpoint did not commit, each address with the ledger bytes it has: another address than the committed one
for part in StakeCredential StakePointer; do
    case $part in
    StakeCredential) bytes=00$committed_key$stake reported="3=checkpointrefund" ;;
    StakePointer) bytes=40${committed_key}010000 reported="3=checkpointrefund 3=tokenstake" ;;
    esac
    derive "$work/convict-paid-at-committed.ttl" "$work/convict-refund-$part.ttl" "/^_:committed a cardano:Address/,/\.\$/ s/addressBytesHex \"60$committed_key\"/addressBytesHex \"$bytes\"/"
    printf '\n_:committed cardano:has%s _:extra_stake .\n' "$part" >>"$work/convict-refund-$part.ttl"
    expect_pairs "checkpoint-convict, the only refund at an address with a $part (control)" "$work/convict-refund-$part.ttl" "$conviction_overlay" "0=nodatum $reported tx=checkpointmissing"
done
claimant_paid "$work/convict-claimant-token.ttl" $((claim_stake - 1000000)) 1000000
with_token "$work/convict-claimant-token.ttl" 10
expect_pairs "checkpoint-convict, a claimed checkpoint, the stake completed by an output carrying a token (control)" "$work/convict-claimant-token.ttl" "$conviction_overlay" "0=nodatum 10=tokenstake tx=claimantstake"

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
# the refund output of this capture is at the same address node, so it stops being at the committed address too: the ledger bytes of the address are not the committed ones
derive "$work/convict-to-payer-key.ttl" "$work/convict-payer-staked.ttl" "s|cardano:bech32 \"$own\"|cardano:bech32 \"$with_stake\"|" "s|cardano:addressBytesHex \"60$payer\"|cardano:addressBytesHex \"00$payer$stake\"|"
cat "$work/stake-edge.ttl" >>"$work/convict-payer-staked.ttl"
sed "s|rdfs:label \"$own\"|rdfs:label \"$with_stake\"|" "$conviction_overlay" >"$work/convict-payer-staked.overlay.ttl"
if cmp -s "$conviction_overlay" "$work/convict-payer-staked.overlay.ttl"; then
    echo "FAIL the derivation of the overlay naming the payer's staked address changed nothing" >&2
    exit 2
fi
expect_pairs "checkpoint-convict, the payer is the convictor and is paid at the payer's own address with a stake credential (control)" "$work/convict-payer-staked.ttl" "$work/convict-payer-staked.overlay.ttl" "0=nodatum 1=tokenstake tx=checkpointmissing"
derive "$work/convict-to-payer-key.ttl" "$work/convict-payer-pointer.ttl" "s|cardano:bech32 \"$own\"|cardano:bech32 \"$pointer\"|"
printf '\n_:%sAddr cardano:hasStakePointer _:convict_payer_pointer .\n\n_:convict_payer_pointer a cardano:StakePointer ;\n  cardano:pointerSlot 1 ;\n  cardano:pointerTransactionIndex 0 ;\n  cardano:pointerCertificateIndex 0 .\n' "$payer" >>"$work/convict-payer-pointer.ttl"
sed "s|rdfs:label \"$own\"|rdfs:label \"$pointer\"|" "$conviction_overlay" >"$work/convict-payer-pointer.overlay.ttl"
expect_pairs "checkpoint-convict, the payer is the convictor and is paid at the payer's own address with a pointer stake reference (control)" "$work/convict-payer-pointer.ttl" "$work/convict-payer-pointer.overlay.ttl" "0=nodatum 1=tokenstake tx=checkpointmissing"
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
# the resolved input of the return and the configuration record it reads, as the graph of the payment holds them
resolved_output_of() { # GRAPH TXPREFIX ROOT [STATEMENT...]: the statements given and the blocks of the resolved output ROOT of the graph and everything it reaches
    perl -0777 -e '
        my ($t, $root, @out) = @ARGV; my $text = do { local $/; <STDIN> }; my %blocks;
        for my $b (split /\n\n+/, $text) { push @{ $blocks{$1} }, $b if $b =~ /^((?:_:|<)\S+)\s/ }
        my @queue = ($root); my %seen;
        while (my $node = shift @queue) {
            next if $seen{$node}++; next unless $blocks{$node};
            push @out, @{ $blocks{$node} };
            for my $b (@{ $blocks{$node} }) { push @queue, $1 while $b =~ /((?:_:[A-Za-z0-9_]+)|<urn:cardano:id:[^>]*>)/g }
        }
        die "no resolved output $root\n" unless @out;
        print join("\n\n", @out), "\n";' "$2" "$3" "${@:4}" <"$1"
}
# the record the return reads by reference, with the lovelace of the request set so that the refund (the payment to the convictor, 50000000) is what it owes
payment_state=$(awk '/^_:ckeri_state_program a cardano:Identifier/ { f = 1 } f && /bytesHex/ { gsub(/[";]/, "", $2); print $2; exit }' "$payment_overlay")
convict_state=$(awk '/^_:ckeri_state_program a cardano:Identifier/ { f = 1 } f && /bytesHex/ { gsub(/[";]/, "", $2); print $2; exit }' "$conviction_overlay")
{ { echo; resolved_output_of "$payment" "$tx_prefix" "_:${tx_prefix}_resolvedInput1" "_:${tx_prefix}_input1 cardano:resolvedTo _:${tx_prefix}_resolvedInput1 ."; echo; resolved_output_of "$payment" "$tx_prefix" "_:${tx_prefix}_resolvedReferenceInput2" "<urn:cardano:tx:${convict_tx}> cardano:hasReferenceInput _:return_record . _:return_record a cardano:Input ; cardano:resolvedTo _:${tx_prefix}_resolvedReferenceInput2 ."; } | sed "s/cardano:lovelace ${request_lovelace} /cardano:lovelace 50500000 /" | sed "s/${tx_prefix}/${convict_prefix}/g; s/${payment_app}/${convict_application}/g; s/${payment_state}/${convict_state}/g; s/${refund_key}/${convictor_key}/g"; } >>"$work/convict-names-repaid-input.ttl"
if ! grep -q "cardano:lovelace 50500000 " "$work/convict-names-repaid-input.ttl"; then
    echo "FAIL the lovelace of the request was not set in the composite of a conviction and a return" >&2
    exit 2
fi
composite_overlay=$work/convict-with-registry.overlay.ttl
{ cat "$conviction_overlay"; echo; sed -n '/^_\?:ckeri_registry[a-z_]* /,/\.$/p' "$payment_overlay" | sed "s/${payment_app}/${convict_application}/g; s/${payment_state}/${convict_state}/g"; } >"$composite_overlay"
expect_pairs "checkpoint-convict, the payment to the convictor naming the Reveal input, which a return repays in the same transaction (control)" "$work/convict-names-repaid-input.ttl" "$composite_overlay" "0=nodatum 1=notrepayment"
# The payout index of the action names an output of the transaction: an index past the last output, and a key of 27 bytes (no output can be at it), are each reported.
derive "$conviction" "$work/convict-action-index-past.ttl" "/^${action_f1v} a cardano:PlutusInteger/{n;s/integerValue [0-9]*/integerValue 9/}"
expect_pairs "checkpoint-convict, the payout index of the action names no output (control)" "$work/convict-action-index-past.ttl" "$conviction_overlay" "0=nodatum 1=checkpointrefund tx=missing"

# The donation (issue 899; `DonationIs`, `requiredTreasury` of lean/CardanoKeri/Signer/Statements.lean): a step gives the treasury exactly what it owes, no lovelace more and none less.
# A fold of a registration owes the registry's registration cost, a fold of a termination the request's lovelace less the minimum tip, both from the configuration record the fold reads; no other step owes anything.
# The folds here are the fixtures: registration-fold (one registration) and registration-fold-pair (two) as the command's fold builds them, termination-fold and registration-and-termination-fold made over the
# same registry. Every control differs from its fixture in one thing; the fixture itself passes in the loop above.
donation_of() {
    grep -o 'cardano:hasDonation [0-9]*' "$1" | cut -d' ' -f2
}
# expect_amounts LABEL FOUND OWED: one result of the last report says both what was found and what is owed.
expect_amounts() {
    local found="donates $2 lovelace"
    [ "$2" = nothing ] && found="donates nothing"
    if grep -qF "$found and its folds owe $3\"" "$work/report"; then
        echo "ok   $1: the report says $2 found and $3 owed"
    else
        echo "FAIL $1: the report does not say $2 found and $3 owed" >&2
        grep 'resultMessage' "$work/report" >&2 || true
        failures=$((failures + 1))
    fi
}
for fold_name in registration-fold registration-fold-pair termination-fold registration-and-termination-fold; do
    fold=$fixtures/$fold_name.unaltered.ttl
    fold_overlay=$(joined "$fold_name")
    given=$(donation_of "$fold")
    if ! [[ $given =~ ^[0-9]+$ ]]; then
        echo "FAIL the donation of $fold_name was not read: '$given'" >&2
        exit 2
    fi
    if [ "$fold_name" = registration-and-termination-fold ]; then
        cost=$(donation_of "$fixtures/registration-fold.unaltered.ttl")
        owed="$cost for the registrations and $((given - cost)) for the terminations"
    else
        owed=$given
    fi
    for found in $((given + 1)) $((given - 1)); do
        derive "$fold" "$work/$fold_name.donates-$found.ttl" "s/cardano:hasDonation $given /cardano:hasDonation $found /"
        expect_pairs "$fold_name, one lovelace from what is owed: $found (control)" "$work/$fold_name.donates-$found.ttl" "$fold_overlay" "tx=donation"
        expect_amounts "$fold_name, $found" "$found" "$owed"
    done
    derive "$fold" "$work/$fold_name.donates-nothing.ttl" "/cardano:hasDonation $given /d"
    expect_pairs "$fold_name, no donation (control)" "$work/$fold_name.donates-nothing.ttl" "$fold_overlay" "tx=donation"
    expect_amounts "$fold_name, nothing" nothing "$owed"
done
# a sum is owed: two registrations owe twice the cost, not once; a fold of both kinds owes both, and neither part alone
pair_given=$(donation_of "$fixtures/registration-fold-pair.unaltered.ttl")
derive "$fixtures/registration-fold-pair.unaltered.ttl" "$work/pair-once.ttl" "s/cardano:hasDonation $pair_given /cardano:hasDonation $((pair_given / 2)) /"
expect_pairs "registration-fold-pair, the cost of one of its two registrations (control)" "$work/pair-once.ttl" "$(joined registration-fold-pair)" "tx=donation"
mixed=$fixtures/registration-and-termination-fold.unaltered.ttl
mixed_given=$(donation_of "$mixed")
registration_given=$(donation_of "$fixtures/registration-fold.unaltered.ttl")
for part in "$registration_given" "$((mixed_given - registration_given))"; do
    derive "$mixed" "$work/mixed-part-$part.ttl" "s/cardano:hasDonation $mixed_given /cardano:hasDonation $part /"
    expect_pairs "registration-and-termination-fold, the dues of one kind only: $part (control)" "$work/mixed-part-$part.ttl" "$(joined registration-and-termination-fold)" "tx=donation"
    expect_amounts "registration-and-termination-fold, $part" "$part" "$registration_given for the registrations and $((mixed_given - registration_given)) for the terminations"
done

# Dues that cannot be read are reported and never guessed.
fold=$fixtures/registration-fold.unaltered.ttl
fold_overlay=$(joined registration-fold)
record_index=$(grep -oE '_resolvedReferenceInputDatum[0-9]+ a cardano:Datum' "$fold" | head -1 | grep -oE '[0-9]+ ' | tr -d ' ')
derive "$fold" "$work/fold-record-unread.ttl" "s/\(_refInput$record_index\) cardano:resolvedTo /\1 cardano:resolvedToHidden /"
expect_pairs "registration-fold, the configuration record is not given (control)" "$work/fold-record-unread.ttl" "$fold_overlay" "tx=duesunread"
derive "$fold" "$work/fold-spends-unread.ttl" "s/\(_input[0-9]*\) cardano:resolvedTo /\1 cardano:resolvedToHidden /"
expect_pairs "registration-fold, the spent outputs are not given (control)" "$work/fold-spends-unread.ttl" "$fold_overlay" "tx=duesunread"
without "$fold_overlay" "$work/fold-no-token.ttl" ckeri.registry-configuration
expect_pairs "registration-fold, the overlay does not name the configuration token (control)" "$fold" "$work/fold-no-token.ttl" "tx=duesunread"
derive "$fold_overlay" "$work/fold-other-registry.ttl" '/^_:ckeri_registry a cardano:Identifier/,/\.$/s/bytesHex "[0-9a-f]*"/bytesHex "00"/'
expect_pairs "registration-fold, the request names another registry than the overlay's (control)" "$fold" "$work/fold-other-registry.ttl" "tx=duesunread"
# One of the two folded requests is not given: what is owed is not the cost of the other one.
pair=$fixtures/registration-fold-pair.unaltered.ttl
derive "$pair" "$work/pair-one-unread.ttl" "0,/\(_input[0-9]*\) cardano:resolvedTo /s//\1 cardano:resolvedToHidden /"
expect_pairs "registration-fold-pair, one spent output is not given (control)" "$work/pair-one-unread.ttl" "$(joined registration-fold-pair)" "tx=duesunread"

# expect_found LABEL FOUND: the last report says the donation found, and names no amount owed.
expect_found() {
    if grep -qF "donates $2 lovelace and" "$work/report" && ! grep -q 'folds owe' "$work/report"; then
        echo "ok   $1: the report says $2 found and no amount owed"
    else
        echo "FAIL $1: the report does not say $2 found and nothing owed" >&2
        grep 'resultMessage' "$work/report" >&2 || true
        failures=$((failures + 1))
    fi
}
derive "$fold" "$work/fold-record-again.ttl" "s/\(_refInput$record_index\) cardano:resolvedTo /\1 cardano:resolvedToHidden /"
expect_pairs "registration-fold, the record is not given, the amounts (control)" "$work/fold-record-again.ttl" "$fold_overlay" "tx=duesunread"
expect_found "registration-fold, the record is not given" 1000000

# plutus NAME TERM: the triples of the Plutus term at the node _:NAME. A term is C<n>(terms) a constructor, I<n> an integer, B<hex> bytes, L a list.
plutus() {
    perl -e '
        my ($name, $term) = @ARGV;
        my $pos = 0;
        sub node {
            my ($n) = @_;
            if (substr($term, $pos) =~ /^C(\d+)\(/) {
                $pos += length($&); my $index = $1; my $i = 0;
                print "_:$n a cardano:PlutusConstr ;\n  cardano:constrIndex $index .\n";
                while (substr($term, $pos, 1) ne ")") {
                    print "_:$n cardano:hasField _:${n}f$i .\n_:${n}f$i cardano:fieldIndex $i ;\n  cardano:fieldValue _:${n}v$i .\n";
                    node("${n}v$i"); $i++;
                    $pos++ if substr($term, $pos, 1) eq ",";
                }
                $pos++;
            } elsif (substr($term, $pos) =~ /^I(\d+)/) { $pos += length($&); print "_:$n a cardano:PlutusInteger ;\n  cardano:integerValue $1 .\n" }
            elsif (substr($term, $pos) =~ /^B([0-9a-f]*)/) { $pos += length($&); print "_:$n a cardano:PlutusBytes ;\n  cardano:bytesHex \"$1\" .\n" }
            elsif (substr($term, $pos) =~ /^L/) { $pos++; print "_:$n a cardano:PlutusList .\n" }
            else { die "no term at $pos of $term\n" }
        }
        node($name);
        die "the term $term is not whole\n" unless $pos == length $term;
    ' "$1" "$2"
}
script_of() { # OVERLAY LABEL-NODE: the hash of the script the overlay names
    sed -n "/^_:$2 a cardano:Identifier/,/\.\$/s/.*bytesHex \"\([0-9a-f]*\)\".*/\1/p" "$1"
}
application_script=$(script_of "$fixtures/registration-fold-pair.overlay.ttl" ckeri_application)
pair_tx=$(grep -o '^<urn:cardano:tx:[0-9a-f]*>' "$pair" | head -1)
if [ -z "$application_script" ] || [ -z "$pair_tx" ]; then
    echo "FAIL the application script or the transaction of the pair fixture was not read" >&2
    exit 2
fi

# Two registries in one transaction, their records both there: the second request is of a registry B whose cost is 2 ADA, and the donation is the two costs, 3 ADA. The overlay names registry A, so what is
# owed is not readable, and no amount is said: a request is priced at the cost of its own registry only.
other_name=$(printf 'bb%.0s' $(seq 32))
derive "$pair" "$work/two-registries.ttl" "/_plutusData_resolvedInputDatum4_f0v_f0v_f1v a cardano:PlutusBytes/,/\.\$/s/bytesHex \"[0-9a-f]*\"/bytesHex \"$other_name\"/" \
    "s/cardano:hasDonation 2000000 /cardano:hasDonation 3000000 /"
{
    cat <<TURTLE

$pair_tx cardano:hasReferenceInput _:otherConfiguration .
_:otherConfiguration a cardano:Input ;
  cardano:resolvedTo _:otherRecord .
_:otherRecord a cardano:Output ;
  cardano:atAddress _:otherRecordAddress ;
  cardano:lovelace 3000000 ;
  cardano:hasAsset _:otherAsset ;
  cardano:hasDatum _:otherDatum .
_:otherRecordAddress a cardano:Address ;
  cardano:hasPaymentCredential _:otherRecordCredential .
_:otherRecordCredential a cardano:PaymentCredential ;
  cardano:hasIdentifier <urn:cardano:id:PaymentScript:$application_script> .
_:otherAsset cardano:quantity 1 ;
  cardano:hasIdentifier _:otherToken .
_:otherToken cardano:bytesHex "$other_name" .
_:otherDatum a cardano:Datum ;
  cardano:hasPlutusData _:otherParameters .
TURTLE
    plutus otherParameters "C0(C0(I2000000,I1000000,I90000,I0,I5000),C1(B$application_script))"
} >>"$work/two-registries.ttl"
expect_pairs "registration-fold-pair, a request of another registry, both records given and both costs donated (control)" "$work/two-registries.ttl" "$(joined registration-fold-pair)" "tx=duesunread"
expect_found "registration-fold-pair, two registries" 3000000

# Each part of the price is matched whole: a request or a record with one field more is not read, and a termination of another registry, or whose request's lovelace is not given, is not priced.
one_more_field() { # GRAPH OUT NODE INDEX: the constructor _:NODE of the graph with one field more
    cat "$1" >"$2"
    printf '\n%s cardano:hasField _:oneMore .\n_:oneMore cardano:fieldIndex %s ;\n  cardano:fieldValue _:oneMoreValue .\n_:oneMoreValue a cardano:PlutusInteger ;\n  cardano:integerValue 0 .\n' "$3" "$4" >>"$2"
}
fold_prefix=$(grep -o '^_:[0-9a-f]*_plutusData_resolvedInputDatum1_f0v ' "$fold" | head -1 | tr -d ' ')
record_datum=$(grep -o "^_:[0-9a-f]*_plutusData_resolvedReferenceInputDatum$record_index " "$fold" | head -1 | tr -d ' ')
if [ -z "$fold_prefix" ] || [ -z "$record_datum" ]; then
    echo "FAIL the request datum or the record datum of the registration fold was not found" >&2
    exit 2
fi
one_more_field "$fold" "$work/fold-request-long.ttl" "$fold_prefix" 10
expect_pairs "registration-fold, the request's datum has a field more (control)" "$work/fold-request-long.ttl" "$fold_overlay" "tx=duesunread"
one_more_field "$fold" "$work/fold-record-long.ttl" "${record_datum}_f0v" 5
expect_pairs "registration-fold, the record's parameters have a field more (control)" "$work/fold-record-long.ttl" "$fold_overlay" "tx=duesunread"
termination=$fixtures/termination-fold.unaltered.ttl
derive "$termination" "$work/termination-other.ttl" "/_plutusData_redeemerData1_f0v_f1v a cardano:PlutusBytes/,/\.\$/s/bytesHex \"[0-9a-f]*\"/bytesHex \"$other_name\"/"
expect_pairs "termination-fold, the action names another registry (control)" "$work/termination-other.ttl" "$(joined termination-fold)" "tx=duesunread"
expect_found "termination-fold, another registry" 2000000
derive "$termination" "$work/termination-no-lovelace.ttl" "s/cardano:lovelace 2500000 /cardano:lovelaceHidden 2500000 /"
expect_pairs "termination-fold, the request's lovelace is not given (control)" "$work/termination-no-lovelace.ttl" "$(joined termination-fold)" "tx=duesunread"

# Without a donation and without its spent outputs, nothing is said about a missing donation: the signer loses nothing and the chain refuses a fold that does not pay its dues.
derive "$fold" "$work/silent-fold.ttl" "s/\(_input[0-9]*\) cardano:resolvedTo /\1 cardano:resolvedToHidden /" "/cardano:hasDonation 1000000 /d"
for silent in "$work/silent-fold.ttl=$fold_overlay" "$fixtures/checkpoint-advance.unaltered.ttl=$(joined checkpoint-advance)"; do
    status=0
    run_case "$work/nothing-but-payments" "${silent#*=}" "${silent%%=*}" || status=$?
    if [ "$status" -eq 0 ]; then
        echo "ok   no donation and spent outputs not given, $(basename "${silent%%=*}"): nothing reported"
    else
        echo "FAIL no donation and spent outputs not given, $(basename "${silent%%=*}"): cq-rdf shacl ended $status" >&2
        grep 'resultMessage' "$work/report" >&2 || true
        failures=$((failures + 1))
    fi
done

# A step that owes nothing gives nothing. Every fixture that folds nothing is given a donation of 5 lovelace, and each is in one of two lists.
# Known to owe nothing: it spends with no action (attestation-mint, burn, registration-booking, registry-genesis), or the outputs it spends with one are given (registration-return, request-return).
# Unknown: it spends with an action an output the graph does not give (the captures of those steps hold no resolved inputs, and their actions name no input).
owes_nothing="attestation-mint burn registration-booking registration-return registry-genesis request-return"
dues_unknown="checkpoint-advance checkpoint-convict checkpoint-deposit checkpoint-freeze checkpoint-top-up sweep termination-booking"
donated() { # GRAPH OUT: the graph with a donation of 5 lovelace
    derive "$1" "$2" '0,/^  cardano:hasFee [0-9]* ;$/s//&\n  cardano:hasDonation 5 ;/'
}
judged=""
for name in $names; do
    case $name in *fold*) continue ;; esac
    donated "$fixtures/$name.unaltered.ttl" "$work/$name.donates.ttl"
    # what the fixture is reported for without a donation (checkpoint-convict and sweep are reported on purpose); the donation adds one result and changes none
    status=0
    run_case "$work/nothing-but-payments" "$(joined "$name")" "$fixtures/$name.unaltered.ttl" || status=$?
    as_built=$(report_pairs | tr '\n' ' ')
    case " $owes_nothing " in
        *" $name "*)
            expect_pairs "$name, a donation where no fold is (control)" "$work/$name.donates.ttl" "$(joined "$name")" "$as_built tx=donation"
            if grep -qF 'donates 5 lovelace and its step owes nothing' "$work/report"; then
                echo "ok   $name: the report says 5 found and nothing owed"
            else
                echo "FAIL $name: the report does not say 5 found and nothing owed" >&2
                failures=$((failures + 1))
            fi
            ;;
        *)
            case " $dues_unknown " in
                *" $name "*) ;;
                *)
                    echo "FAIL $name folds nothing and is in neither list: say whether what it owes can be read" >&2
                    failures=$((failures + 1))
                    ;;
            esac
            expect_pairs "$name, a donation where the spent outputs are not given (control)" "$work/$name.donates.ttl" "$(joined "$name")" "$as_built tx=duesunread"
            ;;
    esac
    judged="$judged $name"
done
for name in $owes_nothing $dues_unknown; do
    case " $judged " in
        *" $name "*) ;;
        *)
            echo "FAIL no fixture $name was judged with a donation" >&2
            failures=$((failures + 1))
            ;;
    esac
done

# What a refutation donates is compiled into the checkpoint validator, which asks for exactly that: a claimed checkpoint spent by `Advance`, or by `RefuteEarlier` (which only the contracts of releases 0.10.0 to 0.15.0 have), is not judged. The action and the claimed
# record are each matched by their constructors and fields. Every other spend of a checkpoint is judged, and so is one that has only the constructors of a refutation: the return fixture, which owes nothing, is given one more input,
# at the checkpoint script, with a datum and an action, and then a donation.
return_overlay=$(joined registration-return)
checkpoint_script=$(script_of "$fixtures/registration-return.overlay.ttl" ckeri_checkpoint)
return_tx=$(grep -o '^<urn:cardano:tx:[0-9a-f]*>' "$fixtures/registration-return.unaltered.ttl" | head -1)
if [ -z "$checkpoint_script" ] || [ -z "$return_tx" ]; then
    echo "FAIL the checkpoint script or the transaction of the return fixture was not read" >&2
    exit 2
fi
keys='C0(L,C0(I1),L,C0(I1),L,I0)'
live="C0(B00,I1,I0,C0(),C0(),I1,B00,C0(),$keys)"
claim='C0(B00,I2,B00,I1,I1)'
declare -A datum=([claimed]="C2(C0($live,$claim))" [claimed-without-claim]="C2(C0($live))" [suspended]="C2(C1($live,C0(I2,B00)))" [live]="C1($live)" [claimed-by-tag]="C2(C0())")
declare -A action=([advance]='C0(I0,C0(),I0)' [advance-with-deposit]='C0(I0,C1(L),I0)' [earlier-refutation]='C8(I0,I0)' [settle]='C7(I0,I0)' [convict]='C1(B00,I0)' [advance-by-tag]='C0()' [earlier-refutation-by-tag]='C8()')
checkpoint_spend() { # OUT DATUM ACTION
    cat "$fixtures/registration-return.unaltered.ttl" >"$1"
    {
        cat <<TURTLE

$return_tx cardano:hasInput _:checkpointInput .
$return_tx cardano:hasRedeemer _:checkpointRedeemer .
_:checkpointRedeemer a cardano:Redeemer ;
  cardano:hasPurpose "Spend" ;
  cardano:redeemerFor _:checkpointRef ;
  cardano:hasData _:checkpointRedeemerData .
_:checkpointRedeemerData a cardano:Datum ;
  cardano:hasPlutusData _:checkpointAction .
_:checkpointInput a cardano:Input ;
  cardano:fromTxOutRef _:checkpointRef ;
  cardano:resolvedTo _:checkpointOutput .
_:checkpointOutput a cardano:Output ;
  cardano:atAddress _:checkpointAddress ;
  cardano:lovelace 5000000 ;
  cardano:hasDatum _:checkpointDatum .
_:checkpointAddress a cardano:Address ;
  cardano:hasPaymentCredential _:checkpointCredential .
_:checkpointCredential a cardano:PaymentCredential ;
  cardano:hasIdentifier <urn:cardano:id:PaymentScript:$checkpoint_script> .
_:checkpointDatum a cardano:Datum ;
  cardano:hasPlutusData _:checkpointData .
TURTLE
        plutus checkpointData "${datum[$2]}"
        plutus checkpointAction "${action[$3]}"
    } >>"$1"
}
while read -r form spend; do
    checkpoint_spend "$work/refutation-$spend.ttl" "$form" "$spend"
    donated "$work/refutation-$spend.ttl" "$work/refutation-$spend.donates.ttl"
    status=0
    run_case "$work/nothing-but-payments" "$return_overlay" "$work/refutation-$spend.donates.ttl" || status=$?
    if [ "$status" -eq 0 ]; then
        echo "ok   a claimed checkpoint, $spend with a donation: not judged"
    else
        echo "FAIL a claimed checkpoint, $spend with a donation: cq-rdf shacl ended $status" >&2
        grep 'resultMessage' "$work/report" >&2 || true
        failures=$((failures + 1))
    fi
done <<'SPENDS'
claimed advance
claimed advance-with-deposit
claimed earlier-refutation
SPENDS
while read -r form spend label; do
    checkpoint_spend "$work/judged-$form-$spend.ttl" "$form" "$spend"
    donated "$work/judged-$form-$spend.ttl" "$work/judged-$form-$spend.donates.ttl"
    status=0
    run_case "$work/nothing-but-payments" "$return_overlay" "$work/judged-$form-$spend.ttl" || status=$?
    as_built=$(report_pairs | tr '\n' ' ')
    expect_pairs "$label, with a donation (control)" "$work/judged-$form-$spend.donates.ttl" "$return_overlay" "$as_built tx=donation"
done <<'SPENDS'
live advance an ordinary advance of a live checkpoint
suspended advance-with-deposit the lift of a suspended checkpoint
claimed settle the settlement of a claim
claimed convict the conviction of a claimed checkpoint
claimed advance-by-tag a claimed checkpoint spent by an action that has only the constructor of an advance
claimed earlier-refutation-by-tag a claimed checkpoint spent by an action that has only the constructor of an earlier refutation
claimed-without-claim advance an advance of a claimed record that holds no claim
claimed-by-tag earlier-refutation an earlier refutation of a record that has only the constructors of a claimed one
SPENDS

# A refutation of a claim and a lift of a suspension, as the commands send them: each spends a checkpoint that records a claim or a suspension. The rules pass both, and say nothing of the
# refutation's donation to the treasury, whose amount is compiled into the validator. The signer's statements of the model accept no spend of such a checkpoint, and no rule of a package refuses
# one (issue 766): a pass here is not the statements' answer.
recorded=$rules/fixtures/signer-recorded-checkpoint
recorded_names=$(matched "$recorded")
for name in $recorded_names; do
    for rule in nothing-but-payments no-foreign-script-carried; do
        expect "$name, $rule, as built: the spend of a recorded checkpoint is not refused" passes "$work/$rule" "$(joined "$name" "$recorded")" "$recorded/$name.unaltered.ttl"
        expect "$name, $rule, altered (control)" reports "$work/$rule" "$(joined "$name" "$recorded")" "$recorded/$name.altered.ttl"
    done
done
derive "$recorded/claim-refutation.unaltered.ttl" "$work/refutation-raised.ttl" "s/cardano:hasDonation 13200000 /cardano:hasDonation 13200001 /"
expect "claim-refutation, one lovelace more to the treasury: not judged" passes "$work/nothing-but-payments" "$(joined claim-refutation "$recorded")" "$work/refutation-raised.ttl"
donated "$recorded/suspension-lift.unaltered.ttl" "$work/lift-donates.ttl"
expect_pairs "suspension-lift, with a donation (control)" "$work/lift-donates.ttl" "$(joined suspension-lift "$recorded")" "tx=donation"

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
