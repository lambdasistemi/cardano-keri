#!/usr/bin/env bash
# The rule rules/nothing-outside-the-outputs.shacl.ttl, run by cq-rdf over transactions of local networks.
#
# The honest transactions of rules/fixtures/signer-with-producers carry the outputs they spend, as a bundle of version 2 gives them to the wallet: each must pass, as its step built it. Those of
# rules/fixtures/signer were captured without the transactions that made their collateral, so nobody can say who paid it: each of them that has a collateral return must be reported for that and for
# nothing else, and the others must pass. Then each alteration below adds to one of them what a hostile builder would add, in the words cq-rdf writes for a body that carries it, and must be reported
# with the sentence that names it, and with no other but the one of an untraced collateral when the transaction altered has it.
#
# Controls: the same alterations pass under a rule that never fires (rules/fixtures/never-fires.shacl.ttl), so the reports come from the rule; and with any one constraint of the rule
# removed, at least one alteration is no longer reported with its sentence, so no constraint is idle. The producers are what lets the honest ones pass: without what the
# collateral spends, each that has a return is reported.
#
# Usage: check-outside-the-outputs-rule.sh RULES_DIR
set -euo pipefail

rules=${1:?usage: check-outside-the-outputs-rule.sh RULES_DIR}
fixtures=$rules/fixtures/signer
complete=$rules/fixtures/signer-with-producers
rule=$rules/nothing-outside-the-outputs.shacl.ttl
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

mkdir "$work/rule" "$work/no-rules"
cp "$rule" "$work/rule/"
cp "$rules/fixtures/never-fires.shacl.ttl" "$work/no-rules/"

fail() {
    echo "FAIL $*" >&2
    failures=$((failures + 1))
}

