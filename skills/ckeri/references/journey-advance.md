# Advance: rotate the identifier's keys

Sources: `docs/user/registry-journey.md` "Rotate and read again"; `ckeri registry advance --help`. The demo's rotation, typed command by command with what each printed, is `demo-452.md`, step 12.

**Signs and spends.** One transaction from the funded Cardano wallet that pays for submission. The **signed KERI rotation** authorises the change; the Cardano wallet does not. The rotation is made with the person's KERI tool (not by `ckeri`); with the required receipts, the person exports the full inception and the rotation together (`registry-journey.md`). In the demo shell that is `kli rotate --name alice --alias alice`, then `kli export --name alice --alias alice --files`: the shell's `kli rotate` keeps the identifier's witness threshold when the witnesses stay the same, where keripy 1.3.5 as it comes computes a new one (three for three witnesses); `--toad`, or an options file, gives another. While its pool holds a premium, the checkpoint pays one to the wallet that lands the advance; after that an ordinary advance still lands and pays nothing (one that refutes a claim still pays its part of the stake).

## Before

- The identifier is registered (a checkpoint exists: `journey-read.md`).
- The rotation export file has the inception and the rotation, with the required receipts. The provider must serve the transaction that produced the live checkpoint.
- Every registry's rotations require joint witness confirmation under the creation-time fault bound (`AGENTS.md`): a rotation lacking the outgoing witnesses' signatures is refused.
- the wallet configuration file (the chain: `koios-url`, `network-magic`) and `singular.json` (the registry: `state-token`, and `blueprint` only when it is not the demo shell's own). The person's own notes, not a file of the skill: the identifier (`--aid`) and the controller's vault file (`--signing-key-vault`).

**On a claimed or a suspended checkpoint, read "A claimed or a suspended checkpoint" below before you give this command.**

## Command

```bash
"$ckeri" registry advance --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$CONTROLLER_VAULT" --passphrase-fd 3 \
  --aid "$AID" --rotation-export "$ROTATION_EXPORT" 3<"$PASSPHRASE_FILE"
```

## Prints and checks

A JSON receipt with `checkpoint-spent` (the old output) and `checkpoint-output` (the successor). They must differ. Read the checkpoint again (`journey-read.md`): `checkpoint-output` equals the receipt's, `links: complete`, the identifier is unchanged, the `sequence-number` and the current keys advanced (a witness handover shows as a moved `sequence-number` and changed `witness` lines) (`registry-journey.md`). The registry commands have no node-socket route; the Koios provider must serve the writer history this advance needs.

## A claimed or a suspended checkpoint

*(from the next release)*

Source: `docs/user/status-backends.md`, "A checkpoint with a claim". Read the status first (`journey-read.md`). Release 0.15.0 has no `ckeri registry lift` and says nothing of a claim: there `ckeri registry advance` takes the first rotation after the checkpoint in the export, refutes only if it is the claimed one, lifts only if it is the settled one, and says neither; a lift takes the freeze bond from the wallet that sends it. First run `"$ckeri" registry lift --help`, with the same `$ckeri` that will send; when it does not print the help of `registry lift` itself, send nothing with that program.

- **`checkpoint-claimed`:** first ask whether the person opened the claim themselves; if so read `journey-suspend.md`, "While it is open", because an advance then costs them the treasury's part of their own stake, 13.2 ADA at the release's values. The command above refutes the claim with the first rotation after the checkpoint in the export, whatever its number; in a registry deployed from the contracts of releases 0.10.0 to 0.15.0, only when that rotation is the claimed one or has a lower sequence number. Before it signs it prints the claimed sequence number, the address a settlement would pay, what of the stake is paid to the wallet that sends and what goes to the treasury, and what to do when the claimed rotation is not the controller's own. The receipt adds `claim-refuted`, `claim-stake-paid`, `premium-paid` and `treasury-donation`. If the claimed rotation is not the controller's own, one advance is not enough. When they cannot tell, act as if it is not: a success does not say whose the claimed rotation was. The first rotation after the checkpoint must be one the command accepts, or neither advance can be sent. They collect the confirmations of their first rotation before anything else. With time before `settle-from:`, they wait until a second rotation is confirmed too and then send both advances in order; with a settlement close or possible, they send the first at once and the second as soon as it is confirmed: `docs/design/key-compromise.md`, "The key for your next rotation is stolen".
- **`checkpoint-suspended`:** `ckeri registry lift`, with the same options, and an export that holds the settled rotation with its receipts. A controller lifts with an export of their own log: the command compares number and event with it and refuses when the log does not hold the settled rotation. A lift makes that rotation's keys the keys of the checkpoint, so a controller does not lift with a rotation they do not recognise. **It spends:** the wallet that sends puts the freeze bond, 5 ADA at the release's values, back into the checkpoint, and is paid the premium when the checkpoint's pool covers it. The receipt adds `freeze-bond-restored`, `premium-paid` and, when something was paid, `premium-paid-to`.

```bash
"$ckeri" registry lift --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$CONTROLLER_VAULT" --passphrase-fd 3 \
  --aid "$AID" --rotation-export "$ROTATION_EXPORT" 3<"$PASSPHRASE_FILE"
```

What each command refuses is in `refusals-and-exit-codes.md`.
