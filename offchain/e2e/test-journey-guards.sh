#!/usr/bin/env bash
# The shared checks of the journeys that sign outside the run, run on their own: no chain, no key, no singular. Every refusal is shown beside a passing companion, and the
# signer is a stand-in that records whether it was invoked.
#   test-journey-guards.sh [JOURNEY_GUARDS]
set -uo pipefail
guards=${1:-$(dirname "$0")/journey-guards.sh}
failed=0
check() { # check DESCRIPTION CONDITION-EXIT-STATUS
  if [[ $2 -eq 0 ]]; then printf 'ok   %s\n' "$1"; else printf 'FAIL %s\n' "$1" >&2; failed=$((failed + 1)); fi
}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
TIP=0
tip_now() { echo "$TIP"; }
# shellcheck source=journey-guards.sh
source "$guards"

# --- the staging phase: Singular's strict horizon rule, a table over the boundary (500-slot epochs, k 10, f 1: ceil(3k/f) = 30) ------------------------------------------------
[[ $(horizon_slot 500 30 868) == 1000 && $(horizon_slot 500 30 470) == 500 && $(horizon_slot 500 30 471) == 1000 ]]
check "the horizons are those Singular's own NetworkTimeSpec records for that chain (868 -> 1000, 470 -> 500, 471 -> 1000)" $?
row() { stages_long 500 30 "$1" && echo long || echo short; }
[[ $(row 469) == short && $(row 470) == short && $(row 471) == long && $(row 499) == long ]]
check "phases 469 and 470 get the short bound, 471 and the epoch's last slot 499 the long one: 470 must not stage" $?
[[ $(row 1469) == short && $(row 1470) == short && $(row 1471) == long && $(row 1499) == long ]]
check "the same in a later epoch (1470 short, 1471 long)" $?
bound() { echo $(($(horizon_slot 500 30 "$1") - 1)); }
[[ $(bound 470) == 499 && $(bound 471) == 999 && $(bound 1994) == 2499 && $(bound 1970) == 1999 && $((499 - 470)) -eq 29 && $((999 - 471)) -eq 528 ]]
check "the bounds: phase 470 leaves 29 slots, 471 leaves 528; the observed tips 1994 -> 2499 and 1970 -> 1999" $?
first_long=$(for p in $(seq 0 499); do stages_long 500 30 "$p" && { echo "$p"; break; }; done)
first_long_100=$(for p in $(seq 0 99); do stages_long 100 30 "$p" && { echo "$p"; break; }; done)
[[ $first_long == 471 && $first_long_100 == 71 ]]
check "the first long phase is epochLength - ceil(3k/f) + 1: 471 at 500 slots, 71 at 100 slots" $?

# --- the window: one integral deadline bound to each staged body identity ------------------------------------------------------------------------------------------------------
id() { printf '%064d' "$1"; }
bundle_of() { # bundle_of DEADLINE... : a bundle with one body per deadline, identities 1..n
  local n=0 d items=()
  for d in "$@"; do
    n=$((n + 1))
    items+=("{\"identity\":\"$(id $n)\",\"deadline\":$d}")
  done
  printf '{"transactions":[%s]}' "$(IFS=,; echo "${items[*]}")"
}
receipt_of() { # receipt_of DEADLINE-JSON... : the receipt's bodies, the deadline given as JSON text (a number, a string, null, or the word absent)
  local n=0 d items=()
  for d in "$@"; do
    n=$((n + 1))
    if [[ $d == absent ]]; then items+=("{\"identity\":\"$(id $n)\"}"); else items+=("{\"identity\":\"$(id $n)\",\"deadline\":$d}"); fi
  done
  printf '{"outcome":"waiting-for-signatures","bundle":{"transactions":[%s]}}' "$(IFS=,; echo "${items[*]}")"
}
refusals() { printf '%s' "$1" >"$work/receipt.json"; printf '%s' "$2" >"$work/bundle.json"; window_refusals "$work/receipt.json" "$work/bundle.json"; }
nine=(2499 2499 2499 2499 2499 2499 2499 2499 2499)
[[ -z $(refusals "$(receipt_of "${nine[@]}")" "$(bundle_of "${nine[@]}")") ]]
check "nine whole bounds bound to the bundle's nine identities are accepted (the companion)" $?
partial=(2499 absent 2499 2499 2499 2499 2499 2499 2499)
r=$(refusals "$(receipt_of "${partial[@]}")" "$(bundle_of "${nine[@]}")")
[[ $r == *"body 2: the receipt states no finite integral upper bound"* ]]
check "a receipt that omits one body's deadline is refused for that body" $?
[[ $(jq -r '[.bundle.transactions[].deadline] | min' <<<"$(receipt_of "${partial[@]}")") == null ]]
check "control: the earlier reduction (jq min over the receipt's deadlines) answers null for it, which only a numeric check on the minimum caught; a numeric minimum hides a text" $?
text=(2499 '"2499"' 2499 2499 2499 2499 2499 2499 2499)
[[ $(jq -r '[.bundle.transactions[].deadline] | min' <<<"$(receipt_of "${text[@]}")") == 2499 ]]
check "control: with a text deadline among whole ones the earlier reduction still answers a valid number, 2499" $?
r=$(refusals "$(receipt_of "${text[@]}")" "$(bundle_of "${nine[@]}")")
[[ $r == *"body 2: the receipt states no finite integral upper bound"* ]]
check "a text deadline is refused for its body although the minimum is numeric" $?
for bad in null 2499.5 -1 1e30 '"x"' true; do
  set_bad=(2499 "$bad" 2499 2499 2499 2499 2499 2499 2499)
  r=$(refusals "$(receipt_of "${set_bad[@]}")" "$(bundle_of "${nine[@]}")")
  [[ $r == *"body 2: the receipt states no finite integral upper bound"* ]]
  check "a deadline of $bad is refused for its body" $?
