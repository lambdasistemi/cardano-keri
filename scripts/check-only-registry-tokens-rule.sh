#!/usr/bin/env bash
# The rule rules/only-registry-tokens-at-the-registry.shacl.ttl, run by cq-rdf over transactions of local networks.
#
# The honest transactions of rules/fixtures/signer-with-producers must pass, as their steps built them. The booking of rules/fixtures/ada-at-the-application was accepted by a local network with
# 500 ada in an output of its own at the application: it must be reported for that output and for nothing else, and the payment rule must pass it, which is why this rule exists. The fold of the same
# folder, accepted too, leaves 500 ada more in the registry's state: the same is asked of it. Then each
# alteration below adds an output to an honest booking, in the words cq-rdf writes.
#
# Controls: the same cases pass under a rule that never fires (rules/fixtures/never-fires.shacl.ttl); each name the rule reads is needed; with any one constraint of the rule removed, a case is no
# longer reported as it must be.
#
# Usage: check-only-registry-tokens-rule.sh RULES_DIR
set -euo pipefail

rules=${1:?usage: check-only-registry-tokens-rule.sh RULES_DIR}
complete=$rules/fixtures/signer-with-producers
captured=$rules/fixtures/ada-at-the-application/booking-with-more-ada.ttl
captured_fold=$rules/fixtures/ada-at-the-application/fold-with-more-ada.ttl
rule=$rules/only-registry-tokens-at-the-registry.shacl.ttl
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

mkdir "$work/rule" "$work/no-rules" "$work/payments"
cp "$rule" "$work/rule/"
cp "$rules/fixtures/never-fires.shacl.ttl" "$work/no-rules/"
cp "$rules/nothing-but-payments.shacl.ttl" "$work/payments/"

fail() {
    echo "FAIL $*" >&2
    failures=$((failures + 1))
}

# judge SHAPES GRAPH: what is reported, one "OUTPUT KIND" a line, sorted: the index of the output and `none` (it holds no token of the registry), `other` (it holds another
# token) or `state` (it is the registry's state and does not hold the ada of the one it follows). Nothing when the
# graph conforms. A run that neither conforms nor reports ends the check, and so does a message this script does not know.
judge() {
    local status=0
    cq-rdf shacl --shapes "$1" <"$2" >"$work/report" 2>&1 || status=$?
    case $status in
    0) ;;
    1)
        grep -Eq 'sh:conforms +false' "$work/report" || { cat "$work/report" >&2; exit 2; }
        perl -e '
            local $/; my $report = <STDIN>;
            for my $result (split /sh:result \[/, $report) {
                my ($message) = $result =~ /sh:resultMessage "([^"]*)"/ or next;
                my ($index) = $result =~ /sh:value <urn:cardano:utxo:[0-9a-f]+:(\d+)>/;
                my $kind = $message =~ /state does not hold the ada it held/ ? "state" : $message =~ /holds no token of the registry/ ? "none" : $message =~ /holds a token that is not of the registry/ ? "other" : "unknown";
                print defined $index ? $index : "no-output", " $kind\n";
            }' <"$work/report" | sort -u
        ;;
    *)
        cat "$work/report" >&2
        exit 2
        ;;
    esac
}

for names in harness registry; do
    cq-rdf overlay --in "$complete/$names.overlay.ttl" >"$work/$names.ttl"
    [ -s "$work/$names.ttl" ] || { echo "FAIL the overlay $names was not converted" >&2; exit 2; }
done

