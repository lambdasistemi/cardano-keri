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

- **return-refund-amount**: for each return whose refund address is not the payer's, the outputs at the refund address naming the request pay in sum the request's lovelace less the registry's minimum tip. Less or more is reported. The tip is read from the registry configuration's datum in the transaction's reference input (cardano-ledger-rdf 0.7.2.0, `cardano:resolvedTo` on a reference input). A return whose configuration reference input is not resolved is reported as unreadable, never accepted on a guess.
- **conviction-refund-address**: a conviction's checkpoint refund, the output naming the checkpoint that pays the refund, is at the address whose bytes are `refund_to` in the checkpoint datum (`cardano:addressBytesHex`, cardano-ledger-rdf 0.7.1.0 and later). At any other address it is reported.
- **nothing-else-changes**: every other verdict of `nix run .#signer-rules` stays as on main. The repository check that records the checkpoint refund case as accepted is replaced by its refusal.
- **controls-and-mutants**: each requirement has controls in `nix run .#signer-rules` (refund short by one, over by one, configuration unresolved, checkpoint refund at another address, at the right address). Mutants that drop the sum, the tip, or the address comparison turn it red.
- **one-checker**: the checker moves to cardano-ledger-rdf v0.7.2.0 (the release cwt 0.13.1 links), in the offchain flake input and its release-pinned check.
- **packages-follow**: both rule set packages are regenerated with `ckeri registry rules-package`, with the new examples. Their own check passes, and the signer-journey captures follow.
- **wallet-receipt**: cwt 0.13.1, `bundle check --local-overlay` and `sign --local-overlay`, online and offline, agrees with every package example's expected verdict.
- **docs**: docs/user/signer-rules.md and the specs of issues 762 and 929 no longer list these two gaps. They say what the rule now requires.

## Out of scope

The conviction's co-signer output (the captured conviction), the captured sweep, and the model changes of #778.