done
whole=(2499 2499.0 2499 2499 2499 2499 2499 2499 2499)
[[ -z $(refusals "$(receipt_of "${whole[@]}")" "$(bundle_of "${nine[@]}")") ]]
check "a whole number written 2499.0 is the integer 2499 and is accepted (the companion of the fraction)" $?
r=$(refusals "$(receipt_of 2499 2499)" "$(bundle_of "${nine[@]}")")
[[ $r == *"the receipt states 2 bodies for a bundle of 9"* ]]
check "a receipt with fewer bodies than the bundle is refused" $?
r=$(refusals "$(receipt_of 2499)" "$(bundle_of 2498)")
[[ $r == *"body 1: the receipt bound 2499 is not the bundle deadline 2498"* ]]
check "a bound that is not the bundle's deadline for that body is refused" $?
r=$(refusals '{"bundle":{"transactions":[{"identity":"'"$(id 2)"'","deadline":2499}]}}' "$(bundle_of 2499)")
[[ $r == *"body 1: the receipt names identity $(id 2), the bundle $(id 1)"* ]]
check "a bound stated for another body identity is refused" $?
r=$(refusals 'not json' "$(bundle_of 2499)")
[[ $r == *"not a readable document"* ]]
check "a receipt that is not a document is refused" $?
r=$(refusals '{}' '{"transactions":[]}')
[[ $r == *"names no list of bodies"* ]]
check "an empty bundle and a receipt without bodies are refused" $?

# --- the signer is never invoked on a refusal ------------------------------------------------------------------------------------------------------------------------------------
signer() { touch "$work/signed"; }
guarded_rc=
signer_ran=
sign_with() { # sign_with RECEIPT-JSON BUNDLE-JSON NEED TIP: the result of guarded_sign, and whether the stand-in signer ran
  rm -f "$work/signed"
  printf '%s' "$1" >"$work/receipt.json"
  printf '%s' "$2" >"$work/bundle.json"
  TIP=$4
  guarded_sign "$work/receipt.json" "$work/bundle.json" "$3" signer >/dev/null
  guarded_rc=$?
  if [[ -e $work/signed ]]; then signer_ran=yes; else signer_ran=no; fi
}
good_receipt=$(receipt_of "${nine[@]}")
good_bundle=$(bundle_of "${nine[@]}")
sign_with "$good_receipt" "$good_bundle" 36 2400
[[ $guarded_rc -eq 0 && $signer_ran == yes ]]
check "window holds (99 slots left, 36 needed): the signer is invoked (the companion)" $?
sign_with "$good_receipt" "$good_bundle" 36 2463
[[ $guarded_rc -eq 0 && $signer_ran == yes ]]
check "the exact fit (36 left, 36 needed) is accepted" $?
sign_with "$good_receipt" "$good_bundle" 36 2464
[[ $guarded_rc -eq 97 && $signer_ran == no ]]
check "the remaining budget after the inspection is one slot short (35 left, 36 needed): refused with 97 and the signer was never invoked" $?
sign_with "$(receipt_of "${partial[@]}")" "$good_bundle" 36 2400
[[ $guarded_rc -eq 97 && $signer_ran == no ]]
check "a receipt with a body unbounded is refused with plenty of window: the signer was never invoked" $?
# the accepted whole spellings take the full guarded_sign path, receipt and bundle each spelled either way: the packaged jq prints 2499.0 as 2499.0, and the arithmetic must carry the integer
for spelling in 2499 2499.0 2.499e3 24990e-1; do
  for where in receipt bundle both; do
    r_spelled=2499; b_spelled=2499
    [[ $where == receipt || $where == both ]] && r_spelled=$spelling
    [[ $where == bundle || $where == both ]] && b_spelled=$spelling
    sign_with "$(receipt_of "$r_spelled" "$r_spelled")" "$(bundle_of "$b_spelled" "$b_spelled")" 36 2400
    [[ $guarded_rc -eq 0 && $signer_ran == yes ]]
    check "the whole number spelled $spelling ($where) takes the whole guarded_sign path: accepted, the recording signer is invoked" $?
    sign_with "$(receipt_of "$r_spelled" "$r_spelled")" "$(bundle_of "$b_spelled" "$b_spelled")" 36 2464
    [[ $guarded_rc -eq 97 && $signer_ran == no ]]
    check "the same spelling $spelling ($where) one slot short of the budget: refused with 97, the signer is not invoked" $?
  done
