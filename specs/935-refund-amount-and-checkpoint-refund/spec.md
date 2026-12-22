# The signer's rules check a return's refund amount and a conviction's checkpoint refund address (issue 935)

## Model position

Inside, at main 966f59df (Lean tree 2439789d):
- `CardanoKeri.Signer.NothingButPayments` (Signer/Statements.lean), its returns conjunct: the payments naming a request at its refund address sum to exactly what the return owes (`paidNaming`, `owedNaming`). What is owed comes from `CardanoKeri.requiredReturns` (Application.lean): the request's lovelace less the registry's minimum tip (`parameters.minimumTip` of the configuration `configurationOf` reads).
- `CardanoKeri.Signer.CheckpointNothingButPayments`: every output beyond the payer and the successor is one of the flow's payments (`flowPayments`: refund, hunter, convictor, each with address and amount). An output's payment is read through `paymentOf` (`refundTo` of its credential, its lovelace). A conviction's refund is owed at the refund address the checkpoint committed (`Live.refund_to` on chain).
- The controls in Signer/PaymentControls.lean and Signer/CheckpointRefusals.lean that state the refund amount (`returns_to_one_address_are_paid_request_by_request`) and the conviction's payments.

## Story

A signer is asked to sign a request return or a conviction. The rule set package must refuse it unless:
- a return pays its refund address exactly what it owes;
- a conviction's checkpoint refund goes to the address the checkpoint committed.

## Requirements

- **return-refund-amount**: for each return whose refund address has another payment credential than the payer's, the outputs at the refund address naming the request pay in sum the request's lovelace less the registry's minimum tip. Less or more is reported. The tip is read from the registry configuration's datum in the transaction's reference input (cardano-ledger-rdf 0.7.2.0, `cardano:resolvedTo` on a reference input). A return owing a refund to another address than the payer's is reported as unreadable when the configuration is not resolved, never accepted on a guess. A return to the payer's own payment credential owes nothing here (`requiredReturns` has no entry without a configuration, and the equality excludes the payer), so it is not reported.
- **configuration-of-this-registry**: the tip comes only from the record holding exactly the configuration token of the registry the request names (`configurationShape`, `configurationAsset`). The rule cannot derive that token's name, so `ckeri registry overlay` and `ckeri registry rules-package`, which the signer runs against the chain for one registry, name the registry's state token and its configuration token in the overlay. The tip is never in the overlay. For a return that owes another than the payer, a request of another registry, a record of another registry alone, and an overlay without these entries (written by an older `ckeri`) are reported.
- **conviction-refund-address**: a conviction's checkpoint refund, the output naming the checkpoint that pays the refund, is at the address whose bytes are `refund_to` in the checkpoint datum (`cardano:addressBytesHex`, cardano-ledger-rdf 0.7.1.0 and later). At any other address it is reported, with two exceptions. An output at the payer's own address is change and is never judged by itself (`returnsTo`). For a claimed checkpoint, the outputs at the claimant's address may pay exactly the claim's stake; they never stand for the refund. When the transaction shows that a refund is owed, a missing one is reported. Only an output with exactly the repayment datum, no token and no stake part counts.
- **nothing-else-changes**: every other verdict of `nix run .#signer-rules` stays as on main. The repository check that records the checkpoint refund case as accepted is replaced by its refusal.
- **controls-and-mutants**: each requirement has controls in `nix run .#signer-rules` (refund short by one, over by one, configuration unresolved, checkpoint refund at another address, at the right address). Mutants that drop the sum, the tip, or the address comparison turn it red.
- **one-checker**: the checker moves to cardano-ledger-rdf v0.7.2.0 (the release cwt 0.13.1 links), in the offchain flake input and its release-pinned check.
- **packages-follow**: both rule set packages are regenerated with `ckeri registry rules-package`, with the new examples. Their own check passes, and the signer-journey captures follow.
- **wallet-receipt**: cwt 0.13.1, `bundle check --local-overlay` and `sign --local-overlay`, online and offline, agrees with every package example's expected verdict.
- **docs**: docs/user/signer-rules.md and the specs of issues 762 and 929 no longer list these two gaps. They say what the rule now requires.

## Not checked by the signer's rule

The validator checks these and the rule does not: the amount of a conviction's checkpoint refund, that a claimant is paid at all, and the amounts the convictor is paid and the pending output keeps: either one too high can hide a missing refund. The claim's stake is not added up when the claimant is the committed address or the payer. A refund address with a stake part cannot pass (`paymentNaming`; issue 769).

## Out of scope

The conviction's co-signer output (the captured conviction), the captured sweep, and the model changes of #778.