# overlay_of NAME: the overlay of the fixture's deployment followed by the signer's own, as the rules are given them.
overlay_of() {
    local name=$1 out=$work/$1.overlay.ttl
    if [ ! -s "$out" ]; then
        { cat "$fixtures/$name.overlay.ttl"; echo; cat "$fixtures/$name.local-overlay.ttl"; } >"$work/$name.joined.ttl"
        cq-rdf overlay --in "$work/$name.joined.ttl" >"$out"
        [ -s "$out" ] || { echo "FAIL the overlay of $name was not converted" >&2; exit 2; }
    fi
    echo "$out"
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
certificate="carries a staking certificate"
proposal="carries a governance proposal"
vote="carries a governance vote"
not_conviction="which only the conviction of a checkpoint needs"
amount="withdraws an amount"
not_observer="not one of the deployment's two observer scripts"
owner="does not come back to whoever paid it"
untraced="does not carry the transaction that made the collateral"
unpaid="gives back collateral and puts up none"

# also_untraced NAME: the sentence of an untraced collateral, after a separator, when the captured transaction has a collateral return.
also_untraced() { if grep -q 'cardano:hasCollateralReturn ' "$fixtures/$1.unaltered.ttl"; then echo "|$untraced"; fi; }

# tx NAME: the subject of the fixture's transaction.
tx() { grep -oE '^<urn:cardano:tx:[0-9a-f]+>' "$fixtures/$1.unaltered.ttl" | head -1; }

builder=urn:cardano:id:StakeKey:aa000000000000000000000000000000000000000000000000000001
builder_hex=aa000000000000000000000000000000000000000000000000000001
key_account="<$builder> a cardano:Identifier ; cardano:leafType \"StakeKey\" ; cardano:bytesHex \"$builder_hex\" ."

# withdrawal NODE ACCOUNT LOVELACE
withdrawal() { echo "$1 a cardano:Withdrawal ; cardano:withdrawalAccount <$2> ; cardano:lovelace $3 ."; }
# script_account HEX
script_account() { echo "<urn:cardano:id:StakeScript:$1> a cardano:Identifier ; cardano:leafType \"StakeScript\" ; cardano:bytesHex \"$1\" ."; }
# observer_hashes NAME: the hashes of the two observers the overlay of the fixture names.
observer_hashes() {
    local label found
    for label in ckeri_enforcement_observer ckeri_entitlement_observer; do
        found=$(grep -A2 "^_:$label a cardano:Identifier" "$fixtures/$1.overlay.ttl" | grep -oE '[0-9a-f]{56}') || { echo "FAIL the overlay of $1 names no $label" >&2; exit 2; }
        echo "$found"
    done
}
# address NODE HEX TEXT
address() { echo "$1 a cardano:Address ; cardano:addressBytesHex \"$2\" ; cardano:bech32 \"$3\" ."; }

payer_key=$(grep -A2 '^_:signer_payer a cardano:Identifier' "$fixtures/registration-booking.local-overlay.ttl" | grep -oE '[0-9a-f]{56}')
payer_text=$(grep -oE 'addr_test1[a-z0-9]+' "$fixtures/registration-booking.local-overlay.ttl")
payer_hex=60$payer_key
staked_hex=00${payer_key}aa000000000000000000000000000000000000000000000000000001
stranger_hex=60aa000000000000000000000000000000000000000000000000000002

# matches GOT WANTED: the sentences reported are the wanted ones, each once, and no other.
matches() {
    local got=$1 want=$2 part count=0
    [ -n "$want" ] || { [ -z "$got" ]; return; }
    while read -r part; do
        [ "$(grep -cF -- "$part" <<<"$got")" -eq 1 ] || return 1
        count=$((count + 1))
    done < <(tr '|' '\n' <<<"$want")
    [ "$(grep -c . <<<"$got")" -eq "$count" ]
}

cases=()
declare -A graph_of want_of
# altered LABEL FIXTURE WANTED: the fixture with the Turtle of standard input added; WANTED is the sentences to be reported, separated by |, or nothing.
altered() {
    local label=$1 name=$2
    cases+=("$label")
    want_of[$label]=$3
    graph_of[$label]=$work/$(echo "$label" | tr -c 'a-z0-9\n' '-').ttl
    { cat "$fixtures/$name.unaltered.ttl"; echo; cat; echo; cat "$(overlay_of "$name")"; } >"${graph_of[$label]}"
}

# bare NAME: the fixture's transaction with its own collateral taken off, so that a case can say who paid and who is paid back.
bare() {
    local name=$1
    grep -vE 'cardano:hasCollateral(Input|Return) ' "$fixtures/$name.unaltered.ttl" >"$work/$name.bare.ttl"
    [ "$(diff "$fixtures/$name.unaltered.ttl" "$work/$name.bare.ttl" | grep -c '^<')" -eq 2 ] || { echo "FAIL the collateral of $name was not taken off" >&2; exit 2; }
}
# collateral LABEL WANTED: the booking with the collateral of standard input.
collateral() {
    local label=$1
    cases+=("$label")
    want_of[$label]=$2
    graph_of[$label]=$work/$(echo "$label" | tr -c 'a-z0-9\n' '-').ttl
    { cat "$work/registration-booking.bare.ttl"; echo; cat; echo; cat "$(overlay_of registration-booking)"; } >"${graph_of[$label]}"
}

booking=$(tx registration-booking)
conviction=$(tx checkpoint-convict)
[ -n "$booking" ] && [ -n "$conviction" ] || { echo "FAIL the booking or the conviction has no transaction" >&2; exit 2; }

### honest transactions, with the outputs they spend
honest=0 returns=0
for file in "$complete"/*.ttl; do
    name=$(basename "$file" .ttl)
    case $name in
    *.overlay) continue ;;
    checkpoint-freeze | checkpoint-top-up | checkpoint-deposit | checkpoint-convict | termination-*) names=$complete/harness.overlay.ttl ;;
    *) names=$complete/registry.overlay.ttl ;;
    esac
    [ -s "$work/$(basename "$names")" ] || cq-rdf overlay --in "$names" >"$work/$(basename "$names")"
    cat "$file" "$work/$(basename "$names")" >"$work/$name.complete.ttl"
    got=$(judge "$work/rule" "$work/$name.complete.ttl")
    if [ -z "$got" ]; then echo "ok   $name, with the outputs it spends: passes"; else fail "$name, with the outputs it spends, is reported: $got"; fi
    honest=$((honest + 1))
    if grep -q 'cardano:hasCollateralReturn ' "$file"; then
        returns=$((returns + 1))
        # control: the same transaction without what its collateral spends
        grep -vE '_collateral[0-9]+ cardano:resolvedTo ' "$work/$name.complete.ttl" >"$work/$name.untraced.ttl"
        got=$(judge "$work/rule" "$work/$name.untraced.ttl")
        if matches "$got" "$untraced"; then echo "ok   $name, without what its collateral spends (control): $untraced"; else fail "$name, without what its collateral spends: reported '$got'"; fi
    fi
done
# what the honest ones show of this rule's subject: without these the passes above would say nothing about it
[ "$honest" -ge 15 ] || fail "only $honest honest transactions were judged"
[ "$returns" -ge 10 ] || fail "only $returns honest transactions have a collateral return"
[ "$(grep -c 'cardano:hasWithdrawal ' "$complete/checkpoint-convict.ttl")" -eq 2 ] || fail "the honest conviction does not have its two withdrawals"

### the transactions captured without what their collateral spends
captured=0 joined=0
for file in "$fixtures"/*.unaltered.ttl; do
    name=$(basename "$file" .unaltered.ttl)
    cat "$file" "$(overlay_of "$name")" >"$work/$name.graph.ttl"
    want=$(also_untraced "$name")
    want=${want#|}
    got=$(judge "$work/rule" "$work/$name.graph.ttl")
    if matches "$got" "$want"; then echo "ok   $name, as captured: ${want:-passes}"; else fail "$name, as captured: wanted '${want:-a pass}', reported '$got'"; fi
    captured=$((captured + 1))
    # A transaction that also spends its collateral output as an input already holds that output when the input is resolved: the collateral is the same output, and with the two joined it passes.
    spent=$(perl -0ne '
        my ($c, $ref) = /\n(_:\S+_collateral1) a cardano:Input ;[^.]*?cardano:txOutRef "([^"]+)"/ or exit;
        while (/\n(_:\S+_input\d+) a cardano:Input ;[^.]*?cardano:txOutRef "\Q$ref\E"/g) { my $i = $1; print "$c cardano:resolvedTo $1 .\n" if /\n\Q$i\E cardano:resolvedTo (\S+) \./ }' "$file")
    if [ -n "$want" ] && [ -n "$spent" ]; then
        { cat "$work/$name.graph.ttl"; echo; echo "$spent"; } >"$work/$name.joined-graph.ttl"
        got=$(judge "$work/rule" "$work/$name.joined-graph.ttl")
        if [ -z "$got" ]; then echo "ok   $name, its collateral read from the same output among its inputs: passes"; joined=$((joined + 1)); else fail "$name, its collateral read from the same output among its inputs, is reported: $got"; fi
    fi
done
[ "$joined" -ge 3 ] || fail "only $joined captured transactions hold the output their collateral spends, and three did"
[ "$captured" -ge 17 ] || fail "only $captured captured transactions were judged"

### a certificate, a proposal, a vote, on a booking; a certificate on every other honest transaction
altered "a booking with an old-form registration certificate of the builder's key" registration-booking "$certificate|$untraced" <<EOT
$booking cardano:hasCertificate _:added_cert1 .
_:added_cert1 a cardano:Certificate ; a cardano:OpaqueLeaf ; cardano:leafType "ConwayLegacyCertPassThrough" ; cardano:hasRawBytes "82008200581c$builder_hex" .
EOT
altered "a booking with a proposal whose deposit returns to the builder" registration-booking "$proposal|$untraced" <<EOT
$booking cardano:hasProposal _:added_proposal1 .
$key_account
_:added_proposal1 a cardano:Proposal ; cardano:network 0 ; cardano:hasDeposit 1000000000 ; cardano:hasReturnAddress <$builder> .
EOT
altered "a booking with a vote" registration-booking "$vote|$untraced" <<EOT
$booking cardano:hasVote _:added_vote1 .
_:added_vote1 a cardano:Vote .
EOT
for file in "$fixtures"/*.unaltered.ttl; do
    name=$(basename "$file" .unaltered.ttl)
    altered "$name with a certificate, a proposal and a vote" "$name" "$certificate|$proposal|$vote$(also_untraced "$name")" <<EOT
$(tx "$name") cardano:hasCertificate _:added_cert1 ; cardano:hasProposal _:added_proposal1 ; cardano:hasVote _:added_vote1 .
EOT
done

### withdrawals
altered "a booking that withdraws from a key's account" registration-booking "$not_conviction|$amount|$not_observer|$untraced" <<EOT
$booking cardano:hasWithdrawal _:added_withdrawal1 .
$key_account
$(withdrawal _:added_withdrawal1 "$builder" 5000000)
EOT
altered "a booking with an empty withdrawal at another script" registration-booking "$not_conviction|$not_observer|$untraced" <<EOT
$booking cardano:hasWithdrawal _:added_withdrawal1 .
$(script_account "$builder_hex")
$(withdrawal _:added_withdrawal1 "urn:cardano:id:StakeScript:$builder_hex" 0)
EOT
altered "a booking with the conviction's two empty withdrawals" registration-booking "$not_conviction|$untraced" <<EOT
$booking cardano:hasWithdrawal _:added_withdrawal1 ; cardano:hasWithdrawal _:added_withdrawal2 .
$(observers=0; for hex in $(observer_hashes registration-booking); do observers=$((observers + 1)); script_account "$hex"; withdrawal "_:added_withdrawal$observers" "urn:cardano:id:StakeScript:$hex" 0; done)
EOT
altered "a conviction with a withdrawal at an observer's hash read as a key" checkpoint-convict "$not_observer" <<EOT
$conviction cardano:hasWithdrawal _:added_withdrawal1 .
<urn:cardano:id:StakeKey:added> a cardano:Identifier ; cardano:leafType "StakeKey" ; cardano:bytesHex "$(observer_hashes checkpoint-convict | head -1)" .
$(withdrawal _:added_withdrawal1 "urn:cardano:id:StakeKey:added" 0)
EOT
altered "a conviction with a third withdrawal" checkpoint-convict "$not_observer" <<EOT
$conviction cardano:hasWithdrawal _:added_withdrawal1 .
$(script_account "$builder_hex")
$(withdrawal _:added_withdrawal1 "urn:cardano:id:StakeScript:$builder_hex" 0)
EOT
altered "a conviction with a third withdrawal, at a key's account" checkpoint-convict "$not_observer" <<EOT
$conviction cardano:hasWithdrawal _:added_withdrawal1 .
$key_account
$(withdrawal _:added_withdrawal1 "$builder" 0)
EOT
# the same conviction with one of its own withdrawals changed to an amount
label="a conviction whose own withdrawal brings an amount"
cases+=("$label")
want_of[$label]=$amount
graph_of[$label]=$work/conviction-amount.ttl
perl -0pe 's/(cardano:withdrawalAccount <[^>]*> ;\n  cardano:lovelace) 0 \./$1 1 ./' "$work/checkpoint-convict.graph.ttl" >"${graph_of[$label]}"
# the same conviction when its action is another one, when it carries a field more, and when the graph does not resolve the checkpoint it spends
label="the conviction's withdrawals beside another action"
cases+=("$label")
want_of[$label]=$not_conviction
graph_of[$label]=$work/conviction-other-action.ttl
convict_node=$(perl -0ne 'while (/\n(_:\S+) a cardano:PlutusConstr ;\s*cardano:constrIndex 1 ;\s*cardano:hasField \S+ ;\s*cardano:hasField \S+ \./g) { print "$1\n" }' "$work/checkpoint-convict.graph.ttl")
[ -n "$convict_node" ] || { echo "FAIL the conviction's action was not found" >&2; exit 2; }
perl -0pe 's/(a cardano:PlutusConstr ;\s*cardano:constrIndex) 1 (;\s*cardano:hasField \S+ ;\s*cardano:hasField \S+ \.)/$1 0 $2/g' "$work/checkpoint-convict.graph.ttl" >"${graph_of[$label]}"
label="the conviction's withdrawals beside a checkpoint the graph does not resolve"
cases+=("$label")
want_of[$label]=$not_conviction
graph_of[$label]=$work/conviction-unresolved.ttl
grep -v 'cardano:resolvedTo' "$work/checkpoint-convict.graph.ttl" >"${graph_of[$label]}"
for label in "${cases[@]: -3}"; do
    if cmp -s "${graph_of[$label]}" "$work/checkpoint-convict.graph.ttl"; then fail "$label: the graph was not altered"; fi
done

### the collateral
bare registration-booking
input="$booking cardano:hasCollateralInput _:added_input1 . _:added_input1 a cardano:Input ; cardano:resolvedTo _:added_paid1 . _:added_paid1 cardano:atAddress _:added_paidAddress1 ."
return="$booking cardano:hasCollateralReturn _:added_return . _:added_return a cardano:Output ; cardano:atAddress _:added_returnAddress ; cardano:lovelace 1000000 ."
collateral "collateral of the payer that comes back to the payer" "" <<EOT
$input $return
$(address _:added_paidAddress1 $payer_hex $payer_text)
$(address _:added_returnAddress $payer_hex $payer_text)
EOT
collateral "collateral of another person that comes back to them" "" <<EOT
$input $return
$(address _:added_paidAddress1 $stranger_hex addr_test1stranger)
$(address _:added_returnAddress $stranger_hex addr_test1stranger)
EOT
collateral "collateral of the payer with no return" "" <<EOT
$input
$(address _:added_paidAddress1 $payer_hex $payer_text)
EOT
collateral "collateral of the payer that comes back to the builder" "$owner" <<EOT
$input $return
$(address _:added_paidAddress1 $payer_hex $payer_text)
$(address _:added_returnAddress $stranger_hex addr_test1stranger)
EOT
collateral "collateral of the payer that comes back to the payer's key with the builder's stake reference" "$owner" <<EOT
$input $return
$(address _:added_paidAddress1 $payer_hex $payer_text)
$(address _:added_returnAddress $staked_hex addr_test1staked)
EOT
collateral "collateral of another person that comes back to the payer" "$owner" <<EOT
$input $return
$(address _:added_paidAddress1 $stranger_hex addr_test1stranger)
$(address _:added_returnAddress $payer_hex $payer_text)
EOT
collateral "collateral of two owners that comes back to one" "$owner" <<EOT
$input $return
$booking cardano:hasCollateralInput _:added_input2 . _:added_input2 a cardano:Input ; cardano:resolvedTo _:added_paid2 . _:added_paid2 cardano:atAddress _:added_paidAddress2 .
$(address _:added_paidAddress1 $payer_hex $payer_text)
$(address _:added_paidAddress2 $stranger_hex addr_test1stranger)
$(address _:added_returnAddress $payer_hex $payer_text)
EOT
untraced_input="$booking cardano:hasCollateralInput _:added_input1 . _:added_input1 a cardano:Input ."
collateral "collateral nobody can trace that comes back to the payer" "$untraced" <<EOT
$untraced_input $return
$(address _:added_returnAddress $payer_hex $payer_text)
EOT
collateral "collateral nobody can trace that comes back to the builder" "$untraced" <<EOT
$untraced_input $return
$(address _:added_returnAddress $stranger_hex addr_test1stranger)
EOT
collateral "a return to the payer and no collateral" "$unpaid" <<EOT
$return
$(address _:added_returnAddress $payer_hex $payer_text)
EOT
collateral "a return to the builder and no collateral" "$unpaid" <<EOT
$return
$(address _:added_returnAddress $stranger_hex addr_test1stranger)
EOT
collateral "collateral nobody can trace with no return" "" <<EOT
$untraced_input
EOT
collateral "collateral of the payer and collateral nobody can trace, that comes back to the payer" "$untraced" <<EOT
$input $return
$booking cardano:hasCollateralInput _:added_input2 . _:added_input2 a cardano:Input .
$(address _:added_paidAddress1 $payer_hex $payer_text)
$(address _:added_returnAddress $payer_hex $payer_text)
EOT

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
[ "$constraints" -eq 9 ] || fail "the rule has $constraints constraints and the check knows 9: add its cases"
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
echo "the rule on what lies outside the outputs: $honest honest transactions pass with the outputs they spend, $captured captured ones and ${#cases[@]} altered or constructed ones are judged as they must be, each of the $constraints constraints is needed"
