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
| `suspension-script-dropped` | the carried advance no longer states the successor at the script | none | `earlier_refutation_off_the_script_refused` |
| `suspension-value-dropped` | the carried advance no longer states the successor's value | none | `earlier_refutation_value_refused` |
| `suspension-premise-vacuous` | the carried advance's premise applies to no action | none | the three theorems above about carried advances |
| `token-binding-dropped` | the carried advance names any token and need not find it in the spent output | none | `advance_token_is_the_identifiers`, `earlier_refutation_with_an_unrelated_token_is_not_carried` |
| `token-identity-dropped` | the carried advance's token is no longer the identifier's (registry policy and name) | none | `advance_token_is_the_identifiers` |
| `token-quantity-dropped` | the spent output of a carried advance need not hold one of the token | none | `advance_token_is_the_identifiers` |

The first six weaken or strengthen a guard definition both edges share, so each is caught by the refusal of
the carrier history and by the refusal of the carried step. The remaining rows edit the premises of the carried step.

**What the ledger does not establish.** The scope of the premises on the spend edge
(`action = .rotate target op payee`, so both bond options) and the list of actions that count as advances
(`Suspension.SAction.advances`) are not mutated: the refusal theorems quantify over every environment and
over each of the advancing actions, so a premise restricted to one bond option or one action makes them
unprovable, but no probe turns false. The freeze, top-up, poison, conviction, suspend and settle edges are
unchanged.
