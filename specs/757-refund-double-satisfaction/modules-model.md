# Modules

- **refund composition** (new, under `lean/CardanoKeri/`): owns what one
  transaction owes each address across all its steps and the composed
  guarantee. Depends on the application model (`Application.Observation`,
  `requiredRefunds`, `paidTo`, `accepted`), the checkpoint model (`Flow`,
  `Payment`) and the custody history (`Custody.Transaction`,
  `Custody.CarrierHistory`). Nothing depends on it in stage 1.
- **refund composition goals** (new): the positive statement as a named
  proposition, the refutation theorem and the reachable witness, plus the
  written note on several convictions in one transaction. Axioms printed at
  the end.

See data-model.md for the records and functions-model.md for signatures.
