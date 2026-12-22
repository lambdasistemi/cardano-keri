#!/usr/bin/env bash
# The registry deployment on Singular's development chain, through each way of signing it that the command offers:
#   journey-deploy-routes.sh DEVNET SINGULAR CKERI BLUEPRINT SINGULAR_BLUEPRINT
# DEVNET is Singular's `devnet` launcher, SINGULAR its command, CKERI the packaged command, BLUEPRINT the compiled validators, SINGULAR_BLUEPRINT the one Singular ships (to have Singular write a native bundle for the controls).
# The chain is started once and funds two wallets from their public addresses: one signs with a key file, the other with a vault made by
# `ckeri wallet create`.
#   key file and vault: exit 0, exactly the two files, exactly ten distinct references named by the record, and for each of them the provider
#     answers 200 with one row of exactly that transaction id and index that is not spent.
#   external signer (an address and a new bundle file): Singular's native staged exit (19) and receipt (waiting for signatures, the eight bodies
#     of the deployment in order), a bundle file whose eight identities are the receipt's in the same order and which ckeri wallet sign
#     decodes (it refuses identities that are not those of the bodies), nothing sent (the provider's own exchange log holds no submission), no
#     transaction of the bundle on the chain, no record files. The command's present refusal is baseline evidence only and satisfies none of it.
# Controls, run first on the same chain: the checks refuse an empty bundle with exit 17, corrupt bytes with exit 0, unrelated text with exit 42
# and an extra artifact, and the row check refuses a truncated set, an error object, a spent row and a row of another reference.
set -uo pipefail
devnet=${1:?usage: journey-deploy-routes.sh DEVNET SINGULAR CKERI BLUEPRINT SINGULAR_BLUEPRINT}
singular=${2:?}
ckeri=${3:?}
blueprint=${4:?}
singular_blueprint=${5:?usage: journey-deploy-routes.sh DEVNET SINGULAR CKERI BLUEPRINT SINGULAR_BLUEPRINT BUNDLE_CONTROL}
bundle_control=${6:?usage: journey-deploy-routes.sh DEVNET SINGULAR CKERI BLUEPRINT SINGULAR_BLUEPRINT BUNDLE_CONTROL}
failed=0
fail() {
  printf 'FAIL %s\n' "$*" >&2
  failed=$((failed + 1))
}
ok() { printf 'ok   %s\n' "$*"; }

work=$(mktemp -d)
# Singular keeps each run's journal under the per-user state directory: this run keeps its own, so a chain that is gone is never reconciled against the journal of another
export XDG_STATE_HOME=$work/state
home=$(mktemp -d)
cleanup() {
  [[ -n ${devpid:-} ]] && kill "$devpid" 2>/dev/null && wait "$devpid" 2>/dev/null
  rm -rf "$work" "$home"
}
trap cleanup EXIT

