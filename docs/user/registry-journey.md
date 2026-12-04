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

## Prepare a test chain and identity

Use Bash from the root of this checkout. Build the command and its **attested** blueprint from the same revision. This procedure uses a running private protocol-11 test chain with network magic 42, its Koios-compatible provider with full transaction history, and that chain's network-time directory. Use two funded test wallets with addresses and Singular vaults of their own. Allow for script publication, the checkpoint deposit, fees and collateral. The deployed V1 preprod manifest belongs to a different procedure. [Historical V1 recording](../demos/preprod-v1-baseline.md)

```bash
set -euo pipefail
ckeri="$(nix build --no-link --print-out-paths ./offchain#ckeri)/bin/ckeri"
blueprint="$(nix build --no-link --print-out-paths ./offchain#plutus-blueprint)"
```

If you are bringing up the private fixture, install [Singular's devnet and wallet commands](https://lambdasistemi.github.io/singular/docs/install/). Create the wallets with `singular wallet create --vault PATH --network-magic 42` and obtain each address with `singular wallet address --vault PATH --network-magic 42`. In the node environment, the following starts the fixture in its own terminal. Keep it running and wait for both funding receipts.

```bash
devnet --evidence-dir "$PWD/evidence" \
  --fund-address "$ALICE_ADDRESS:6:5000000000" \
  --fund-address "$BOB_ADDRESS:4:500000000" > fixture.json
```

Read `providerUrl`, `networkTimeDirectory` and `privateProbeSocket` from `fixture.json`. If the fixture starts on an earlier protocol, run `scripts/local-chain/enact-pv11.sh` from this checkout in the node environment with that private socket as its argument. Wait for `time-manifest.json` in the network-time directory to report `protocolMajor` 11. The [private-chain fixture procedure](https://github.com/lambdasistemi/cardano-keri/blob/main/scripts/local-chain/link-dec9.sh) gives the funding and protocol checks.

Set `KOIOS_URL` and `NETWORK_TIME` to the private chain's provider URL and network-time directory. Set `ALICE_ADDRESS`, `ALICE_VAULT`, `BOB_ADDRESS` and `BOB_VAULT` to the funded addresses and absolute vault paths. Each signer supplies their own passphrase. The commands below use a fresh descriptor 3 for each write, opened from the corresponding passphrase file. Set `ALICE_PASSPHRASE_FILE` and `BOB_PASSPHRASE_FILE` to protected local paths on the respective signers' machines. Use a clean shell without competing provider or signing settings.

Alice starts with a transferable KLI identity, here named and aliased `alice`, with precommitted next keys. Use a witnessed inception and collect at least its declared witness tally in distinct receipts. Set `AID` to the qualified identifier printed by `kli status`. Run in a fresh working directory so this deployment's records are easy to identify.

```bash
work="$(mktemp -d)"
cd "$work"
kli status --name alice --alias alice
kli export --name alice --alias alice > inception.cesr
chain=(--koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42)
records=(--blueprint "$blueprint" --release-identity "$work/release.json" --reference-record "$work/references.json")
alice=(--funding-address "$ALICE_ADDRESS" --vault "$ALICE_VAULT" --passphrase-fd 3)
bob=(--funding-address "$BOB_ADDRESS" --vault "$BOB_VAULT" --passphrase-fd 3)
```

## Deploy

Alice chooses the registry terms once. Set `MAX_EQUIVOCATORS` to her chosen nonnegative bound on the number of historical witnesses that may sign conflicting rotations. The registry records this bound at genesis. Use the protected blueprint for the deployment. The process window and booking width below are milliseconds. The monetary amounts are lovelace. The two new JSON files identify the deployment and the outputs carrying its reference scripts. Keep them with the matching blueprint.

```bash
"$ckeri" registry deploy "${chain[@]}" "${alice[@]}" --blueprint "$blueprint" \
  --registration-cost 1000000 --minimum-tip 500000 --process-time 90000 --booking-width 5000 \
  --deposit 1000000000 --freeze-bond 5000000 --premium 2000000 \
  --minimum-ada 2000000 --termination-carrier 1500000 --max-equivocators "${MAX_EQUIVOCATORS:?}" \
  --release-identity-out "$work/release.json" --reference-record-out "$work/references.json" \
  3<"$ALICE_PASSPHRASE_FILE"
```

## Book the registration and fold the public request

Alice's booking verifies the inception and commits the initial checkpoint. The example supplies 1,011 ADA for the checkpoint, including the 1,007 ADA floor and 4 ADA for the rotation pool. A settled booking prints the transaction and output reference. At this point Alice has a pending request.

```bash
"$ckeri" registry register "${chain[@]}" "${records[@]}" "${alice[@]}" \
  --kli-export inception.cesr --request-deposit 1011000000 \
  3<"$ALICE_PASSPHRASE_FILE" | tee booking.txt
pending="$(sed -n 's/^booking-output: //p' booking.txt)"
test -n "$pending"
```

Bob uses his own wallet and the public request reference before its deadline. The example takes the reference from the receipt so you can follow this particular booking. Bob can obtain the same reference from the chain. The provider rebuilds the registry state from its public history. A successful fold prints `fold-transaction`. A repeated `--pending` names another request in the same batch. An incomplete history stops the fold. [How Singular folds requests](https://lambdasistemi.github.io/singular/docs/folding-requests/)

```bash
"$ckeri" registry fold "${chain[@]}" "${records[@]}" "${bob[@]}" \
  --pending "$pending" 3<"$BOB_PASSPHRASE_FILE"
```

## Read the checkpoint

A reader needs the provider, identifier, blueprint and both public deployment records. No signing credential is involved. Check the `current-key` lines and the `checkpoint-output`. With `links: complete`, compare `fold-transaction` and `pending-output` with the preceding steps. A response of `links: not linked` identifies the failed link and leaves the inception digest unestablished.

```bash
"$ckeri" checkpoint "${chain[@]}" "${records[@]}" --aid "$AID" | tee before.txt
```

## Rotate and read again

Alice rotates her KLI identity with the thresholds and next-key configuration for her identity. Once its required receipts are available, export the full inception and rotation together. The provider must serve the transaction that produced the live checkpoint. The signed KERI rotation authorizes the change. The funded Cardano wallet pays for submission.

```bash
kli rotate --name alice --alias alice
kli export --name alice --alias alice > rotation.cesr
"$ckeri" registry advance "${chain[@]}" "${records[@]}" "${alice[@]}" \
  --aid "$AID" --rotation-export rotation.cesr 3<"$ALICE_PASSPHRASE_FILE" | tee advance.txt
"$ckeri" checkpoint "${chain[@]}" "${records[@]}" --aid "$AID" | tee after.txt
```

To check both output references directly, run:

```bash
field() { sed -n "s/^$1: //p" "$2"; }
spent="$(field checkpoint-spent advance.txt)"
successor="$(field checkpoint-output advance.txt)"
test -n "$spent" && test -n "$successor" && test "$spent" != "$successor"
test "$spent" = "$(field checkpoint-output before.txt)"
test "$successor" = "$(field checkpoint-output after.txt)"
grep -Fx 'links: complete' after.txt
```

Compare the `checkpoint-spent` in the advance with the output in `before.txt`. The `checkpoint-output` in `advance.txt` should match the successor in `after.txt`. The identifier stays the same while the sequence and current keys advance. A node socket alone cannot provide the writer history this advance requires. For a walkthrough of the model's accepted and refused transitions, see [Follow one identity](../architecture/follow-one-identity.md).

## Verify the installed historical prefix

Keep the complete signed export through the checkpoint you intend to verify, including the former witnesses' receipts for any handover. Use the records from the registry you trust.

```bash
"$ckeri" checkpoint "${chain[@]}" "${records[@]}" --aid "$AID" --qualified-export rotation.cesr
```

A successful read prints the checkpoint output and confirms qualification through that output. An export that includes a later uninstalled rotation cannot establish the claimed tip. A relying party still needs current credential status and a separate authorization for a spend. The collection procedure and signed handover fixture are described in [Checking an old AID in a new registry](../design/joint-witness-confirmation.md).
