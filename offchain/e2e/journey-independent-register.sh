#!/usr/bin/env bash
# Independent discovery of the DEPLOYMENT and of the BOOKED REQUEST by the state token, and the first public register and fold, after a registry was deployed through the external route. The folder is given the
# registry's state token, the provider and its own wallet and nothing else: `ckeri registry fold` without `--pending` finds the booking on the chain through Singular's discovery (cardano-keri issue 631
# https://github.com/lambdasistemi/cardano-keri/issues/631; premise: docs/design/registry-as-mpfs.md, "Technical premise: discovery of booked requests"):
#   journey-independent-register.sh DEVNET SINGULAR CKERI BLUEPRINT WITNESSED_EXPORT BUNDLE_CONTROL
# DEVNET is Singular's `devnet` launcher (started at protocol version 11, the version the register commands run at), SINGULAR its command, CKERI the packaged
# command, BLUEPRINT the compiled validators, WITNESSED_EXPORT the controller's signed export of a witnessed inception.
#   1. a registry is deployed, by the key file route (signed in the run) and by the external route (staged for an address, signed offline from a vault, sent by singular wallet submit)
#      and its address; the bundle is signed offline from the deployer's vault and sent by singular wallet submit's own submit
#   2. a second role, which holds no file of the deployment (an empty directory, a state home of its own, an empty environment), names the registry by that state
#      token alone and registers a first identity into it with its own wallet: exit 0, the provider received its submission, and what the role ran in holds only
#      its own state
#   3. a third such role, with its own funded vault, run from the state token, the provider and that vault alone whatever the controller's receipt held, folds the booking with no `--pending`: the command finds it on the chain from the state token (its command line holds neither the booking reference nor the
#      registrant's receipt), a second fold by the same role finds nothing and refuses without a submission (the control), and a fourth reads the registry back by the token alone: the answer must show the identity registered on the chain (a
#      checkpoint output the provider holds unspent, complete links, the booking transaction the registration made), which a status echoing the asked identifier cannot satisfy;
#      the same read before the fold (the absent state, "checkpoint: none") is the negative control and is refused by the same predicate
#   Before the external deployment is signed the owner checks its bodies against the live chain with Singular's bundle-check (BUNDLE_CONTROL, the test helper ckeri-bundle-control, writes the violated copies it must refuse) and the window is judged again
#   immediately before signing; the signer is invoked only when it holds (journey-guards.sh, tested on its own by test-journey-guards.sh)
# Every number the journey asserts is the command's own answer; the provider's own record of what it forwarded to the node is the count of submissions.
set -uo pipefail
devnet=${1:?usage: journey-independent-register.sh DEVNET SINGULAR CKERI BLUEPRINT WITNESSED_EXPORT BUNDLE_CONTROL}
singular=${2:?}
ckeri=${3:?}
blueprint=${4:?}
witnessed_export=${5:?}
bundle_control=${6:?usage: journey-independent-register.sh DEVNET SINGULAR CKERI BLUEPRINT WITNESSED_EXPORT BUNDLE_CONTROL}
failed=0
fail() {
  printf 'FAIL %s\n' "$*" >&2
  failed=$((failed + 1))
}
ok() { printf 'ok   %s\n' "$*"; }

work=$(mktemp -d)
export XDG_STATE_HOME=$work/state
home=$(mktemp -d)
cleanup() {
  [[ -n ${devpid:-} ]] && kill "$devpid" 2>/dev/null && wait "$devpid" 2>/dev/null
  rm -rf "$work" "$home"
}
trap cleanup EXIT

# the registrant's wallet (a key file) and the deployer's (a vault made by `singular wallet create`), both funded from their public addresses
printf '{"type":"PaymentSigningKeyShelley_ed25519","description":"","cborHex":"5820%s"}\n' "$(printf '5a%.0s' {1..32})" >"$work/payment.skey"
printf 'journey-passphrase\njourney-passphrase\n' | "$singular" wallet create --out "$work/wallet.vault" --network-magic 42 --passphrase-fd 0 >"$work/vault.out" 2>"$work/vault.err" ||
  { fail "singular wallet create: $(head -c 200 "$work/vault.err")"; exit 1; }
