#!/usr/bin/env bash
# The checks the shell journeys that sign outside the run share, sourced by them (and run on their own by test-journey-guards.sh, with no chain):
#   - the validity window of a staged bundle: one integral deadline bound to each staged body identity BEFORE the bounds are reduced to a minimum,
#     the nearest judged against the tip as it is now, and the signer invoked only when it holds;
#   - the staging phase: Singular's own strict horizon rule at the epoch boundary;
#   - the chain-derived readback of a registered identity, which a status that echoes the asked identifier cannot satisfy.
# The caller defines tip_now (prints the tip slot) and, for the readback, provider_utxo_rows. Nothing here opens a key or sends anything.
#
# The rule of the window (pinned Singular e460fb4d): the validity upper bound of a staged body is min(wanted, horizon - 1) (local-services/Singular/Registry/NetworkTime.hs:386-412,
# capValidityUpper), the wanted bound being one hour from the tip (lib/Singular/State/Assemble.hs:239-251), and the horizon is the first slot of the epoch AFTER the one that
# holds tip + ceil(3k/f), except that when tip + ceil(3k/f) is exactly the first slot of its epoch the horizon is that slot itself (NetworkTime.hs:352-383, the equality
# branch at 368-372; Singular's own NetworkTimeSpec.hs:297-301 asserts horizon 500 at slot 470 and 1000 at slot 471 on its 500-slot devnet fixture, k 10, f 1).

# horizon_slot EPOCH_LENGTH HORIZON_SLOTS TIP: Singular's ledger horizon for a chain of equal epochs from slot 0 (HORIZON_SLOTS = ceil(3k/f))
horizon_slot() {
  local epoch=$1 horizon=$2 tip=$3 future anchor
  future=$((tip + horizon))
  anchor=$((future / epoch * epoch))
  if ((future == anchor)); then echo "$anchor"; else echo "$((anchor + epoch))"; fi
}

# stages_long EPOCH_LENGTH HORIZON_SLOTS TIP: true when a body built at this tip gets the long bound, the horizon lying beyond the end of the epoch the tip is in. Strict: the
# equality case (phase EPOCH_LENGTH - HORIZON_SLOTS) is the short one, the first long phase is EPOCH_LENGTH - HORIZON_SLOTS + 1 (471 at 500 slots with 30)
stages_long() {
  local epoch=$1 horizon=$2 tip=$3
  (($(horizon_slot "$epoch" "$horizon" "$tip") > (tip / epoch + 1) * epoch))
}

