# A submission did not reach the chain (provider failure): the recovery rule

Source: the rule of the 9 December demo plan (the deployment owner's decision in the work record of the preprod run of 5 December), consistent with what `ckeri wallet submit` says: its help, "running it again sends only the rest"; on a lost answer, `it may or may not have been accepted, and nothing is sent again`; and on an expired transaction, `its validity upper bound N is at or before the tip slot M: rebuild the bundle`.

The Koios submit service can answer a submission with a provider error (for example `TxCmdTxSubmitConnectionError` … "Network.Socket.connect … does not exist") for a transaction that the ledger would accept. That is the provider's failure, not a ledger refusal. The rule:

1. **Do not build or stage anything new.** A new transaction is a different transaction. Signing the bundle a failed run saved is neither (next section).
2. Find out whether the transaction landed: the provider's transaction status for its identifier (the identifier is in the receipt). Confirmations present: it is done.
3. Absent, still inside its validity window (the bundle or receipt names the deadline slot; the tip must be below it with a margin), and the signed bytes exist: **resend the identical signed bytes** through the provider's `/api/v1/submittx` (the signed transaction CBOR as the request body, content type `application/cbor`, the bearer token only if the provider needs one: the person supplies it, you never read it). One body at a time, in order, each confirmed before the next. Repeat the same bytes only while the answer is that same provider error; any other answer stops the run and is reported.
4. If the validity window has passed with the transaction unsent, it is dead. Staging again is a **new** transaction: stop and ask the deployment owner; do not retry on your own.

For a bundle signed outside the run, running `ckeri wallet submit` again with the same bundle and witnesses sends only what the chain does not hold (the help of `ckeri wallet submit`).

## A deploy whose answer was lost

In release 0.15.0 a deploy that stopped with a transaction whose fate it does not know says at the terminal to look for it on the chain first. It names the transaction when it can; otherwise it says only `the unknown transaction`, and the paying wallet's address shows what was sent. Look before resending, signing or deploying anything.

### In a later build

*(from the next release)*

A `ckeri registry deploy` that stopped names what it knows of its registry in the receipt's `registryCreation`. With `unknown`, run the line in `statusCommand` before resending, signing or deploying anything: a `checkpoint` line in its answer means the registry exists (`journey-deploy.md`, "When the deploy stops").

## A write signed in the run from a vault

A `ckeri registry` or `ckeri attestation` command that signs from a vault (`--signing-key-vault`) builds the whole write, saves it as a bundle, signs it and sends it in one run. A direct `ckeri wallet send` from a vault saves no bundle: see the last section. **The signatures are never written to disk**, so after a provider failure there are no signed bytes to resend: sign the saved bundle again and submit that.

**Find the bundle.** The failed run's receipt names it under `bundle.saved`; if a later run has already reported it, under `pendingBundle.saved`. **Never run a write to find it:** a new write can go through and pay again. If you have neither, stop and ask the deployment owner.

```sh
ckeri wallet bundle check <BUNDLE_FILE>
ckeri wallet sign <BUNDLE_FILE> --signing-key-vault <SIGNER_VAULT>
ckeri wallet submit <BUNDLE_FILE> --koios-url <PROVIDER_URL> --network-magic <MAGIC>
```

Type them one at a time, each after the one before exits 0. Give `sign` **the same vault as the failed run**. It shows each transaction, asks for the passphrase at the person's terminal and writes one `<IDENTITY>.witness` file beside the bundle per transaction. `--koios-url` and `--network-magic` can be left out when the wallet configuration file holds them.

**When `sign` answers that a witness file already exists, or `submit` ends with 10 and names a witness:** move **every** `.witness` file beside the bundle to another folder, those of transactions already on the chain too, sign the whole bundle again with the same vault, then submit. If the files cannot be moved, stop and ask.

**After `submit`:**

- **0**: done.
- **12**, **13** or **15** (the provider could not be read; accepted and not seen in time; the answer was lost): run the same `submit` again. It sends only what the chain does not hold.
- **10**: nothing was sent. When the reason names a witness, move the files and sign again, as above. When it says the validity upper bound has passed, stop: the bundle is dead (rule 4); do not rebuild it, whatever the message says. For any other reason, stop.
- **11** (the ledger refused), or any other status: stop.

When you stop, report it and keep the receipts: a transaction that already landed is paid for. What the write was meant to make is in the failed run's receipt, under `expected`.

## What `ckeri wallet submit` and `send` say

- **13**: the transaction was accepted and not seen on the chain within the wait (600 s, `--confirm-timeout`); a failed read of the chain was tried again for that long. Nothing is staged anew. For `submit`, run it again on the same bundle: it finds the transaction if it has landed, and otherwise submits the same transaction again, which cannot pay twice. For `send`, look on the chain for the transaction the receipt names, and never send a new payment before that.
- **15**: the answer to the submission itself was lost or was not understood, so whether the transaction was taken is not known. For `submit`, run it again on the same bundle: it sends only what the chain does not hold. For `send`, look on the chain for the transaction the receipt names, and never send a new payment before that.
