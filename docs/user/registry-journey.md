# Register, read and rotate one identity

Alice wants a reader to recognize the same KERI identifier after she changes her keys. She books her signed inception, Bob folds the public request, and a reader checks the resulting checkpoint. After Alice rotates, the reader can find the successor and see the new keys under the same identifier.

```mermaid
sequenceDiagram
    participant A as Alice
    participant R as Registry on the test chain
    participant B as Bob
    participant V as Reader
    A->>R: Deploy scripts and create registry
    A->>R: Book signed inception and initial checkpoint
    B->>R: Fold public booking into registry
    V->>R: Read active output, keys and booking history
    A->>R: Advance with signed rotation
    V->>R: Read successor output and changed keys
```

`ckeri` reads the chain and submits transactions through a Koios provider; connecting it to the socket of a local node is not supported.

## Prepare a test chain and identity

Use Bash from the root of this checkout. The examples read JSON receipts with `jq`. Build the command and its **attested** blueprint from the same revision. This procedure uses a running private protocol-11 test chain with network magic 42, its Koios-compatible provider with full transaction history, and that chain's network-time directory. Use two funded test wallets with addresses and Singular vaults of their own. Allow for script publication, the checkpoint deposit, fees and collateral. The deployed V1 preprod manifest belongs to a different procedure. [Historical V1 recording](../demos/preprod-v1-baseline.md)

```bash
set -euo pipefail
ckeri="$(nix build --no-link --print-out-paths ./offchain#ckeri)/bin/ckeri"
blueprint="$(nix build --no-link --print-out-paths ./offchain#plutus-blueprint)"
```

