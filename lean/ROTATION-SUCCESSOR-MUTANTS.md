# Rotation-successor mutants

The spend edge of `CarrierHistory` (`CardanoKeri/ApplicationCustodyHistory.lean`) and the carried step of
the suspended machine (`CarriedSuspension`, `CardanoKeri/RefundComposition.lean`) admit the successor of an
advance only at the script of the spent output with no stake credential (`SuccessorAtScript`) and only
holding exactly the lovelace of its state and the one token (`SuccessorHoldsItsState`); the carried step
also states that the spent output holds its own state (`SpentHoldsItsState`). They are the checks
`validate_advance` makes of the successor output and of the pool it reads from the spent output
(`state_output.address == from_script(own_hash)`, `state_output.value == ...`, issue 765).

A mutant is one literal edit of one of the two files. It is killed only if both hold: every probe its row
names turns false, and every theorem its row names no longer elaborates. A row whose probe column is `-`
names no probe, because its premise is a field of a structure that no computation reads; only its theorems
judge it, which is a weaker kill. The probes are in [Probes.lean](rotation-successor-mutants/Probes.lean), the
theorems in [ApplicationRotationRefusals.lean](CardanoKeri/ApplicationRotationRefusals.lean), the rows in
[mutants.tsv](rotation-successor-mutants/mutants.tsv). The hosted step runs

```sh
lake env bash rotation-successor-mutants/run.sh
```

| Mutant | Edit | Probe | Theorems that must break |
| --- | --- | --- | --- |
| `credential-dropped` | the successor's script credential is no longer compared | `offScript` | `checkpoint_token_leaves_the_script_refused`, `earlier_refutation_off_the_script_refused` |
| `stake-credential-dropped` | the stake credential is no longer required absent | `staked` | `successor_with_a_stake_credential_refused`, `earlier_refutation_off_the_script_refused` |
| `lovelace-dropped` | the successor's lovelace is no longer compared | `hollow` | `checkpoint_value_leaves_the_successor_refused`, `earlier_refutation_value_refused` |
| `other-assets-allowed` | the successor may hold assets beside the token | `padded` | `successor_with_another_asset_refused`, `earlier_refutation_value_refused` |
| `value-off-by-one` | the guard asks one lovelace more than the state holds | `honest` | `honest_successor_meets_both_guards` |
| `script-credential-shifted` | the guard asks another credential than the spent output's | `honest` | `honest_successor_meets_both_guards` |
| `spent-value-dropped` | the spent output of a carried advance need not hold its state | `spentOverfunded` | `advance_spent_output_holds_its_state` |
| `suspension-script-dropped` | the carried step no longer states the successor at the script | none | `earlier_refutation_off_the_script_refused` |
| `suspension-value-dropped` | the carried step no longer states the successor's value | none | `earlier_refutation_value_refused` |
| `suspension-premise-vacuous` | the carried step's successor premise applies to no action | none | `earlier_refutation_off_the_script_refused`, `earlier_refutation_value_refused` |
| `spent-holds-vacuous` | the premise on the spent output applies to no action | none | `advance_spent_output_holds_its_state` |
| `token-binding-dropped` | the carried advance names any token and need not find it in the spent output | none | `advance_token_is_the_identifiers` |
| `token-identity-dropped` | the carried advance's token is no longer the identifier's (registry policy and name) | none | `advance_token_is_the_identifiers` |
| `token-quantity-dropped` | the spent output of a carried advance need not hold one of the token | none | `advance_token_is_the_identifiers` |
| `token-named-by-aid` | the identifier's token is named by the identifier instead of its key encoding (`i.keyOf`) | none | `advance_token_is_the_identifiers` |
| `deployment-dropped` | the carried advance runs under parameters its transaction chooses | none | `advance_runs_under_its_deployment` |
| `deployment-registry-dropped` | the registry is no longer the deployment's | none | `advance_runs_under_its_deployment` |
| `deployment-terms-dropped` | the registry terms are no longer the deployment's | none | `advance_runs_under_its_deployment` |
| `deployment-parameters-dropped` | the parameters of the suspended machine are no longer the deployment's | none | `advance_runs_under_its_deployment` |
| `advance-lift-dropped` | the lift is no longer listed as an advance | none | `advancing_actions_are_exactly_the_validators` |
| `advance-suspend-added` | the suspension is listed as an advance | none | `advancing_actions_are_exactly_the_validators` |
| `advance-topUp-added` | the top-up is listed as an advance | none | `advancing_actions_are_exactly_the_validators` |
| `advance-freeze-added` | the freeze is listed as an advance | none | `advancing_actions_are_exactly_the_validators` |
| `advance-convict-added` | the conviction is listed as an advance | none | `advancing_actions_are_exactly_the_validators` |
| `advance-register-added` | the wrapped registration is listed as an advance | none | `advancing_actions_are_exactly_the_validators` |

The first six weaken or strengthen a guard definition both edges share, so each is caught by the refusal of
the carrier history and by the refusal of the carried step. The remaining rows edit the premises of the carried step.

A row may name only a theorem the runner loads (`CardanoKeri/ApplicationRotationRefusals.lean` and the two modules it elaborates beside): the runner refuses a row naming a theorem none of them declares. The concrete refusals of
`CardanoKeri/RefundCompositionExample.lean` (the witnesses of the faulty refutations) are not run by the ledger; the general theorems above are.

**What the ledger does not establish.** No row restricts a premise of the spend edge to one bond option of the rotation: the refusal theorems quantify over every environment, so such a restriction makes them unprovable, but no probe turns false. The refusals of the carried step state their hypotheses on the raw fields of the output (credential, stake credential, lovelace, assets), not through the guard predicates, so a mutant that changes a predicate does not change the hypothesis with it. The [spend ledger](SPEND-MUTANTS.md) tests freeze, top-up, conviction, suspension and settlement individually. Some rotation rows also change checks shared with those actions.
