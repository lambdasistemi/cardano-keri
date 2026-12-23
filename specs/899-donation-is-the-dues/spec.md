# The signer's rules accept a treasury donation only when it is what the step owes (issue 899)

## Model position

Inside, at main 0e41e42b. The Lean half of the issue is on main; this is the rule half.
- `CardanoKeri.Signer.DonationIs` (Signer/Statements.lean), the third conjunct of `NothingButPayments` and `CheckpointNothingButPayments`: the donation is exactly the dues, not at least them.
- `CardanoKeri.requiredTreasury` (Application.lean): over the actions of the transaction, the registration cost for each folded request (`Action.treasuryDue`) and, for each folded termination, the request's lovelace less the registry's minimum tip (`terminationDonation`).
- `flowDonation`: an ordinary checkpoint spend owes nothing.
- The controls `fold_donation_is_exactly_the_dues` and `terminating_fold_donation_is_exactly_the_dues` (Signer/Controls.lean).

## Story

A signer is given a transaction whose builder raised the treasury donation. The chain accepts it, because the application asks for at least the dues, and the difference is the signer's money. The rule set package must refuse it.

## Requirements

- **shown-first**: with the packages of main and the released cwt, a fold whose donation is raised by 10 ADA passes `cwt bundle check`. The receipt is kept.
- **donation-is-the-dues**: the donation of a transaction equals the sum of what its actions owe. Less or more is reported, with the amount found and, where it can be read, the amount owed.
  - a folded registration owes the `registration_cost` of its registry;
  - a folded termination owes its request's lovelace less the registry's `minimum_tip`;
  - both parameters come from the registry's configuration record, found by its token as for the refund amount (issue 935).
- **no-dues-no-donation**: a transaction whose actions owe nothing (booking, return, checkpoint top-up, advance, conviction, freeze, claim, attestation, registry deploy) is reported when it donates anything.
- **dues-unreadable**: a transaction that folds and donates, whose configuration record or spent requests the graph does not give, is reported as unreadable, never accepted on a guess. A transaction that donates nothing is not reported for what cannot be read: it takes nothing from the signer, and the chain refuses a fold that does not pay its dues.
- **refutation-not-judged**: the donation of a suspension's refutation is not judged. A refutation is an input of a **claimed** checkpoint spent by `Advance` or `RefuteEarlier`. What it donates is a parameter compiled into the validator and written in no datum, and the validator demands exactly that amount (`tx.treasury_donation == Some(treasury_amount)`, `validate_advance` in checkpoint_register.ak), so a raised one does not settle. Every other checkpoint spend, an ordinary advance, a lift, a settlement and a conviction included, owes nothing and is judged so. The rule recognises the refutation by its action, its fields and the claimed record's fields. It does not read inside a signature list or a threshold: a spend malformed only there is not reported, and it cannot settle either, because the validator decodes the redeemer and the claim whole before it looks at the donation.
- **nothing-else-changes**: every other verdict of `nix run .#signer-rules` stays as on main.
- **controls-and-mutants**: one lovelace less and one more, for one fold, for two folds in one transaction and for a termination; a donation on a step that owes none; the honest ones accepted. A mutant for each part of the sum, and one that accepts "at least".
- **packages-follow**, with new examples and their honest twins; the signer-journey captures follow. **wallet-receipt**: cwt 0.13.1, `bundle check` and `sign`, each online and offline, agrees with every example.
- **docs**: docs/user/signer-rules.md says what is checked and what is not. The stale comments kept for the next rule change go in the same regeneration: what the graph can represent (nothing-but-payments and no-foreign-script-carried headers), and "A output".

## Out of scope

The amount of the fee, the wallet's display of the donation, and the statements about suspended checkpoints (issue 766).
