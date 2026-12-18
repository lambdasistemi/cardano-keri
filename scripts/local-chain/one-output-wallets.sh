#!/usr/bin/env bash
# Every registry command run from a wallet that holds exactly one ada-only output, on a local chain.
#
# A freshly funded wallet holds one output. Public Singular funds a transaction and collateralises it from
# one ada-only output of the wallet; the commands must too. This script funds four throwaway wallets with a
# single output each (a deployer, a booker, a folder, a returner) on public Singular's local-chain fixture
# (moved to protocol version 11, as preprod is), then runs, one wallet to each command:
#   deploy   from the deployer's single output
#   register from the booker's single output
#   fold     from the folder's single output, the supplied-state path on the node socket and the named path on the facade
#   return   from the returner's single output, after the request's deadline
# and records what each did. With MODE=baseline it records and exits 0 whatever happened, so that the behaviour
# of a build can be read; with MODE=assert each command must succeed and the transaction must settle.
#
# usage: the variables of fold-journey.sh (CKERI SINGULAR DEVNET NODE_ENV BLUEPRINT WORK PASSPHRASE), and
# MODE=baseline|assert.
set -euo pipefail
for name in CKERI SINGULAR DEVNET NODE_ENV BLUEPRINT WORK PASSPHRASE MODE; do
    [[ -n "${!name:-}" ]] || { echo "local-chain-one-output-wallets: $name is not set" >&2; exit 2; }
done
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIXTURES="$HERE/../../offchain/deployment-test/fixtures"
ENACT_PV11="${ENACT_PV11:-$HERE/enact-pv11.sh}"
INSPECT="${INSPECT:-$HERE/inspect-tx.sh}"
mkdir -p "$WORK"; : >"$WORK/settled.list"
log() { printf '%s\n' "$*" | tee -a "$WORK/outputs.log"; }
fail() { log "FAIL: $*"; exit 1; }
export SINGULAR_PASSPHRASE="$PASSPHRASE"
MAGIC=42

wallet() { # wallet <name> -> address
    "$SINGULAR" wallet create --vault "$WORK/$1.vault" --network-magic $MAGIC >/dev/null
    "$SINGULAR" wallet address --vault "$WORK/$1.vault" --network-magic $MAGIC | tail -1
}
FUNDER=$(wallet funder)       # several outputs: it deploys the registry the others use and books for them
DEPLOYER=$(wallet deployer); BOOKER=$(wallet booker); FOLDER=$(wallet folder); NAMED=$(wallet named); RETURNER=$(wallet returner)

( source "$NODE_ENV"; TMPDIR="$WORK" exec "$DEVNET" --evidence-dir "$WORK/evidence" \
    --fund-address "$FUNDER:8:5000000000" \
    --fund-address "$DEPLOYER:1:5000000000" --fund-address "$BOOKER:1:3000000000" \
    --fund-address "$FOLDER:1:500000000" --fund-address "$NAMED:1:500000000" --fund-address "$RETURNER:1:100000000" ) \
    >"$WORK/fixture.out" 2>"$WORK/fixture.err" &
FIXTURE_PID=$!
trap 'kill "$FIXTURE_PID" 2>/dev/null || true' EXIT
for _ in $(seq 1 120); do grep -q providerUrl "$WORK/fixture.out" 2>/dev/null && break; sleep 1; done
grep -q providerUrl "$WORK/fixture.out" || fail "the fixture did not report its settings"
URL=$(jq -r .providerUrl "$WORK/fixture.out"); TIME_DIR=$(jq -r .networkTimeDirectory "$WORK/fixture.out"); SOCKET=$(jq -r .privateProbeSocket "$WORK/fixture.out")
for _ in $(seq 1 120); do [[ "$(grep -c '^devnet: funded' "$WORK/fixture.err" 2>/dev/null || true)" == 6 ]] && break; sleep 1; done
[[ "$(grep -c '^devnet: funded' "$WORK/fixture.err")" == 6 ]] || fail "the fixture did not fund the six wallets"
( source "$NODE_ENV"; $ENACT_PV11 "$SOCKET" ) >"$WORK/enact-pv11.log" 2>&1 || fail "the protocol transition to 11 failed"
for waited in $(seq 1 300); do
    curl -s "$URL/tip" >/dev/null || true
    [[ "$(jq -r .protocolMajor "$TIME_DIR/time-manifest.json" 2>/dev/null)" == 11 ]] && break
    sleep 1
