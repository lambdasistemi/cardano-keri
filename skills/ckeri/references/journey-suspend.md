# Suspend: a checkpoint whose witnesses are gone

*(from the next release)*

Source: `docs/user/suspend.md`; `ckeri registry claim --help`, `ckeri registry settle --help`. For a claim somebody else opened, or to bring a suspended checkpoint back, read `journey-advance.md`, "A claimed or a suspended checkpoint".

**Signs and spends.** The claim locks 22 ADA of the wallet that sends it, at the release's values, and pays a fee. If nobody refutes it in 7 days and it is then settled, the claimant is paid the 22 ADA and the checkpoint's freeze bond of 5 ADA. If somebody refutes it, the 22 ADA are lost: 13.2 to the Cardano treasury, 8.8 to whoever refutes it. The settlement costs its sender the fee. Say this before the first command.

## Before

- The status is `checkpoint-live` (`journey-read.md`). A claimed, suspended or frozen checkpoint takes no claim.
- The person rotated with their KERI tool, and the former witnesses' receipts cannot be had. Ask first whether any of those witnesses still answers: with enough receipts the rotation is advanced (`journey-advance.md`) and no claim is needed.
- The export holds the rotation. `kli rotate` does not end while too few witnesses answer; the rotation is in the log already. The person stops it, does **not** rotate a second time, and exports. The claim takes the first rotation after the checkpoint.
- Any rotation the registry would accept without the claim refutes it, whatever its number, once it has the receipts an advance asks for, from the witnesses the checkpoint knows and from those the rotation names; in a registry deployed from the contracts of releases 0.10.0 to 0.15.0, only the claimed rotation or one with a lower sequence number does. The command says which rule the registry has. Anybody can bring one already confirmed. Somebody who holds enough of the keys the checkpoint commits as next can make another, when enough of the former witnesses never saw the person's rotation. Tell the person before they lock the stake.

## Open the claim

```bash
"$ckeri" registry claim --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$CONTROLLER_VAULT" --passphrase-fd 3 \
  --aid "$AID" --rotation-export "$ROTATION_EXPORT" 3<"$PASSPHRASE_FILE"
```

It says what it locks, from about when the claim can be settled, what the person is then paid and who can refute it. It asks `Open the claim? [y/N]` only when its input and its error output are both a terminal; otherwise it **goes on without asking**. **The person answers, not you.** Never add `--yes` for them, never send the error output to a file, and in run mode, where there is no terminal, show them these amounts and get their yes first. When it says `this rotation has its receipts`, the answer is no: advance instead.

The receipt has `claim-transaction`, `claim-fee`, `claimed-sequence-number`, `claim-stake`, `settle-from`, `rotation-receipts` (`missing` or `sufficient`), `checkpoint-spent` and `checkpoint-output`. Keep `settle-from`.

## While it is open

The status is `checkpoint-claimed`. Do not follow the advice for a claim somebody else opened ("refute at once"): `ckeri registry advance` with the claimed rotation refutes the person's own claim, costs them 13.2 ADA and does not ask. If the receipts arrive in this time they choose: advance at once at that cost, or settle when the time has come and then lift, which keeps the stake unless somebody else with the receipts refutes the claim first.

## Settle

From `settle-from` on, anyone can send it. It reads no export and asks nothing:

```bash
"$ckeri" registry settle --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$CONTROLLER_VAULT" --passphrase-fd 3 \
  --aid "$AID" 3<"$PASSPHRASE_FILE"
```

Too early, it refuses with `window-open`, the time and how long is left. The claim can be refuted until a settlement is on the chain. The receipt has `settle-transaction`, `settle-fee`, `settled-sequence-number`, `claimant` and `claimant-paid`; the status is then `checkpoint-suspended`. Only the settled rotation with its receipts brings the checkpoint back, with `ckeri registry lift` (`journey-advance.md`).

## Signed outside the run

With `--wallet-address` and `--bundle` both write a bundle (`journey-external-signing.md`), valid for an hour at most. Checked with the registry's rules package (`--rules`), a claim passes and a settlement passes when the claimant signs it. A settlement signed by anybody else is refused, with `an output pays a repayment datum that names an input the step does not repay`: the rule does not know this payment, and the settlement is not wrong. The claimant signs it, or it is sent from a vault or key file.

What each command refuses is in `refusals-and-exit-codes.md`.
