# A submission did not reach the chain (provider failure): the recovery rule

Source: the rule of the 9 December demo plan (the deployment owner's decision in the work record of the preprod run of 5 December), consistent with the help of `ckeri wallet submit`: "an uncertain answer stops the run as partial and nothing is sent again, so running it again sends only the rest", and "a body the tip has expired (rebuild the bundle)".

The Koios submit service can answer a submission with a provider error (for example `TxCmdTxSubmitConnectionError` … "Network.Socket.connect … does not exist") for a transaction that the ledger would accept. That is the provider's failure, not a ledger refusal. The rule:

1. **Do not build, stage or sign anything new.** A new transaction is a different transaction.
2. Find out whether the transaction landed: the provider's transaction status for its identifier (the identifier is in the receipt). Confirmations present: it is done.
3. Absent, and still inside its validity window (the bundle or receipt names the deadline slot; the tip must be below it with a margin): **resend the identical signed bytes** through the provider's `/api/v1/submittx` (the signed transaction CBOR as the request body, content type `application/cbor`, the bearer token only if the provider needs one: the person supplies it, you never read it). One body at a time, in order, each confirmed before the next. Repeat the same bytes only while the answer is that same provider error; any other answer stops the run and is reported.
4. If the validity window has passed with the transaction unsent, it is dead. Staging again is a **new** transaction: stop and ask the deployment owner; do not retry on your own.

For a bundle signed outside the run, running `ckeri wallet submit` again with the same bundle and witnesses sends only what the chain does not hold (the help of `ckeri wallet submit`).