vault_address=$(grep -o 'addr_test[0-9a-z]*' "$work/vault.out" | head -1)
[[ -n $vault_address ]] || { fail "no address from the vault: $(head -c 200 "$work/vault.out")"; exit 1; }
# the folder's own wallet: a vault made by `singular wallet create` under a passphrase of its own, which the registrant does not hold, funded from its public address when the chain starts
printf 'folder-passphrase\n' >"$work/folder.pass"
printf 'folder-passphrase\nfolder-passphrase\n' | "$singular" wallet create --out "$work/folder.vault" --network-magic 42 --passphrase-fd 0 >"$work/folder-vault.out" 2>"$work/folder-vault.err" ||
  { fail "singular wallet create (the folder): $(head -c 200 "$work/folder-vault.err")"; exit 1; }
folder_address=$(grep -o 'addr_test[0-9a-z]*' "$work/folder-vault.out" | head -1)
[[ -n $folder_address && $folder_address != "$vault_address" ]] || { fail "no address of its own from the folder's vault: $(head -c 200 "$work/folder-vault.out")"; exit 1; }
mkdir "$work/evidence"
chain_started=$(date +%s)
( cd "$work" && TMPDIR=$home exec "$devnet" --protocol-version 11 --evidence-dir "$work/evidence" --fund-skey "$work/payment.skey" --fund-outputs 6 --fund-lovelace 2000000000 \
  --fund-address "$vault_address:6:2000000000" --fund-address "$folder_address:6:2000000000" ) >"$work/devnet.out" 2>"$work/devnet.err" &
devpid=$!
for _ in $(seq 1 120); do
  [[ -s $work/devnet.out ]] && break
  kill -0 "$devpid" 2>/dev/null || break
  sleep 2
done
settings=$(head -n 1 "$work/devnet.out")
url=$(printf '%s' "$settings" | jq -r '.providerUrl // empty')
timedir=$(printf '%s' "$settings" | jq -r '.networkTimeDirectory // empty')
[[ -n $url ]] || { fail "the chain did not print its settings: $(head -c 300 "$work/devnet.err")"; exit 1; }
ok "the chain is up at $url (protocol version 11), $(( $(date +%s) - chain_started )) s after its start"
exchange_log=$work/evidence/independent-facade-sources.jsonl
provider=(--koios-url "$url" --network-magic 42 --network-time "$timedir")
terms=(--registration-cost 1000000 --minimum-tip 500000 --process-time 90000 --booking-width 60000 --minimum-ada 2000000 --max-equivocators 1)
# the provider's own record of what it forwarded to the node
sends() {
  [[ -f $exchange_log ]] || { echo "unreadable"; return; }
  jq -s '[.[] | select(.kind == "actual-node-submission" or (.kind == "http-ledger-exchange" and (.path | endswith("/submittx"))))] | length' "$exchange_log" 2>/dev/null || echo "unreadable"
}


