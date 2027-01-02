# Suspend a checkpoint whose witnesses are gone

*(from the next release)*

You rotated your keys, and the witnesses your checkpoint knows did not confirm the rotation: they are gone, or they no longer answer. The registry cannot follow you, and the checkpoint goes on showing your old keys as good.

With a **claim** you show the registry that a later rotation exists. From that moment the checkpoint tells its readers not to rely on its keys. If nobody refutes the claim within the registry's window, anyone can **settle** it, and the checkpoint is suspended.

```mermaid
flowchart LR
    live["checkpoint-live: your old keys"] -->|"ckeri registry claim, you lock the stake"| claimed["checkpoint-claimed"]
    claimed -->|"nobody refutes it, then ckeri registry settle: you are paid the stake and the freeze bond"| suspended["checkpoint-suspended"]
    claimed -->|"somebody refutes it with ckeri registry advance: you lose the stake"| moved["checkpoint-live, at the rotation that refuted it"]
    suspended -->|"the settled rotation has its receipts: ckeri registry lift"| back["checkpoint-live, at the settled rotation"]
```

A claim does not move the checkpoint to your new keys. If your rotation has the receipts it needs, do not open one: use [`ckeri registry advance`](registry-journey.md#rotate-and-read-again).

## What you need, and what you can lose

| | in a registry with the release's terms |
|---|---|
| a KERI export with your rotation | signed by the keys the checkpoint commits as next; the witnesses' receipts are not needed |
| ADA in your wallet | 22 ADA, locked until the claim ends, and the fee |
| time | 7 days from the end of the claim transaction's validity, so up to an hour more than 7 days; the command prints the time |
| if the claim is settled | you are paid the 22 ADA and the checkpoint's freeze bond, 5 ADA |
| if somebody refutes it | you lose the 22 ADA: 13.2 go to the Cardano treasury, 8.8 to whoever refutes it |

**Who can refute it.** Whoever brings a rotation that the registry would accept without the claim: one that follows your checkpoint and has all the receipts an advance asks for, from the witnesses the checkpoint knows and from those the rotation names. It can be the claimed rotation or any other one, whatever its number. Anybody can bring a rotation that is already signed and confirmed. To make another one, somebody needs enough of the keys your checkpoint commits as next; they can have it confirmed if enough of your former witnesses never saw your rotation. A registry deployed from the contracts of releases 0.10.0 to 0.15.0 accepts fewer: the claimed rotation itself, or one with a lower sequence number. The command reads which rule your registry has and says it before it asks.

So first ask the witnesses that still run for their receipts, the new ones and also those you removed: with enough of them you can advance, and you need no claim. ([Issue 736](https://github.com/lambdasistemi/cardano-keri/issues/736) shows one way a removed witness gave its receipt; an export holds such a receipt only when your KERI tool [has stored it](../design/joint-witness-confirmation.md#evidence-available-today).)

The commands below use the variables that [the journey page](registry-journey.md#prepare-a-test-chain-and-identity) sets.

## 1. Export the rotation

Export your log with your KERI tool. `kli rotate` does not end while too few witnesses answer, but the rotation is already in your log: stop the command, **do not rotate a second time**, and export.

```bash
kli export --name alice --alias alice > rotation.cesr
```

The claim takes the first rotation after the checkpoint in the export.

## 2. Open the claim

!!! warning "When it asks, and when it does not"
    Without `--yes`, the command asks `Open the claim? [y/N]` only when its standard input and its standard error are both terminals, also inside a script. Only `y`, `Y` and `yes` open the claim. With `--yes`, or with one of the two sent elsewhere (`2>claim.log`, or an input from a file), it writes the same warnings and **goes on without asking**. A `tee` on the standard output, as below, changes neither, so at a terminal it asks.

```bash
"$ckeri" registry claim "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${alice[@]}" \
  --aid "$AID" --rotation-export rotation.cesr 3<"$ALICE_PASSPHRASE_FILE" | tee claim.json
```

Before it signs, the command says what it locks, from about when the claim can be settled, what you are then paid, and who can refute it. When it cannot write that, it opens no claim. The last of these lines is about the receipts in your file:

- `this rotation has its receipts, so anyone can refute the claim`: answer no, and advance instead.
- `the file lacks receipts that ckeri registry advance asks for`, and which: this is about the file, and does not prove that the witnesses are gone. Sometimes only a new witness has not answered yet.

Keep the receipt. Its `settle-from` is the first moment the claim can be settled.

When the wallet cannot pay, or somebody else moved the checkpoint first, no claim is opened and nothing is locked. Read `ckeri status`, then decide again.

## 3. While the claim is open

```bash
"$ckeri" status "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" --aid "$AID"
```

The status is `checkpoint-claimed`, and the `keys:` line after it tells readers not to rely on the keys ([what each reader does](status-backends.md#a-checkpoint-with-a-claim)). The command ends with 0 all the same. That page also tells a controller to answer a claim at once: this is for a claim **somebody else** opened. An advance over your own claim costs you the treasury's 13.2 ADA (at the release's terms), and it does not ask first.

**If the missing receipts arrive now,** you have two ways:

- Settle when the time has come, then [lift](#5-bring-it-back). You get your stake back, and the checkpoint stays closed until then. Anybody else who has the receipts can still refute the claim and take the 8.8 ADA.
- Run `ckeri registry advance` at once. The checkpoint moves to your new keys, and your own claim is refuted: the 13.2 ADA for the treasury are gone, the 8.8 ADA are paid to the wallet that sends the advance.

## 4. Settle it

From the time in `settle-from`, anyone can send the settlement:

```bash
"$ckeri" registry settle "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${alice[@]}" \
  --aid "$AID" 3<"$ALICE_PASSPHRASE_FILE" | tee settle.json
```

Before that time it says how long is left and sends nothing. The claim can be refuted until a settlement is on the chain, so do not wait longer than you must.

The stake and the freeze bond go to the address the claim records, whoever sends the settlement. The sender pays the fee, and the command asks no question. The receipt has `claimant` and `claimant-paid`.

The status is now `checkpoint-suspended`: the keys are not to be relied on, nor is content the checkpoint anchors.

## 5. Bring it back

Once the settled rotation has its receipts, [`ckeri registry lift`](status-backends.md#a-checkpoint-with-a-claim) brings the checkpoint back, at your new keys. Whoever sends it puts the 5 ADA of the freeze bond back. No other rotation lifts the suspension. If the receipts can never be had, the checkpoint stays suspended.

## Sign outside the command

With `--wallet-address` and `--bundle` instead of the vault, both commands write a bundle. Sign and submit it while it is valid, at most an hour. The `settle-from` time belongs to the transaction in that bundle; a claim staged again has another.

If you check the bundle against [the rules package of the registry](signer-rules.md):

| transaction | what the rules say |
|---|---|
| a claim | it passes |
| a settlement, signed by the claimant | it passes |
| a settlement, signed by anybody else | it is refused: `an output pays a repayment datum that names an input the step does not repay` |

The refusal in the last row does not mean that the settlement is wrong. The payment rule knows the payments of a return and of a conviction to somebody else, and not yet those of a settlement. Let the claimant settle, or send the settlement from a key file or a vault, where no rules package is applied.

The rules do not check that a claim or a settlement is the right thing to do: see [what they do not cover](signer-rules.md#checks-that-wait-for-the-graph).

## Where this has been run

The repository's end-to-end tests run both commands on a local test chain: a claim from a key file, from a vault and as a signed bundle; a settlement by the claimant and by another wallet; and a second claim paid from what a settlement paid. Neither has been run on a public test network.