done
[[ "$(jq -r .protocolMajor "$TIME_DIR/time-manifest.json")" == 11 ]] || fail "the facade's network time did not reach protocol 11"
log "binding: argv: $0 $*; ckeri $CKERI sha256 $(sha256sum "$CKERI" | cut -c1-64); this script sha256 $(sha256sum "${BASH_SOURCE[0]}" | cut -c1-64), source revision $(git -C "$HERE" rev-parse HEAD 2>/dev/null || echo unknown) with $(git -C "$HERE" status --short 2>/dev/null | wc -l) changed files"
source "$HERE/bind-helpers.sh"; bind_helpers
log "local fixture at protocol version 11 (preprod's, epoch 327 snapshot); facade $URL"

outputs_of() { # how many outputs a wallet holds, from the facade
    curl -s -X POST "$URL/address_utxos" -H 'content-type: application/json' -d "{\"_addresses\":[\"$1\"]}" | jq 'length'
}
for pair in "deployer:$DEPLOYER" "booker:$BOOKER" "folder:$FOLDER" "named:$NAMED" "returner:$RETURNER"; do
    [[ "$(outputs_of "${pair#*:}")" == 1 ]] || fail "the ${pair%%:*} wallet does not hold exactly one output"
done
log "ok: the deployer, booker, folder, named-folder and returner wallets each hold exactly one output"

common=(--network-magic $MAGIC --blueprint "$BLUEPRINT" --timeout-seconds 300)
provider=(--koios-url "$URL" --network-time "$TIME_DIR")
terms=(--registration-cost 1000000 --minimum-tip 1500000 --process-time 90000 --booking-width 5000 --deposit 1000000000 --freeze-bond 5000000 --premium 2000000 --minimum-ada 5000000 --termination-carrier 1500000)
cd "$WORK"

payer_utxos() { # payer_utxos <label> <address>: the wallet's outputs, as the facade holds them, right now
    log "payer-utxos $1: $(curl -s -X POST "$URL/address_utxos" -H 'content-type: application/json' -d "{\"_addresses\":[\"$2\"]}" | jq -c '[.[] | {ref: (.tx_hash + "#" + (.tx_index | tostring)), lovelace: .value, assets: (.asset_list | length), referenceScript: (.reference_script != null), datum: (.inline_datum != null)}]')"
}
settled() { # settled <label> <outfile>: remember each transaction the command reported, to read it from its bytes at the end
    local id
    for id in $(sed -n -E 's/^(premint|booking|fold|return)-transaction: ([0-9a-f]{64})$/\2/p; s/^(publish-[a-z-]+|create-registry): ([0-9a-f]{64}) fee=.*/\2/p' "$WORK/$2.out"); do
        echo "$id $1" >>"$WORK/settled.list"
    done
}
attempt() { # attempt <label> <outfile> <payer-address> <command...>: record the payer's outputs, the command's outcome and its transactions
    local label="$1" out="$2" payer="$3" status=0; shift 3
    payer_utxos "$label" "$payer"
    "$@" >"$WORK/$out.out" 2>"$WORK/$out.err" || status=$?
    local first
    first=$(grep -v "not for mainnet" "$WORK/$out.err" | grep -m1 -E "^ckeri: " | cut -c1-300 || true)
    log "$label: exit $status ${first:+| $first}"
    settled "$label" "$out"
    ATTEMPT_STATUS=$status
    if [[ "$MODE" == assert && $status != 0 ]]; then fail "$label exited $status"; fi
}

# a registry deployed by the funder, with three bookings made by the funder: the requests the single-output wallets act on
"$CKERI" registry deploy --max-equivocators 1 "${common[@]}" "${provider[@]}" --funding-address "$FUNDER" --vault "$WORK/funder.vault" \
    --release-identity-out "$WORK/identity.json" --reference-record-out "$WORK/records.json" "${terms[@]}" >"$WORK/setup-deploy.out" 2>"$WORK/setup-deploy.err" || fail "the setup deploy (setup-deploy.err)"
book() { "$CKERI" registry register "${common[@]}" "${provider[@]}" --funding-address "$1" --vault "$WORK/$2.vault" \
    --release-identity "$WORK/identity.json" --reference-record "$WORK/records.json" --kli-export "$FIXTURES/$3" ; }
REQ_NODE=$(book "$FUNDER" funder keripy-joint-handover.cesr 2>"$WORK/setup-book-1.err" | sed -n 's/^booking-output: //p')
REQ_NAMED=$(book "$FUNDER" funder kli-export-2-of-5.cesr 2>"$WORK/setup-book-2.err" | sed -n 's/^booking-output: //p')
REQ_RETURN=$(book "$FUNDER" funder keripy-joint-handover.cesr 2>"$WORK/setup-book-3.err" | sed -n 's/^booking-output: //p')
[[ -n "$REQ_NODE" && -n "$REQ_NAMED" && -n "$REQ_RETURN" ]] || fail "the setup bookings (setup-book-*.err)"
log "setup: registry deployed and three requests booked by a multi-output wallet"

# deploy, from the deployer's single output (a registry of its own)
attempt "deploy from one output" one-deploy "$DEPLOYER" "$CKERI" registry deploy --max-equivocators 1 "${common[@]}" "${provider[@]}" --funding-address "$DEPLOYER" --vault "$WORK/deployer.vault" \
    --release-identity-out "$WORK/deployer-identity.json" --reference-record-out "$WORK/deployer-records.json" "${terms[@]}"

# register, from the booker's single output, into the setup registry (the deposit is held in the booking)
attempt "register from one output" one-register "$BOOKER" book "$BOOKER" booker kli-export-2-of-5.cesr

# fold: supplied state on the node socket, then the named path on the facade
printf '{"schema_version":1,"supplied_by":"the empty registry","active":[],"terminal":[]}\n' >"$WORK/snapshot-empty.json"
attempt "fold (supplied state, node socket) from one output" one-fold-node "$FOLDER" "$CKERI" registry fold "${common[@]}" --node-socket "$SOCKET" \
    --funding-address "$FOLDER" --vault "$WORK/folder.vault" --release-identity "$WORK/identity.json" --reference-record "$WORK/records.json" \
    --request "$REQ_NODE" --snapshot "$WORK/snapshot-empty.json"
attempt "fold (named, public history, facade) from one output" one-fold-named "$NAMED" "$CKERI" registry fold "${common[@]}" "${provider[@]}" \
    --funding-address "$NAMED" --vault "$WORK/named.vault" --release-identity "$WORK/identity.json" --reference-record "$WORK/records.json" \
    --pending "$REQ_NAMED"

# return, from the returner's single output, after the request's deadline (the process time is ninety seconds)
sleep 100
attempt "return from one output" one-return "$RETURNER" "$CKERI" registry return "${common[@]}" "${provider[@]}" --funding-address "$RETURNER" --vault "$WORK/returner.vault" \
    --release-identity "$WORK/identity.json" --reference-record "$WORK/records.json" --request "$REQ_RETURN"

# what each settled transaction paid, funded and collateralised with, read from its bytes as the chain holds them
mkdir -p "$WORK/txs"
PERCENT=$(curl -s "$URL/epoch_params?_epoch_no=$(curl -s "$URL/tip" | jq -r '.[0].epoch_no')" | jq -r '.[0].collateral_percent')
value_of() { # value_of <txid#ix>: the lovelace of an output, from the transaction that created it
    curl -s -X POST "$URL/tx_info" -H 'content-type: application/json' -d "{\"_tx_hashes\":[\"${1%#*}\"]}" | jq -r ".[0].outputs[${1#*#}].value"
}
while read -r id label; do
    curl -s -X POST "$URL/tx_cbor" -H 'content-type: application/json' -d "{\"_tx_hashes\":[\"$id\"]}" | jq -r '.[0].cbor' >"$WORK/txs/$id.hex"
    ( source "$NODE_ENV"; "${INSPECT:-$HERE/inspect-tx.sh}" "$WORK/txs/$id.hex" ) >"$WORK/txs/$id.inspect" 2>"$WORK/txs/$id.inspect.err" || fail "transaction $id could not be decoded"
    fee=$(sed -n 's/^fee //p' "$WORK/txs/$id.inspect")
    coll=$(sed -n 's/^collateral-refs //p' "$WORK/txs/$id.inspect")
    lov=0
    for ref in $(jq -r '.[]' <<<"${coll//\\/}" 2>/dev/null || true); do lov=$((lov + $(value_of "$ref"))); done
    log "transaction $label $id: fee $fee; inputs $(sed -n 's/^input-refs //p' "$WORK/txs/$id.inspect"); collateral inputs $coll holding $lov lovelace; required $(( (fee * PERCENT + 99) / 100 )) (collateral percentage $PERCENT of the final fee); collateral return $(sed -n 's/^collateral-return //p' "$WORK/txs/$id.inspect"); total collateral $(sed -n 's/^total-collateral //p' "$WORK/txs/$id.inspect"); output lovelace $(sed -n 's/^output-lovelace //p' "$WORK/txs/$id.inspect")"
done <"$WORK/settled.list"
log "done (mode $MODE)"
