# Rotation-successor mutants

The spend edge of `CarrierHistory` (`CardanoKeri/ApplicationCustodyHistory.lean`) admits the
successor of an advance only at the script of the spent output with no stake credential
(`SuccessorAtScript`) and only holding exactly the lovelace of its state and the one token
(`SuccessorHoldsItsState`). They are the two checks `validate_advance` makes of the successor output
(`state_output.address == from_script(own_hash)` and `state_output.value == ...`, issue 765).

A mutant is one literal edit of the history section of that file. It is killed only if both hold:
every probe its row names turns false, and the theorem its row names no longer elaborates. The
probes are in [Probes.lean](rotation-successor-mutants/Probes.lean), the theorems in
[ApplicationRotationRefusals.lean](CardanoKeri/ApplicationRotationRefusals.lean), the rows in
[mutants.tsv](rotation-successor-mutants/mutants.tsv). The hosted step runs

```sh
lake env bash rotation-successor-mutants/run.sh
```

| Mutant | Edit | Probe | Theorem that must break |
| --- | --- | --- | --- |
| `credential-dropped` | the successor's script credential is no longer compared | `offScript` | `checkpoint_token_leaves_the_script_refused` |
| `stake-credential-dropped` | the stake credential is no longer required absent | `staked` | `successor_with_a_stake_credential_refused` |
| `lovelace-dropped` | the successor's lovelace is no longer compared | `hollow` | `checkpoint_value_leaves_the_successor_refused` |
| `other-assets-allowed` | the successor may hold assets beside the token | `padded` | `successor_with_another_asset_refused` |
| `value-off-by-one` | the guard asks one lovelace more than the state holds | `honest` | `honest_successor_meets_both_guards` |
| `script-credential-shifted` | the guard asks another credential than the spent output's | `honest` | `honest_successor_meets_both_guards` |

The first four weaken a guard and are caught by the refusal of the faulty successor; the last two
strengthen it and are caught by the honest successor.

**What the ledger does not establish.** It edits the two guard definitions. The scope of the
premises on the constructor (`action = .rotate target op payee`, so both bond options) is not
mutated: the refusal theorems quantify over every environment, so a premise restricted to one bond
option makes them unprovable, but no probe turns false. The guards are premises of the spend edge
only for a rotation; the freeze, top-up, poison and conviction edges are unchanged.