# ---------------------------------------------------------------------------------------------------------------------------------------
# The window of a staged body, and what this journey does about the chain's
# ---------------------------------------------------------------------------------------------------------------------------------------
# The validity upper bound of a staged body is Singular's, chosen when the body is built (pinned Singular e460fb4d):
#   lib/Singular/State/Assemble.hs:239-245  windowFromTip: wanted = the slot at the tip's start plus the width; every caller passes usualSpan (Assemble.hs:250-251: one hour)
#   local-services/Singular/Registry/NetworkTime.hs:386-412  capValidityUpper: the bound is min(wanted, horizon - 1)
#   local-services/Singular/Registry/NetworkTime.hs:352-383  ledgerHorizon: the first slot of the epoch AFTER the one that holds tip + ceil(3k/f)
# There is no option for the width. On PREPROD (slot 1 s, k 2160, f 0.05, epoch 432000) the horizon is 36 hours away and the bound is the hour: an offline signer has an HOUR.
# On the facade chain of Singular's devnet at protocol version 11 the epoch is 100 slots of 0.1 s with k 10 and f 1 (Singular offchain/e2e-test/genesis-protocol-11/shelley-genesis.json,
# selected by E2E_GENESIS_DIR_PROTOCOL_11, devnet/Main.hs:357-363; the wrapper only defaults it, offchain/flake.nix:316-321), so tip + ceil(3k/f) = tip + 30 and a body built at the
# phase p of its epoch gets the end of that epoch when p <= 70 (p = 70 is the equality case: tip + 30 is exactly the next epoch's first slot and the horizon is that slot itself, NetworkTime.hs:368-372) and the end of the next one when p > 70: at most 100 + 30 - 1 = 129 slots of life. Staging nine bodies takes 128 slots
# there (evidence-621/note399, runs 7 and 8; the staging duration is not the age of a body: the first body is the oldest when the receipt is complete). No retry and no alignment
# of the phase can leave room for an offline signer on such a chain (run 8: the nearest bound was already one slot behind the tip when staging ended).
# So this journey runs on that genesis with its epochs lengthened to 500 slots and nothing else changed (the copy pv11LongEpochGenesis of offchain/flake.nix, cmp-checked against
# the pinned one): the first body lives 499 - p slots from the phase p of its build when p <= 470 and 999 - p when p > 470 (471 or later: 528 slots at 471), so at 500 slots the nine-body stage (128 slots) and the signing (11 + 5 + 20) fit only when p <= 335 or p >= 471: the journey therefore waits, on a condition read from the chain, for the first long phase 471 (the horizon has then just crossed strictly into the next epoch: at phase 470 it is still the old epoch's end, 29 slots away), which gives its first body at least 528 slots. It stages
# once, asserts from the receipt that every body's upper bound leaves the signing time plus the submit start plus a margin, before it signs, signs once, submits once, and on
# body-expired fails with the bound, the tip and the times. The numbers, in slots, measured on the chain at 100 (runs 1 to 5: tip at the end of staging and after the vault's
# signing, 484 -> 495, 684 -> 695, 886 -> 896, 1084 -> 1094, 1290 -> 1300; a submit that began four slots after signing already found its bound passed):
signing_slots=11
submit_start_slots=5
margin_slots=20
inspection_slots=60   # measured: nine bodies and four controls took 26 slots in two runs (evidence-621/note415/independent-register-run1-FAILED-booking-parse.log, independent-register-run2.log), from the tip sampled after staging to the one sampled before the signer; twice that, rounded up to a multiple of ten
genesis_file=$timedir/shelley-genesis.json
epoch_length=$(jq -r '.epochLength // empty' "$genesis_file" 2>/dev/null)
security_param=$(jq -r '.securityParam // empty' "$genesis_file" 2>/dev/null)
active_coeff=$(jq -r '.activeSlotsCoeff // empty' "$genesis_file" 2>/dev/null)
slot_length=$(jq -r '.slotLength // empty' "$genesis_file" 2>/dev/null)
if [[ -z $epoch_length || -z $security_param || -z $active_coeff || -z $slot_length ]]; then
  fail "the chain's network time directory names no epoch length, security parameter, active slot coefficient and slot length: $genesis_file"
  exit "$failed"
fi
horizon_slots=$(awk -v k="$security_param" -v f="$active_coeff" 'BEGIN { x = 3 * k / f; printf "%d", (x == int(x)) ? x : int(x) + 1 }')
printf 'note the chain runs with epoch length %s slots, k %s, f %s, slot length %s s (read from %s): tip + %s slots decides the horizon\n' \
  "$epoch_length" "$security_param" "$active_coeff" "$slot_length" "$genesis_file" "$horizon_slots"