done
for fractional in 2499.5 2499.0001 2.4995e3 1e16 9007199254740992; do
  sign_with "$(receipt_of "$fractional" "$fractional")" "$(bundle_of "$fractional" "$fractional")" 36 2400
  [[ $guarded_rc -eq 97 && $signer_ran == no ]]
  check "the deadline $fractional (not whole, or beyond what every tool prints exactly) is refused with 97 before the signer, receipt and bundle agreeing" $?
done
# the staging check refuses a window too short for the inspection, before the inspection and the signing are even reached
TIP=2400
printf '%s' "$good_receipt" >"$work/receipt.json"
printf '%s' "$good_bundle" >"$work/bundle.json"
window_check "$work/receipt.json" "$work/bundle.json" 206 "after staging" >/dev/null
rc_stage=$?
[[ $rc_stage -eq 97 && $window_why == *"leaves 99 slots after the tip 2400; needed 206"* ]]
check "a stage whose window is shorter than the inspection plus the signing (99 left, 206 needed) is refused, with the numbers" $?
window_check "$work/receipt.json" "$work/bundle.json" 96 "after staging" >/dev/null
check "the same stage with a window of 96 slots needed is accepted (the companion)" $?

# --- the readback of a registered identity is chain-derived, not the asked identifier echoed back ---------------------------------------------------------------------------------
aid=EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
booking=$(printf 'b%.0s' {1..64})
checkpoint=$(printf 'c%.0s' {1..64})#0
CHECKPOINT_UNSPENT=1
provider_utxo_rows() { if [[ $1 == "$checkpoint" && $CHECKPOINT_UNSPENT == 1 ]]; then echo 1; else echo 0; fi; }
registered_out="$work/registered.out"
cat >"$registered_out" <<OUT
source: http://127.0.0.1/api/v1
identifier: $aid
current-key: DAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
checkpoint-output: $checkpoint
fold-transaction: $(printf 'f%.0s' {1..64})
pending-output: $(printf 'd%.0s' {1..64})#0
booking-transaction: $booking
booking-output-index: 0
inception-digest: $aid
links: complete
OUT
registered_on_chain "$registered_out" "$aid" "$booking"
check "a status that names a checkpoint output, complete links and the registration's booking transaction, the output unspent at the provider, is the registered identity (the companion)" $?
cat >"$work/echo.out" <<OUT
source: http://127.0.0.1/api/v1
identifier: $aid
checkpoint: none (no output holds the active token of this identifier)
OUT
grep -qx "identifier: $aid" "$work/echo.out"
check "control: the earlier predicate (exit 0 and the identifier line) is satisfied by the absent state's echo" $?
! registered_on_chain "$work/echo.out" "$aid" "$booking"
check "NEGATIVE CONTROL: a status of the absent state (checkpoint none, the asked identifier echoed back) is refused" $?
! registered_on_chain "$registered_out" "$aid" "$(printf '9%.0s' {1..64})"
check "a status whose booking transaction is not the registration's is refused" $?
CHECKPOINT_UNSPENT=0
! registered_on_chain "$registered_out" "$aid" "$booking"
check "a checkpoint output the provider does not show unspent is refused" $?
CHECKPOINT_UNSPENT=1
sed 's/^links: complete/links: not linked/' "$registered_out" >"$work/unlinked.out"
! registered_on_chain "$work/unlinked.out" "$aid" "$booking"
check "a status whose links are not complete is refused" $?
exit "$failed"
