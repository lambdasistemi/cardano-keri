# Two refund checks satisfied by one output

Issue: https://github.com/lambdasistemi/cardano-keri/issues/757

Model position: Outside until the model repair lands, then Inside
(`CardanoKeri.RefundsComposedInEveryTransaction`). The accepted model stated each
step's payments on its own and no statement composed the steps of one
transaction. The first stage stated the composed guarantee and proved that the
model refuted it. The decision (2026-12-18) is that every refund output names,
in an inline datum, the output reference of the spent input it repays, and each
check counts only its own output.

## User stories

**Refund holder.** As someone who used one refund address for two bookings (a
checkpoint registration and a second request), I want every step that owes my
address to be paid in full when several of them settle in one transaction, so
that nobody who builds that transaction can keep the difference.

Given a live checkpoint whose refund address is A and a booked request whose
refund address is also A and whose process deadline has passed, when one
transaction convicts the checkpoint and returns the request, then A is paid at
least the conviction's refund plus the request's refund.

Reproduced on a private devnet against the earlier validators: owed 6,000,000
(conviction) plus 61,000,000 (return); one output of 61,000,000 to A was
accepted and 6,000,000 went to the builder's change.

**Consumer of refunds.** A refund now arrives as an output carrying a small
inline datum (the reference of the input it repays), and several returns to one
address arrive as several outputs.

## Requirements

- **composed-refunds-paid**: in every transaction the model accepts, every
  address that some step of the transaction owes a payment is paid by the
  transaction's outputs at least the sum of what all its steps owe that
  address. Steps are the application's actions (a request return owes its
  refund address the request's value less the tip) and every checkpoint spend
  the transaction carries (its flow's refund, hunter and convictor payments).
  Proved, not narrowed: two convictions at any registries or releases and
  several returns to one address are in its domain.
- **refund-names-its-input**: a refund output carries an inline datum naming
  the output reference of the spent input it repays: the checkpoint for a
  conviction, the request for a return. A check counts only outputs naming its
  own input.
- **reproduced-transaction-refused**: the transaction the first stage used to
  refute the guarantee is refused by the repaired model, by the validators and
  on a devnet; the full sum with tagged outputs is accepted.
- **budgets-reported**: the execution budget of the checkpoint and application
  validators on the conviction and return is measured before and after.

## Observable success

- The Lean project builds with no `sorry`; `RefundsComposedInEveryTransaction`
  is a proved theorem with standard axioms only.
- A new script generation of the checkpoint and application validators enforces
  refund-names-its-input; the builders and `ckeri` return and convict produce
  tagged refunds.
- On a devnet: the reproduced transaction is refused, the full sum with tagged
  outputs is accepted, the existing controls still discriminate, and two
  convictions across two deployments sharing a refund address are paid both
  refunds.
- The documents say how a refund arrives.

## Downstream

The signer's wallet rules (issue 754, its second part) follow the new refund
shape there; they are not changed here.
