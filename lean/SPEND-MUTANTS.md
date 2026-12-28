# Spend mutants

The spend edge of `CarrierHistory` (`SpendEdge`, `CardanoKeri/ApplicationCustodyHistory.lean`) and the carried
step of the suspended machine (`CarriedSuspension`, `CardanoKeri/RefundComposition.lean`) state what the
checkpoint spend validator checks on every action it realizes. This ledger removes each of those premises,
one at a time, and requires a named theorem to stop elaborating.

A mutant is one literal edit of one of the two files. It is killed only if every probe its row names turns
false and every theorem its row names no longer elaborates. A row whose probe column is `-` names no probe,
because its premise is a field of a structure that no computation reads; only its theorems judge it, which is
a weaker kill. The probes are in [Probes.lean](spend-mutants/Probes.lean), the theorems in
[ApplicationSpendRefusals.lean](CardanoKeri/ApplicationSpendRefusals.lean) and
[ApplicationRotationRefusals.lean](CardanoKeri/ApplicationRotationRefusals.lean), the rows in
[mutants.tsv](spend-mutants/mutants.tsv). The runner is the one of the
[rotation-successor ledger](ROTATION-SUCCESSOR-MUTANTS.md). The hosted step runs the rows in eight parts side by
side:

```sh
lake env bash rotation-successor-mutants/run.sh spend-mutants 8
```

## What the rows remove

Rows whose name starts with `suspended-`, `settlement-`, `suspension-`, `carries-`, `donation-`,
`redeemers-`, `attestedSpend-` or `namedIndex-`, and `successor-split`, edit the suspended machine. The `attestedIndex-`
rows edit the advance correspondence, which both machines read. The others edit the spend edge of the
carrier history.

| Rows | The premise they change |
| --- | --- |
| `spentDeployed-without-…`, `spentUnstaked-without-…` | the spent output is at a deployed script and has no stake credential |
| `suspended-deployment-any-of-the-script` | the step runs under the parameters deployed at that script, not under others |
| `atScript-without-…` | the successor is at the spent output's script with no stake credential |
| `holdsState-without-…`, `…-value-…` (also `settlement-…` and `suspension-…`) | the successor holds exactly the lovelace of its state and the one token |
| `noMint-without-…` | the transaction mints and burns none of the identifier's token |
| `suspended-tokenNamed-without-…` | the carried step's token is the identifier's active token (its quantity in the spent output is asked of advances only, which these rows do not touch) |
| `tokenHolder-…`, `scriptInput-…`, `scriptOutput-…` | a conviction has one token holder; a top-up has one script input and one script output |
| `carries-…-datum-dropped` | the output holding the token records the state after the step |
| `successor-split` | the recorded state, the address and the value belong to one output |
| `donation-…` | an advance of a claimed checkpoint donates the treasury amount |
| `redeemers-…` | a rotation, refutation, conviction or settlement of a claimed checkpoint is in a transaction of exactly its number of redeemers |
| `attestedIndex-…` | the attestation read names the index the redeemer names |
| `attestedSpend-without-…` | the attestation a carried advance or freeze reads is that of the transaction carrying the step, with the redeemer's index; the step still has to read one in its environment to execute |
| `namedIndex-…` | the successor is the output at the index the redeemer names |
| `realized-…` | which actions the spend validator realizes, in each direction |

Two rows replace a number instead of weakening a premise: `redeemers-rotation-four` asks four of a claimed
rotation where the validator asks three, and `redeemers-settlement-two` two of a settlement where it asks one.
They refuse the honest transaction too.

A row named `…-without-<action>`, the `realized-` rows apart, removes the check for that action and leaves it
in place for the others, with one exception. `attestedIndex-without-rotation` edits the branch of the advance
correspondence for a rotation, and a refutation, an earlier refutation and a lift of the suspended machine run
that same branch, so it removes the check from them too. The rows `attestedSpend-without-…` and
`namedIndex-without-…` separate the actions of the suspended machine one by one. In the logged run, every
theorem of either file of refusals that stops elaborating under one of these rows is stated for an action the
row touches, alone or among others: a theorem stated for other actions only still elaborates. This says nothing
about the other rows; among the `realized-` ones, `realized-with-register` and `realized-with-poison`, in both
machines, add an action.

## Rows

