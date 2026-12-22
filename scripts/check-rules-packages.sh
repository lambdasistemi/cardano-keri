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

# resolve_input GRAPH SCRIPT PRODUCER: the graph of a transaction as `cq-rdf body` writes it has its inputs unresolved. A bundle of version 2 resolves them from the transactions that produced them, and
# `cwt` joins the output each input spends to the graph (its type and its address, as `emitResolvedInput` of cardano-ledger-rdf writes them). The examples that repay an input spend, each, the inputs
# at the script their action belongs to, which the manifest names by the producer file (one transaction, which may pay several of them); the same statements are appended here, for that script, input by
# input, so the package is judged as a signer's wallet judges it; the datum of each spent output, when it has one, is the datum of that output of the producer the example names, read from the producer as
# `cq-rdf body` writes it and renamed as cardano-ledger-rdf 0.7.0.0 names the datum of a resolved input (docs/vocab/cardano/resolved-datum.md).
resolve_input() {
    local graph=$1 script=$2 producer=$3 line prefix count k
    line=$(grep -o '^_:[0-9a-f]*_input1 a cardano:Input' "$graph" | head -1) || true
    prefix=${line#_:}
    prefix=${prefix%%_input1*}
    if [ -z "$prefix" ] || ! [[ $script =~ ^[0-9a-f]{56}$ ]]; then
        echo "FAIL the input of the example was not resolved: prefix '$prefix', script '$script'" >&2
        exit 2
    fi
    tr -d "\n" <"$producer" | basenc --base16 -d >"$work/producer.cbor"
    cq-rdf body "$work/producer.cbor" >"$work/producer.ttl" 2>/dev/null
    count=$(grep -c "^_:${prefix}_input[0-9]* a cardano:Input" "$graph" || true)
    for k in $(seq 1 "$count"); do
        resolve_one "$graph" "$script" "$producer" "$prefix" "$k"
    done
}

# resolve_one GRAPH SCRIPT PRODUCER PREFIX K: the input K of the graph, resolved from the producer.
resolve_one() {
    local graph=$1 script=$2 producer=$3 prefix=$4 k=$5 ptx ix
    ptx=$(grep -A2 "^_:${prefix}_inputTxOutRef${k} a cardano:TxOutRef" "$graph" | grep -o 'TxId:[0-9a-f]*' | head -1 | cut -d: -f2)
    ix=$(grep -A2 "^_:${prefix}_inputTxOutRef${k} a cardano:TxOutRef" "$graph" | grep -o 'hasIndex [0-9]*' | head -1 | cut -d' ' -f2)
    if ! [[ $ptx =~ ^[0-9a-f]{64}$ && $ix =~ ^[0-9]+$ ]] || ! grep -q "^<urn:cardano:tx:$ptx> a cardano:Transaction" "$work/producer.ttl"; then
        echo "FAIL the producer $producer is not the transaction that produced the input $k of the example: input $ptx#$ix" >&2
        exit 2
    fi
    {
        printf '\n_:%s_input%s cardano:resolvedTo _:%s_resolvedInput%s .\n\n' "$prefix" "$k" "$prefix" "$k"
        printf '_:%s_resolvedInput%s a cardano:Output ;\n  cardano:atAddress _:%s_resolvedInput%sAddr .\n\n' "$prefix" "$k" "$prefix" "$k"
        printf '_:%s_resolvedInput%sAddr a cardano:Address ;\n  cardano:network 0 ;\n  cardano:hasPaymentCredential _:%s_resolvedInput%sCred .\n\n' "$prefix" "$k" "$prefix" "$k"
        printf '_:%s_resolvedInput%sCred a cardano:PaymentCredential ;\n  cardano:hasIdentifier <urn:cardano:id:PaymentScript:%s> .\n\n' "$prefix" "$k" "$script"
        printf '<urn:cardano:id:PaymentScript:%s> a cardano:Identifier ;\n  cardano:leafType "PaymentScript" ;\n  cardano:bytesHex "%s" .\n' "$script" "$script"
        perl -0777 -e '
            my ($prefix, $ptx, $ix, $k) = @ARGV; my $t = <STDIN>;
            my ($num) = $t =~ /<urn:cardano:utxo:\Q$ptx\E:\Q$ix\E> a cardano:Output ;\n(?:  [^\n]*\n)*?  cardano:hasDatum _:\Q$ptx\E_outputDatum(\d+) \./ or exit 0;
            my @keep;
            for my $b (split /\n\n/, $t) {
                my ($s) = $b =~ /^(\S+)/ or next;
                next unless $s =~ /^_:\Q$ptx\E_outputDatum$num$/ || $s =~ /^_:\Q$ptx\E_plutusData_outputDatum$num(_|$)/ || $s =~ /^<urn:cardano:id:DatumHash:/;
                $b =~ s/_:\Q$ptx\E_outputDatum$num(?!\d)/_:${prefix}_resolvedInputDatum${k}/g;
                $b =~ s/_:\Q$ptx\E_plutusData_outputDatum$num(?!\d)/_:${prefix}_plutusData_resolvedInputDatum${k}/g;
                push @keep, $b;
            }
            my ($hash) = join("\n\n", @keep) =~ /_resolvedInputDatum${k} a cardano:Datum ;\n  cardano:hasHash <urn:cardano:id:DatumHash:([0-9a-f]+)>/ or die "no datum hash";
            @keep = grep { !/^<urn:cardano:id:DatumHash:/ || /DatumHash:\Q$hash\E/ } @keep;
            print "\n_:${prefix}_resolvedInput${k} cardano:hasDatum _:${prefix}_resolvedInputDatum${k} .\n\n", join("\n\n", @keep), "\n";
        ' "$prefix" "$ptx" "$ix" "$k" <"$work/producer.ttl"
    } >>"$graph"
}

# script_of OVERLAY LABEL: the hash of the script the overlay names with the label, the identifier of the entity `:LABEL`.
script_of() {
    grep -A4 "^_:$2 a cardano:Identifier" "$1" | grep -o 'bytesHex "[0-9a-f]*"' | head -1 | cut -d'"' -f2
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
    # Guard: a satisfying example of any rule passes every rule of the package, joined as the wallet joins them (`cwt sign` runs all of them on a bundle).
    # The manifest's own check judges an example by its rule alone, so it cannot see a package that refuses an example it calls satisfying.
    satisfying=$(grep -oE '"satisfying": .*' "$package/rule-set.json" | grep -oE '"transaction": "[^"]*"' | cut -d'"' -f4)
    if [ -z "$satisfying" ]; then
        echo "FAIL $name: the manifest lists no satisfying example" >&2
        failures=$((failures + 1))
    fi
    for example in $satisfying; do
        tr -d "\n" <"$package/$example" | basenc --base16 -d >"$work/example.cbor"
        cq-rdf body "$work/example.cbor" >"$work/example.ttl" 2>/dev/null
        producer=$(grep -o "\"transaction\": \"$example\", \"producers\": \[\"[^\"]*\"" "$package/rule-set.json" | cut -d'"' -f8)
        case $producer in
        examples/producer-application.hex | examples/producer-application-payer-refund.hex | examples/producer-application-two-requests.hex) resolve_input "$work/example.ttl" "$(script_of "$package/$overlay" ckeri_application)" "$package/$producer" ;;
        examples/producer-checkpoint.hex) resolve_input "$work/example.ttl" "$(script_of "$package/$overlay" ckeri_checkpoint)" "$package/$producer" ;;
        examples/producer-foreign.hex) resolve_input "$work/example.ttl" "$(printf 'a%.0s' $(seq 56))" "$package/$producer" ;;
        examples/producer.hex) ;;
        *) echo "FAIL $name: the example $example names the producer '$producer', which the check does not know" >&2; exit 2 ;;
        esac
        status=0
        cq-rdf shacl --rules "$work/$name" <"$work/example.ttl" >"$work/example.report" 2>&1 || status=$?
        if [ "$status" -eq 0 ]; then
            echo "ok   $name: $example passes every rule of the package"
        else
            echo "FAIL $name: $example, which the manifest calls satisfying, is refused by the package (exit $status)" >&2
            cat "$work/example.report" >&2
            failures=$((failures + 1))
        fi
        # Control: the same example judged by the package without the local overlay is refused, so the pass above is a verdict and not an absence of rules.
        status=0
        cq-rdf shacl --rules "$package" <"$work/example.ttl" >"$work/example.unjoined" 2>&1 || status=$?
        if [ "$status" -eq 1 ]; then
            echo "ok   control $name: $example without the local overlay is refused"
        else
            echo "FAIL control $name: $example without the local overlay ended $status, wanted 1" >&2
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