tip_now() { curl -s -m 10 "$url/tip" | jq -r '.[0].abs_slot // empty' 2>/dev/null; }
# the window checks and the staging rule shared with the other journeys that sign outside the run (journey-guards.sh)
source "${JOURNEY_GUARDS:?JOURNEY_GUARDS names journey-guards.sh}"
staging_need=$((inspection_slots + signing_slots + submit_start_slots + margin_slots))
signing_need=$((signing_slots + submit_start_slots + margin_slots))
# wait_for_staging_phase: staging begins when a body built now gets the long bound, by Singular's own strict horizon rule (stages_long of journey-guards.sh: phase EPOCH - ceil(3k/f) is the
# equality case and still gets the short bound; the first long phase is one later, 471 at 500 slots), and at most ten slots after that first phase
wait_for_staging_phase() {
  local first=$((epoch_length - horizon_slots + 1)) tip phase waited=0 limit began
  [[ $first -gt 1 ]] || { fail "the epoch (${epoch_length} slots) is not longer than the horizon (${horizon_slots}): no phase of it widens the window"; exit "$failed"; }
  limit=$(awk -v l="$epoch_length" -v s="$slot_length" 'BEGIN { printf "%d", (2 * l * s + 30) * 10 }')
  began=$(date +%s)
  while ((waited < limit)); do
    tip=$(tip_now)
    if [[ $tip =~ ^[0-9]+$ ]]; then
      phase=$((tip % epoch_length))
      if stages_long "$epoch_length" "$horizon_slots" "$tip" && ((phase <= first + 10)); then
        printf 'note staging begins at %s: tip slot %s, phase %s of %s (a body built here has the horizon beyond the next epoch: tip + %s is past its first slot); waited %s s\n' "$(date +%T)" "$tip" "$phase" "$epoch_length" "$horizon_slots" "$(($(date +%s) - began))"
        return 0
      fi
    fi
    sleep 0.1
    waited=$((waited + 1))
  done
  fail "the tip never reached the first long-bound phase $first of $epoch_length within the time its epochs allow"
  exit "$failed"
}
# inspect_staged BUNDLE: the owner's check before signing, as the other journeys make it: Singular's bundle check (reads the live chain, opens no key, sends nothing) passes every body of the bundle in order,
# and four deliberate violations of it (copies of the bundle written by the helper) are each refused at the check the helper names, at the violated body and at no earlier one
inspect_staged() {
  local bundle=$1 report=$work/deploy.inspection.json name said position must violated=$work/deploy.violated.json
  "$singular" bundle-check "${provider[@]}" --receipt "$report" "$bundle" >"$report.stdout" 2>"$report.stderr" ||
    { fail "the pre-signing check refused the staged bundle: $(head -c 300 "$report.stdout") $(head -c 200 "$report.stderr")"; return 1; }
  [[ $(jq -r '.transactions[].identity' "$report" 2>/dev/null) == "$(jq -r '.transactions[].identity' "$bundle")" ]] && jq -e '.passed == true' "$report" >/dev/null 2>&1 ||
    { fail "the check report does not pass every body of the bundle in its order"; return 1; }
  for name in fee-zero validity-expired input-invented payer-unknown; do
    said=$("$bundle_control" "$name" "$bundle" "$violated" 2>"$work/control-$name.err") ||
      { fail "the control $name could not be written: $said $(head -c 200 "$work/control-$name.err")"; return 1; }
    position=$(jq -r '.position' <<<"$said")
    must=$(jq -r '."must-fail"' <<<"$said")
    "$singular" bundle-check "${provider[@]}" "$violated" >"$work/control-$name.json" 2>"$work/control-$name.err"
    [[ $? -eq 1 ]] &&
      jq -e --argjson k "$position" --arg must "$must" '(.transactions[$k - 1].checks | map(select(.verdict == "failed") | .check) | index($must)) != null and ([.transactions[:$k - 1][].checks[] | select(.verdict == "failed")] | length == 0)' "$work/control-$name.json" >/dev/null 2>&1 ||
      { fail "the control $name was not refused at $must in body $position: $(head -c 300 "$work/control-$name.json")"; return 1; }
  done
  return 0
}
# provider_utxo_rows REF: the number of unspent rows the provider answers for one output reference
provider_utxo_rows() {
  local ref=$1
  curl -s -m 20 -X POST -H 'content-type: application/json' -d "{\"_utxo_refs\":[\"$ref\"]}" "$url/utxo_info" |
    jq -r --arg tx "${ref%#*}" --argjson ix "${ref#*#}" 'if type == "array" then [.[] | select(.tx_hash == $tx and .tx_index == $ix and .is_spent == false)] | length else 0 end' 2>/dev/null
}

