#!/usr/bin/env bash
# The rule rules/fee-and-collateral-warnings.shacl.ttl, run by cq-rdf over the devnet transactions of rules/fixtures/signer, over those of rules/fixtures/signer-with-producers, which carry the outputs
# they spend, and over the booking of the first with other fees and collateral.
#
# The amounts are those of the model (lean/CardanoKeri/Signer/RuleLevels.lean, feeWarnedAbove and collateralWarnedAbove): nothing is reported at the amount, and one lovelace above it is.
# Every finding must be a warning: the wallet refuses on sh:Violation alone, so one finding of that level would stop a signing the operator ruled is only warned of.
#
# Controls: with any one constraint removed a case is no longer reported; with the level taken off the shapes the findings are violations, and the check of the level finds them.
#
# Usage: check-fee-and-collateral-warnings.sh RULES_DIR
set -euo pipefail

rules=${1:?usage: check-fee-and-collateral-warnings.sh RULES_DIR}
fixtures=$rules/fixtures/signer
rule=$rules/fee-and-collateral-warnings.shacl.ttl
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
mkdir "$work/rule"
cp "$rule" "$work/rule/"

fail() {
    echo "FAIL $*" >&2
    failures=$((failures + 1))
}

# judge SHAPES GRAPH: one line a finding, its level and its message.
judge() {
    local status=0
    cq-rdf shacl --shapes "$1" <"$2" >"$work/report" 2>&1 || status=$?
    # 1 is a report with a violation; 0 is one without, or nothing at all when nothing is found
    if [ "$status" -gt 1 ] || { [ -s "$work/report" ] && ! grep -Eq "sh:conforms +(true|false)" "$work/report"; }; then
        cat "$work/report" >&2
        exit 2
    fi
    perl -0ne 'while (/sh:resultMessage "([^"]*)" ;\s*sh:resultSeverity (\S+) ;/g) { print "$2 $1\n" }' "$work/report" | sort -u
}

fee="the fee is"
declared="if a script fails, [0-9]+ lovelace of collateral is lost"
all="all the collateral is lost"
rest="is put up and"
unknown="neither it nor the bundle says how much"

# matches GOT WANTED: the wanted sentences (separated by |) are the ones reported, each a warning, and there is no other.
matches() {
    local part count=0
    [ -n "$2" ] || { [ -z "$1" ]; return; }
    while read -r part; do
        [ "$(grep -cE "^sh:Warning .*$part" <<<"$1")" -eq 1 ] || return 1
        count=$((count + 1))
    done < <(tr '|' '\n' <<<"$2")
    [ "$(grep -c . <<<"$1")" -eq "$count" ]
}

