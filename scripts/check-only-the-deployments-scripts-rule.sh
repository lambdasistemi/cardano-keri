#!/usr/bin/env bash
# The rule rules/only-the-deployments-scripts.shacl.ttl, run by cq-rdf over transactions of local networks.
#
# The honest transactions of rules/fixtures/signer-with-producers carry the outputs they spend, as a bundle of version 2 gives them to the wallet: each must pass, as its step built it. The transaction of
# rules/fixtures/foreign-script was accepted by a local network with a script the registry does not own, which it takes by reference: it must be reported, for that and for nothing else, and the rule on
# carried scripts must pass it, which is why this rule exists. Then each alteration below adds to an honest booking a mint or a spent output, in the words cq-rdf writes.
#
# Controls: the same cases pass under a rule that never fires (rules/fixtures/never-fires.shacl.ttl); each name of a script the rule accepts is needed, because without it in the overlay what it
# allowed is reported; with any one constraint of the rule removed, a case is no longer reported as it must be, so no constraint is idle.
#
# Usage: check-only-the-deployments-scripts-rule.sh RULES_DIR
set -euo pipefail

rules=${1:?usage: check-only-the-deployments-scripts-rule.sh RULES_DIR}
complete=$rules/fixtures/signer-with-producers
foreign=$rules/fixtures/foreign-script
rule=$rules/only-the-deployments-scripts.shacl.ttl
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

mkdir "$work/rule" "$work/no-rules" "$work/carried"
cp "$rule" "$work/rule/"
cp "$rules/fixtures/never-fires.shacl.ttl" "$work/no-rules/"
cp "$rules/no-foreign-script-carried.shacl.ttl" "$work/carried/"

fail() {
    echo "FAIL $*" >&2
    failures=$((failures + 1))
}

# judge SHAPES GRAPH: the messages reported, sorted, one a line; nothing when the graph conforms. A run that neither conforms nor reports ends the check.
judge() {
    local status=0
    cq-rdf shacl --shapes "$1" <"$2" >"$work/report" 2>&1 || status=$?
    case $status in
    0) ;;
    1)
        grep -Eq 'sh:conforms +false' "$work/report" || { cat "$work/report" >&2; exit 2; }
        grep -o 'sh:resultMessage "[^"]*"' "$work/report" | sed 's/^sh:resultMessage "//; s/"$//' | sort -u
        ;;
    *)
        cat "$work/report" >&2
        exit 2
        ;;
    esac
}

# The sentences of the rule, by a part of each that no other has.
minted="under a policy that is not one of the deployment's"
spent="guarded by a script that is not one of the deployment's"
unknown="nobody can tell what guards an output"

# matches GOT WANTED: the sentences reported are the wanted ones, separated by |, and no other.
matches() {
    local got=$1 want=$2 part count=0
    [ -n "$want" ] || { [ -z "$got" ]; return; }
    while read -r part; do
        [ "$(grep -cF -- "$part" <<<"$got")" -eq 1 ] || return 1
        count=$((count + 1))
    done < <(tr '|' '\n' <<<"$want")
    [ "$(grep -c . <<<"$got")" -eq "$count" ]
}

for names in harness registry; do
    cq-rdf overlay --in "$complete/$names.overlay.ttl" >"$work/$names.ttl"
    [ -s "$work/$names.ttl" ] || { echo "FAIL the overlay $names was not converted" >&2; exit 2; }
done

### honest transactions, with the outputs they spend
honest=0 minting=0 scripted=0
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
    if grep -q 'cardano:hasMint ' "$file"; then minting=$((minting + 1)); fi
    if grep -q 'cardano:hasPurpose "Spend"' "$file"; then scripted=$((scripted + 1)); fi
done
# what the honest ones show of this rule's subject: without these the passes above would say nothing about it
[ "$honest" -ge 15 ] || fail "only $honest honest transactions were judged"
[ "$minting" -ge 12 ] || fail "only $minting honest transactions mint or burn"
[ "$scripted" -ge 8 ] || fail "only $scripted honest transactions spend an output guarded by a script"

### the alterations of an honest booking
cases=()
declare -A graph_of want_of
booking=$(grep -oE '^<urn:cardano:tx:[0-9a-f]+>' "$complete/registration-booking.ttl" | head -1)
[ -n "$booking" ] || { echo "FAIL the booking has no transaction" >&2; exit 2; }

