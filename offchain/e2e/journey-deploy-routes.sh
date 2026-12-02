#!/usr/bin/env bash
# The registry deployment on Singular's development chain, through each way of signing it that the command offers:
#   journey-deploy-routes.sh DEVNET SINGULAR CKERI BLUEPRINT
# DEVNET is Singular's `devnet` launcher, SINGULAR its command, CKERI the packaged command, BLUEPRINT the compiled validators.
# The chain is started once and funds two wallets from their public addresses: one signs with a key file, the other with a vault made by
# Singular's own `wallet create`. Each deployment must end with exit 0, its two files, and the outputs they name on the chain, read over
# the provider's HTTP interface. A wallet that signs elsewhere (an address and a bundle file) is run last: until the bundle is
# written, the command must refuse it by name, nothing created.
set -uo pipefail
devnet=${1:?usage: journey-deploy-routes.sh DEVNET SINGULAR CKERI BLUEPRINT}
singular=${2:?}
ckeri=${3:?}
blueprint=${4:?}
failed=0
fail() {
  printf 'FAIL %s\n' "$*" >&2
  failed=$((failed + 1))
}
ok() { printf 'ok   %s\n' "$*"; }

work=$(mktemp -d)
home=$(mktemp -d)
cleanup() {
  [[ -n ${devpid:-} ]] && kill "$devpid" 2>/dev/null && wait "$devpid" 2>/dev/null
  rm -rf "$work" "$home"
}
trap cleanup EXIT

# the key-file wallet: a key of the journey's own, in the shape of a key file
printf '{"type":"PaymentSigningKeyShelley_ed25519","description":"","cborHex":"5820%s"}\n' "$(printf '5a%.0s' {1..32})" >"$work/payment.skey"
# the vault wallet: made by Singular's code, its address read from what it prints
printf 'journey-passphrase\njourney-passphrase\n' | "$singular" wallet create --vault "$work/wallet.vault" --network-magic 42 --passphrase-fd 0 >"$work/vault.out" 2>"$work/vault.err" ||
  {
    fail "singular wallet create: $(head -c 200 "$work/vault.err")"
    exit 1
  }
vault_address=$(grep -o 'addr_test[0-9a-z]*' "$work/vault.out" | head -1)
[[ -n $vault_address ]] || {
  fail "no address from the vault: $(head -c 200 "$work/vault.out")"
  exit 1
}
# the key-file wallet's address: the chain is asked to fund the key's own address, which `devnet` reads from the key file
( cd "$work" && TMPDIR=$home exec "$devnet" --fund-skey "$work/payment.skey" --fund-outputs 6 --fund-lovelace 2000000000 \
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

provider=(--koios-url "$url" --network-magic 42 --network-time "$timedir")
terms=(--registration-cost 1000000 --minimum-tip 500000 --process-time 90000 --booking-width 60000 --minimum-ada 2000000)

# check <label> <directory>: the two files are there and name outputs the chain holds
check() {
  local label=$1 dir=$2 listing refs ref found
  listing=$(ls "$dir" | tr '\n' ' ')
  [[ $listing == "reference-outputs.json release-identity.json " ]] || {
    fail "$label: the directory holds '$listing'"
    return
  }
  refs=$(jq -r '[.. | objects | select(has("transaction_id") and has("index")) | "\(.transaction_id)#\(.index)"] | unique | .[]' "$dir/reference-outputs.json" 2>/dev/null)
  [[ -n $refs ]] || {
    fail "$label: no output reference in reference-outputs.json"
    return
  }
  for ref in $refs; do
    found=$(curl -s -m 20 -X POST -H 'content-type: application/json' -d "{\"_utxo_refs\":[\"$ref\"]}" "$url/utxo_info" | jq -r 'length')
    [[ $found == 1 ]] || fail "$label: the chain does not hold $ref"
  done
  ok "$label: both files written, and the chain holds the $(printf '%s\n' "$refs" | wc -l) outputs they name"
}

mkdir "$work/key" "$work/vault" "$work/bundle"
( cd "$work/key" && "$ckeri" registry deploy --blueprint "$blueprint" --wallet-skey "$work/payment.skey" "${provider[@]}" "${terms[@]}" >"$work/key.out" 2>"$work/key.err" )
code=$?
if [[ $code -eq 0 ]]; then check "the key file route" "$work/key"; else fail "the key file route: exit $code: $(tail -c 300 "$work/key.err")"; fi

( cd "$work/vault" && "$ckeri" registry deploy --blueprint "$blueprint" --vault "$work/wallet.vault" --passphrase-fd 3 "${provider[@]}" "${terms[@]}" >"$work/vault.out" 2>"$work/vault.err" 3<<<'journey-passphrase' )
code=$?
if [[ $code -eq 0 ]]; then check "the vault route" "$work/vault"; else fail "the vault route: exit $code: $(tail -c 300 "$work/vault.err")"; fi

# the external route, acceptance: an address and a new bundle file. The command must end with exit 0 and Singular's staged receipt on standard
# output (outcome waiting-for-signatures, the nine bodies of the deployment), write the bundle file, SUBMIT NOTHING (the wallet holds the
# outputs it held, none of the bodies is on the chain) and leave no record files, which are written only after the chain shows the deployment.
# A refusal, however well named, does not satisfy any of it.
utxo_refs() {
  curl -s -m 20 -X POST -H 'content-type: application/json' -d "{\"_addresses\":[\"$1\"]}" "$url/address_utxos" |
    jq -r '[.[] | "\(.tx_hash)#\(.tx_index)"] | sort | .[]'
}
before=$(utxo_refs "$vault_address")
bundle=$work/deploy.bundle
( cd "$work/bundle" && "$ckeri" registry deploy --blueprint "$blueprint" --wallet-address "$vault_address" --bundle "$bundle" "${provider[@]}" "${terms[@]}" >"$work/bundle.out" 2>"$work/bundle.err" )
code=$?
external=0
[[ $code -eq 0 ]] || {
  fail "the external route: exit $code, want 0: $(grep -m1 . "$work/bundle.err" | head -c 200)"
  external=1
}
outcome=$(jq -r '.outcome // empty' "$work/bundle.out" 2>/dev/null)
[[ $outcome == "waiting-for-signatures" ]] || {
  fail "the external route: the receipt on standard output says outcome '$outcome', want waiting-for-signatures"
  external=1
}
bodies=$(jq -r '.bundle.transactions | length' "$work/bundle.out" 2>/dev/null)
[[ $bodies == 9 ]] || {
  fail "the external route: the receipt names $bodies bodies, want the 9 of the deployment"
  external=1
}
[[ -s $bundle ]] || {
  fail "the external route: no bundle file at $bundle"
  external=1
}
[[ $before == "$(utxo_refs "$vault_address")" ]] || {
  fail "the external route: the wallet's outputs changed: something was submitted"
  external=1
}
for id in $(jq -r '.bundle.transactions[]?.identity' "$work/bundle.out" 2>/dev/null); do
  found=$(curl -s -m 20 -X POST -H 'content-type: application/json' -d "{\"_tx_hashes\":[\"$id\"]}" "$url/tx_info" | jq -r 'length')
  [[ $found == 0 ]] || {
    fail "the external route: body $id is on the chain"
    external=1
  }
done
[[ -z $(ls "$work/bundle") ]] || {
  fail "the external route left files before the deployment is on the chain: $(ls "$work/bundle" | tr '\n' ' ')"
  external=1
}
[[ $external -eq 0 ]] && ok "the external route: the bundle of $bodies bodies is written, waiting for signatures, nothing submitted, no record files"
exit "$failed"
