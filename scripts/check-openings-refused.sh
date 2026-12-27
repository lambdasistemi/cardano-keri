#!/usr/bin/env bash
# Every rule set package refuses the opening of a commitment, whatever key the commitment names (issue 754).
#
# The model accepts an opening the signer pays for only when the commitment names the signer's own key (`CommitmentNamesItsPayer`, lean/CardanoKeri/Signer/CommitmentPayee.lean). No rule reads that
# key. The packages keep the statement another way: they refuse every opening. An opening places an output at the commitment script that holds a commitment, and the payment rule
# (nothing-but-payments.shacl.ttl) reports an output at a credential that is neither the payer's nor one of the four scripts it lets an output go to unless its datum is a repayment, which a commitment
# is not; it reports it a second time for the token a commitment holds. That argument is about every opening: a commitment is written with constructor 0, a repayment with constructor 3, and the validator asks for the
# commitment inline. So no opening a package accepts breaks the statement, because a package accepts none. The cases below are four openings and not every one.
#
# The packages are read from PACKAGES_DIR, which must hold burn-step and other-steps, and each is run whole, all its rules together, as a wallet runs them. The opening is one a local network accepted (rules/fixtures/commitment-for-another). It is judged
# as it was built, naming another key, and with one thing changed at a time: it names the signer's own key; the commitment is at the script with a staking key; its datum is not given. Each must be
# reported for the commitment and for no other output, by those two sentences of the payment rule, as a violation: a warning does not stop a signature, and is not counted.
#
# Controls, for each package: with the commitment script among the credentials the payment rule lets an output go to, no case is reported for an output, so the reports come from that rule and
# from no other; and the opening without its commitment is reported for no output, so a package that reports every output cannot pass.
#
# When a package no longer refuses one of these openings the check is red. The rule must then read the key the commitment names.
#
# Usage: check-openings-refused.sh RULES_DIR PACKAGES_DIR
set -euo pipefail

rules=${1:?usage: check-openings-refused.sh RULES_DIR PACKAGES_DIR}
packages=${2:?usage: check-openings-refused.sh RULES_DIR PACKAGES_DIR}
opening=$rules/fixtures/commitment-for-another/opening.ttl
fixtures=$rules/fixtures/signer
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/cases"
failures=0

stop() {
    echo "FAIL $*" >&2
    exit 2
}

# The commitment: the output 0 of the opening, the script it is at, and the key its datum names (the field 1 of the commitment).
tx=$(grep -oE '^<urn:cardano:tx:[0-9a-f]{64}> a cardano:Transaction' "$opening" | head -n 1 | grep -oE '[0-9a-f]{64}')
output="<urn:cardano:utxo:$tx:0>"
script=$(perl -0ne "/\\Q$output\\E a cardano:Output .*?cardano:atAddress _:70([0-9a-f]{56})Addr/s && print \$1" "$opening")
named=$(grep -A2 "^_:${tx}_plutusData_outputDatum1_f1v a cardano:PlutusBytes" "$opening" | grep -oE 'bytesHex "[0-9a-f]{56}"' | grep -oE '[0-9a-f]{56}')
payer=$(grep -A2 '^_:signer_payer a cardano:Identifier' "$fixtures/checkpoint-convict.local-overlay.ttl" | grep -oE '[0-9a-f]{56}')
[ "${#script}" -eq 56 ] || stop "the commitment of $opening is at no script"
[ "${#named}" -eq 56 ] || stop "the commitment of $opening names no key"
[ "${#payer}" -eq 56 ] || stop "the signer of $opening is not read"
[ "$named" != "$payer" ] || stop "the commitment of $opening names the signer"

# change NAME PERL: a case, the opening with one edit that must change it.
change() {
    perl -0pe "$2" "$opening" >"$work/cases/$1.ttl"
    ! cmp -s "$opening" "$work/cases/$1.ttl" || stop "the edit of the case $1 changes nothing"
}
cp "$opening" "$work/cases/names-another-key.ttl"
change names-the-signers-key "s/(_:${tx}_plutusData_outputDatum1_f1v a cardano:PlutusBytes ;\\s+cardano:bytesHex \")$named/\${1}$payer/"
change at-the-script-with-a-staking-key "s/(\\Q$output\\E a cardano:Output .*?cardano:atAddress) _:70${script}Addr/\$1 _:staked/s; \$_ .= qq{\\n_:staked a cardano:Address ; cardano:network 0 ; cardano:addressBytesHex \"10$script$payer\" ; cardano:hasPaymentCredential _:staked_payment ; cardano:hasStakeCredential _:staked_stake .\\n_:staked_payment a cardano:PaymentCredential ; cardano:hasIdentifier <urn:cardano:id:PaymentScript:$script> .\\n_:staked_stake a cardano:StakeCredential ; cardano:hasIdentifier <urn:cardano:id:StakeKey:$payer> .\\n<urn:cardano:id:StakeKey:$payer> a cardano:Identifier ; cardano:leafType \"StakeKey\" ; cardano:bytesHex \"$payer\" .\\n}"
change with-no-datum-given "s/ ;\\s+cardano:hasDatum _:${tx}_outputDatum1 \\./ ./"
# the control: the commitment is not an output of the transaction
mkdir "$work/without"
perl -0pe "s/  cardano:hasOutput \\Q$output\\E ;\\n//" "$opening" >"$work/without/no-commitment.ttl"
! cmp -s "$opening" "$work/without/no-commitment.ttl" || stop "the commitment was not taken out of the opening"

