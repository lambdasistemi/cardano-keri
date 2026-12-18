# Two refund checks satisfied by one output

Issue: https://github.com/lambdasistemi/cardano-keri/issues/757

Model position: Outside. The accepted model states each step's payments on its
own and no statement composes the steps of one transaction, so it is silent on
the reproduced transaction. This change first states the composed guarantee in
the model and shows the current model refutes it; the repair mechanism is a
design decision taken before any model repair, validator, builder or document
changes.

## User stories

**Refund holder.** As someone who used one refund address for two bookings (a
checkpoint registration and a second request), I want every step that owes my
address to be paid in full when several of them settle in one transaction, so
that nobody who builds that transaction can keep the difference.

Given a live checkpoint whose refund address is A and a booked request whose
refund address is also A and whose process deadline has passed, when one
transaction convicts the checkpoint and returns the request, then A is paid at
least the conviction's refund plus the request's refund.

Reproduced on a private devnet against the current validators: owed 6,000,000
(conviction) plus 61,000,000 (return); one output of 61,000,000 to A was
accepted and 6,000,000 went to the builder's change.

## Requirements

- **composed-refunds-paid**: in every transaction the model accepts, every
  address that some step of the transaction owes a payment is paid by the
  transaction's outputs at least the sum of what all its steps owe that
  address. Steps are the application's actions (a request return owes its
  refund address the request's value less the tip) and every checkpoint spend
  the transaction carries (its flow's refund, hunter and convictor payments).
- **composition-refuted-today**: the current model accepts a transaction that
  violates composed-refunds-paid, shown by a constructive reachable witness
  that is the reproduced transaction: one conviction and one expired request
  return, one shared refund address, paid only the larger amount.
- **several-convictions-covered**: the composed statement quantifies over
  transactions carrying any number of checkpoint spends, of any release. Two
  convictions sharing a refund address are inside its domain. Whether the
  model admits two conviction spends in one transaction, within one release
  and across releases, is stated in writing beside the statement.

## Observable success of the first stage

- The Lean project builds with no `sorry`: the composed guarantee is a named
  proposition and its refutation is a proved theorem whose axioms are the
  standard ones.
- The witness is reachable through the model's own steps; nothing is seeded
  in a final state.

## Out of scope until the repair mechanism is decided

The model repair, the proof of the composed guarantee, the validators (a new
script generation), the builders, the devnet regression and the documents.
