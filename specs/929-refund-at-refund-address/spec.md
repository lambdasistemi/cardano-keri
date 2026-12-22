# The refund a return owes reaches the refund address (issue 929)

## Model position

Inside, at main 0ee8a6fe (Lean tree 2439789d, unchanged since 23d15a68):
- `CardanoKeri.Signer.NothingButPayments` (Signer/Statements.lean), second conjunct: for every return whose refund address is not the payer's, the payments naming the request at the refund address are exactly what the return owes (`paidNaming`, `owedNaming`);
- `CardanoKeri.requiredReturns` (Application.lean): the request spent, its refund address, and the request's lovelace less the registry's minimum tip;
- the controls `refund_is_counted_at_its_address`, `returns_to_one_address_are_paid_request_by_request` and `payers_change_naming_the_request_is_not_counted_at_the_refund_address` (Signer/PaymentControls.lean).

## Story

A signer is asked to sign a request return. The rule set package must refuse it unless the refund address the request names is paid what the return owes, in outputs naming that request. The payer's own change may carry the request's datum, but it pays nothing toward the refund.

## Requirements

- **refund-required**: a return whose refund address is not the payer's is reported when no output at the refund address carries the repayment datum naming the request. The shape is the one of the shipped rule: exact datum, no token, no stake. This covers the only refund moved to the payer's address (`refund_is_counted_at_its_address`).
- **refund-amount**: those outputs pay, in sum, exactly the request's lovelace less the registry's minimum tip, request by request (`owedNaming`, `returns_to_one_address_are_paid_request_by_request`). Less or more is reported. **Unmet:** the registry's minimum tip is field `minimum_tip` of the registry configuration, which the validator reads from a reference input, and cardano-ledger-rdf v0.7.0.0 gives a reference input no resolved output (https://github.com/lambdasistemi/cardano-ledger-rdf/issues/159). The rule, docs/user/signer-rules.md and this spec name the gap; the amount controls follow that release.
- **payer-refund-exempt**: a return whose refund address is the payer's own owes nothing in this check (the conjunct's `entry.2.1 ≠ payer.paymentCredential`).
- **payer-change-accepted**: the full refund plus the payer's change carrying the same datum stays accepted (`payers_change_naming_the_request_is_not_counted_at_the_refund_address`).
- **controls-and-mutants**: each requirement that is met has a control in `nix run .#signer-rules` (offchain). A mutant that drops its query, or its sum, turns row 1 red.
- **packages-follow**: both rule set packages are regenerated with `ckeri registry rules-package`. Their examples include the new controls, and their own check passes.
- **wallet-receipt**: cwt 0.12.1, `bundle check --local-overlay` and `sign --local-overlay`, online and offline, agrees with every package example's expected verdict.
- **docs**: docs/user/signer-rules.md and the spec of issue 762 no longer list #929 as not met. They say what the rule now requires of a return.

If the rule language cannot read a needed value (the registry's minimum tip) or cannot add the outputs, that requirement is not dropped: the gap is named with the exact field and construct, and the decision goes up as a question. refund-required ships regardless.

## Out of scope

The conviction's refund to `Live.refund_to` (upstream cardano-ledger-rdf#155), the captured sweep and the conviction's co-signer output.