# The overlay of the registry of the opening, with its commitment script as an overlay written today names it, and the signer's own overlay.
{
    cat "$fixtures/checkpoint-convict.overlay.ttl"
    printf '\n:ckeri_bounty_commitment a cardano:Entity ;\n  rdfs:label "ckeri.bounty-commitment" ;\n  cardano:hasIdentifier _:ckeri_bounty_commitment .\n\n'
    printf '_:ckeri_bounty_commitment a cardano:Identifier ;\n  cardano:leafType "PaymentScript" ;\n  cardano:bytesHex "%s" .\n\n' "$script"
    cat "$fixtures/checkpoint-convict.local-overlay.ttl"
} >"$work/overlay.source.ttl"
cq-rdf overlay --in "$work/overlay.source.ttl" >"$work/overlay.ttl"
[ -s "$work/overlay.ttl" ] || stop "the overlay was not converted"

# judge SHAPES GRAPH: the results that name an output, one "INDEX SENTENCE" a line, sorted. A run that neither conforms nor reports ends the check.
judge() {
    local status=0
    cat "$2" "$work/overlay.ttl" >"$work/graph.ttl"
    cq-rdf shacl --shapes "$1" <"$work/graph.ttl" >"$work/report" 2>&1 || status=$?
    case $status in
    0) ;;
    1) grep -Eq 'sh:conforms +false' "$work/report" || { cat "$work/report" >&2; exit 2; } ;;
    *) cat "$work/report" >&2; exit 2 ;;
    esac
    perl -0ne '
        for my $result (split /sh:result \[/) {
            my ($message) = $result =~ /sh:resultMessage "((?:[^"\\]|\\.)*)"/ or next;
            next unless $result =~ /sh:resultSeverity +sh:Violation/;
            my ($index) = $result =~ /sh:value <urn:cardano:utxo:'"$tx"':(\d+)>/ or next;
            $message = "refused" if $message =~ /^an output at a credential that is neither the payer.s nor a script of the deployment (?:repays no input: it carries no datum|carries a datum that is not the repayment datum)/;
            $message = "holds a token" if $message =~ /^a payment carries a token or a stake reference/;
            print "$index $message\n";
        }' "$work/report" | sort -u
}

# expect LABEL WANTED SHAPES GRAPH
expect() {
    local label=$1 wanted=$2 got
    got=$(judge "$3" "$4")
    if [ "$got" = "$wanted" ]; then
        echo "ok   $label: $(paste -s -d ',' <<<"${got:-no output is reported}")"
    else
        echo "FAIL $label: wanted '${wanted:-no output reported}', got '$got'" >&2
        failures=$((failures + 1))
    fi
}

count=0
for package in "$packages"/*/; do
    [ -d "$package/rules" ] || stop "no package in $packages"
    name=$(basename "$package")
    count=$((count + 1))
    # the control: the payment rule of this package, with the commitment script among the credentials it lets an output go to
    cp -r "$package/rules" "$work/opened"
    chmod -R u+w "$work/opened"
    sed -i 's/^\( *\)FILTER NOT EXISTS { ?known a cardano:Entity ; rdfs:label "ckeri.application" ; cardano:hasIdentifier ?id }$/&\n\1FILTER NOT EXISTS { ?known a cardano:Entity ; rdfs:label "ckeri.bounty-commitment" ; cardano:hasIdentifier ?id }/' \
        "$work/opened/nothing-but-payments.shacl.ttl"
    ! cmp -s "$package/rules/nothing-but-payments.shacl.ttl" "$work/opened/nothing-but-payments.shacl.ttl" || stop "$name: the control changes nothing in the payment rule"
    for case in "$work"/cases/*.ttl; do
        label=$(basename "$case" .ttl)
        expect "$name, an opening ${label//-/ }" "$(printf '0 holds a token\n0 refused')" "$package/rules" "$case"
        expect "control $name, an opening ${label//-/ }, the commitment script let through" "" "$work/opened" "$case"
    done
    expect "control $name, the opening without its commitment" "" "$package/rules" "$work/without/no-commitment.ttl"
    rm -rf "$work/opened"
done
for name in burn-step other-steps; do
    [ -d "$packages/$name/rules" ] || stop "the package $name is not in $packages"
done

if [ "$failures" -ne 0 ]; then
    echo "$failures case(s) failed" >&2
    exit 1
fi
echo "$count packages, $(find "$work/cases" -name '*.ttl' | wc -l) openings, all refused"