# altered LABEL WANTED [NAMES]: the booking with the Turtle of standard input added, under the overlay NAMES; WANTED is the sentences to be reported, separated by |, or nothing.
altered() {
    local label=$1
    cases+=("$label")
    want_of[$label]=$2
    graph_of[$label]=$work/$(echo "$label" | tr -c 'a-z0-9\n' '-').case.ttl
    { cat "$complete/registration-booking.ttl"; echo; cat; echo; cat "${3:-$work/registry.ttl}"; } >"${graph_of[$label]}"
}
# mints HEX: one mint entry under the policy HEX.
mints() {
    cat <<EOT
$booking cardano:hasMint _:added_mint .
_:added_mint a cardano:Mint ; cardano:mintsAsset _:added_asset ; cardano:quantity -10 .
_:added_asset a cardano:Asset ; cardano:hasIdentifier <urn:cardano:id:AssetClass:${1}6b657074> .
<urn:cardano:id:AssetClass:${1}6b657074> a cardano:Identifier ; cardano:leafType "AssetClass" ; cardano:bytesHex "${1}6b657074" ; cardano:hasPolicy <urn:cardano:id:Policy:$1> .
<urn:cardano:id:Policy:$1> a cardano:Identifier ; cardano:leafType "Policy" ; cardano:bytesHex "$1" .
EOT
}
# spends KIND HEX: one more spent output, at the payment credential HEX of that kind.
spends() {
    cat <<EOT
$booking cardano:hasInput _:added_input .
_:added_input a cardano:Input ; cardano:resolvedTo _:added_spent .
_:added_spent a cardano:Output ; cardano:atAddress _:added_address ; cardano:lovelace 5000000 .
_:added_address a cardano:Address ; cardano:hasPaymentCredential _:added_credential .
_:added_credential a cardano:PaymentCredential ; cardano:hasIdentifier <urn:cardano:id:$1:$2> .
<urn:cardano:id:$1:$2> a cardano:Identifier ; cardano:leafType "$1" ; cardano:bytesHex "$2" .
EOT
}
# hash_of LABEL: the hash the overlay of the registry gives the script LABEL.
hash_of() {
    local node=_:${1//[.-]/_}
    grep -A2 "^$node a cardano:Identifier" "$complete/registry.overlay.ttl" | grep -oE '"[0-9a-f]{56}"' | tr -d '"' || { echo "FAIL the overlay names no $1" >&2; exit 2; }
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
altered "a booking that burns under a foreign policy" "$minted" < <(mints $stranger)
altered "a booking that spends an output at a foreign script" "$spent" < <(spends PaymentScript $stranger)
altered "a booking that spends an output at another key" "" < <(spends PaymentKey $stranger)
altered "a booking that spends an output at a foreign script and burns under it" "$minted|$spent" < <(
    mints $stranger
    spends PaymentScript $stranger
)
altered "a booking with a mint entry whose policy the graph does not give" "$minted" <<EOT
$booking cardano:hasMint _:added_mint .
_:added_mint a cardano:Mint ; cardano:mintsAsset _:added_asset ; cardano:quantity 1 .
EOT
altered "a booking that spends an output its graph does not give" "$unknown" <<EOT
$booking cardano:hasInput _:added_input .
_:added_input a cardano:Input .
EOT
altered "a booking that spends an output whose guard its graph does not give" "$unknown" <<EOT
$booking cardano:hasInput _:added_input .
_:added_input a cardano:Input ; cardano:resolvedTo _:added_spent .
_:added_spent a cardano:Output ; cardano:lovelace 5000000 .
EOT

# every name the rule accepts, with and without it; the first four guard outputs, the others are policies alone
guards="ckeri.application ckeri.state-program ckeri.checkpoint ckeri.bounty-commitment"
policies="ckeri.freshness-attestation-policy ckeri.booking-attestation-policy ckeri.hash-proof-policy ckeri.chunk-certificate-policy ckeri.fact-policy ckeri.change-policy ckeri.claim-policy"
for label in $guards $policies; do
    hash=$(hash_of "$label")
    mints "$hash" >"$work/mint.ttl"
    spends PaymentScript "$hash" >"$work/spend.ttl"
    altered "a mint under $label" "" <"$work/mint.ttl"
    case " $guards " in
    *" $label "*)
        altered "an output spent at $label" "" <"$work/spend.ttl"
        altered "an output spent at $label, which the overlay does not name" "$(case $label in ckeri.application) echo "$minted|$spent" ;; *) echo "$spent" ;; esac)" "$(without "$label")" <"$work/spend.ttl"
        ;;
    *) altered "an output spent at the policy $label" "$spent" <"$work/spend.ttl" ;;
    esac
    altered "a mint under $label, which the overlay does not name" "$minted" "$(without "$label")" <"$work/mint.ttl"
done
for label in ckeri.enforcement-observer ckeri.entitlement-observer; do
    altered "a mint under the observer $label" "$minted" < <(mints "$(hash_of "$label")")
    altered "an output spent at the observer $label" "$spent" < <(spends PaymentScript "$(hash_of "$label")")
done

### the transaction a local network accepted
label="the captured booking that burns the payer's own tokens under a foreign script it takes by reference"
cases+=("$label")
want_of[$label]=$minted
graph_of[$label]=$work/foreign.case.ttl
cat "$foreign/booking-that-burns.ttl" "$work/registry.ttl" >"${graph_of[$label]}"
got=$(judge "$work/carried" "${graph_of[$label]}")
if [ -z "$got" ]; then echo "ok   $label: the rule on carried scripts passes it"; else fail "$label: the rule on carried scripts reports it: $got"; fi

for label in "${cases[@]}"; do
    got=$(judge "$work/rule" "${graph_of[$label]}")
    if matches "$got" "${want_of[$label]}"; then
        echo "ok   $label: ${want_of[$label]:-passes}"
    else
        fail "$label: wanted '${want_of[$label]:-a pass}', reported '$got'"
    fi
    if [ -n "$(judge "$work/no-rules" "${graph_of[$label]}")" ]; then fail "$label: reported under a rule that never fires"; fi
done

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
        if ! matches "$(judge "$work/without-$n" "${graph_of[$label]}")" "${want_of[$label]}"; then missed=$label; break; fi
    done
    if [ -n "$missed" ]; then echo "ok   without constraint $n (control): $missed is no longer reported as it must be"; else fail "without constraint $n every case is still reported: the constraint is idle"; fi
done

if [ "$failures" -ne 0 ]; then
    echo "$failures failures" >&2
    exit 1
fi
echo "the rule on the deployment's scripts: $honest honest transactions pass, ${#cases[@]} other transactions are judged as they must be, each of the $constraints constraints is needed"
