# The signer accepts a donation only when it is exactly the dues (issue 899)

## Story

A person signs a ckeri transaction (a fold, a termination, a suspension refutation, or any other step) that their own software did not build. The signer's statements accept it only when its treasury donation is exactly what the step owes. A transaction that donates one lovelace more, or one less, is refused, and so is a step that owes nothing but donates.

Decision of 2026-12-20: the signer statements fix the treasury donation to exactly the dues the step owes, as they fix every output that leaves the payer. In general, when an exact value is simpler than a bound, the signer statements state the exact value. The fee stays as it is. The chain's check (`dues ≤ donation`) is unchanged.

## Requirements

- **donation-is-the-dues.** For every step the signer statements cover, the statements require `o.donation` to equal the step's dues:
  - for the application's steps, `CardanoKeri.Application.requiredTreasury`;
  - for the checkpoint flows, the donation the flow carries;
  - zero for every other step.
- **protection-says-exactly.** `CardanoKeri.Signer.Protection` states that the payer keeps what the inputs and the mint hold, less the fee, less exactly the dues, less what the outputs that leave hold. Each `*_protection` theorem keeps its three parts.
- **step-still-needed.** `signer_needs_the_step` keeps a meaning: a transaction the statements accept and the step refuses. If the fold without donation no longer serves, replace it with another witness, and say why.
- **controls.** New controls:
  - one more lovelace of donation on a fold is refused;
  - a suspension refutation donating more than its treasury amount is refused;
  - a donation on a step that owes none is refused;
  - the honest steps of the run still pass.
- **mutant.** A mutant that drops the new clause reddens at least one of those controls. It is recorded as a row in lean/SIGNER-STATEMENTS-MUTANTS.md, with the campaign's output.

## Rejection

A proof with `sorry`, a weakened statement, or a new axiom fails the slice.

## Model position

Inside, after the model change this ticket makes. Changed declarations are in `lean/CardanoKeri/Signer/` (Statements, Protection, Controls and their dependants), at main 58f1c63e.

## Not in this slice

The wallet rule (`cardano:hasDonation` equals the summed dues). It follows in this issue once the wallet runs cardano-ledger-rdf 0.5.2.0 and the rule set package types the spent requests' datums.