# window_refusals RECEIPT BUNDLE: one line for each reason the receipt does not state, for every body of the bundle, the identity of that body and one integral deadline (a
# number, whole, within the slot range) equal to the deadline the bundle records for it; nothing when every body is bound. Singular proves the bundle's identities and
# deadlines against the bodies when it reads the bundle. A body without a bound, or with a text, a fraction or a negative one, is a reason, never a skipped row.
window_refusals() {
  local out
  out=$(jq -r -n --slurpfile r "$1" --slurpfile b "$2" '
    def whole: type == "number" and . == floor and . >= 0 and . < 9007199254740992;
    ($r[0].bundle.transactions? // null) as $rt | ($b[0].transactions? // null) as $bt |
    if ($rt | type) != "array" or ($bt | type) != "array" or ($bt | length) < 1 then "the receipt or the bundle names no list of bodies"
    elif ($rt | length) != ($bt | length) then "the receipt states \($rt | length) bodies for a bundle of \($bt | length)"
    else
      range(0; $bt | length) as $i | $rt[$i] as $x | $bt[$i] as $y |
      (if ($x.identity | type) == "string" and ($x.identity | test("^[0-9a-f]{64}$")) and $x.identity == $y.identity then empty
       else "body \($i + 1): the receipt names identity \($x.identity // "none"), the bundle \($y.identity // "none")" end),
      (if ($x.deadline | whole) then empty else "body \($i + 1): the receipt states no finite integral upper bound" end),
      (if ($y.deadline | whole) then empty else "body \($i + 1): the bundle records no integral deadline" end),
      (if ($x.deadline | whole) and ($y.deadline | whole) and $x.deadline != $y.deadline
       then "body \($i + 1): the receipt bound \($x.deadline) is not the bundle deadline \($y.deadline)" else empty end)
    end' 2>/dev/null) || { echo "the receipt or the bundle is not a readable document"; return 0; }
  [[ -z $out ]] || printf '%s\n' "$out"
}

# window_check RECEIPT BUNDLE NEED MOMENT: the window as of the tip now. window_said carries the numbers, window_why every refusal; the result is 0 when each body is bound and the
# nearest bound leaves at least NEED slots after the tip, 97 otherwise (nothing is signed on 97)
window_said=
window_why=
window_tip=
window_check() {
  local receipt=$1 bundle=$2 need=$3 moment=${4:-now} tip refusals nearest remaining
  tip=$(tip_now)
  window_tip=$tip
  refusals=$(window_refusals "$receipt" "$bundle")
  [[ $tip =~ ^[0-9]+$ ]] || refusals=${refusals:+$refusals$'\n'}"the tip is unreadable ($tip)"
  nearest=
  remaining=?
  if [[ -z $refusals ]]; then
    # the accepted whole values are carried as plain integers (floor): a whole number spelled 2499.0 or 2.499e3 is the integer 2499 in the arithmetic below, not a literal that aborts it
    nearest=$(jq -r '[.bundle.transactions[].deadline] | min | floor' "$receipt" 2>/dev/null)
    if [[ $nearest =~ ^[0-9]+$ ]]; then
      remaining=$((nearest - tip))
      ((remaining >= need)) || refusals="the nearest upper bound $nearest leaves $remaining slots after the tip $tip; needed $need"
    else
      refusals="the nearest upper bound is not a plain whole number ('$nearest')"
    fi
  fi
  window_said="$moment: tip slot $tip, the nearest validity upper bound ${nearest:-unknown}, leaving $remaining slots; needed $need"
  window_why=$(printf '%s' "$refusals" | tr '\n' ';')
  printf 'note %s\n' "$window_said"
  [[ -z $refusals ]] && return 0
  return 97
}

# guarded_sign RECEIPT BUNDLE NEED SIGN_COMMAND...: the window is judged again now, from the receipt and the bundle, and SIGN_COMMAND (the wallet's signing) is invoked only when it
# holds; on a refusal it is never invoked and the result is 97
guarded_sign() {
  local receipt=$1 bundle=$2 need=$3
  shift 3
  window_check "$receipt" "$bundle" "$need" "immediately before signing" || return 97
  "$@"
}

# registered_on_chain STATUS_OUTPUT AID BOOKING_TRANSACTION: the reader's answer shows the identity registered on the chain, not the asked identifier echoed back. The answer
# must name the identifier, a checkpoint output (no "checkpoint: none"), the complete links from it, and the booking transaction the registration made; and the provider must show
# that checkpoint output unspent (provider_utxo_rows REF prints the number of unspent rows the provider answers for the output)
registered_on_chain() {
  local out=$1 aid=$2 booking=$3 checkpoint
  grep -qx "identifier: $aid" "$out" || return 1
  grep -q '^checkpoint: none' "$out" && return 1
  checkpoint=$(sed -n 's/^checkpoint-output: \([0-9a-f]\{64\}#[0-9]*\)$/\1/p' "$out")
  [[ -n $checkpoint && $(printf '%s\n' "$checkpoint" | grep -c .) == 1 ]] || return 1
  grep -qx 'links: complete' "$out" || return 1
  grep -qx "booking-transaction: $booking" "$out" || return 1
  [[ $(provider_utxo_rows "$checkpoint") == 1 ]]
}