# the roles that hold no file of the deployment, by the state token alone (LABEL TOKEN): a first register, then a read
aid=$(grep -ao '"i":"[^"]*"' "$witnessed_export" | head -1 | cut -d'"' -f4)
independent_roles() {
  local label=$1 token=$2 indep sends_before registered read_code booking_tx booking_out fold_dir folded folded_outputs again nothing sends_after receipt_ok registrant_marks spent_before spent_after
  indep=$work/independent-register-$label
  mkdir -p "$indep"
  sends_before=$(sends)
  ( cd "$indep" && env -i PATH="$PATH" HOME="$indep" XDG_STATE_HOME="$indep/state" "$ckeri" registry register --blueprint "$blueprint" \
      --state-token "$token" "${provider[@]}" --signing-key "$work/payment.skey" --kli-export "$witnessed_export" >"$work/independent-register-$label.out" 2>"$work/independent-register-$label.err" )
  registered=$?
  if [[ $registered -eq 0 ]] && [[ $(ls -A "$indep" | tr '\n' ' ') == "state " ]] && [[ $(sends) =~ ^[0-9]+$ && $(sends) -gt $sends_before ]]; then
    ok "$label: a role with no file of the deployment registered a first identity by the state token alone; the provider received its submission, and the directory it ran in holds only its own state"
  else
    fail "$label: register by the state token: exit $registered, directory '$(ls -A "$indep" | tr '\n' ' ')', sends $sends_before -> $(sends): $(head -c 300 "$work/independent-register-$label.err") $(jq -c '{outcome, cause, reason}' "$work/independent-register-$label.out" 2>/dev/null | head -c 700)"
  fi
  # the booking the registration made, from the command's own answer: its transaction and its output (what a fold is told)
  # the register command ends as Singular's write ends: one JSON receipt on standard output whose fields name the booking (the plain-line form is read too)
  booking_tx=$(jq -r '.["booking-transaction"] // empty' "$work/independent-register-$label.out" 2>/dev/null | head -1)
  booking_out=$(jq -r '.["booking-output"] // empty' "$work/independent-register-$label.out" 2>/dev/null | head -1)
  [[ -n $booking_tx ]] || booking_tx=$(sed -n 's/^booking-transaction: \([0-9a-f]\{64\}\)$/\1/p' "$work/independent-register-$label.out" | head -1)
  [[ -n $booking_out ]] || booking_out=$(sed -n 's/^booking-output: \([0-9a-f]\{64\}#[0-9]*\)$/\1/p' "$work/independent-register-$label.out" | head -1)
  # the controller's receipt is read for the assertions only: the folder below is run from public inputs and its own vault whether or not the receipt could be read
  receipt_ok=1
  if [[ -z $booking_tx || -z $booking_out || ${booking_out%#*} != "$booking_tx" ]]; then
    receipt_ok=0
    fail "$label: the register command names no booking transaction and output that agree (transaction '$booking_tx', output '$booking_out')"
  fi
  # a third role reads the registry by the token alone. Before the booking is folded the identity is not registered on the chain: the answer is the absent state, which the predicate
  # must refuse although the command exits 0 and echoes the asked identifier (the negative control); after a fold, by a role that also holds no file of the deployment, the answer must
  # show the identity registered on the chain
  read_status() { # read_status NAME: a role in a directory and state of its own reads the registry by the token; the answer is in $work/independent-read-$label-NAME.out
    local dir=$work/independent-read-$label-$1
    mkdir -p "$dir"
    ( cd "$dir" && env -i PATH="$PATH" HOME="$dir" XDG_STATE_HOME="$dir/state" "$ckeri" status --aid "$aid" \
        --koios-url "$url" --network-magic 42 --network-time "$timedir" --blueprint "$blueprint" --state-token "$token" >"$dir.out" 2>"$dir.err" )
  }
  read_status before-fold
  read_code=$?
  # the live pre-fold branch asserts the absent state ITSELF: the exact line `checkpoint: none` and no checkpoint output line, besides the refusal by the aggregate predicate (which a checkpoint
  # with incomplete links would also earn)
  pre=$work/independent-read-$label-before-fold.out
  if [[ $read_code -eq 0 ]] && grep -qx "identifier: $aid" "$pre" && grep -qx 'checkpoint: none (no output holds the active token of this identifier)' "$pre" && ! grep -q '^checkpoint-output:' "$pre" && ! registered_on_chain "$pre" "$aid" "$booking_tx"; then
    ok "$label: NEGATIVE CONTROL: before the fold the status exits 0, echoes the asked identifier and states the absent state itself (the line 'checkpoint: none (no output holds the active token of this identifier)', no checkpoint-output line), and the chain-derived predicate refuses it"
  else
    fail "$label: the status before the fold is not the absent state the predicate refuses: exit $read_code: $(head -c 300 "$work/independent-read-$label-before-fold.err") $(head -c 300 "$work/independent-read-$label-before-fold.out")"
  fi
  # the booked output as the provider holds it before the fold, positively: exactly one row for exactly that reference with is_spent false (a failed or malformed call is `invalid`, never "no unspent row").
  # The reference comes from the controller's receipt and is used on the assertion side only; the folder is not told of it. The raw reply is kept.
  spent_before="invalid: the controller's receipt names no booked output"
  [[ $receipt_ok -ne 1 ]] || spent_before=$(utxo_spent_state "$url" "$booking_out" "$work/booked-before-$label.json")
  fold_dir=$work/independent-fold-$label
  # the folder: a role with an empty directory, state and environment, the state token, the provider and its OWN funded vault (folder.vault under its own passphrase, which the registrant does not hold). It is given no
  # reference: `registry fold` without `--pending` finds the booking on the chain (issue 631). It runs from those public inputs alone, whatever the controller's receipt held; the receipt is used on the assertion side.
  mkdir -p "$fold_dir"
  fold_args=(registry fold --blueprint "$blueprint" --state-token "$token" "${provider[@]}" --vault "$work/folder.vault" --passphrase-fd 3)
  printf '%s\n' "${fold_args[@]}" >"$fold_dir.args"
  sends_before=$(sends)
  ( cd "$fold_dir" && env -i PATH="$PATH" HOME="$fold_dir" XDG_STATE_HOME="$fold_dir/state" "$ckeri" "${fold_args[@]}" 3<"$work/folder.pass" >"$fold_dir.out" 2>"$fold_dir.err" )
  folded=$?
  sends_after=$(sends)
  # public receipts (no key, no passphrase), kept when asked, as the real ones the user guide's parser is exercised on (check-registry-journey-guide.sh)
  if [[ -n ${JOURNEY_KEEP_RECEIPTS:-} ]]; then
    cp "$work/independent-register-$label.out" "$JOURNEY_KEEP_RECEIPTS/register-receipt-${label// /-}.json" 2>/dev/null
    cp "$fold_dir.out" "$JOURNEY_KEEP_RECEIPTS/fold-receipt-${label// /-}.json" 2>/dev/null
    cp "$work/independent-read-$label-before-fold.out" "$JOURNEY_KEEP_RECEIPTS/checkpoint-before-fold-${label// /-}.txt" 2>/dev/null
  fi
  if [[ $folded -ne 0 ]]; then
    fail "$label: fold by the state token alone, own vault, no --pending: exit $folded, expected 0: $(head -c 300 "$fold_dir.err") $(jq -c '{outcome, cause, reason}' "$fold_dir.out" 2>/dev/null | head -c 500)"
    return
  fi
  # what the folder held, asked, and was given: no reference, nothing of the registrant's, the booking found by the command itself and named by its own receipt
  folded_outputs=$(jq -r '[.folded[]?.output] | join(" ")' "$fold_dir.out" 2>/dev/null)
  # the registrant's receipt on the assertion side: its reference is looked for in the folder's arguments only when it could be read (an empty pattern would match every line)
  registrant_marks=(-e '--pending' -e payment.skey -e "independent-register-$label")
  [[ $receipt_ok -ne 1 ]] || registrant_marks+=(-e "$booking_out" -e "$booking_tx")
  if [[ ! -s $fold_dir.args ]] || grep -q "${registrant_marks[@]}" "$fold_dir.args" \
    || [[ $(ls -A "$fold_dir" | tr '\n' ' ') != "state " ]]; then
    fail "$label: the folder held more than the state token, the provider and its own vault: arguments '$(tr '\n' ' ' <"$fold_dir.args")', directory '$(ls -A "$fold_dir" | tr '\n' ' ')'"
  elif [[ $receipt_ok -eq 1 && $folded_outputs == "$booking_out" && $sends_before =~ ^[0-9]+$ && $sends_after =~ ^[0-9]+$ && $sends_after -eq $((sends_before + 1)) ]]; then
    ok "$label: the folder (own vault folder.vault, own directory and state, the state token and the provider, no --pending, no reference, nothing of the registrant's) found the booking $booking_out on the chain and folded exactly it; the provider received one submission ($sends_before -> $sends_after)"
  else
    fail "$label: the fold without --pending did not fold the booking with one submission: folded '$folded_outputs', expected '${booking_out:-unreadable}', provider submissions '$sends_before' -> '$sends_after'"
  fi
  # the control: the same folder again, on the same chain. The booking is spent and nothing is left to fold: Singular's own diagnostic, the client refusal exit of the packaged command (10) and
  # no submission, by two readable numeric counts of the provider's own record that are equal
  again=$work/independent-fold-again-$label
  mkdir -p "$again"
  sends_before=$(sends)
  ( cd "$again" && env -i PATH="$PATH" HOME="$again" XDG_STATE_HOME="$again/state" "$ckeri" "${fold_args[@]}" 3<"$work/folder.pass" >"$again.out" 2>"$again.err" )
  nothing=$?
  sends_after=$(sends)
  if [[ $nothing -eq 10 ]] && cat "$again.out" "$again.err" | grep -q 'there is nothing to fold yet' && cat "$again.out" "$again.err" | grep -q 'nothing was submitted; nothing was spent' \
    && [[ $sends_before =~ ^[0-9]+$ && $sends_after =~ ^[0-9]+$ && $sends_after -eq $sends_before ]]; then
    ok "$label: CONTROL: the same folder, with the booking already folded, finds nothing: exit $nothing (the client refusal), Singular's 'there is nothing to fold yet', provider submissions $sends_before -> $sends_after"
  else
    fail "$label: the control fold, with nothing left on the chain, did not refuse as nothing to fold with exit 10 and no submission: exit $nothing, provider submissions '$sends_before' -> '$sends_after': $(head -c 400 "$again.err") $(head -c 300 "$again.out")"
  fi
  # the booked output is spent on the chain by the folder's transaction: positively unspent before, positively spent after (exactly one row for the exact reference with is_spent true)
  spent_after="invalid: the controller's receipt names no booked output"
  [[ $receipt_ok -ne 1 ]] || spent_after=$(utxo_spent_state "$url" "$booking_out" "$work/booked-after-$label.json")
  if spent_transition "$spent_before" "$spent_after"; then
    ok "$label: the booked output $booking_out is spent on the chain by the fold: the provider's row before $(jq -c '.[0] | {tx_hash, tx_index, is_spent}' "$work/booked-before-$label.json"), after $(jq -c '.[0] | {tx_hash, tx_index, is_spent}' "$work/booked-after-$label.json")"
    [[ -z ${JOURNEY_KEEP_RECEIPTS:-} ]] || cp "$work/booked-before-$label.json" "$work/booked-after-$label.json" "$JOURNEY_KEEP_RECEIPTS/" 2>/dev/null
  else
    fail "$label: the booked output is not positively shown unspent before and spent after the fold: before '$spent_before', after '$spent_after'"
  fi
  read_status after-fold
  read_code=$?
  [[ -z ${JOURNEY_KEEP_RECEIPTS:-} ]] || cp "$work/independent-read-$label-after-fold.out" "$JOURNEY_KEEP_RECEIPTS/checkpoint-after-fold-${label// /-}.txt" 2>/dev/null
  if [[ $read_code -eq 0 ]] && registered_on_chain "$work/independent-read-$label-after-fold.out" "$aid" "$booking_tx"; then
    ok "$label: after the fold a third role read the registry by the state token alone and the answer shows the identity registered on the chain: checkpoint output $(sed -n 's/^checkpoint-output: //p' "$work/independent-read-$label-after-fold.out"), complete links, the registration's booking transaction, the output unspent at the provider"
  else
    fail "$label: status by the state token after the fold: exit $read_code: $(head -c 300 "$work/independent-read-$label-after-fold.err") $(head -c 400 "$work/independent-read-$label-after-fold.out")"
  fi
}

# 1a. a registry deployed by the key file route: signed and sent in the run, one body after the other
mkdir "$work/keyroute"
( cd "$work/keyroute" && "$ckeri" registry deploy --blueprint "$blueprint" --signing-key "$work/payment.skey" "${provider[@]}" "${terms[@]}" >"$work/keyroute.out" 2>"$work/keyroute.err" )
code=$?
key_token=$(jq -r '.stateToken // empty' "$work/keyroute.out" 2>/dev/null)
if [[ $code -eq 0 && $key_token =~ ^[0-9a-f]{56}\.[0-9a-f]{64}$ ]]; then
  ok "the key file route deployed a registry and printed its state token"
  independent_roles "after the key file route" "$key_token"
else
  fail "the key file route: exit $code: $(head -c 300 "$work/keyroute.err")"
fi

# 1b. a registry deployed by the external route: staged for the vault's address, signed offline from the vault, sent by singular wallet submit's own submit, once each. The window of a
# staged body is the one explained above; this is where it matters.
mkdir "$work/deployer"
wait_for_staging_phase
staged_at=$(date +%T)
( cd "$work/deployer" && "$ckeri" registry deploy --blueprint "$blueprint" --wallet-address "$vault_address" --bundle "$work/deploy.bundle" "${provider[@]}" "${terms[@]}" >"$work/deploy.out" 2>"$work/deploy.err" )
staged=$?
token=$(jq -r '.expected.stateToken // empty' "$work/deploy.out" 2>/dev/null)
address=$(jq -r '.expected.registry // empty' "$work/deploy.out" 2>/dev/null)
if [[ $staged -eq 19 && $(jq -r .outcome "$work/deploy.out" 2>/dev/null) == waiting-for-signatures && -s $work/deploy.bundle ]]; then
  # every body bound to its identity and the window after staging covering the inspection too: a failure stops here, before any inspection and any signing
  window_check "$work/deploy.out" "$work/deploy.bundle" "$staging_need" "after staging (inspection $inspection_slots + signing $signing_slots + submit start $submit_start_slots + margin $margin_slots)" ||
    { fail "the window after staging does not hold, nothing is signed: $window_why [$window_said]"; exit "$failed"; }
  staged_tip=$window_tip
  ok "the external deployment is staged for the vault's address: exit 19, waiting for signatures, a bundle file"
else
  fail "the external deployment was not staged: exit $staged: $(head -c 300 "$work/deploy.err") $(head -c 300 "$work/deploy.out")"
  exit "$failed"
fi
if [[ $token =~ ^[0-9a-f]{56}\.[0-9a-f]{64}$ && -n $address ]]; then
  ok "the staged receipt names the registry: its state token and its address"
else
  fail "the staged receipt does not name the registry (token '$token', address '$address')"
  exit "$failed"
fi
inspect_staged "$work/deploy.bundle" || exit "$failed"
sign_bundle() { printf 'journey-passphrase\n' | "$singular" wallet sign "$work/deploy.bundle" --signing-key-vault "$work/wallet.vault" --passphrase-fd 0 --out "$work/deploy.witnesses" >"$work/sign.out" 2>"$work/sign.err"; }
# immediately before signing, now that the inspection and its controls are done: the window is judged again from the receipt and the bundle; the signer is invoked only when it holds
guarded_sign "$work/deploy.out" "$work/deploy.bundle" "$signing_need" sign_bundle
sign_code=$?
printf 'note the inspection and its controls took %s slots, from the tip sampled after staging to the tip sampled immediately before the signer was invoked (budget %s)\n' "$((window_tip - staged_tip))" "$inspection_slots"
if [[ $sign_code -eq 97 ]]; then
  fail "the window before signing does not hold, the signer was not invoked: $window_why [$window_said]"
  exit "$failed"
elif [[ $sign_code -ne 0 ]]; then
  fail "singular wallet sign: exit $sign_code: $(head -c 300 "$work/sign.err")"
  exit "$failed"
fi
signed_at=$(date +%T); signed_tip=$(tip_now)
printf 'note signed at %s: tip slot %s\n' "$signed_at" "$signed_tip"
"$singular" wallet submit "$work/deploy.bundle" --witnesses "$work/deploy.witnesses" "${provider[@]}" >"$work/submit.out" 2>"$work/submit.err"
submitted=$?
if [[ $submitted -eq 0 ]]; then
  ok "singular wallet submit sent the staged deployment"
  independent_roles "after the external route" "$token"
else
  fail "singular wallet submit: exit $submitted; staging began at $staged_at, signed at $signed_at (tip $signed_tip), the nearest validity upper bound $(jq -r '[.bundle.transactions[].deadline] | min' "$work/deploy.out"), the tip now $(tip_now): $(head -c 400 "$work/submit.err") $(head -c 400 "$work/submit.out")"
fi
exit "$failed"