If you are bringing up the private fixture, install [Singular's devnet](https://lambdasistemi.github.io/singular/docs/install/); the wallet commands are `ckeri wallet` ([the wallet commands](../wallet.md)). Create the wallets with `ckeri wallet create --out PATH --network-magic 42` and obtain each address with `ckeri wallet address --signing-key-vault PATH --network-magic 42`. In the node environment, the following starts the fixture in its own terminal. Keep it running and wait for both funding receipts.

```bash
devnet --protocol-version 11 --evidence-dir "$PWD/evidence" \
  --fund-address "$ALICE_ADDRESS:6:5000000000" \
  --fund-address "$BOB_ADDRESS:4:500000000" > fixture.json
```

Its epochs must be long enough for the deploy, which builds and sends ten transactions: a transaction cannot outlive the epoch after a certain point, and Singular's own `devnet` has epochs of 100 slots, 10 seconds here. The `devnet` of the demo shell starts with epochs of 900 slots; with another one, set `E2E_GENESIS_DIR_PROTOCOL_11` to a copy of its `genesis-protocol-11` directory with a longer `epochLength` and `securityParam`. On a chain where the deploy's transactions would expire before they are sent it refuses, before anything is built, with `window-too-short` and what to do.

Read `providerUrl` and `networkTimeDirectory` from `fixture.json`. `--protocol-version 11` is what the registry's scripts need: without it the fixture starts at protocol 10. Wait for `time-manifest.json` in the network-time directory to report `protocolMajor` 11. The [private-chain fixture procedure](https://github.com/lambdasistemi/cardano-keri/blob/main/scripts/local-chain/link-dec9.sh) gives the funding and protocol checks.

Set `KOIOS_URL` and `NETWORK_TIME` to the private chain's provider URL and network-time directory. Set `ALICE_ADDRESS`, `ALICE_VAULT`, `BOB_ADDRESS` and `BOB_VAULT` to the funded addresses and absolute vault paths. Each signer supplies their own passphrase. The commands below use a fresh descriptor 3 for each write, opened from the corresponding passphrase file. Set `ALICE_PASSPHRASE_FILE` and `BOB_PASSPHRASE_FILE` to protected local paths on the respective signers' machines. Use a clean shell without competing provider or signing settings.

Alice starts with a transferable KLI identity, here named and aliased `alice`, with precommitted next keys. Use a witnessed inception and collect at least its declared witness tally in distinct receipts. Set `AID` to the qualified identifier printed by `kli status`. Run in a fresh working directory so its receipts are easy to identify.

```bash
work="$(mktemp -d)"
cd "$work"
kli status --name alice --alias alice
kli export --name alice --alias alice > inception.cesr
chain=(--koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42)
release=(--blueprint "$blueprint")
alice=(--signing-key-vault "$ALICE_VAULT" --passphrase-fd 3)
bob=(--signing-key-vault "$BOB_VAULT" --passphrase-fd 3)
```

## Deploy

Alice chooses the registry terms once. Two of them have a rule behind the value, and the command below uses the values the rule asks for.

**The fault bound is 0** (`--max-equivocators`, recorded at genesis). With a fault bound F and N witnesses in the outgoing pool, a rotation needs receipts from floor((N + F) / 2) + 1 of them. With F = 0 that is a plain majority of the outgoing pool; two such majorities share a witness, so the guarantee holds as long as no historical witness signs both of two conflicting rotations, and that is all 0 assumes. A larger F never asks for fewer outgoing receipts, asks for more on some roster sizes (the requirement grows by one each time N + F reaches an even number: with five outgoing witnesses F = 0 asks for three receipts and F = 1 asks for four, with six both ask for four), and tolerates up to F such witnesses; a guide that uses another value says why beside the command ([joint witness confirmation](../design/joint-witness-confirmation.md)).

**The minimum ADA is the release's** (5000000 lovelace, 5 ADA), and it is not chosen at deploy: the checkpoint validator holds that value, so the deploy takes it from the release and the command has no flag for it. The release's termination carrier (1500000 lovelace) plus `--minimum-tip` must also fit within the minimum ADA, so the minimum tip is at most 3500000 lovelace.

**The booking width leaves time to sign outside the run** (`--booking-width 90000`, with `--process-time 120000`, at least as long). The booking width is how long a staged booking's transactions stay valid: the booking's validity interval starts at the chain tip and is no wider than the width. A booking staged for signing elsewhere ([Stage a transaction, sign it elsewhere, send it](#stage-a-transaction-sign-it-elsewhere-send-it)) is signed and sent after the command has returned, so the width must cover that time; with a width of 5000 (5 seconds) the bundle expired before it was signed on a local devnet. On a public network the width must also be wide enough to hold a block: a width of 5000 is 5 slots, preprod makes a block about every 20 seconds (active-slot coefficient 0.05), and 5 slots hold a block with probability 1 - 0.95^5, about 23 %, so about four bookings in five expire unplaced (90000 is 90 slots there, and 1 - 0.95^90 is above 99 %; [issue 666](https://github.com/lambdasistemi/cardano-keri/issues/666)). The terms are fixed at the deploy, so a registry with a narrow width has to be replaced. The interval is as many whole slots as fit in the width and in the node's forecast horizon, counted from the tip, so it can be shorter than the width; the receipt of the booking prints both, `intended-width-ms` and `actual-width-ms`.

Use the protected blueprint for the deployment. The process window and booking width below are milliseconds. The monetary amounts are lovelace. The receipt names the registry by its state token (`stateToken`, `POLICY.NAME`): every later command and every other role names the registry with it, and no file of the deployment is kept or passed. The command writes no file unless asked: `--release-identity-out FILE` and `--reference-record-out FILE` each write one of its two files (the release identity and the reference-output record), and without them the receipt holds that content under `releaseIdentity` and `referenceOutputs`, so a second deploy in the same folder is not refused. Nothing later reads either file.

```bash
"$ckeri" registry deploy "${chain[@]}" "${alice[@]}" --blueprint "$blueprint" \
  --registration-cost 1000000 --minimum-tip 500000 --process-time 120000 --booking-width 90000 \
  --max-equivocators 0 \
  3<"$ALICE_PASSPHRASE_FILE" | tee deploy.json
STATE_TOKEN="$(jq -r '.stateToken // empty' deploy.json)"
[[ $STATE_TOKEN =~ ^[0-9a-f]{56}\.[0-9a-f]{64}$ ]]
```

Release 0.15.0 writes no state token into `singular.json`, does not say in its receipt whether a stopped deploy made its registry, and publishes every script again when a deploy is run again. Look on the chain before a new deploy.

*(from the next release)* Once the registry is on the chain the deploy writes `state-token` to `singular.json` in the folder it runs from (or to the file `--config` or `SINGULAR_CONFIG` names), so the commands after it may leave `--state-token` out. On another computer or in another folder, `ckeri registry use --state-token "$STATE_TOKEN"` records it there; a file that names another registry is changed only with `--replace`.

*(from the next release)* A deploy that stops says in the receipt's `registryCreation` whether its registry exists. `created`: the registry is complete and `stateToken` names it, so go on and do not deploy again. `unknown`: nothing shows whether the creation is on the chain, because it was sent and not seen, the run ended without saying whether it was sent, or it was built again after its window closed and the new body is not seen on the chain; before anything else run the `ckeri status` line in `statusCommand`, with any KERI identifier in place of `AID` and, when the line has `FILE`, the path of the file that holds your provider token. A `checkpoint` line in its answer means the registry exists; on `registry-unresolved`, wait a few minutes, run it again and look on the chain for the transactions the run named before any new deploy. `not-created`: the run made no registry and names none; what it had published stays paid for; a new deploy with the same key file uses it and publishes only the rest.

*(from the next release)* A deploy with `--signing-key FILE`, run again after a stop or for a second registry, publishes only the scripts the paying wallet does not already carry. Before the first transaction is sent it names each one it uses, `already on the chain, used: publish-application TXID#N`, then says `keep these outputs unspent: every registry that uses one shares it, and if no other output on the chain carries that script, spending it to take its ada back stops them all`. The receipt names them in `alreadyPublished`. Registries of the same wallet and terms share these scripts: spending the only output that carries one, to take its ada back, stops all of those registries until the script is published again. After a stopped deploy, leave also unspent the output the screen names in `leave TXID#N unspent: …`: the registry is created from it, and once it is spent a new run cannot use the scripts published for it. A deploy signed from a vault or by an external signer publishes everything again.

## Book the registration and fold the public request

Alice's booking verifies the inception and commits the initial checkpoint. By default the booking supplies the registry's floor deposit; `--deposit` names a larger amount in lovelace. A deposit under the registry's floor (its minimum ADA, the checkpoint deposit, the freeze bond and one premium) is refused by the command before anything is staged, with the amount asked, the floor and its parts. A settled booking prints Singular's JSON receipt, whose `booking-transaction` and `booking-output` fields name the transaction and the output reference. At this point Alice has a pending request.

Release 0.15.0 looks for no pending booking and uses nothing an earlier run paid for. A registration run again pays for everything again, and books a second time while the first booking is still waiting; once that one is folded, the run is refused before anything is built (`already registered in this registry`). Look at the paying wallet's address before a second run.

*(from the next release)* Before it signs anything, `register` asks the provider for the bookings of the identifier that are not folded yet. When there is one it prints its output, deposit and deadline. Unless every one is known to be past its deadline, which the printed deadline lets a person compare, it says that a second booking locks another deposit until its deadline while at most one of them can be folded, and at a terminal it then asks `Book it a second time? [y/N]` (`y`, `Y` or `yes` books), which `--yes` answers beforehand; without a terminal it says so on standard error and books. A booking past its deadline can no longer be folded: its deposit stays locked until `ckeri registry return --request TXID#INDEX` returns it. `checkpoint` and `status` list the same pending bookings. A provider may leave one out, so these show what the provider shows.

*(from the next release)* A registration that stopped part way can be run again. With `--signing-key FILE` the command looks at the outputs of the paying wallet first and sends only what is missing: the booking alone when the wallet holds the hash proof of the event; the premint and the booking when it holds a certificate for every chunk; the missing certificates, the premint and the booking when it holds some. Before anything is sent it names each output it uses, `ckeri: already on the chain, used: the certificate of chunk N, output TXID#N; it is not minted or paid again` or `ckeri: already on the chain, used: the hash proof of this event, output TXID#N; nothing is preminted or paid for it`, and the receipt names them as `certificate-N-held-output` and `held-proof-output`. Until the booking is on the chain, leave those outputs unspent: spending one takes its ada back, and the next run pays for that certificate or premint again. With `--signing-key-vault` or an external signer the command looks for nothing and pays for the certificates and the premint again.

```bash
"$ckeri" registry register "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${alice[@]}" \
  --kli-export inception.cesr \
  3<"$ALICE_PASSPHRASE_FILE" | tee booking.json
pending="$(jq -r '.["booking-output"] // empty' booking.json)"
[[ $pending =~ ^[0-9a-f]{64}#[0-9]+$ ]]
```

On this registry the floor is 62,000,000 lovelace. A booking that asks for 59,000,000 is refused:

```console
$ "$ckeri" registry register "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${alice[@]}" \
    --kli-export inception.cesr --deposit 59000000 3<"$ALICE_PASSPHRASE_FILE" > short.json
$ echo $?
10
$ jq -r .reason short.json
ckeri: registry register refused by the command, before any transaction: deposit-below-floor: the requested deposit of 59000000 lovelace is below the registry's initial floor of 62000000 lovelace (minimum ADA 5000000 + checkpoint deposit 50000000 + freeze bond 5000000 + one premium 2000000); nothing was staged, signed or sent
nothing was submitted; nothing was spent
nothing was staged for the signer: nothing was signed or sent
```

A deposit of 61,999,999, one lovelace short, is refused the same way.

Bob uses his own wallet and nothing of Alice's: the registry's state token, the provider and his vault. The command finds Alice's booked request on the chain: the provider returns the unspent outputs that carry the registry application's approval policy, and Singular's discovery selects the requests it can fold, takes the registry's state from its public history, and folds the greatest batch that fits. Bob folds before the request's deadline. A successful fold prints `fold-transaction`, and its `folded` list names each request it folded, so Bob and Alice can compare it with the `booking-output` of Alice's receipt, as the second command below does. `--pending <transaction id>#<index>`, repeated, names the requests to fold instead; Singular then folds exactly those. When nothing is left to fold the command refuses and submits nothing. When requests were found and none can be folded (a key the registry already holds, for example), the refusal says that no request can be folded and lists each with its reason; only a discovery that found nothing at all asks to retry. A provider that reports a failure or an incomplete answer, or cannot give the registry's whole history, stops the fold before anything is signed; a provider that silently leaves a request out only delays it, because the request stays unspent and can be folded later or returned after its deadline. One fold is one batch that fits the transaction: requests that are eligible but do not fit stay unspent for a later fold. [How Singular folds requests](https://lambdasistemi.github.io/singular/docs/folding-requests/)

```bash
"$ckeri" registry fold "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${bob[@]}" \
  3<"$BOB_PASSPHRASE_FILE" | tee fold.json
jq -e --arg booked "$pending" 'any(.folded[]; .output == $booked)' fold.json
```

## Read the checkpoint

A reader needs the provider, identifier, blueprint and the registry's state token. No signing credential is involved. The third line of the answer is the identifier's status: here `status: checkpoint-live` ([what each status means](status-backends.md#the-status-of-an-identifier)). *(from the next release)* A `status: checkpoint-claimed` or `status: checkpoint-suspended` answer has a `keys:` line after it: do not rely on the keys printed below it, and see [what to do next](status-backends.md#a-checkpoint-with-a-claim). *(from the next release)* Check the `current-key` lines and the `checkpoint-output`. After the keys the read prints the state the registry holds: the `sequence-number` of the identifier's latest event, one `witness` line for each witness in stored order, the `witness-threshold`, and the registry's `fault-bound` (its maximum number of equivocators, or `none (the registry is not protected)`). A witness handover, the same key with other witnesses, shows as a moved sequence number and changed `witness` lines. The read also prints the token the checkpoint output holds (`checkpoint-token-policy` and `checkpoint-token-name`, in hex) and, with the links, the slot and block hash the provider places the fold in (`fold-chain-point`; `not linked` with the reason when the provider does not give it). With `links: complete`, compare `fold-transaction` and `pending-output` with the preceding steps. A response of `links: not linked` identifies the failed link and leaves the inception digest unestablished.

```bash
"$ckeri" checkpoint "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" --aid "$AID" | tee before.txt
```

## Rotate and read again

Alice rotates her KLI identity with the thresholds and next-key configuration for her identity. Once its required receipts are available, export the full inception and rotation together. The provider must serve the transaction that produced the live checkpoint. The signed KERI rotation authorizes the change. The funded Cardano wallet pays for submission. On a claimed checkpoint the advance can refute the claim. A suspended one is brought back by `ckeri registry lift` instead *(from the next release)*; in release 0.15.0 the advance itself lifts it, when the settled rotation is the first one after the checkpoint in the export, and does not say so: see [a checkpoint with a claim](status-backends.md#a-checkpoint-with-a-claim). If the receipts cannot be had because the former witnesses are gone, the advance is refused; you can then [suspend the checkpoint](suspend.md). *(from the next release)*

```bash
kli rotate --name alice --alias alice
kli export --name alice --alias alice > rotation.cesr
"$ckeri" registry advance "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${alice[@]}" \
  --aid "$AID" --rotation-export rotation.cesr 3<"$ALICE_PASSPHRASE_FILE" | tee advance.json
"$ckeri" checkpoint "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" --aid "$AID" | tee after.txt
```

To check both output references directly, run:

```bash
field() { jq -r --arg key "$1" '.[$key] // empty' "$2"; }
text_field() { sed -n "s/^$1: //p" "$2"; }
spent="$(field checkpoint-spent advance.json)"
successor="$(field checkpoint-output advance.json)"
test -n "$spent" && test -n "$successor" && test "$spent" != "$successor"
test "$spent" = "$(text_field checkpoint-output before.txt)"
test "$successor" = "$(text_field checkpoint-output after.txt)"
grep -Fx 'links: complete' after.txt
```

Compare the `checkpoint-spent` in the advance receipt with the output in `before.txt`. The `checkpoint-output` in `advance.json` should match the successor in `after.txt`. The identifier stays the same while the sequence and current keys advance. The Koios provider must serve the writer history this advance requires. For a walkthrough of the model's accepted and refused transitions, see [Follow one identity](../architecture/follow-one-identity.md).

## Verify the installed historical prefix

Keep the complete signed export through the checkpoint you intend to verify, including the former witnesses' receipts for any handover. Use the state token of the registry you trust.

```bash
"$ckeri" checkpoint "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" --aid "$AID" --qualified-export rotation.cesr
```

A successful read prints the checkpoint output and confirms qualification through that output. An export that includes a later uninstalled rotation cannot establish the tip the export states. A relying party still needs current credential status and a separate authorization for a spend. The collection procedure and signed handover fixture are described in [Checking an old AID in a new registry](../design/joint-witness-confirmation.md).

## Return a request that was never folded

A request that was not folded before its deadline can be returned by anyone with a wallet: the deposit goes back to the address committed in the request and the returner keeps the tip. The refund is one output of its own, holding only ada and a small inline datum that names the request it repays (the transaction id and output index); release 0.12.0 paid the refund without the datum ([how a payment arrives](../what-it-does.md#how-a-payment-arrives)). The command refuses before any transaction while the deadline has not passed, and says how long is left, measured on the chain, and the deadline as a UTC time.

A request can also be one that can never be folded. Here Alice books the same signed inception a second time, before Bob folds. The command accepts it, because no checkpoint stands for the identifier until one of the requests is folded:

```console
$ "$ckeri" registry register "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${alice[@]}" \
    --kli-export inception.cesr 3<"$ALICE_PASSPHRASE_FILE" > duplicate.json
```

Bob folds as before, naming no request. His receipt lists what he folded and what he left out, and why:

```console
$ "$ckeri" registry fold "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${bob[@]}" 3<"$BOB_PASSPHRASE_FILE" > fold.json
$ echo $?
0
$ jq '{folded, skipped, left}' fold.json
{
  "folded": [
    {
      "key": "4544756a734966555261627a58797942756c756b646c506b475f4258396434707836564551464d6433337a54",
      "kind": "registration",
      "output": "0eccacec0a34a15e40aa464b63622dc4d871904642fda8b8fae8a8a76cc4c431#0"
    }
  ],
  "skipped": [
    {
      "output": "167ac03c58c55a93c16d4f333540d695a555540daf562f65bbb9840ba9e838cb#0",
      "reason": "UnfoldableRequest (DuplicateKey \"EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT\")"
    }
  ],
  "left": "0"
}
```

A later fold refuses the request that was left out:

```console
$ "$ckeri" registry fold "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${bob[@]}" 3<"$BOB_PASSPHRASE_FILE" > second-fold.json
$ echo $?
10
$ jq -r .reason second-fold.json
ckeri: registry fold refused before anything was submitted: no request can be folded: 1 request was found and it is refused for the reason listed below
skipped: 167ac03c58c55a93c16d4f333540d695a555540daf562f65bbb9840ba9e838cb#0 UnfoldableRequest (KeyAlreadyRegistered "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT")
left: 0
nothing was submitted; nothing was spent
```

`register` refuses an identifier whose checkpoint token stands at the checkpoint validator's address, and it looks there only. An identifier whose registration was terminated has no token at that address: the command does not refuse it on that ground, and the booking's transactions are sent and their fees spent. The booking receipt says what it cannot see:

```console
$ jq -r .note duplicate.json
this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped
```

Bob returns the request he left out. He reads its reference from his own fold receipt:

```console
$ duplicate="$(jq -r '.skipped[0].output' fold.json)"
$ echo "$duplicate"
167ac03c58c55a93c16d4f333540d695a555540daf562f65bbb9840ba9e838cb#0
```

Before its deadline the command refuses, says how long is left, measured on the chain, and gives the deadline as a UTC time:

```console
$ "$ckeri" registry return "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${bob[@]}" \
    --request "$duplicate" 3<"$BOB_PASSPHRASE_FILE" > return.json
$ echo $?
10
$ jq -r .reason return.json
ckeri: registry return refused by the command, before any transaction: deadline-not-reached: 3 min 5 s left until the request's deadline of 2026-12-27T00:13:44.700Z, measured from the start of the chain's tip slot (2026-12-27T00:10:39.800Z); the command can be run again then
nothing was submitted; nothing was spent
```

The same command after the deadline:

```console
$ "$ckeri" registry return "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${bob[@]}" \
    --request "$duplicate" 3<"$BOB_PASSPHRASE_FILE" > return.json
$ echo $?
0
$ jq '{"return-transaction", "refund-address", "refund-lovelace", "tip-lovelace", "return-fee"}' return.json
{
  "return-transaction": "9251aa03047df1134a4dcd3ccdbbeb8a26b19025e3023b55f9ddde2ccba871f3",
  "refund-address": "addr_test1vzvt2uyq3dzmhec9x788uz7tq0s5aahzfs9g5d5mdcn75nctyn30r",
  "refund-lovelace": "63000000",
  "tip-lovelace": "500000",
  "return-fee": "802877"
}
```

The request held 63,500,000 lovelace: the deposit of 62,000,000, the registration cost of 1,000,000 and the minimum tip of 500,000. The refund is the deposit and the registration cost, 63,000,000 lovelace, to the address the booking committed.

To check the refund on the chain, read the return transaction from the provider:

```console
$ curl -s -X POST "$KOIOS_URL/tx_info" -H 'content-type: application/json' \
    -d "{\"_tx_hashes\":[\"$(jq -r '."return-transaction"' return.json)\"],\"_inputs\":true}" > return-tx.json
$ jq --arg request "$duplicate" --arg refund "$(jq -r '."refund-address"' return.json)" '.[0]
    | ($request | split("#")) as [$tx, $ix]
    | ("d87c9fd8799f5820" + $tx + "0" + $ix + "ffff") as $repays
    | ([.inputs[] | select("\(.tx_hash)#\(.tx_index)" == $request) | .value | tonumber] | add) as $held
    | ([.outputs[] | select(.payment_addr.bech32 == $refund and .inline_datum.bytes == $repays) | .value | tonumber] | add) as $refunded
    | {"request-held": $held, "refunded": $refunded, "beyond-the-refund": ($held - $refunded)}' return-tx.json
{
  "request-held": 63500000,
  "refunded": 63000000,
  "beyond-the-refund": 500000
}
```

`$repays` is the whole datum of a repayment of this request: its transaction id and its output index, written here for an index below 10. An output that names another transaction or another index is not counted, and when no output names this request `jq` stops with an error.

The subtraction gives what the request held beyond the refund, not who received it. The return receipt names the tip and the fee (`tip-lovelace`, `return-fee`), and Bob's own inputs and change in the same transaction show that the tip stayed with his wallet and the fee came from it:

```console
$ jq --arg bob "$BOB_ADDRESS" '.[0]
    | ([.outputs[] | select(.payment_addr.bech32 == $bob) | .value | tonumber] | add)
    - ([.inputs[] | select(.payment_addr.bech32 == $bob) | .value | tonumber] | add)' return-tx.json
-302877
```

His wallet ends 302,877 lovelace lower: the fee of 802,877 less the tip of 500,000.

The early refusal also carries the readings it was made from, in milliseconds, as the receipt fields `deadline-ms`, `tip-slot-start-ms` and `machine-clock-ms`.

## When a body's validity window closes

A body is valid only before a slot fixed when it is built. With `--signing-key FILE` the command signs and sends each body itself, and when no block has taken one by that slot the wait for it ends with its window closed. `ckeri registry deploy`, `register`, `return`, `advance`, and `lift`, `claim` and `settle` *(from the next release)*, and `ckeri attestation publish`, `mint` and `burn`, then build that body again from the current tip and send it, at most twice for one body. The command reads the chain first: a body is built again only when its first output is not there and every input it spends is still unspent, and the new body spends those same inputs, so the expired one and the new one cannot both land.

Each rebuild is one line on standard error, `ckeri: <step>: the validity window of <expired id> closed (it was valid before slot N) with nothing of it on the chain; rebuilt from the tip (1 of 2) as <sent id>, valid before slot M`, and one entry of the receipt's `rebuilds` list: `step`, `count`, `expired`, `sent`, `closed-at-ms`, `expired-valid-before-slot`, `sent-valid-before-slot`.

The run ends with status 13 (`timeout`) when the third window of one body closes, or when the chain does not show a body off it with all its inputs unspent, or when the body built again would not spend the same inputs. A later build also ends so when the step run again stops before it hands a body over, or when a body built again fails while the first one shows on the chain. *(from the next release)* The receipt then holds `transaction`, `stage`, `waited-seconds`, `bound-seconds` and, except after a wait that could not tell whether a block took the body or that did not see the window close, `shown-off-chain`; whatever ends a run that rebuilt a body, its receipt keeps the `rebuilds`. A later build also holds in `rebuild-stopped-by` what stopped a body built again, both when it was not sent and when it was sent (and refused by the node, for instance) and the first one then shows on the chain. *(from the next release)* That text is the program's own wording: quote it in a report rather than read it as advice. *(from the next release)*

- `shown-off-chain` true: the provider showed that body as not on the chain when the run read it. A provider can be behind, so look for the transaction first, although release 0.15.0 says `transaction <id> was accepted by the node and no block took it before its validity window closed; an input it spends is still unspent, so it is not on the chain and nothing was spent by it: run the command again`. A later build says instead `transaction <id> was accepted by the node and the wait saw no block take it before its validity window closed; … a provider can be behind: look for the transaction on the chain before running the command again`. *(from the next release)* This says nothing of the steps before it, which stay on the chain and paid for. In release 0.15.0 a new `register` run pays for them again. A later build with the same key file uses the chunk certificates and the hash proof the wallet holds and pays only for what is missing. *(from the next release)*
- `shown-off-chain` false: `the wait for transaction <id> ended without seeing it and its validity window has closed; it may be on the chain (an input it spends is no longer unspent, or the node could not be read): read the chain for it before running the command again`. A run also ends this way when the provider was behind: it showed a body as not landed, and the body built again then found an input gone or the wallet short. *(from the next release)* The receipt's `transaction` is the first body. *(from the next release)* It may have landed with what it pays or deposits, so look for it before anything is run again. *(from the next release)*
- The chain did not show whether a block took the body: `transaction <id> was accepted by the node and its validity window has closed, but the chain did not show whether a block took it, so it may be on the chain: look for it on the chain before running the command again`. Nothing is built again.
- *(from the next release)* The node refuses a body built again. Its answer stands, followed by `transaction <new id> was built to replace transaction <first id>, whose window closed and which may be the one that spent the inputs: look for <first id> on the chain before running the command again`.

`ckeri registry fold` builds nothing again. It ends with status 13 (`timeout`) when the window of its body closes without the body seen on the chain, when the wait gives up with the window still open, when the node gives no answer to the submission, when the indexer does not show the body, or when the body is not seen within the time allowed for a confirmation (600 seconds unless the run is given another); the reason says which. A read of the provider that fails while the body is awaited ends it with status 15 (`partial`). In every case, look on the chain for a transaction that the receipt names and does not show as landed before you run the command again.

With `--signing-key-vault` nothing is rebuilt. The run stages every body, signs them from the vault and sends the signed bundle, and it ends as that sending ends:

- A body whose window had passed before anything was sent: `the transaction <id> is not on the chain and its validity upper bound <slot> is at or before the tip slot <slot>: rebuild the bundle` (status 10), with nothing of the bundle sent. Run the command again.
- A body the node accepted and the run then did not see (status 13): `<id> was accepted and not seen on the chain within 600 seconds; it is not sent again in this run; to check it, run submit on the bundle again: …`. The run looks for 600 seconds and reads again after a read that fails; when one failed, `, the last failed read of the chain: …` follows `600 seconds`.
- A body whose submission got no answer that could be understood (status 15): `the outcome of <id> is not known; it may or may not have been accepted, and nothing is sent again: …`.

The receipt of each of these names `bundle.saved`: the unsigned bundle, saved beside the journal as a record. It holds no signatures, so `ckeri wallet submit` cannot send it as it is, whatever the message of status 13 says. After status 13 or 15 the body may be on the chain: read the chain for that transaction before anything is run again.

A staged run (`--wallet-address` with `--bundle`) is unchanged: an expired body is staged again.

## Stage a transaction, sign it elsewhere, send it

A write command takes `--wallet-address ADDR --bundle FILE` in place of `--signing-key-vault`: it stages the transactions, writes the bundle (the file must not exist) and exits with status 19, waiting for signatures, which is the expected result of this route and not a failure. Nothing is signed or sent. The bundle is version 2, carrying the transactions that made what its transactions spend: signing it needs `ckeri` 0.14.0 or later, or `cwt` 0.3.0 or later, and an older one refuses it before anything is signed, with `the bundle's version is 2, and this codec reads only version 1`. A payment bundle that `ckeri wallet send --bundle` writes is version 2 too, or version 1 when the transactions that produced its inputs cannot be read. Register from an address without a stake part: the refund and the checkpoint refund are then owed to it, and the signer's rules report an honest return or conviction of a registration made from an address with one ([why](signer-rules.md#what-counts-as-a-payment)).

The lines below use the variables of the sections above. `inception.cesr` is registered by now, so they book another identifier: `second.cesr` is its signed inception, made and exported in the same way.

```console
$ "$ckeri" registry register "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" \
    --wallet-address "$ALICE_ADDRESS" --bundle booking.bundle --kli-export second.cesr
```

The receipt names the bundle (`bundle.written`), the address that must sign (`bundle.signers`) and what the transactions will produce (`expected`). The bundle can be read before it is signed: each transaction has its step, its identity, its deadline and its signer. The signature is made with `ckeri wallet sign`, which opens the person's own vault, and the signed bundle is sent with `ckeri wallet submit` (the lines are below); both are described in [the wallet commands](../wallet.md). A body whose deadline has passed is refused as expired and has to be staged again; the booking width chosen at the deploy (see [Deploy](#deploy)) is how long it stays valid at most; the receipt's `actual-width-ms` is the booking's own interval, and each body's deadline in the bundle is what decides whether it is still valid.

```console
$ "$ckeri" wallet bundle check booking.bundle
$ "$ckeri" wallet sign booking.bundle --signing-key-vault "$ALICE_VAULT"
$ "$ckeri" wallet submit booking.bundle --witnesses . "${chain[@]}"
```

`sign` writes one witness file for each transaction beside the bundle, and `submit` looks for them there; `--witnesses` names another folder. A bundle with a witness missing is refused with `needs a witness for the key hash … and none was given`, and nothing is sent.

While a bundle waits for signatures, the same wallet stages nothing else for that registry: the command exits 19 again with the reason `the journal holds bundle …` and does not write the new bundle. The receipt's `pendingBundle` names the waiting bundle, the copy kept of it (`saved`) and each transaction's `deadline`, a slot. Sign and send it, or stage again once the first deadline has passed.