# hash_of LABEL: the hash the overlay of the registry gives the script LABEL.
hash_of() {
    local node=_:${1//[.-]/_}
    grep -A2 "^$node a cardano:Identifier" "$complete/registry.overlay.ttl" | grep -oE '"[0-9a-f]{56}"' | tr -d '"' || { echo "FAIL the overlay names no $1" >&2; exit 2; }
}

### honest transactions
# the rule with the policies of the registry's tokens taken out: it reports a transaction exactly when it places an output at a script of the registry, which counts the honest ones that do
mkdir "$work/no-policy"
perl -pe 's/rdfs:label "ckeri\.(application|state-program)" ;/rdfs:label "removed" ;/g' "$rule" >"$work/no-policy/rule.shacl.ttl"
honest=0 placing=0
for file in "$complete"/*.ttl; do
    name=$(basename "$file" .ttl)
    case $name in
    *.overlay) continue ;;
    checkpoint-freeze | checkpoint-top-up | checkpoint-deposit | checkpoint-convict | termination-*) names=harness ;;
    *) names=registry ;;
    esac
    cat "$file" "$work/$names.ttl" >"$work/$name.graph.ttl"
    got=$(judge "$work/rule" "$work/$name.graph.ttl")
    if [ -z "$got" ]; then echo "ok   $name: passes"; else fail "$name is reported: $got"; fi
    honest=$((honest + 1))
    if [ -n "$(judge "$work/no-policy" "$work/$name.graph.ttl")" ]; then placing=$((placing + 1)); fi
done
[ "$honest" -ge 15 ] || fail "only $honest honest transactions were judged"
# without these the passes above would say nothing about the rule
[ "$placing" -ge 10 ] || fail "only $placing honest transactions place an output at a script of the registry"

### the alterations of an honest booking
cases=()
declare -A graph_of want_of
booking=$(grep -oE '^<urn:cardano:tx:[0-9a-f]+>' "$complete/registration-booking.ttl" | head -1)
[ -n "$booking" ] || { echo "FAIL the booking has no transaction" >&2; exit 2; }
added=${booking/:tx:/:utxo:}
added=${added%>}:9

# altered LABEL WANTED [NAMES]: the booking with the Turtle of standard input added, under the overlay NAMES; WANTED is what is to be reported, or nothing.
altered() {
    local label=$1
    cases+=("$label")
    want_of[$label]=$2
    graph_of[$label]=$work/$(echo "$label" | tr -c 'a-z0-9\n' '-').case.ttl
    { cat "$complete/registration-booking.ttl"; echo; cat; echo; cat "${3:-$work/registry.ttl}"; } >"${graph_of[$label]}"
}
# places KIND HEX [POLICY...]: one more output, with index 9, at the payment credential HEX of that kind, holding one token of each POLICY.
places() {
    local kind=$1 hex=$2 policy n=0
    shift 2
    cat <<EOT
$booking cardano:hasOutput $added> .
$added> a cardano:Output ; cardano:hasIndex 9 ; cardano:atAddress _:added_address ; cardano:lovelace 500000000 .
_:added_address a cardano:Address ; cardano:hasPaymentCredential _:added_credential .
_:added_credential a cardano:PaymentCredential ; cardano:hasIdentifier <urn:cardano:id:$kind:$hex> .
<urn:cardano:id:$kind:$hex> a cardano:Identifier ; cardano:leafType "$kind" ; cardano:bytesHex "$hex" .
EOT
    for policy in "$@"; do
        n=$((n + 1))
        cat <<EOT
$added> cardano:hasAsset _:added_asset_$n .
_:added_asset_$n a cardano:Asset ; cardano:hasIdentifier <urn:cardano:id:AssetClass:${policy}6b657074> ; cardano:quantity 1 .
<urn:cardano:id:AssetClass:${policy}6b657074> a cardano:Identifier ; cardano:leafType "AssetClass" ; cardano:hasPolicy <urn:cardano:id:Policy:$policy> .
<urn:cardano:id:Policy:$policy> a cardano:Identifier ; cardano:leafType "Policy" ; cardano:bytesHex "$policy" .
EOT
    done
}
# without LABEL: the overlay of the registry without the script LABEL, converted; prints its path.
without() {
    local out=$work/without-${1//[.-]/_}.ttl
    if [ ! -s "$out" ]; then
        perl -0pe 's/rdfs:label "\Q'"$1"'\E"/rdfs:label "removed"/ or die "the overlay names no '"$1"'\n"' "$complete/registry.overlay.ttl" >"$out.src.ttl"
        cq-rdf overlay --in "$out.src.ttl" >"$out"
    fi
    echo "$out"
}

stranger=aa000000000000000000000000000000000000000000000000000001
application=$(hash_of ckeri.application)
state=$(hash_of ckeri.state-program)
for label in ckeri.application ckeri.state-program ckeri.checkpoint ckeri.freshness-attestation-policy; do
    hash=$(hash_of "$label")
    altered "ada alone at $label" "9 none" < <(places PaymentScript "$hash")
    altered "another token at $label" $'9 none\n9 other' < <(places PaymentScript "$hash" $stranger)
    altered "a token of the registry and another token at $label" "9 other" < <(places PaymentScript "$hash" "$state" $stranger)
    altered "a token of the application at $label" "" < <(places PaymentScript "$hash" "$application")
    altered "a token of the state program at $label" "" < <(places PaymentScript "$hash" "$state")
    altered "the two tokens of the registry at $label" "" < <(places PaymentScript "$hash" "$application" "$state")
done
# the name of each script is needed: without it an output there is not one of the registry's for this rule (the payment rule reports it)
for label in ckeri.checkpoint ckeri.freshness-attestation-policy; do
    altered "ada alone at $label, which the overlay does not name" "" "$(without "$label")" < <(places PaymentScript "$(hash_of "$label")")
done
altered "a token of the state program at the checkpoint, the overlay not naming the state program" $'9 none\n9 other' "$(without ckeri.state-program)" < <(places PaymentScript "$(hash_of ckeri.checkpoint)" "$state")
altered "a token of the application at the checkpoint, the overlay not naming the application" $'9 none\n9 other' "$(without ckeri.application)" < <(places PaymentScript "$(hash_of ckeri.checkpoint)" "$application")
altered "ada alone at a key" "" < <(places PaymentKey $stranger)
altered "another token at a key" "" < <(places PaymentKey $stranger $stranger)
altered "a token whose policy the graph does not give, at the application" $'9 none\n9 other' < <(
    places PaymentScript "$application"
    echo "$added> cardano:hasAsset _:added_unread . _:added_unread a cardano:Asset ; cardano:quantity 1 ."
)

### the alterations of an honest fold: its new state holds another amount
fold_case() {
    local label=$1 lovelace=$3 file=${4:-registration-fold} names=${5:-registry}
    cases+=("$label")
    want_of[$label]=$2
    graph_of[$label]=$work/$(echo "$label" | tr -c 'a-z0-9\n' '-').case.ttl
    lovelace=$lovelace perl -0pe 's/(<urn:cardano:tx:([0-9a-f]+)> a cardano:Transaction.*?<urn:cardano:utxo:\2:0> a cardano:Output ;[^.]*?cardano:lovelace )3000000 /$1$ENV{lovelace} /s or die "the fold places no state of 3 ada\n"' "$complete/$file.ttl" >"$work/fold.ttl"
    cat "$work/fold.ttl" "$work/$names.ttl" >"${graph_of[$label]}"
}
fold_case "a fold that keeps the ada of the state" "" 3000000
fold_case "a fold that leaves one lovelace more in the state" "0 state" 3000001
fold_case "a fold that takes one lovelace from the state" "0 state" 2999999
fold_case "a termination's fold that leaves one lovelace more in the state" "0 state" 3000001 termination-fold harness

### the transactions a local network accepted
label="the captured booking with 500 ada more at the application"
cases+=("$label")
want_of[$label]="3 none"
graph_of[$label]=$work/captured.case.ttl
cat "$captured" "$work/registry.ttl" >"${graph_of[$label]}"
label="the captured fold that leaves 500 ada more in the state"
cases+=("$label")
want_of[$label]="1 state"
graph_of[$label]=$work/captured-fold.case.ttl
cq-rdf overlay --in "${captured_fold%.ttl}.overlay.ttl" >"$work/captured-fold.names.ttl"
cat "$captured_fold" "$work/captured-fold.names.ttl" >"${graph_of[$label]}"

for label in "${cases[@]}"; do
    got=$(judge "$work/rule" "${graph_of[$label]}")
    if [ "$got" = "${want_of[$label]}" ]; then
        echo "ok   $label: ${want_of[$label]:-passes}" | tr '\n' ' '
        echo
    else
        fail "$label: wanted '${want_of[$label]:-a pass}', reported '$got'"
    fi
    if [ -n "$(judge "$work/no-rules" "${graph_of[$label]}")" ]; then fail "$label: reported under a rule that never fires"; fi
done

# the payment rule, given the payer of the captured booking and of the captured fold, passes the 500 ada of each
payer=$rules/fixtures/signer/registration-booking.local-overlay.ttl
key=$(grep -oE '"[0-9a-f]{56}"' "$payer" | head -1 | tr -d '"')
paid() {
    local label=$1 graph=$2 names=$3 status=0
    grep -q "^_:60${key}Addr a \|cardano:atAddress _:60${key}Addr " "$graph" || { echo "FAIL $payer does not name the payer of $label" >&2; exit 2; }
    { cat "$names"; echo; cat "$payer"; } >"$work/paying.src.ttl"
    cq-rdf overlay --in "$work/paying.src.ttl" >"$work/paying.ttl"
    cat "$graph" "$work/paying.ttl" >"$work/paying.graph.ttl"
    cq-rdf shacl --shapes "$work/payments" <"$work/paying.graph.ttl" >"$work/report" 2>&1 || status=$?
    if [ "$status" -eq 0 ]; then echo "ok   $label: the payment rule passes it"; else fail "$label: the payment rule does not pass it: $(grep -o 'sh:resultMessage "[^"]*"' "$work/report" | head -3)"; fi
}
paid "the captured booking with 500 ada more at the application" "$captured" "$complete/registry.overlay.ttl"
paid "the captured fold that leaves 500 ada more in the state" "$captured_fold" "${captured_fold%.ttl}.overlay.ttl"

### no constraint is idle: without it, a case is no longer judged as it must be
constraints=$(grep -c '^  sh:sparql \[' "$rule")
[ "$constraints" -eq 3 ] || fail "the rule has $constraints constraints and the check knows 3: add its cases"
for n in $(seq 1 "$constraints"); do
    mkdir "$work/without-$n"
    n=$n perl -0ne 'my ($head, @parts) = split /(?=^  sh:sparql \[)/m; splice(@parts, $ENV{n} - 1, 1); my $text = join "", $head, @parts; $text =~ s/;\s*\z/.\n/; print $text' "$rule" >"$work/without-$n/rule.shacl.ttl"
    [ "$(grep -c '^  sh:sparql \[' "$work/without-$n/rule.shacl.ttl")" -eq $((constraints - 1)) ] || fail "constraint $n was not removed"
    missed=
    for label in "${cases[@]}"; do
        [ -n "${want_of[$label]}" ] || continue
        if [ "$(judge "$work/without-$n" "${graph_of[$label]}")" != "${want_of[$label]}" ]; then missed=$label; break; fi
    done
    if [ -n "$missed" ]; then echo "ok   without constraint $n (control): $missed is no longer reported as it must be"; else fail "without constraint $n every case is still reported: the constraint is idle"; fi
done

if [ "$failures" -ne 0 ]; then
    echo "$failures failures" >&2
    exit 1
fi
echo "the rule on the registry's tokens: $honest honest transactions pass, $placing of them place an output at a script of the registry, ${#cases[@]} other transactions are judged as they must be, each of the $constraints constraints is needed"
