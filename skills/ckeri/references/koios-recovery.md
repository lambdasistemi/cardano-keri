# A submission did not reach the chain (provider failure): the recovery rule

Source: the rule of the 9 December demo plan (the deployment owner's decision in the work record of the preprod run of 5 December), consistent with what `ckeri wallet submit` says: its help, "running it again sends only the rest"; on a lost answer, `it may or may not have been accepted, and nothing is sent again`; and on an expired transaction, `its validity upper bound N is at or before the tip slot M: rebuild the bundle`.

The Koios submit service can answer a submission with a provider error (for example `TxCmdTxSubmitConnectionError` … "Network.Socket.connect … does not exist") for a transaction that the ledger would accept. That is the provider's failure, not a ledger refusal. The rule:

1. **Do not build, stage or sign anything new.** A new transaction is a different transaction.
2. Find out whether the transaction landed: the provider's transaction status for its identifier (the identifier is in the receipt). Confirmations present: it is done.
3. Absent, and still inside its validity window (the bundle or receipt names the deadline slot; the tip must be below it with a margin): **resend the identical signed bytes** through the provider's `/api/v1/submittx` (the signed transaction CBOR as the request body, content type `application/cbor`, the bearer token only if the provider needs one: the person supplies it, you never read it). One body at a time, in order, each confirmed before the next. Repeat the same bytes only while the answer is that same provider error; any other answer stops the run and is reported.
4. If the validity window has passed with the transaction unsent, it is dead. Staging again is a **new** transaction: stop and ask the deployment owner; do not retry on your own.

For a bundle signed outside the run, running `ckeri wallet submit` again with the same bundle and witnesses sends only what the chain does not hold (the help of `ckeri wallet submit`).

## What `ckeri wallet submit` and `send` say

- **13**: the transaction was accepted and not seen on the chain within the wait (600 s, `--confirm-timeout`); a failed read of the chain was tried again for that long. It was accepted, so it is not sent again by hand and nothing is staged anew: read the chain for it (step 2), and run `submit` on the same bundle to wait for it again.
- **15**: the answer to the submission itself was lost or was not understood, so whether the transaction was taken is not known. For `submit`, run it again on the same bundle: it sends only what the chain does not hold. For `send`, check the transaction named in the receipt on the chain before paying again.