| Mutant | Probe | Theorems that must break |
| --- | --- | --- |
| `spentDeployed-without-rotation` | none | `rotation_of_an_output_off_the_script_refused` |
| `spentDeployed-without-freeze` | none | `freeze_of_an_output_off_the_script_refused` |
| `spentDeployed-without-conviction` | none | `conviction_of_an_output_off_the_script_refused` |
| `spentDeployed-without-topUp` | none | `topUp_of_an_output_off_the_script_refused` |
| `spentUnstaked-without-rotation` | none | `rotation_of_a_staked_output_refused` |
| `spentUnstaked-without-freeze` | none | `freeze_of_a_staked_output_refused` |
| `spentUnstaked-without-conviction` | none | `conviction_of_a_staked_output_refused` |
| `spentUnstaked-without-topUp` | none | `topUp_of_a_staked_output_refused` |
| `atScript-without-freeze` | none | `freeze_successor_off_the_script_refused` |
| `atScript-without-conviction` | none | `conviction_successor_off_the_script_refused` |
| `holdsState-without-freeze` | none | `freeze_successor_value_refused` |
| `holdsState-without-topUp` | none | `topUp_successor_value_refused` |
| `holdsState-without-conviction` | none | `conviction_successor_value_refused` |
| `noMint-without-rotation` | none | `rotation_minting_the_token_refused` |
| `noMint-without-freeze` | none | `freeze_minting_the_token_refused` |
| `noMint-without-conviction` | none | `conviction_minting_the_token_refused` |
| `noMint-without-topUp` | none | `topUp_minting_the_token_refused` |
| `tokenHolder-dropped` | none | `conviction_with_two_token_holders_refused` |
| `scriptInput-dropped` | none | `topUp_spending_two_script_inputs_refused` |
| `scriptOutput-dropped` | none | `topUp_with_no_script_output_refused`, `topUp_with_two_script_outputs_refused` |
| `suspended-spentDeployed-without-rotation` | none | `suspended_advance_of_an_output_off_the_script_refused` |
| `suspended-spentDeployed-without-refutation` | none | `suspended_advance_of_an_output_off_the_script_refused` |
| `suspended-spentDeployed-without-earlier-refutation` | none | `suspended_advance_of_an_output_off_the_script_refused` |
| `suspended-spentDeployed-without-lift` | none | `suspended_advance_of_an_output_off_the_script_refused` |
| `suspended-spentDeployed-without-freeze` | none | `suspended_freeze_of_an_output_off_the_script_refused` |
| `suspended-spentDeployed-without-conviction` | none | `suspended_conviction_of_an_output_off_the_script_refused` |
| `suspended-spentDeployed-without-suspension` | none | `suspension_of_an_output_off_the_script_refused` |
| `suspended-spentDeployed-without-settlement` | none | `settlement_of_an_output_off_the_script_refused` |
| `suspended-spentDeployed-without-topUp` | none | `suspended_topUp_of_an_output_off_the_script_refused` |
| `suspended-spentUnstaked-without-rotation` | none | `suspended_advance_of_a_staked_output_refused` |
| `suspended-spentUnstaked-without-refutation` | none | `suspended_advance_of_a_staked_output_refused` |
| `suspended-spentUnstaked-without-earlier-refutation` | none | `suspended_advance_of_a_staked_output_refused` |
| `suspended-spentUnstaked-without-lift` | none | `suspended_advance_of_a_staked_output_refused` |
| `suspended-spentUnstaked-without-freeze` | none | `suspended_freeze_of_a_staked_output_refused` |
| `suspended-spentUnstaked-without-conviction` | none | `suspended_conviction_of_a_staked_output_refused` |
| `suspended-spentUnstaked-without-suspension` | none | `suspension_of_a_staked_output_refused` |
| `suspended-spentUnstaked-without-settlement` | none | `settlement_of_a_staked_output_refused` |
| `suspended-spentUnstaked-without-topUp` | none | `suspended_topUp_of_a_staked_output_refused` |
| `suspended-tokenNamed-without-freeze` | none | `realized_token_is_the_identifiers` |
| `suspended-tokenNamed-without-conviction` | none | `realized_token_is_the_identifiers` |
| `suspended-tokenNamed-without-suspension` | none | `realized_token_is_the_identifiers` |
| `suspended-tokenNamed-without-settlement` | none | `realized_token_is_the_identifiers` |
| `suspended-tokenNamed-without-topUp` | none | `realized_token_is_the_identifiers` |
| `suspended-noMint-without-rotation` | none | `suspended_advance_minting_the_token_refused` |
| `suspended-noMint-without-refutation` | none | `suspended_advance_minting_the_token_refused` |
| `suspended-noMint-without-earlier-refutation` | none | `suspended_advance_minting_the_token_refused` |
| `suspended-noMint-without-lift` | none | `suspended_advance_minting_the_token_refused` |
| `suspended-noMint-without-freeze` | none | `suspended_freeze_minting_the_token_refused` |
| `suspended-noMint-without-conviction` | none | `suspended_conviction_minting_the_token_refused` |
| `suspended-noMint-without-suspension` | none | `suspension_minting_the_token_refused` |
| `suspended-noMint-without-settlement` | none | `settlement_minting_the_token_refused` |
| `suspended-noMint-without-topUp` | none | `suspended_topUp_minting_the_token_refused` |
| `suspended-atScript-without-freeze` | none | `suspended_freeze_successor_off_the_script_refused` |
| `suspended-atScript-without-conviction` | none | `suspended_conviction_successor_off_the_script_refused` |
| `suspended-atScript-without-suspension` | none | `suspension_successor_off_the_script_refused` |
| `suspended-atScript-without-settlement` | none | `settlement_successor_off_the_script_refused` |
| `suspended-value-without-freeze` | none | `suspended_freeze_successor_value_refused` |
| `suspended-value-without-topUp` | none | `suspended_topUp_successor_value_refused` |
| `suspended-value-without-conviction` | none | `suspended_conviction_successor_value_refused` |
| `suspended-value-other-assets` | none | `suspended_freeze_successor_value_refused`, `suspension_successor_value_refused` |
| `settlement-value-other-assets` | none | `settlement_successor_value_refused` |
| `suspended-value-without-suspension` | none | `suspension_successor_value_refused` |
| `suspended-value-without-settlement` | none | `settlement_successor_value_refused` |
| `suspension-value-without-stake` | none | `suspension_successor_value_refused` |
| `settlement-value-keeps-the-bond` | none | `settlement_successor_value_refused` |
| `settlement-value-keeps-the-stake` | none | `settlement_successor_value_refused` |
| `suspended-tokenHolder-dropped` | none | `suspended_conviction_with_two_token_holders_refused` |
| `suspended-scriptOutput-dropped` | none | `suspended_topUp_with_no_script_output_refused`, `suspended_topUp_with_two_script_outputs_refused` |
| `suspended-scriptInput-dropped` | none | `suspended_topUp_spending_two_script_inputs_refused` |
| `donation-dropped` | none | `refutation_donating_another_amount_refused` |
| `realized-without-rotate` | `rotateRealized` | `spend_realized_actions_are_exactly_the_validators` |
| `realized-without-freeze` | `freezeRealized` | `spend_realized_actions_are_exactly_the_validators` |
| `realized-without-topUp` | `topUpRealized` | `spend_realized_actions_are_exactly_the_validators` |
| `realized-without-convict` | `convictRealized` | `spend_realized_actions_are_exactly_the_validators` |
| `realized-with-register` | `registrationNotRealized` | `spend_realized_actions_are_exactly_the_validators` |
| `realized-with-poison` | `poisonNotRealized` | `spend_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-rotate` | `suspended_rotateRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-freeze` | `suspended_freezeRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-topUp` | `suspended_topUpRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-convict` | `suspended_convictRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-suspend` | `suspended_suspendRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-refute` | `suspended_refuteRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-settle` | `suspended_settleRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-lift` | `suspended_liftRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-without-refuteEarlier` | `suspended_refuteEarlierRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-with-register` | `suspended_registrationNotRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-realized-with-poison` | `suspended_poisonNotRealized` | `suspended_realized_actions_are_exactly_the_validators` |
| `suspended-deployment-any-of-the-script` | none | `realized_step_runs_under_its_deployment` |
| `carries-claimed-datum-dropped` | none | `suspension_successor_recording_another_state_refused` |
| `carries-suspended-datum-dropped` | none | `settlement_successor_recording_another_state_refused` |
| `successor-split` | none | `suspension_successor_off_the_script_refused`, `settlement_successor_off_the_script_refused` |
| `donation-without-rotation` | none | `claimed_rotation_donating_another_amount_refused`, `refutation_donating_another_amount_refused` |
| `donation-without-refutation` | none | `refutation_donating_another_amount_refused` |
| `donation-without-earlier-refutation` | none | `earlier_refutation_donating_another_amount_refused`, `refutation_donating_another_amount_refused` |
| `scriptOutput-allows-another` | none | `topUp_sending_its_change_to_the_script_refused`, `topUp_with_two_script_outputs_refused` |
| `redeemers-without-rotation` | none | `claimed_rotation_with_another_number_of_redeemers_refused` |
| `redeemers-without-refutation` | none | `refutation_with_another_number_of_redeemers_refused` |
| `redeemers-without-earlier-refutation` | none | `earlier_refutation_with_another_number_of_redeemers_refused` |
| `redeemers-without-conviction` | none | `claimed_conviction_with_another_number_of_redeemers_refused` |
| `redeemers-without-settlement` | none | `settlement_with_another_number_of_redeemers_refused` |
| `redeemers-rotation-four` | none | `claimed_rotation_with_another_number_of_redeemers_refused` |
| `redeemers-settlement-two` | none | `settlement_with_another_number_of_redeemers_refused` |
| `redeemers-dropped` | none | `claimed_rotation_with_another_number_of_redeemers_refused`, `refutation_with_another_number_of_redeemers_refused`, `earlier_refutation_with_another_number_of_redeemers_refused`, `claimed_conviction_with_another_number_of_redeemers_refused`, `settlement_with_another_number_of_redeemers_refused` |
| `attestedIndex-dropped` | none | `rotation_attesting_another_output_refused`, `freeze_attesting_another_output_refused`, `rotation_naming_no_output_refused`, `freeze_naming_no_output_refused`, `suspended_advance_attesting_another_output_refused`, `suspended_freeze_attesting_another_output_refused` |
| `attestedIndex-without-rotation` | none | `rotation_attesting_another_output_refused`, `rotation_naming_no_output_refused`, `suspended_advance_attesting_another_output_refused` |
| `attestedIndex-without-freeze` | none | `freeze_attesting_another_output_refused`, `freeze_naming_no_output_refused`, `suspended_freeze_attesting_another_output_refused` |
| `namedIndex-dropped` | none | `suspended_advance_naming_no_output_refused`, `suspended_freeze_naming_no_output_refused`, `suspension_naming_no_output_refused`, `settlement_naming_no_output_refused` |
| `namedIndex-without-suspension` | none | `suspension_naming_no_output_refused` |
| `namedIndex-without-settlement` | none | `settlement_naming_no_output_refused` |
| `attestedSpend-without-ordinary-rotation` | none | `suspended_advance_attesting_another_output_refused` |
| `attestedSpend-without-claimed-rotation` | none | `suspended_advance_attesting_another_output_refused` |
| `attestedSpend-without-freeze` | none | `suspended_freeze_attesting_another_output_refused` |
| `attestedSpend-without-refutation` | none | `suspended_advance_attesting_another_output_refused` |
| `attestedSpend-without-earlier-refutation` | none | `suspended_advance_attesting_another_output_refused` |
| `attestedSpend-without-lift` | none | `suspended_advance_attesting_another_output_refused` |
| `namedIndex-without-rotation` | none | `suspended_advance_naming_no_output_refused` |
| `namedIndex-without-freeze` | none | `suspended_freeze_naming_no_output_refused` |
| `namedIndex-without-refutation` | none | `suspended_advance_naming_no_output_refused` |
| `namedIndex-without-earlier-refutation` | none | `suspended_advance_naming_no_output_refused` |
| `namedIndex-without-lift` | none | `suspended_advance_naming_no_output_refused` |

## What the ledger does not establish

The refusals state their hypotheses on the raw fields of outputs and observations, so a mutant that changes a
predicate does not change the hypothesis with it. A mutant removes or widens a premise, or replaces a number;
it does not show that the premise is the check the validator makes, which the theorem statements and their
references to `checkpoint_register.ak` have to be read for. Validity ranges, the payable address and the claim
mint are outside this ledger.