# ---------------------------------------------------------------------------------------------------------------------------------------
# The row check: a reference is proved unspent by a successful answer holding exactly one row of that transaction id and index, not spent.
# ---------------------------------------------------------------------------------------------------------------------------------------
# proves_unspent REF HTTP_CODE BODY: 0 when proved, 1 when not (every other case fails closed)
proves_unspent() {
  local ref=$1 code=$2 body=$3 txid=${1%%#*} ix=${1##*#}
  [[ $code == 200 ]] || return 1
  printf '%s' "$body" | jq -e --arg txid "$txid" --argjson ix "$ix" \
    'type == "array" and length == 1 and (.[0] | type == "object" and .tx_hash == $txid and .tx_index == $ix and .is_spent == false)' >/dev/null 2>&1
}

# the references a record names: exactly ten distinct ones, or the empty set
record_refs() {
  local refs
  refs=$(jq -r '[.. | objects | select(has("transaction_id") and has("index")) | "\(.transaction_id)#\(.index)"] | unique | .[]' "$1" 2>/dev/null) || return 1
  [[ $(printf '%s\n' "$refs" | grep -c .) == 10 ]] || return 1
  printf '%s\n' "$refs"
}

# ---------------------------------------------------------------------------------------------------------------------------------------
# The chain and the wallets
# ---------------------------------------------------------------------------------------------------------------------------------------
printf '{"type":"PaymentSigningKeyShelley_ed25519","description":"","cborHex":"5820%s"}\n' "$(printf '5a%.0s' {1..32})" >"$work/payment.skey"
printf 'journey-passphrase\njourney-passphrase\n' | "$ckeri" wallet create --out "$work/wallet.vault" --network-magic 42 --passphrase-fd 0 >"$work/vault.out" 2>"$work/vault.err" ||
  {
    fail "ckeri wallet create: $(head -c 200 "$work/vault.err")"
    exit 1
  }
vault_address=$(grep -o 'addr_test[0-9a-z]*' "$work/vault.out" | head -1)
[[ -n $vault_address ]] || {
  fail "no address from the vault: $(head -c 200 "$work/vault.out")"
  exit 1
}
mkdir "$work/evidence"
( cd "$work" && TMPDIR=$home exec "$devnet" --evidence-dir "$work/evidence" --fund-skey "$work/payment.skey" --fund-outputs 6 --fund-lovelace 2000000000 \
  --fund-address "$vault_address:6:2000000000" ) >"$work/devnet.out" 2>"$work/devnet.err" &
devpid=$!
for _ in $(seq 1 120); do
  [[ -s $work/devnet.out ]] && break
  kill -0 "$devpid" 2>/dev/null || break
  sleep 2
done
settings=$(head -n 1 "$work/devnet.out")
url=$(printf '%s' "$settings" | jq -r '.providerUrl // empty')
timedir=$(printf '%s' "$settings" | jq -r '.networkTimeDirectory // empty')
[[ -n $url ]] || {
  fail "the chain did not print its settings: $(head -c 300 "$work/devnet.err")"
  exit 1
}
ok "the chain is up at $url"
exchange_log=$work/evidence/independent-facade-sources.jsonl

provider=(--koios-url "$url" --network-magic 42 --network-time "$timedir")
terms=(--registration-cost 1000000 --minimum-tip 1500000 --process-time 90000 --booking-width 60000 --minimum-ada 5000000 --max-equivocators 1)

# The window of a staged body. Its validity upper bound is Singular's, chosen when the body is built (pinned Singular e460fb4d): lib/Singular/State/Assemble.hs:239-245
# (windowFromTip, the width every caller passes is usualSpan, one hour, Assemble.hs:250-251) cut at local-services/Singular/Registry/NetworkTime.hs:386-412 (capValidityUpper) to the
# horizon of NetworkTime.hs:352-383 (ledgerHorizon: the first slot of the epoch AFTER the one that holds tip + ceil(3k/f)). On preprod (epoch 432000, k 2160, f 0.05) the horizon is 36
# hours away and the bound is the hour. This journey runs at protocol 10 on Singular's stock genesis (epoch 20000 slots of 0.1 s, k 10, f 1: Singular offchain/e2e-test/genesis), so a
# body gets the end of the epoch that holds its build tip + 30 slots: hours-scale except when the stage lands within the last slots of an epoch. The journey asserts it from the
# receipt before it signs, naming the numbers (slots), and fails loudly instead of as a body-expired at submit; it neither waits for a phase (an epoch is thirty-three minutes) nor retries.
signing_slots=11
submit_start_slots=5
margin_slots=20
inspection_slots=180   # measured: the inspection and its ten controls took 84, 86 and 83 slots (maximum 86: evidence-621/note411/deploy-routes.log, note411/final, note415/deploy-routes.log), from the tip sampled after staging to the one sampled before the signer; twice the maximum, rounded up to a multiple of ten
tip_now() { curl -s -m 10 "$url/tip" | jq -r '.[0].abs_slot // empty' 2>/dev/null; }
# the window checks of the journeys that sign outside the run (journey-guards.sh, tested on its own by test-journey-guards.sh): one integral deadline bound to each staged body identity,
# the nearest judged against the tip as it is now, and the signer invoked only when it holds
source "${JOURNEY_GUARDS:?JOURNEY_GUARDS names journey-guards.sh}"
staging_need=$((inspection_slots + signing_slots + submit_start_slots + margin_slots))
signing_need=$((signing_slots + submit_start_slots + margin_slots))

# the provider's own record of what was sent to the node: the submissions it forwarded, and the requests to its submission endpoint
sends() {
  [[ -f $exchange_log ]] || {
    echo "unreadable"
    return
  }
  jq -s '[.[] | select(.kind == "actual-node-submission" or (.kind == "http-ledger-exchange" and (.path | endswith("/submittx"))))] | length' "$exchange_log" 2>/dev/null || echo "unreadable"
}
# lookup_transport ADDRESS BASE_URL: the provider's answer to the wallet's output query, the body and then the HTTP code on a last line
lookup_transport() {
  curl -s -m 20 -w '\n%{http_code}' -X POST -H 'content-type: application/json' -d "{\"_addresses\":[\"$1\"]}" "$2/address_utxos"
}

# wallet_rows BODY: the references of the rows of an answer, sorted, one per line. Every row is validated before any reference is formed: a
# transaction id of 64 lowercase hexadecimal characters (a string) and an output index that is a nonnegative integer (a number), the provider's
# native representation (the whole string: a trailing newline is not a hash); the answer is exactly one JSON array; an empty set, a non-array, a non-object
# row, any invalid row or a second JSON document fails the whole answer
wallet_rows() {
  printf '%s' "$1" | jq -ers 'if length == 1 and (.[0] | type == "array" and length > 0 and all(.[]; type == "object" and (.tx_hash | type == "string" and test("\\A[0-9a-f]{64}\\z")) and (.tx_index | type == "number" and . >= 0 and . == floor))) then .[0] | [.[] | "\(.tx_hash)#\(.tx_index)"] | sort | .[] else error("an invalid answer") end' 2>/dev/null
}

# wallet_lookup ADDRESS [BASE_URL]: the address's output references; succeeds only when the provider answered 200 and every row is valid
wallet_lookup() {
  local out code
  out=$(lookup_transport "$1" "${2:-$url}") || return 1
  code=${out##*$'\n'}
  [[ $code == 200 ]] || return 1
  wallet_rows "${out%$'\n'*}"
}

# reconciled_landed RECEIPT HASH: the receipt's reconciled value names this very bundle exactly once among its bundles (every row with the hash is counted), and its state is landed
reconciled_landed() {
  jq -e --arg hash "$2" '.reconciled.bundles | type == "array" and ([.[] | select(.hash == $hash)] | length == 1) and ([.[] | select(.hash == $hash)][0].state == "landed")' "$1" >/dev/null 2>&1
}

# validity_ends RECEIPT ROOT: the receipt (exactly one JSON document, a success) names eight distinct 64-hex transaction identities; for each there is
# exactly one body saved under ROOT (Singular's journal keeps it as <identity>.cbor.hex), cardano-cli decodes it, its transaction id is the identity, and it
# states a finite validity upper bound (a positive slot). Anything else fails closed.
validity_ends() {
  local receipt=$1 root=$2 ids id files envelope view
  validity_failure=
  command -v cardano-cli >/dev/null 2>&1 || { validity_failure=tool; return 1; }
  [[ $(jq -s 'length' "$receipt" 2>/dev/null) == 1 ]] || { validity_failure=receipt-documents; return 1; }
  ids=$(jq -er 'select(.outcome == "success") | .transactions | if length == 8 and (unique | length) == 8 and all(.[]; type == "string" and test("\\A[0-9a-f]{64}\\z")) then .[] else error("eight distinct identities") end' "$receipt" 2>/dev/null) || { validity_failure=receipt-identities; return 1; }
  for id in $ids; do
    files=$(find "$root" -type f -path "*/submissions/$id.cbor.hex" 2>/dev/null)
    [[ $(printf '%s\n' "$files" | grep -c .) == 1 ]] || { validity_failure=body-saved; return 1; }
    envelope=$(mktemp "$work/body.XXXXXX")
    jq -n --arg hex "$(tr -d '[:space:]' <"$files")" '{type: "Tx ConwayEra", description: "", cborHex: $hex}' >"$envelope" || { validity_failure=body-saved; return 1; }
    view=$(cardano-cli debug transaction view --output-json --tx-file "$envelope" 2>/dev/null) || { validity_failure=body-decodes; return 1; }
    [[ $(cardano-cli conway transaction txid --tx-file "$envelope" --output-text 2>/dev/null) == "$id" ]] || { validity_failure=body-identity; return 1; }
    printf '%s' "$view" | jq -e '(.["validity range"]["upper bound"]) | type == "number" and . > 0' >/dev/null 2>&1 || { validity_failure=validity-bound; return 1; }
  done
}

# fresh_role_discovery LABEL DIRECTORY: a role that deployed nothing and holds none of the deployment's files finds each published script by the hash of
# the script it carries, from the provider alone (Singular's CarryingReferenceScript query, the facade's reference_script_utxos): every role of the record
# is answered by exactly the output the record names. Reports what each role found, and fails closed on any other answer.
fresh_role_discovery() {
  local label=$1 dir=$2 role hash txid ix answer found missing=0
  for role in application booking_attestation hash_proof checkpoint_validator fact_policy change_policy state; do
    hash=$(jq -r --arg r "$role" '.[$r] | if type == "object" then (.script_hash // empty) else empty end' "$dir/reference-outputs.json")
    txid=$(jq -r --arg r "$role" '.[$r] | if type == "object" then (.output.transaction_id // .transaction_id // empty) else empty end' "$dir/reference-outputs.json")
    ix=$(jq -r --arg r "$role" '.[$r] | if type == "object" then (.output.index // .index // empty) else empty end' "$dir/reference-outputs.json")
    if [[ -z $hash ]]; then
      printf 'note %s: the record names no script hash for %s (a role of the record without a published script, or of the other generation)\n' "$label" "$role"
      continue
    fi
    answer=$(curl -s -m 20 -w '\n%{http_code}' -X POST -H 'content-type: application/json' -d "{\"_script_hashes\":[\"$hash\"]}" "$url/reference_script_utxos")
    found=$(printf '%s' "${answer%$'\n'*}" | jq -r --arg txid "$txid" --argjson ix "$ix" 'if type == "array" then [.[] | select(.tx_hash == $txid and .tx_index == $ix)] | length else -1 end' 2>/dev/null)
    if [[ ${answer##*$'\n'} == 200 && $found == 1 ]]; then
      printf 'ok   %s: a fresh role finds %s by its script hash %s: %s#%s\n' "$label" "$role" "$hash" "$txid" "$ix"
    else
      printf 'FAIL %s: a fresh role does not find %s by its script hash %s (HTTP %s, matching rows %s): %s\n' "$label" "$role" "$hash" "${answer##*$'\n'}" "$found" "$(printf '%s' "${answer%$'\n'*}" | head -c 200)" >&2
      missing=$((missing + 1))
    fi
  done
  failed=$((failed + missing))
}

# unsigned_envelopes BUNDLE: every envelope of the bundle, decoded by cardano-cli, carries no key witness (it is unsigned before test signing);
# fails closed when the tool is absent or cannot decode an envelope
unsigned_envelopes() {
  local bundle=$1 count i file view
  command -v cardano-cli >/dev/null 2>&1 || return 1
  count=$(jq -er '.transactions | length' "$bundle" 2>/dev/null) && [[ $count -gt 0 ]] || return 1
  for ((i = 0; i < count; i++)); do
    file=$(mktemp "$work/envelope.XXXXXX")
    jq -ec ".transactions[$i].envelope" "$bundle" >"$file" 2>/dev/null || return 1
    view=$(cardano-cli debug transaction view --output-json --tx-file "$file" 2>/dev/null) || return 1
    printf '%s' "$view" | jq -e '.witnesses | type == "array" and length == 0' >/dev/null 2>&1 || return 1
  done
}
http_row() {
  local ref=$1 out
  out=$(curl -s -m 20 -w '\n%{http_code}' -X POST -H 'content-type: application/json' -d "{\"_utxo_refs\":[\"$ref\"]}" "$url/utxo_info") || return 1
  printf '%s' "$out"
}

# ---------------------------------------------------------------------------------------------------------------------------------------
# Controls of the row check (offline) and of the external acceptance (on this chain, against commands that are wrong on purpose)
# ---------------------------------------------------------------------------------------------------------------------------------------
good_ref=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa#3
good_body='[{"tx_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","tx_index":3,"is_spent":false}]'
control_rows() {
  local c=0
  proves_unspent "$good_ref" 200 "$good_body" || {
    fail "control: a good row was refused"
    c=1
  }
  proves_unspent "$good_ref" 200 '[]' && { fail "control: an empty answer was accepted"; c=1; }
  proves_unspent "$good_ref" 200 '{"sourceFailure":"user error"}' && { fail "control: an error object was accepted"; c=1; }
  proves_unspent "$good_ref" 400 "$good_body" && { fail "control: a failed answer was accepted"; c=1; }
  proves_unspent "$good_ref" 200 '[{"tx_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","tx_index":3,"is_spent":true}]' && { fail "control: a spent row was accepted"; c=1; }
  proves_unspent "$good_ref" 200 '[{"tx_hash":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","tx_index":3,"is_spent":false}]' && { fail "control: a row of another transaction was accepted"; c=1; }
  proves_unspent "$good_ref" 200 '[{"tx_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","tx_index":4,"is_spent":false}]' && { fail "control: a row of another index was accepted"; c=1; }
  proves_unspent "$good_ref" 200 "[${good_body:1:-1},${good_body:1:-1}]" && { fail "control: two rows were accepted"; c=1; }
  printf '%s' '{"a":{"transaction_id":"x","index":0}}' >"$work/short.json"
  record_refs "$work/short.json" >/dev/null && { fail "control: a truncated set of references was accepted"; c=1; }
  return $c
}
rows_before=$failed
control_rows && ok "the row check refuses an empty answer, an error object, a failed answer, a spent row, another transaction's or index's row, two rows and a truncated set"

# native_envelopes BUNDLE COUNT: the bundle holds exactly COUNT transactions and each envelope is Singular's native text envelope, a JSON object:
# an accepted transaction type, a description string and a non-empty hexadecimal cborHex (a string in place of the object, a missing or
# non-hexadecimal cborHex, another type are refused)
native_envelopes() {
  jq -e --argjson n "$2" '(.transactions | type == "array" and length == $n) and all(.transactions[]; .envelope | type == "object" and (.type | IN("Unwitnessed Tx ConwayEra", "Tx ConwayEra")) and (.description | type == "string") and (.cborHex | type == "string" and test("^([0-9a-f][0-9a-f])+$")))' "$1" >/dev/null 2>&1
}

# inspection_acceptance BUNDLE REPORT IDENTITIES: Singular's bundle check exits 0 and its report names the eight bodies in the bundle's order, each with the ten checks in
# order, every one passed, and the provider reads it made (the tip, the live parameters, the outputs the bodies name, where the outputs it does not find sit). The result is 0 only
# then; inspection_failure names the first thing that does not hold.
inspection_failure=
inspection_acceptance() {
  local bundle=$1 report=$2 identities=$3 code
  inspection_failure=
  "$singular" bundle-check "${provider[@]}" --receipt "$report" "$bundle" >"$report.stdout" 2>"$report.stderr"
  code=$?
  [[ -z ${inspection_evidence:-} ]] || cp "$report" "$report.stdout" "$report.stderr" "$inspection_evidence/" 2>/dev/null
  [[ $code -eq 0 ]] || { inspection_failure="exit $code: $(jq -r '[.transactions[]? | .checks[]? | select(.verdict == "failed") | "\(.check): \(.detail)"] | first // empty' "$report" 2>/dev/null) $(head -c 200 "$report.stderr")"; return 1; }
  jq -e '.passed == true and (.transactions | length == 8)' "$report" >/dev/null 2>&1 || { inspection_failure="the report does not pass eight transactions"; return 1; }
  [[ $(jq -r '.transactions[].identity' "$report" 2>/dev/null) == "$identities" ]] || { inspection_failure="the report's identities are not the bundle's, in its order"; return 1; }
  jq -e 'all(.transactions[]; [.checks[].check] == ["inputs-resolved","inputs-unspent","minimum-fee","script-integrity","signed-size","execution-budget","collateral","balance","payer","validity"] and all(.checks[]; .verdict == "passed"))' "$report" >/dev/null 2>&1 ||
    { inspection_failure="a transaction lacks one of the ten checks or one does not pass"; return 1; }
  # the reads the report names: the tip, the parameters, and the outputs the bodies name (at least one, read from the chain: a report that resolved none judged nothing against the chain)
  jq -e '.["provider-reads"] as $r | ($r | any(startswith("tip: slot"))) and ($r | any(startswith("protocol parameters"))) and ($r | any(test("^[1-9][0-9]* output references? named by the bodies")))' "$report" >/dev/null 2>&1 ||
    { inspection_failure="the report does not record the reads of the tip, the parameters and at least one output the bodies name"; return 1; }
  return 0
}

# inspection_controls BUNDLE: each control of the helper (a copy of the bundle with one thing wrong) is refused by Singular's bundle check at the check the helper names: exit 1, that check
# among the failed ones of the violated body, every body before it passed; at least ten controls exist
inspection_controls() {
  local bundle=$1 name n=0 violated="$work/violated.json" said position must code
  inspection_failure=
  for name in $("$bundle_control" --list); do
    said=$("$bundle_control" "$name" "$bundle" "$violated" 2>"$work/control-$name.err") ||
      { inspection_failure="control $name could not be written: $said $(head -c 200 "$work/control-$name.err")"; return 1; }
    position=$(jq -r '.position' <<<"$said")
    must=$(jq -r '."must-fail"' <<<"$said")
    "$singular" bundle-check "${provider[@]}" "$violated" >"$work/control-$name.json" 2>"$work/control-$name.err"
    code=$?
    [[ $code -eq 1 ]] ||
      { inspection_failure="control $name: the check exited $code, not 1: $(head -c 300 "$work/control-$name.json") $(head -c 200 "$work/control-$name.err")"; return 1; }
    jq -e --argjson k "$position" --arg must "$must" '(.transactions[$k - 1].checks | map(select(.verdict == "failed") | .check) | index($must)) != null and ([.transactions[:$k - 1][].checks[] | select(.verdict == "failed")] | length == 0)' "$work/control-$name.json" >/dev/null 2>&1 ||
      { inspection_failure="control $name: $must is not among the failed checks of body $position, or an earlier body failed: $(head -c 300 "$work/control-$name.json")"; return 1; }
    [[ -z ${inspection_evidence:-} ]] || cp "$work/control-$name.json" "$inspection_evidence/"
    n=$((n + 1))
  done
  [[ $n -ge 10 ]] || { inspection_failure="only $n controls"; return 1; }
  return 0
}

# external_acceptance CKERI_COMMAND DIRECTORY: runs the external deployment in DIRECTORY and prints one FAIL line to standard error for each unmet
# requirement; the result is the number of unmet requirements (0 only when all hold)
external_acceptance() {
  local command=$1 dir=$2
  local bundle=$dir.bundle code unmet=0 before_sends before_utxos after_utxos identities bundle_ids witness_dir witnessed receipt lookups=0
  mkdir -p "$dir"
  before_sends=$(sends)
  before_utxos=$(wallet_lookup "$vault_address") || lookups=1
  ( cd "$dir" && "$command" registry deploy --blueprint "$blueprint" --wallet-address "$vault_address" --bundle "$bundle" "${provider[@]}" "${terms[@]}" >"$dir.out" 2>"$dir.err" )
  code=$?
  req() { # req DESCRIPTION CONDITION-EXIT-STATUS
    if [[ $2 -ne 0 ]]; then
      printf 'FAIL external: %s\n' "$1" >&2
      unmet=$((unmet + 1))
    fi
  }
  req "the native staged exit 19, not $code" $((code == 19 ? 0 : 1))
  [[ $(jq -s 'length' "$dir.out" 2>/dev/null) == 1 ]]
  req "standard output holds exactly one JSON document, the receipt" $?
  receipt=$dir.receipt
  jq -s '.[0]' "$dir.out" >"$receipt" 2>/dev/null
  jq -e '.outcome == "waiting-for-signatures" and .command == "registry deploy"' "$receipt" >/dev/null 2>&1
  req "the receipt on standard output is Singular's staged receipt of registry deploy" $?
  identities=$(jq -r '.bundle.transactions[]?.identity' "$receipt" 2>/dev/null)
  [[ $(printf '%s\n' "$identities" | grep -cE '^[0-9a-f]{64}$') == 8 && $(printf '%s\n' "$identities" | sort -u | grep -c .) == 8 ]]
  req "the receipt names eight distinct 64-hex body identities" $?
  [[ -s $bundle ]] && jq -e . "$bundle" >/dev/null 2>&1
  req "the bundle file exists and is a document" $?
  bundle_ids=$(jq -r '.transactions[]?.identity // empty' "$bundle" 2>/dev/null)
  [[ -n $identities && $identities == "$bundle_ids" ]]
  req "the bundle's eight identities are the receipt's, in the same order" $?
  if [[ -n ${inspect_real:-} ]]; then
    # every body bound to its identity and the window after staging covering the inspection too: a failure ends the acceptance here, before any inspection, any signing, any witness
    window_check "$receipt" "$bundle" "$staging_need" "after staging (inspection $inspection_slots + signing $signing_slots + submit start $submit_start_slots + margin $margin_slots)"
    if [[ $? -ne 0 ]]; then
      printf 'FAIL external: the window after staging does not hold, nothing is signed: %s [%s]\n' "$window_why" "$window_said" >&2
      return $((unmet + 1))
    fi
    staged_tip=$window_tip
  fi
  native_envelopes "$bundle" 8
  req "the bundle holds eight native envelopes (objects of type, description and hexadecimal cborHex)" $?
  unsigned_envelopes "$bundle"
  req "every envelope is unsigned before test signing: decoded, it carries no key witness" $?
  # Before anything is signed the owner checks every body against the chain it is for (Singular bundle-check, with the test helper ckeri-bundle-control for its controls): the live parameters, the tip and
  # the outputs the bodies name. The helper reads, opens no key and sends nothing; the checks below it (nothing sent, wallet unchanged, no artifact) still hold.
  if [[ ${inspect_real:-} == 1 ]]; then
    inspection_acceptance "$bundle" "$dir.inspection.json" "$identities"
    req "the pre-signing inspection of the eight bodies against the live chain holds ($inspection_failure)" $?
    inspection_controls "$bundle"
    req "every refusal control of the inspection is refused at its own check ($inspection_failure)" $?
  fi
  # ckeri wallet sign decodes every body and refuses a bundle whose identities are not those of its bodies: one witness file per body
  witness_dir=$dir.witnesses
  # the wallet signs the bundle: the one place the signer is invoked
  sign_bundle() { printf 'journey-passphrase\n' | "$ckeri" wallet sign "$bundle" --signing-key-vault "$work/wallet.vault" --passphrase-fd 0 --out "$witness_dir" >"$dir.sign.out" 2>"$dir.sign.err"; }
  if [[ -n ${inspect_real:-} ]]; then
    # immediately before signing, now that the inspection and its controls are done: the window is judged again from the receipt and the bundle, and the signer is not invoked when it does not hold
    guarded_sign "$receipt" "$bundle" "$signing_need" sign_bundle
    sign_code=$?
    printf 'note inspection and its controls took %s slots, from the tip sampled after staging to the tip sampled immediately before the signer was invoked (budget %s)\n' "$((window_tip - staged_tip))" "$inspection_slots"
    if [[ $sign_code -eq 97 ]]; then
      printf 'FAIL external: the window before signing does not hold, the signer was not invoked: %s [%s]\n' "$window_why" "$window_said" >&2
      return $((unmet + 1))
    fi
  else
    sign_bundle
    sign_code=$?
  fi
  req "ckeri wallet sign decodes the bundle and its bodies carry the identities it names" $sign_code
  witnessed=$(ls "$witness_dir" 2>/dev/null | sed 's/\.witness$//' | sort | tr '\n' ' ')
  [[ -n $identities && $witnessed == "$(printf '%s\n' "$identities" | sort | tr '\n' ' ')" ]]
  req "the witness files are named by exactly the eight identities" $?
  # nothing was sent: the provider's own log holds no submission, and the wallet's outputs and the eight bodies are as before
  [[ $before_sends =~ ^[0-9]+$ && $(sends) == "$before_sends" ]]
  req "the provider's exchange log holds no submission since the command started" $?
  after_utxos=$(wallet_lookup "$vault_address" "${after_lookup_base:-$url}") || lookups=1
  req "the wallet lookups before and after the command succeeded (200, a non-empty array of rows)" $lookups
  if [[ $lookups -eq 0 ]]; then
    [[ $before_utxos == "$after_utxos" ]]
    req "the wallet's outputs are as before" $?
  fi
  for id in $identities; do
    [[ $(curl -s -m 20 -X POST -H 'content-type: application/json' -d "{\"_tx_hashes\":[\"$id\"]}" "$url/tx_info" | jq -r 'if type == "array" then length else -1 end') == 0 ]]
    req "body $id is not on the chain" $?
  done
  [[ -z $(ls -A "$dir") ]]
  req "no artifact besides the bundle: the working directory is empty, found '$(ls -A "$dir" | tr '\n' ' ')'" $?
  return $unmet
}

# fakes: commands that are wrong on purpose. Each must be refused by the acceptance (at least one unmet requirement).
fake() { # fake NAME BODY
  local path=$work/fake-$1
  {
    printf '#!/usr/bin/env bash\nbundle=\nwhile [[ $# -gt 0 ]]; do [[ $1 == --bundle ]] && bundle=$2; shift; done\n'
    printf '%s\n' "$2"
  } >"$path"
  chmod +x "$path"
  printf '%s' "$path"
}
control_fakes() {
  local c=0 fk n
  fk=$(fake empty-17 ': >"$bundle"; exit 17')
  n=$(external_acceptance "$fk" "$work/control-empty" 2>/dev/null; echo $?); [[ ${n##*$'\n'} -gt 0 ]] || { fail "control: an empty bundle with exit 17 was accepted"; c=1; }
  fk=$(fake corrupt-0 'printf "\377\000corrupt" >"$bundle"; exit 0')
  n=$(external_acceptance "$fk" "$work/control-corrupt" 2>/dev/null; echo $?); [[ ${n##*$'\n'} -gt 0 ]] || { fail "control: corrupt bytes with exit 0 were accepted"; c=1; }
  fk=$(fake marker-42 'printf "waiting-for-signatures registry deploy\n" >"$bundle"; : >extra-artifact; echo "{\"outcome\":\"waiting-for-signatures\"}"; exit 42')
  n=$(external_acceptance "$fk" "$work/control-marker" 2>/dev/null; echo $?); [[ ${n##*$'\n'} -gt 0 ]] || { fail "control: unrelated text with exit 42 and an extra artifact was accepted"; c=1; }
  return $c
}

# the native envelope check against a bundle Singular itself wrote (its own registry creation, staged for the vault's address) and against
# malformed variants of it
control_envelopes() {
  local c=0 real=$work/native-bundle.json n variant code
  ( cd "$work" && "$singular" registry create --state-dir "$work/native-state" --blueprint "$singular_blueprint" --application-policy "$(printf 'ab%.0s' {1..28})" \
    --wallet-address "$vault_address" --bundle "$real" --koios-url "$url" --network-magic 42 --network-time "$timedir" >"$work/native.out" 2>"$work/native.err" )
  code=$?
  [[ $code -eq 19 && -s $real ]] || {
    fail "control: Singular did not stage a native bundle (exit $code): $(head -c 300 "$work/native.err")"
    return 1
  }
  n=$(jq '.transactions | length' "$real")
  native_envelopes "$real" "$n" || {
    fail "control: a bundle Singular wrote was refused"
    c=1
  }
  native_envelopes "$real" $((n + 1)) && {
    fail "control: a wrong transaction count was accepted"
    c=1
  }
  printf 'journey-passphrase\n' | "$ckeri" wallet sign "$real" --signing-key-vault "$work/wallet.vault" --passphrase-fd 0 --out "$work/native-witnesses" >/dev/null 2>&1 || {
    fail "control: ckeri wallet sign refused the native bundle"
    c=1
  }
  for variant in \
    '.transactions[0].envelope |= .cborHex' \
    '.transactions[0].envelope |= del(.cborHex)' \
    '.transactions[0].envelope.cborHex |= "zz" + .' \
    '.transactions[0].envelope.cborHex = ""' \
    '.transactions[0].envelope.cborHex |= (. + "0")' \
    '.transactions[0].envelope.type = "TxWitness ConwayEra"' \
    '.transactions[0].envelope.description = 7' \
    '.transactions[0].envelope = null'; do
    jq "$variant" "$real" >"$work/variant.json"
    native_envelopes "$work/variant.json" "$n" && {
      fail "control: the malformed envelope '$variant' was accepted"
      c=1
    }
  done
  return $c
}
control_envelopes && ok "the envelope check accepts the bundle Singular wrote and refuses string, keyless, non-hexadecimal, empty, odd-length, wrongly typed and null envelopes and a wrong count"

# the validity check against bodies built here, with and without an upper bound, and with each way the real evidence can be wrong
control_validity() {
  local c=0 fix=$work/validity i body id kind dir
  local good=$fix/good unbounded=$fix/unbounded
  command -v cardano-cli >/dev/null 2>&1 || {
    fail "control: cardano-cli is not available"
    return 1
  }
  mkdir -p "$good/j/submissions" "$unbounded/j/submissions" || {
    fail "control: the fixture directories were not made"
    return 1
  }
  : >"$fix/ids-good" && : >"$fix/ids-unbounded" || {
    fail "control: the fixture identity lists were not made"
    return 1
  }
  for i in 0 1 2 3 4 5 6 7; do
    for kind in good unbounded; do
      dir=$fix/$kind
      body=$fix/$kind-$i.txbody
      if [[ $kind == good ]]; then
        cardano-cli conway transaction build-raw --tx-in "$(printf 'a%.0s' {1..64})#$i" --tx-out "$vault_address+5000000" --fee 200000 --invalid-hereafter 1000 --out-file "$body" >/dev/null 2>&1
      else
        cardano-cli conway transaction build-raw --tx-in "$(printf 'a%.0s' {1..64})#$i" --tx-out "$vault_address+5000000" --fee 200000 --out-file "$body" >/dev/null 2>&1
      fi || {
        fail "control: the $kind body $i was not built"
        return 1
      }
      id=$(cardano-cli conway transaction txid --tx-body-file "$body" --output-text 2>/dev/null)
      [[ $id =~ ^[0-9a-f]{64}$ ]] || {
        fail "control: the $kind body $i has no identity"
        return 1
      }
      jq -er .cborHex "$body" >"$dir/j/submissions/$id.cbor.hex" && printf '%s\n' "$id" >>"$fix/ids-$kind" || {
        fail "control: the $kind body $i was not saved"
        return 1
      }
    done
  done
  receipt_of() { jq -n --slurpfile ids <(jq -R . "$1" | jq -s .) --arg outcome "${2:-success}" '{outcome: $outcome, transactions: $ids[0]}' >"$3"; }
  # refuses_at REASON LABEL RECEIPT ROOT: the check refuses, and at the stated check and no earlier one
  refuses_at() {
    if validity_ends "$3" "$4"; then
      fail "control: $2 was accepted"
      c=1
    elif [[ $validity_failure != "$1" ]]; then
      fail "control: $2 was refused at '$validity_failure', not at '$1'"
      c=1
    fi
  }
  receipt_of "$fix/ids-good" success "$fix/receipt-good.json" || return 1
  validity_ends "$fix/receipt-good.json" "$good" || {
    fail "control: eight bounded bodies were refused at '$validity_failure'"
    c=1
  }
  # bodies that decode and are the transactions they are named for, with no upper bound: refused at the bound and at no earlier check
  receipt_of "$fix/ids-unbounded" success "$fix/receipt-unbounded.json" || return 1
  refuses_at validity-bound "eight bodies that decode and have no upper bound" "$fix/receipt-unbounded.json" "$unbounded"
  head -7 "$fix/ids-good" >"$fix/ids-seven"
  receipt_of "$fix/ids-seven" success "$fix/receipt-seven.json" || return 1
  refuses_at receipt-identities "a receipt of seven identities" "$fix/receipt-seven.json" "$good"
  receipt_of "$fix/ids-good" partial "$fix/receipt-partial.json" || return 1
  refuses_at receipt-identities "a receipt of a failure" "$fix/receipt-partial.json" "$good"
  cat "$fix/receipt-good.json" "$fix/receipt-good.json" >"$fix/receipt-two.json" || return 1
  refuses_at receipt-documents "two JSON documents" "$fix/receipt-two.json" "$good"
  # a body of the unbounded kind saved under a good identity: it decodes, it is another transaction
  local first_good first_unbounded
  first_good=$(head -1 "$fix/ids-good") first_unbounded=$(head -1 "$fix/ids-unbounded")
  cp "$good/j/submissions/$first_good.cbor.hex" "$fix/kept-good.hex" || return 1
  cp "$unbounded/j/submissions/$first_unbounded.cbor.hex" "$good/j/submissions/$first_good.cbor.hex" || {
    fail "control: the body of another identity was not put in place"
    return 1
  }
  refuses_at body-identity "a body that decodes but is another transaction" "$fix/receipt-good.json" "$good"
  printf 'zz' >"$good/j/submissions/$first_good.cbor.hex" || return 1
  refuses_at body-decodes "a body that is not hexadecimal" "$fix/receipt-good.json" "$good"
  rm "$good/j/submissions/$first_good.cbor.hex" || return 1
  refuses_at body-saved "a missing saved body" "$fix/receipt-good.json" "$good"
  cp "$fix/kept-good.hex" "$good/j/submissions/$first_good.cbor.hex" || return 1
  validity_ends "$fix/receipt-good.json" "$good" || {
    fail "control: the restored good bodies were refused at '$validity_failure'"
    c=1
  }
  return $c
}
control_validity && ok "the validity check accepts eight bounded bodies and refuses, each at its own check: eight decodable bodies with no upper bound, seven identities, a failure receipt, two documents, a decodable body that is another transaction, a body that is not hexadecimal and a missing body; the restored bodies are accepted again"

# the reconciliation check: the expected bundle landed, and nothing less
control_reconciled() {
  local c=0 want=$(printf 'e%.0s' {1..64}) other=$(printf 'f%.0s' {1..64}) file=$work/reconciled-control.json
  with() { printf '{"reconciled":{"bundles":%s,"excluded":[],"observed":[],"recovery":[],"rolledBack":[]}}\n' "$1" >"$file"; }
  with "[{\"hash\":\"$want\",\"state\":\"landed\"}]"
  reconciled_landed "$file" "$want" || { fail "control: the expected bundle, landed, was refused"; c=1; }
  with "[{\"hash\":\"$other\",\"state\":\"landed\"},{\"hash\":\"$want\",\"state\":\"landed\"}]"
  reconciled_landed "$file" "$want" || { fail "control: the expected bundle, landed beside another, was refused"; c=1; }
  with "[]"
  reconciled_landed "$file" "$want" && { fail "control: an empty reconciliation was accepted"; c=1; }
  with "[{\"hash\":\"$other\",\"state\":\"landed\"}]"
  reconciled_landed "$file" "$want" && { fail "control: another landed bundle alone was accepted"; c=1; }
  with "[{\"hash\":\"$want\",\"state\":\"rolled-back\"}]"
  reconciled_landed "$file" "$want" && { fail "control: the expected bundle in another state was accepted"; c=1; }
  with "[{\"hash\":\"$want\",\"state\":\"landed\"},{\"hash\":\"$want\",\"state\":\"landed\"}]"
  reconciled_landed "$file" "$want" && { fail "control: the expected bundle named twice, landed both times, was accepted"; c=1; }
  with "[{\"hash\":\"$want\",\"state\":\"landed\"},{\"hash\":\"$want\",\"state\":\"pending\"}]"
  reconciled_landed "$file" "$want" && { fail "control: the expected bundle named twice, once landed and once pending, was accepted"; c=1; }
  with "[{\"hash\":\"$want\",\"state\":\"pending\"},{\"hash\":\"$want\",\"state\":\"landed\"}]"
  reconciled_landed "$file" "$want" && { fail "control: the expected bundle named twice, once pending and once landed, was accepted"; c=1; }
  printf '{"outcome":"waiting-for-signatures"}\n' >"$file"
  reconciled_landed "$file" "$want" && { fail "control: a receipt with no reconciled value was accepted"; c=1; }
  return $c
}
control_reconciled && ok "the reconciliation check accepts the expected bundle landed (alone or beside another) and refuses an empty reconciliation, another landed bundle alone, the expected bundle in another state or twice, and no reconciled value"

# the wallet row validation: the provider's native rows are accepted and every kind of invalid row is refused on its own
control_wallet_rows() {
  local c=0 good bad hash=$(printf 'c%.0s' {1..64})
  good="[{\"tx_hash\":\"$hash\",\"tx_index\":0},{\"tx_hash\":\"$hash\",\"tx_index\":12}]"
  [[ $(wallet_rows "$good") == "$hash#0"$'\n'"$hash#12" ]] || {
    fail "control: native rows were refused or misread"
    c=1
  }
  for bad in \
    '[{"tx_hash":null,"tx_index":null}]' \
    "[{\"tx_hash\":null,\"tx_index\":0}]" \
    "[{\"tx_hash\":\"$hash\",\"tx_index\":null}]" \
    "[{\"tx_hash\":\"$hash\",\"tx_index\":-1}]" \
    "[{\"tx_hash\":\"$hash\",\"tx_index\":1.5}]" \
    "[{\"tx_hash\":\"$hash\",\"tx_index\":\"1\"}]" \
    "[{\"tx_hash\":\"${hash:1}\",\"tx_index\":0}]" \
    "[{\"tx_hash\":\"${hash^^}\",\"tx_index\":0}]" \
    "[{\"tx_hash\":\"zz${hash:2}\",\"tx_index\":0}]" \
    "[{\"tx_index\":0}]" \
    "[{\"tx_hash\":\"$hash\"}]" \
    "[$(printf '%s' "$good" | jq -c '.[0]'),{\"tx_hash\":null,\"tx_index\":null}]" \
    "[{\"tx_hash\":\"$hash\n\",\"tx_index\":0}]" \
    "[{\"tx_hash\":\"\n$hash\",\"tx_index\":0}]" \
    "$good $good" \
    "$good"$'\n'"$good" \
    "$good[]" \
    "$good {}" \
    '[null]' \
    '[1]' \
    '[]' \
    '{"sourceFailure":"user error"}' \
    'not json'; do
    wallet_rows "$bad" >/dev/null && {
      fail "control: the malformed answer '$bad' was accepted"
      c=1
    }
  done
  return $c
}
control_wallet_rows && ok "the wallet row validation accepts the provider's native rows and refuses null, negative, fractional, string, short, uppercase, non-hex, missing and non-object rows, one invalid row among valid ones, an empty set and a non-array"

# The valid case and one control for each requirement the first three controls cannot reach. A fixture command stages eight unsigned bodies built
# by cardano-cli in Singular's native bundle shape, with the receipt that names them in order; the acceptance must accept it unchanged, and each
# variant must be refused for its own reason and no other: a second JSON document on standard output, a failed wallet lookup after the command,
# a key witness already on one envelope.
control_fixture() {
  local c=0 fix=$work/fixture i id key mode expected got messages
  command -v cardano-cli >/dev/null 2>&1 || {
    fail "control: cardano-cli is not available to build the fixture bodies"
    return 1
  }
  mkdir -p "$fix"
  cardano-cli address key-gen --signing-key-file "$fix/key.skey" --verification-key-file "$fix/key.vkey" >/dev/null 2>&1 || {
    fail "control: no fixture key"
    return 1
  }
  : >"$fix/transactions.jsonl"
  for i in 0 1 2 3 4 5 6 7; do
    cardano-cli conway transaction build-raw --tx-in "$(printf 'a%.0s' {1..64})#$i" --tx-out "$vault_address+5000000" --fee 200000 --out-file "$fix/$i.txbody" >/dev/null 2>&1 &&
      id=$(cardano-cli conway transaction txid --tx-body-file "$fix/$i.txbody" --output-text) || {
      fail "control: fixture body $i was not built"
      return 1
    }
    jq -nc --arg id "$id" --slurpfile env "$fix/$i.txbody" '{identity: $id, envelope: $env[0], deadline: null, effects: []}' >>"$fix/transactions.jsonl"
  done
  jq -s --arg signer "$vault_address" '{version: 1, command: "registry deploy", networkMagic: 42, stateToken: null, signers: [$signer], transactions: .}' "$fix/transactions.jsonl" >"$fix/valid.bundle"
  cardano-cli conway transaction sign --tx-body-file "$fix/0.txbody" --signing-key-file "$fix/key.skey" --testnet-magic 42 --out-file "$fix/0.signed" >/dev/null 2>&1 || {
    fail "control: the fixture body was not signed"
    return 1
  }
  jq --slurpfile signed "$fix/0.signed" '.transactions[0].envelope = $signed[0]' "$fix/valid.bundle" >"$fix/witnessed.bundle"
  jq --arg signer "$vault_address" --arg hash "$(sha256sum "$fix/valid.bundle" | cut -d' ' -f1)" \
    '{command: "registry deploy", outcome: "waiting-for-signatures", bundle: {hash: $hash, saved: "bundle", written: "bundle", signers: [$signer], transactions: [.transactions[] | {step: "fixture", identity: .identity}]}}' \
    "$fix/valid.bundle" >"$fix/receipt.json"
  key=$(fake fixture 'cp "$FIX_BUNDLE" "$bundle"; cat "$FIX_RECEIPT"; [[ -n ${FIX_EXTRA:-} ]] && echo "{\"extra\":true}"; exit 19')
  for mode in valid extra-stdout failed-lookup malformed-rows-both malformed-rows-before malformed-rows-after newline-hash-both newline-hash-before newline-hash-after two-arrays-both two-arrays-before two-arrays-after preexisting-key-witness; do
    case $mode in
      valid) expected="" ;;
      extra-stdout) expected="FAIL external: standard output holds exactly one JSON document, the receipt" ;;
      malformed-rows-* | newline-hash-* | two-arrays-*) expected="FAIL external: the wallet lookups before and after the command succeeded (200, a non-empty array of rows)" ;;
      failed-lookup) expected="FAIL external: the wallet lookups before and after the command succeeded (200, a non-empty array of rows)" ;;
      preexisting-key-witness) expected="FAIL external: every envelope is unsigned before test signing: decoded, it carries no key witness" ;;
    esac
    got=$(
      export FIX_BUNDLE=$fix/valid.bundle FIX_RECEIPT=$fix/receipt.json
      [[ $mode == extra-stdout ]] && export FIX_EXTRA=1
      [[ $mode == failed-lookup ]] && after_lookup_base=http://127.0.0.1:1
      if [[ $mode == malformed-rows-* || $mode == newline-hash-* || $mode == two-arrays-* ]]; then
        # the provider's native row, then the malformed answer this case puts in its place
        native_rows="[{\"tx_hash\":\"$(printf 'd%.0s' {1..64})\",\"tx_index\":0}]"
        case $mode in
          malformed-rows-*) stub_body='[{"tx_hash":null,"tx_index":null}]' ;;
          newline-hash-*) stub_body="[{\"tx_hash\":\"$(printf 'd%.0s' {1..64})\n\",\"tx_index\":0}]" ;;
          two-arrays-*) stub_body="$native_rows$native_rows" ;;
        esac
        # the provider answers 200 with a row of nulls, on both reads or on one of them: the first read is the one before the command
        : >"$work/lookups-$mode"
        lookup_transport() {
          local reads
          printf 'x' >>"$work/lookups-$mode"
          reads=$(wc -c <"$work/lookups-$mode")
          case $mode:$reads in
            *-both:* | *-before:1 | *-after:2) printf '%s\n200' "$stub_body" ;;
            *) curl -s -m 20 -w '\n%{http_code}' -X POST -H 'content-type: application/json' -d "{\"_addresses\":[\"$1\"]}" "$2/address_utxos" ;;
          esac
        }
      fi
      [[ $mode == preexisting-key-witness ]] && export FIX_BUNDLE=$fix/witnessed.bundle
      external_acceptance "$key" "$work/fixture-$mode" 2>&1 >/dev/null
    )
    if [[ $got != "$expected" ]]; then
      fail "control: fixture case $mode: expected [${expected:-no unmet requirement}], got [${got:-no unmet requirement}]"
      c=1
    fi
  done
  return $c
}
control_fixture && ok "the acceptance passes a valid native fixture and refuses, each for its own single reason, a second JSON document on standard output, a failed wallet lookup, 200 answers of null rows on both reads or on either one alone, and a preexisting key witness"
control_fakes && ok "the external acceptance refuses an empty bundle with exit 17, corrupt bytes with exit 0, and unrelated text with exit 42 and an extra artifact"

# ---------------------------------------------------------------------------------------------------------------------------------------
# The deployments
# ---------------------------------------------------------------------------------------------------------------------------------------
# check LABEL DIRECTORY: exactly the two files, ten distinct references, each proved unspent by a successful answer of the provider
check() {
  local label=$1 dir=$2 receipt=$3 listing refs ref answer proved=0
  listing=$(ls "$dir" | tr '\n' ' ')
  [[ $listing == "reference-outputs.json release-identity.json " ]] || {
    fail "$label: the directory holds '$listing'"
    return
  }
  refs=$(record_refs "$dir/reference-outputs.json") || {
    fail "$label: reference-outputs.json does not name exactly ten distinct references"
    return
  }
  for ref in $refs; do
    answer=$(http_row "$ref") || {
      fail "$label: no answer for $ref"
      continue
    }
    if proves_unspent "$ref" "${answer##*$'\n'}" "${answer%$'\n'*}"; then proved=$((proved + 1)); else fail "$label: $ref is not proved unspent by the provider: ${answer:0:200}"; fi
  done
  [[ $proved == 10 ]] && ok "$label: both files written, and the provider proves each of the ten distinct references unspent"
  jq -e '(.reconciled | type == "object") and has("steps") and has("transactions")' "$receipt" >/dev/null 2>&1 && ok "$label: the success receipt carries the reconciliation of the earlier run, the steps and the transactions" ||
    fail "$label: the success receipt drops the reconciliation Singular's create carries"
  validity_ends "$receipt" "$XDG_STATE_HOME" && ok "$label: the receipt's eight identities each have a saved body that is that transaction and states a finite validity upper bound" ||
    fail "$label: the receipt's eight transactions do not each have a saved body with a finite validity upper bound"
}

mkdir "$work/key" "$work/vault"
( cd "$work/key" && "$ckeri" registry deploy --blueprint "$blueprint" --signing-key "$work/payment.skey" "${provider[@]}" "${terms[@]}" --release-identity-out release-identity.json --reference-record-out reference-outputs.json >"$work/key.out" 2>"$work/key.err" )
code=$?
if [[ $code -eq 0 ]]; then check "the key file route" "$work/key" "$work/key.out"; fresh_role_discovery "the key file route" "$work/key"; else fail "the key file route: exit $code: $(tail -c 300 "$work/key.err") $(jq -c "{outcome, reason}" "$work/key.out" 2>/dev/null | head -c 600)"; fi

( cd "$work/vault" && "$ckeri" registry deploy --blueprint "$blueprint" --signing-key-vault "$work/wallet.vault" --passphrase-fd 3 "${provider[@]}" "${terms[@]}" --release-identity-out release-identity.json --reference-record-out reference-outputs.json >"$work/vault.out" 2>"$work/vault.err" 3<<<'journey-passphrase' )
code=$?
# the receipt of the vault route is public data (no key, no passphrase): kept when asked, as the real receipt the user guide's parser is exercised on (check-registry-journey-guide.sh)
[[ -z ${JOURNEY_KEEP_RECEIPTS:-} ]] || cp "$work/vault.out" "$JOURNEY_KEEP_RECEIPTS/deploy-vault-receipt.json" 2>/dev/null
if [[ $code -eq 0 ]]; then check "the vault route" "$work/vault" "$work/vault.out"; else fail "the vault route: exit $code: $(tail -c 300 "$work/vault.err") $(jq -c "{outcome, reason}" "$work/vault.out" 2>/dev/null | head -c 600)"; fi

inspect_real=1 external_acceptance "$ckeri" "$work/external"
unmet=$?
if [[ $unmet -eq 0 ]]; then ok "the external route: the staged exit and receipt, eight ordered bodies decoded by Singular, nothing sent, nothing else written"; else failed=$((failed + unmet)); fi

# The guards of the signing, exercised on this run's own receipt and bundle (the real ones, $work/external.receipt and $work/external.bundle), each refusal beside its companion; the signer is
# a stand-in that records whether it was invoked, so a refusal is shown to precede any signing. A short window after staging, a depleted budget before signing, and a body without its
# bound each refuse with 97 and the signer is never invoked; the real window accepts.
signer_ran_file=$work/stand-in-signer-ran
stand_in_signer() { touch "$signer_ran_file"; }
guard_control() { # guard_control DESCRIPTION RECEIPT NEED EXPECTED-RESULT EXPECTED-INVOKED
  rm -f "$signer_ran_file"
  guarded_sign "$2" "$work/external.bundle" "$3" stand_in_signer >/dev/null
  local got=$? invoked=no
  [[ -e $signer_ran_file ]] && invoked=yes
  if [[ $got -eq $4 && $invoked == "$5" ]]; then ok "control: $1 (result $got, signer invoked: $invoked)"; else fail "control: $1: result $got (expected $4), signer invoked $invoked (expected $5)"; fi
}
if [[ -s $work/external.receipt && -s $work/external.bundle ]]; then
  jq 'del(.bundle.transactions[3].deadline)' "$work/external.receipt" >"$work/external.receipt-partial"
  jq '.bundle.transactions[3].deadline |= tostring' "$work/external.receipt" >"$work/external.receipt-text"
  guard_control "the real receipt and bundle with the budget the signing needs: the signer is invoked (the companion)" "$work/external.receipt" "$signing_need" 0 yes
  guard_control "the budget left before signing is short by one slot: refused before the signer" "$work/external.receipt" "$(($(jq -r '[.bundle.transactions[].deadline] | min | floor' "$work/external.receipt") - $(tip_now) + 1))" 97 no
  guard_control "a window after staging that cannot cover the inspection (every slot of the epoch needed): refused before the signer" "$work/external.receipt" 100000 97 no
  guard_control "a receipt whose fourth body states no bound: refused before the signer" "$work/external.receipt-partial" "$signing_need" 97 no
  guard_control "a receipt whose fourth body states its bound as text: refused before the signer" "$work/external.receipt-text" "$signing_need" 97 no
fi

# The next command of the controller reconciles the deployment from the chain, whoever sent it (Singular's lifecycle: the command that follows a staged
# write reads the journal against the chain and builds nothing until it is resolved). Before the bundle is sent, a following deployment names the pending
# bundle and stages nothing; after ckeri wallet submit sent it, the same command line reconciles it, says so in its receipt (the reconciled value of the write), and stages
# its own deployment.
if [[ $unmet -eq 0 ]]; then
  ( cd "$work" && "$ckeri" registry deploy --blueprint "$blueprint" --wallet-address "$vault_address" --bundle "$work/next-early.bundle" "${provider[@]}" "${terms[@]}" >"$work/next-early.out" 2>"$work/next-early.err" )
  early=$?
  if [[ $early -eq 19 ]] && [[ $(jq -s 'length' "$work/next-early.out" 2>/dev/null) == 1 ]] &&
    [[ $(jq -r '.pendingBundle.awaited[]?.identity' "$work/next-early.out" 2>/dev/null) == "$(jq -r '.bundle.transactions[].identity' "$work/external.out")" ]] &&
    [[ $(jq '.pendingBundle.awaited | length' "$work/next-early.out" 2>/dev/null) == 8 && ! -e $work/next-early.bundle ]]; then
    ok "next command before the bundle is sent: names the pending bundle, the same eight identities in the same order, and builds and stages nothing (exit 19)"
  else
    fail "next command before the bundle is sent: exit $early, $(head -c 300 "$work/next-early.out" | tr '\n' ' ')"
  fi
  "$ckeri" wallet submit "$work/external.bundle" --witnesses "$work/external.witnesses" --koios-url "$url" --network-magic 42 --network-time "$timedir" >"$work/submit.out" 2>"$work/submit.err"
  submitted=$?
  if [[ $submitted -eq 0 ]]; then ok "ckeri wallet submit sent the staged bundle"; else fail "ckeri wallet submit: exit $submitted: $(head -c 300 "$work/submit.err")"; fi
  mkdir -p "$work/next"
  sends_before_next=$(sends)
  ( cd "$work/next" && "$ckeri" registry deploy --blueprint "$blueprint" --wallet-address "$vault_address" --bundle "$work/next.bundle" "${provider[@]}" "${terms[@]}" >"$work/next.out" 2>"$work/next.err" )
  next=$?
  if [[ $next -eq 19 && -s $work/next.bundle ]] && jq -e '.outcome == "waiting-for-signatures"' "$work/next.out" >/dev/null 2>&1 &&
    reconciled_landed "$work/next.out" "$(jq -r .bundle.hash "$work/external.out")" && [[ $sends_before_next =~ ^[0-9]+$ && $(sends) == "$sends_before_next" ]]; then
    ok "next command after the bundle was sent: reconciles exactly the earlier bundle $(jq -r .bundle.hash "$work/external.out" | head -c 16)... as landed, the provider's log holds no submission of its own (reconciled: $(jq -c .reconciled "$work/next.out" | head -c 300)) and stages its own deployment, exit 19"
  else
    fail "next command after the bundle was sent: exit $next, $(head -c 600 "$work/next.out" | tr '\n' ' ') $(head -c 200 "$work/next.err")"
  fi
fi
exit "$failed"