### the devnet transactions
honest=0
for file in "$fixtures"/*.unaltered.ttl; do
    name=$(basename "$file" .unaltered.ttl)
    # These three were built by the end-to-end harness and not by a ckeri command: nothing of their collateral comes back, they declare no total, and their graph does not hold the output it spends.
    case $name in
    checkpoint-convict | checkpoint-top-up | termination-booking) want=$unknown ;;
    *) want= ;;
    esac
    got=$(judge "$work/rule" "$file")
    if matches "$got" "$want"; then echo "ok   $name, as built: ${want:-no warning}"; else fail "$name, as built: wanted '${want:-no warning}', reported '$got'"; fi
    honest=$((honest + 1))
done
[ "$honest" -ge 17 ] || fail "only $honest devnet transactions were judged"

### the devnet transactions with the outputs they spend: no step ckeri builds is warned of
for file in "$rules"/fixtures/signer-with-producers/*.ttl; do
    name=$(basename "$file" .ttl)
    # The four the end-to-end harness built with a whole output as collateral, no return and no declared total: what is put up is known here, and it is above the amount.
    case $name in
    *.overlay) continue ;;
    checkpoint-convict | checkpoint-top-up | termination-booking | termination-fold) want=$all ;;
    *) want= ;;
    esac
    got=$(judge "$work/rule" "$file")
    if matches "$got" "$want"; then echo "ok   $name, with the outputs it spends: ${want:-no warning}"; else fail "$name, with the outputs it spends: wanted '${want:-no warning}', reported '$got'"; fi
    honest=$((honest + 1))
done
[ "$honest" -ge 32 ] || fail "only $honest devnet transactions were judged"

### the booking with another fee, and with collateral of its own
booking=$(grep -oE '^<urn:cardano:tx:[0-9a-f]+>' "$fixtures/registration-booking.unaltered.ttl" | head -1)
[ -n "$booking" ] || { echo "FAIL the booking has no transaction" >&2; exit 2; }
grep -vE 'cardano:(hasCollateralInput|hasCollateralReturn|totalCollateral) ' "$fixtures/registration-booking.unaltered.ttl" >"$work/bare.ttl"
[ "$(diff "$fixtures/registration-booking.unaltered.ttl" "$work/bare.ttl" | grep -c '^<')" -eq 3 ] || { echo "FAIL the collateral of the booking was not taken off" >&2; exit 2; }

cases=()
declare -A graph_of want_of
# booking LABEL WANTED FEE: the booking without its collateral, with this fee and the Turtle of standard input.
booking() {
    local label=$1
    cases+=("$label")
    want_of[$label]=$2
    graph_of[$label]=$work/$(echo "$label" | tr -c 'a-z0-9\n' '-').ttl
    { sed -E "s/(cardano:hasFee) [0-9]+ /\1 $3 /" "$work/bare.ttl"; echo; cat; } >"${graph_of[$label]}"
    grep -q "cardano:hasFee $3 " "${graph_of[$label]}" || { echo "FAIL $label: the fee was not written" >&2; exit 2; }
}
# put_up N LOVELACE: a collateral input that spends an output of so much.
put_up() { echo "$booking cardano:hasCollateralInput _:added_input$1 . _:added_input$1 a cardano:Input ; cardano:resolvedTo _:added_paid$1 . _:added_paid$1 cardano:lovelace $2 ."; }
# back LOVELACE, total LOVELACE
back() { echo "$booking cardano:hasCollateralReturn _:added_return . _:added_return a cardano:Output ; cardano:lovelace $1 ."; }
total() { echo "$booking cardano:totalCollateral $1 ."; }

booking "a fee of 10 ada" "" 10000000 </dev/null
booking "a fee of one lovelace more than 10 ada" "$fee" 10000001 </dev/null
booking "15 ada of collateral declared" "" 200000 < <(put_up 1 50000000; back 35000000; total 15000000)
booking "one lovelace more than 15 ada of collateral declared" "$declared" 200000 < <(put_up 1 50000000; back 34999999; total 15000001)
booking "a high fee and much collateral" "$fee|$declared" 10000001 < <(put_up 1 50000000; back 34999999; total 15000001)
booking "15 ada of collateral, no return and no total" "" 200000 < <(put_up 1 15000000)
booking "one lovelace more than 15 ada of collateral, no return and no total" "$all" 200000 < <(put_up 1 15000001)
booking "three outputs of 6 ada as collateral, no return and no total" "$all" 200000 < <(put_up 1 6000000; put_up 2 6000001; put_up 3 6000002)
booking "two outputs of 6 ada as collateral, no return and no total" "" 200000 < <(put_up 1 6000000; put_up 2 6000001)
booking "two outputs of the same 8 ada as collateral, no return and no total" "$all" 200000 < <(put_up 1 8000000; put_up 2 8000000)
booking "50 ada of collateral, 35 back and no total" "" 200000 < <(put_up 1 50000000; back 35000000)
booking "50 ada of collateral, one lovelace less than 35 ada back and no total" "$rest" 200000 < <(put_up 1 50000000; back 34999999)
booking "collateral the bundle does not hold, no total" "$unknown" 200000 < <(echo "$booking cardano:hasCollateralInput _:added_input1 . _:added_input1 a cardano:Input .")
booking "collateral the bundle does not hold, 5 ada declared" "" 200000 < <(echo "$booking cardano:hasCollateralInput _:added_input1 . _:added_input1 a cardano:Input ."; total 5000000)

for label in "${cases[@]}"; do
    got=$(judge "$work/rule" "${graph_of[$label]}")
    if matches "$got" "${want_of[$label]}"; then echo "ok   $label: ${want_of[$label]:-no warning}"; else fail "$label: wanted '${want_of[$label]:-no warning}', reported '$got'"; fi
done

### no constraint is idle
constraints=$(grep -c '^  sh:sparql \[' "$rule")
[ "$constraints" -eq 5 ] || fail "the rule has $constraints constraints and the check knows 5: add its cases"
for n in $(seq 1 "$constraints"); do
    mkdir "$work/without-$n"
    # the select of the constraint is made one that finds nothing, so the shape and its level stay
    n=$n perl -0pe 'my $i = 0; s/(\$this a cardano:Transaction \.)/++$i == $ENV{n} ? "$1 FILTER ( 1 > 2 )" : $1/ge' "$rule" >"$work/without-$n/rule.shacl.ttl"
    if cmp -s "$rule" "$work/without-$n/rule.shacl.ttl"; then fail "constraint $n was not silenced"; fi
    missed=
    for label in "${cases[@]}"; do
        [ -n "${want_of[$label]}" ] || continue
        if ! matches "$(judge "$work/without-$n" "${graph_of[$label]}")" "${want_of[$label]}"; then missed=$label; break; fi
    done
    if [ -n "$missed" ]; then echo "ok   without constraint $n (control): $missed is no longer warned of"; else fail "without constraint $n every case is still reported: the constraint is idle"; fi
done

### the level is seen
mkdir "$work/no-level"
grep -v '^  sh:severity sh:Warning ;' "$rule" >"$work/no-level/rule.shacl.ttl"
label="a fee of one lovelace more than 10 ada"
got=$(judge "$work/no-level" "${graph_of[$label]}")
if grep -q '^sh:Violation ' <<<"$got" && ! matches "$got" "${want_of[$label]}"; then echo "ok   without the level (control): the finding is a violation, and the check says so"; else fail "without the level the check still takes the finding for a warning: '$got'"; fi

if [ "$failures" -ne 0 ]; then
    echo "$failures failures" >&2
    exit 1
fi
echo "the warnings on the fee and the collateral: $honest devnet transactions and ${#cases[@]} constructed ones are judged as they must be, each of the $constraints constraints is needed"
