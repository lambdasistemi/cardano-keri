# A submission did not reach the chain (provider failure): the recovery rule

Source: the rule of the 9 December demo plan (the deployment owner's decision in the work record of the preprod run of 5 December), consistent with what `ckeri wallet submit` says: its help, "running it again sends only the rest"; on a lost answer, `it may or may not have been accepted, and nothing is sent again`; and on an expired transaction, `its validity upper bound N is at or before the tip slot M: rebuild the bundle`.

The Koios submit service can answer a submission with a provider error (for example `TxCmdTxSubmitConnectionError` … "Network.Socket.connect … does not exist") for a transaction that the ledger would accept. That is the provider's failure, not a ledger refusal. The rule:

1. **Do not build or stage anything new.** A new transaction is a different transaction. Signing the bundle a failed run saved is neither (next section).
2. Find out whether the transaction landed: the provider's transaction status for its identifier (the identifier is in the receipt). Confirmations present: it is done.
3. Absent, still inside its validity window (the bundle or receipt names the deadline slot; the tip must be below it with a margin), and the signed bytes exist: **resend the identical signed bytes** through the provider's `/api/v1/submittx` (the signed transaction CBOR as the request body, content type `application/cbor`, the bearer token only if the provider needs one: the person supplies it, you never read it). One body at a time, in order, each confirmed before the next. Repeat the same bytes only while the answer is that same provider error; any other answer stops the run and is reported.
4. If the validity window has passed with the transaction unsent, it is dead. Staging again is a **new** transaction: stop and ask the deployment owner; do not retry on your own.

For a bundle signed outside the run, running `ckeri wallet submit` again with the same bundle and witnesses sends only what the chain does not hold (the help of `ckeri wallet submit`).

## A write signed in the run from a vault

A command that signs from a vault (`--signing-key-vault`) builds the whole write, saves it as a bundle, signs it and sends it in one run. **The signatures are never written to disk**, so after a provider failure there are no signed bytes to resend: what is left is the bundle. The failed run's receipt names it under `bundle.saved`; the next write of the same wallet stops and names it under `pendingBundle.saved`. Finish the write from that file:

```sh
ckeri wallet bundle check <BUNDLE_FILE>
ckeri wallet sign <BUNDLE_FILE> --signing-key-vault <SIGNER_VAULT>
ckeri wallet submit <BUNDLE_FILE> --koios-url <PROVIDER_URL> --network-magic <MAGIC>
```

- **Run `submit` again until it exits 0.** It sends only what the chain does not hold, so a transaction that already landed is not sent twice.
- The transactions are the ones the run built: signing the saved bundle builds nothing new.
- `sign` shows each transaction, asks for the passphrase at the person's terminal and writes one `<TRANSACTION>.witness` file beside the bundle. When it answers that the witness file already exists, the bundle is already signed: go on to `submit`.
- `--koios-url` and `--network-magic` can be left out when the wallet configuration file holds them.
- A refusal of the ledger (exit 11) is not a provider failure: stop and report it.
- Once `submit` says the validity upper bound has passed, the bundle is dead: rule 4.
- What the write was meant to make is in the failed run's receipt, under `expected`.

## What `ckeri wallet submit` and `send` say

- **13**: the transaction was accepted and not seen on the chain within the wait (600 s, `--confirm-timeout`); a failed read of the chain was tried again for that long. It was accepted, so it is not sent again by hand and nothing is staged anew: read the chain for it (step 2), and run `submit` on the same bundle to wait for it again.
- **15**: the answer to the submission itself was lost or was not understood, so whether the transaction was taken is not known. For `submit`, run it again on the same bundle: it sends only what the chain does not hold. For `send`, check the transaction named in the receipt on the chain before paying again.
